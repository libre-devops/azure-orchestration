#!/usr/bin/env bash
# Print how to browse Katello's web UI, and on WSL forward a local port to it.
#
# Usage: ui.sh [port]
# On plain Linux the browser reaches the libvirt network directly: add the hosts entry and browse
# port 443. Windows cannot reach the libvirt network inside WSL, so on WSL this forwards the port
# (8443 by default) to Katello's 443, which WSL exposes on Windows' localhost; Ctrl+C stops it.

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_target

port="${1:-8443}"
fqdn="$(setting standing.name).$(setting domain)"
ip="$(setting local.standing_ip)"

if grep -qi microsoft /proc/version; then
  echo "Hosts file (once, in C:\\Windows\\System32\\drivers\\etc\\hosts): 127.0.0.1 ${fqdn}"
  echo "Browse:                                                    https://${fqdn}:${port}"
  echo "Forwarding 127.0.0.1:${port} to ${ip}:443; Ctrl+C to stop."
  exec socat "TCP-LISTEN:${port},bind=127.0.0.1,reuseaddr,fork" "TCP:${ip}:443"
fi
echo "Hosts file (once, /etc/hosts): ${ip} ${fqdn}"
echo "Browse:                        https://${fqdn}"
