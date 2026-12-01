#!/usr/bin/env bash
# Run one of the demo's playbooks against the target's hosts, with the demo's secrets.
#
# Usage: playbook.sh <playbook.yml> [ansible-playbook arguments...]

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_target

playbook="${1:?usage: playbook.sh <playbook.yml> [arguments...]}"
shift
inventory="${cache_dir}/inventory-${demo_target}.yml"

# The local target reaches each VM directly on the libvirt network.
cat >"${inventory}" <<INVENTORY
---
all:
  vars:
    ansible_user: $(setting local.admin_user)
    ansible_ssh_private_key_file: ${cache_dir}/secrets/id_ed25519
    ansible_ssh_common_args: >-
      -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=${cache_dir}/known_hosts -o WarnWeakCrypto=no
  children:
    standing:
      hosts:
        $(setting standing.name):
          ansible_host: $(setting local.standing_ip)
    test_host:
      hosts:
        $(setting test_host.name):
          ansible_host: $(setting local.test_host_ip)
INVENTORY

export ANSIBLE_CONFIG="${demo_dir}/ansible/ansible.cfg"
exec uv run --quiet --project "${repo_dir}" ansible-playbook -i "${inventory}" \
  -e "@${cache_dir}/secrets/secrets.yml" "${demo_dir}/ansible/${playbook}" "$@"
