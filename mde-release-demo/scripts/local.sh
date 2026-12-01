#!/usr/bin/env bash
# The local target's VMs, on libvirt (qemu:///system): a NAT network with its own DNS, the standing
# VM for Katello and the OpenVox server, and the test host, each from AlmaLinux 9's cloud image with
# a cloud-init seed. The test host has no route out (an address with no gateway) and every vendor
# repository disabled from its first boot, so Katello is its only source.
#
# Usage: local.sh up | down | stop | start | ssh [command...]          the standing VM
#        local.sh test-up | test-down | test-ssh [command...]          the test host
#   up        make the network and the VM if missing, start them, and wait for SSH
#   down      delete the VM, its disks and the network (the cached image stays)
#   stop      shut the VM down cleanly
#   start     start the network and the VM, and wait for SSH
#   test-up   make the test host if missing, start it, and wait for SSH
#   test-down delete the test host and its disks
#
# Needs membership of the libvirt group (log in again after it is added).

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

virsh() { command virsh --connect qemu:///system "$@"; }

network="$(setting local.network)"
bridge="$(setting local.bridge)"
subnet="$(setting local.subnet)"
domain="$(setting domain)"
admin="$(setting local.admin_user)"
key="${cache_dir}/secrets/id_ed25519"

# Select the VM the other functions act on: standing or test_host.
machine() {
  role="$1"
  name="$(setting "${role}.name")"
  vm="mde-demo-${name}"
  ip="$(setting "local.${role}_ip")"
  mac="$(setting "local.${role}_mac")"
}
machine standing

network_up() {
  if ! virsh net-info "${network}" >/dev/null 2>&1; then
    local xml aliases=""
    for alias in $(setting standing.aliases); do
      aliases+="<hostname>${alias}.${domain}</hostname>"
    done
    xml="$(mktemp)"
    cat >"${xml}" <<XML
<network>
  <name>${network}</name>
  <forward mode='nat'/>
  <bridge name='${bridge}' stp='on' delay='0'/>
  <domain name='${domain}' localOnly='yes'/>
  <dns>
    <host ip='$(setting local.standing_ip)'><hostname>$(setting standing.name).${domain}</hostname>${aliases}</host>
    <host ip='$(setting local.test_host_ip)'><hostname>$(setting test_host.name).${domain}</hostname></host>
  </dns>
  <ip address='${subnet}.1' netmask='255.255.255.0'>
    <dhcp>
      <range start='${subnet}.100' end='${subnet}.199'/>
      <host mac='$(setting local.standing_mac)' name='$(setting standing.name)' ip='$(setting local.standing_ip)'/>
      <host mac='$(setting local.test_host_mac)' name='$(setting test_host.name)' ip='$(setting local.test_host_ip)'/>
    </dhcp>
  </ip>
</network>
XML
    virsh net-define "${xml}" >/dev/null
    rm -f -- "${xml}"
    virsh net-autostart "${network}" >/dev/null
  fi
  [[ "$(virsh net-info "${network}")" =~ Active:[[:space:]]+yes ]] || virsh net-start "${network}" >/dev/null
}

pool_up() {
  if ! virsh pool-info default >/dev/null 2>&1; then
    virsh pool-define-as default dir --target /var/lib/libvirt/images >/dev/null
    virsh pool-build default >/dev/null 2>&1 || true
    virsh pool-autostart default >/dev/null
  fi
  [[ "$(virsh pool-info default)" =~ State:[[:space:]]+running ]] || virsh pool-start default >/dev/null
  virsh pool-refresh default >/dev/null
}

# Upload a local file as a volume of the default pool, unless a volume of that name exists.
upload() {
  local file="$1" volume="$2" format="$3"
  virsh vol-info --pool default "${volume}" >/dev/null 2>&1 && return 0
  virsh vol-create-as default "${volume}" "$(stat -c %s "${file}")" --format "${format}" >/dev/null
  virsh vol-upload --pool default "${volume}" "${file}"
}

vm_up() {
  virsh dominfo "${vm}" >/dev/null 2>&1 && return 0
  local image base seed
  image="$("${demo_dir}/scripts/image.sh")"
  base="$(basename -- "${image}")"
  upload "${image}" "${base}" qcow2
  # Kept from an attempt that stopped before the VM was defined, the disk is reused.
  virsh vol-info --pool default "${vm}.qcow2" >/dev/null 2>&1 ||
    virsh vol-create-as default "${vm}.qcow2" "$(setting "${role}.disk_gib")G" --format qcow2 \
      --backing-vol "${base}" --backing-vol-format qcow2 >/dev/null

  seed="$(mktemp -d)"
  cat >"${seed}/meta-data" <<META
instance-id: ${vm}
local-hostname: ${name}.${domain}
META
  cat >"${seed}/user-data" <<USER
#cloud-config
hostname: ${name}
fqdn: ${name}.${domain}
prefer_fqdn_over_hostname: true
users:
  - name: ${admin}
    groups: [wheel]
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - $(cat "${key}.pub")
growpart:
  mode: auto
  devices: ["/"]
USER
  local files=("${seed}/user-data" "${seed}/meta-data")
  if [[ "${role}" == standing ]]; then
    cat >>"${seed}/user-data" <<USER
swap:
  filename: /swapfile
  size: $(($(setting standing.swap_mib) * 1024 * 1024))
USER
  else
    # Before anything else runs: no vendor repository, so Katello is the only source. Time comes
    # from the standing VM, the only server the host can reach.
    cat >>"${seed}/user-data" <<USER
bootcmd:
  - [sh, -c, "sed -i 's/^enabled[[:space:]]*=[[:space:]]*1/enabled=0/' /etc/yum.repos.d/*.repo"]
ntp:
  enabled: true
  ntp_client: chrony
  servers: [$(setting standing.name).${domain}]
USER
    # An address with no gateway: Katello and the OpenVox server are on the same subnet, and
    # nothing else is reachable.
    cat >"${seed}/network-config" <<NETWORK
version: 2
ethernets:
  primary:
    match:
      macaddress: "${mac}"
    addresses: [${ip}/24]
    nameservers:
      addresses: [${subnet}.1]
      search: [${domain}]
NETWORK
    files+=("${seed}/network-config")
  fi
  genisoimage -quiet -output "${seed}/seed.iso" -volid cidata -joliet -rock "${files[@]}"
  # Always fresh, so a seed left by an interrupted run never carries old settings.
  if virsh vol-info --pool default "${vm}-seed.iso" >/dev/null 2>&1; then
    virsh vol-delete --pool default "${vm}-seed.iso" >/dev/null
  fi
  upload "${seed}/seed.iso" "${vm}-seed.iso" raw
  rm -rf -- "${seed}"

  # virt-install is Python that needs the system's own (python3-gi), not the repository's virtualenv.
  PATH=/usr/sbin:/usr/bin:/sbin:/bin virt-install --connect qemu:///system --name "${vm}" --osinfo almalinux9 \
    --memory "$(setting "${role}.memory_mib")" --vcpus "$(setting "${role}.vcpus")" --cpu host-passthrough \
    --disk "vol=default/${vm}.qcow2,bus=virtio" --disk "vol=default/${vm}-seed.iso,device=cdrom" \
    --network "network=${network},mac=${mac},model=virtio" \
    --graphics none --noautoconsole --import --autostart >/dev/null
}

# Delete the selected VM and its disks, and any disk left by a run that stopped before the VM was
# defined. The base image stays, as a cache.
vm_down() {
  if virsh dominfo "${vm}" >/dev/null 2>&1; then
    virsh destroy "${vm}" >/dev/null 2>&1 || true
    virsh undefine "${vm}" --remove-all-storage >/dev/null
  fi
  for volume in "${vm}.qcow2" "${vm}-seed.iso"; do
    if virsh vol-info --pool default "${volume}" >/dev/null 2>&1; then
      virsh vol-delete --pool default "${volume}" >/dev/null
    fi
  done
  ssh-keygen -R "${ip}" -f "${cache_dir}/known_hosts" >/dev/null 2>&1 || true
}

wait_ssh() {
  echo "waiting for SSH on ${name}.${domain} (${ip})" >&2
  for _ in $(seq 1 90); do
    if ssh_vm true 2>/dev/null; then
      return 0
    fi
    sleep 5
  done
  die "${vm} did not answer on SSH"
}

# Whether the VM is running. Compared as captured output: `virsh ... | grep -q` fails under
# pipefail when grep exits first and virsh gets SIGPIPE.
running() {
  [[ "$(virsh domstate "${vm}" 2>/dev/null)" == "running" ]]
}

ssh_vm() {
  # WarnWeakCrypto: the EL9 VMs offer no post-quantum key exchange, which OpenSSH 10 warns about.
  ssh -i "${key}" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o WarnWeakCrypto=no \
    -o UserKnownHostsFile="${cache_dir}/known_hosts" "${admin}@${ip}" "$@"
}

case "${1:-}" in
  up)
    "${demo_dir}/scripts/secrets.sh"
    pool_up
    network_up
    vm_up
    running || virsh start "${vm}" >/dev/null
    wait_ssh
    ;;
  start)
    network_up
    running || virsh start "${vm}" >/dev/null
    wait_ssh
    ;;
  stop)
    if running; then
      virsh shutdown "${vm}" >/dev/null
      for _ in $(seq 1 60); do
        [[ "$(virsh domstate "${vm}")" == "shut off" ]] && exit 0
        sleep 5
      done
      die "${vm} did not shut down within five minutes"
    fi
    ;;
  down)
    machine test_host
    vm_down
    machine standing
    vm_down
    if virsh net-info "${network}" >/dev/null 2>&1; then
      virsh net-destroy "${network}" >/dev/null 2>&1 || true
      virsh net-undefine "${network}" >/dev/null
    fi
    rm -f -- "${cache_dir}/known_hosts"
    ;;
  test-up)
    machine test_host
    pool_up
    network_up
    vm_up
    running || virsh start "${vm}" >/dev/null
    wait_ssh
    ;;
  test-down)
    machine test_host
    vm_down
    ;;
  test-ssh)
    shift
    machine test_host
    ssh_vm "$@"
    ;;
  ssh)
    shift
    ssh_vm "$@"
    ;;
  *)
    die "usage: local.sh up | down | stop | start | ssh [command...] | test-up | test-down | test-ssh [command...]"
    ;;
esac
