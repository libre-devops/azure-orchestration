#!/usr/bin/env bash
# Download AlmaLinux 9's cloud image once, and prove it: the CHECKSUM file's signature by
# AlmaLinux's EL9 key, checked by fingerprint, then the image's SHA-256 against both the signed
# file and the pin in settings.yml. Prints the image's path.

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

url="$(setting image.url)"
sha256="$(setting image.sha256)"
fingerprint="$(setting image.fingerprint)"
dir="${cache_dir}/images"
image="${dir}/$(basename -- "${url}")"
mkdir -p "${dir}"

if [[ -f "${image}" ]] && echo "${sha256}  ${image}" | sha256sum --check --quiet --status; then
  echo "${image}"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf -- "${work}"' EXIT
export GNUPGHOME="${work}/gnupg"
mkdir -m 0700 "${GNUPGHOME}"

retry 5 15 curl -sSfL -o "${work}/key" "$(setting image.signing_key)"
retry 5 15 curl -sSfL -o "${work}/CHECKSUM" "$(setting image.checksums)"
retry 5 15 curl -sSfL -o "${work}/CHECKSUM.asc" "$(setting image.signature)"
gpg --batch --quiet --import "${work}/key"
gpg --batch --status-fd 1 --verify "${work}/CHECKSUM.asc" "${work}/CHECKSUM" 2>/dev/null |
  grep -q "^\[GNUPG:\] VALIDSIG .* ${fingerprint}$" ||
  die "CHECKSUM is not signed by AlmaLinux's key ${fingerprint}"
grep -q "^${sha256}  $(basename -- "${url}")$" "${work}/CHECKSUM" ||
  die "the pinned SHA-256 is not the one AlmaLinux's signed CHECKSUM lists for $(basename -- "${url}")"

echo "downloading $(basename -- "${url}")" >&2
retry 5 30 curl -sSfL -o "${image}.part" "${url}"
echo "${sha256}  ${image}.part" | sha256sum --check --quiet || die "the download does not match its SHA-256"
mv -- "${image}.part" "${image}"
echo "${image}"
