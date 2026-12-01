#!/usr/bin/env bash
# Fetch Katello's CA, print its fingerprint to compare with the one `just bootstrap` printed, and
# print how to trust it.
#
# Usage: ca.sh [port]   (the port is for the Azure target's bastion tunnel)

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_target

fqdn="$(setting standing.name).$(setting domain)"
ip="$(setting local.standing_ip)"
ca="${cache_dir}/katello-ca.crt"

# Not yet trusted, so not checked: the fingerprint comparison is the check.
retry 3 10 curl -fsS --insecure --resolve "${fqdn}:443:${ip}" -o "${ca}" "https://${fqdn}/pub/katello-server-ca.crt"
openssl x509 -in "${ca}" -noout -subject -fingerprint -sha256
echo
echo "Saved to ${ca}. Compare the fingerprint with the one 'just bootstrap' printed, then trust it:"
echo "  Windows (no admin): certutil -user -addstore Root katello-ca.crt"
echo "  macOS: security add-trusted-cert -r trustRoot -k ~/Library/Keychains/login.keychain-db katello-ca.crt"
echo "  Linux: sudo cp katello-ca.crt /usr/local/share/ca-certificates/ && sudo update-ca-certificates"
if grep -qi microsoft /proc/version; then
  echo "From WSL, copy it where Windows can see it first, such as: cp '${ca}' /mnt/c/Users/<you>/Downloads/"
fi
