#!/usr/bin/env bash
# The control node's hosts entries for the demo's names, so the release playbooks reach Katello's
# API by the name its certificate carries. Kept between marker lines, so they can be replaced or
# removed without touching anything else. WSL regenerates /etc/hosts when it starts, so infra-up
# and infra-start add them again. Uses sudo.
#
# Usage: hosts.sh add | remove

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_target

begin="# mde-release-demo begin"
end="# mde-release-demo end"
domain="$(setting domain)"

entries() {
  local names
  names="$(setting standing.name).${domain}"
  for alias in $(setting standing.aliases); do
    names+=" ${alias}.${domain}"
  done
  echo "$(setting local.standing_ip) ${names}"
  echo "$(setting local.test_host_ip) $(setting test_host.name).${domain}"
}

# /etc/hosts without the demo's block.
without_block() {
  sed "/^${begin}\$/,/^${end}\$/d" /etc/hosts
}

case "${1:-}" in
  add)
    wanted="$(without_block; printf '%s\n' "${begin}"; entries; printf '%s\n' "${end}")"
    if [[ "${wanted}" != "$(cat /etc/hosts)" ]]; then
      printf '%s\n' "${wanted}" | sudo tee /etc/hosts >/dev/null
    fi
    ;;
  remove)
    if grep -qx "${begin}" /etc/hosts; then
      wanted="$(without_block)"
      printf '%s\n' "${wanted}" | sudo tee /etc/hosts >/dev/null
    fi
    ;;
  *)
    die "usage: hosts.sh add | remove"
    ;;
esac
