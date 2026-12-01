#!/usr/bin/env bash
# Shared by the demo's scripts: paths, the settings, and retries. Source it, do not run it.

# The scripts that source this use these.
# shellcheck disable=SC2034
demo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
repo_dir="$(cd -- "${demo_dir}/.." && pwd)"
# shellcheck disable=SC2034
cache_dir="${repo_dir}/.cache/mde-release-demo"
demo_target="${DEMO_TARGET:-local}"
export PATH="${repo_dir}/.venv/bin:${PATH}"

# A value from settings.yml, such as `setting local.standing_ip`.
setting() {
  uv run --quiet --project "${repo_dir}" python "${demo_dir}/scripts/settings.py" "$1"
}

# Run a command, again after a pause when it fails, so a network that fails for a moment does
# not fail the demo. Usage: retry <attempts> <delay seconds> <command...>
retry() {
  local attempts="$1" delay="$2" n=1
  shift 2
  until "$@"; do
    if ((n >= attempts)); then
      echo "failed after ${attempts} attempts: $*" >&2
      return 1
    fi
    echo "failed, trying again in ${delay}s (${n}/${attempts}): $*" >&2
    sleep "${delay}"
    n=$((n + 1))
  done
}

die() {
  echo "$*" >&2
  exit 1
}

require_target() {
  case "${demo_target}" in
    local) ;;
    azure) die "DEMO_TARGET=azure comes with the Azure piece; only local works so far." ;;
    *) die "DEMO_TARGET must be local or azure, not ${demo_target}" ;;
  esac
}
