#!/usr/bin/env bash
# The standing infrastructure, on the target DEMO_TARGET names (local by default).
#
# Usage: infra.sh up | down | stop | start
#   up     make the standing VM if missing, and configure Katello and the OpenVox server on it
#   down   delete it all (the local cached image stays)
#   stop   shut the standing VM down
#   start  start it again, and wait until Katello and the OpenVox server answer

set -Eeuo pipefail
# shellcheck source=mde-release-demo/scripts/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_target

case "${1:-}" in
  up)
    "${demo_dir}/scripts/local.sh" up
    "${demo_dir}/scripts/playbook.sh" standing.yml
    ;;
  start)
    "${demo_dir}/scripts/local.sh" start
    "${demo_dir}/scripts/playbook.sh" wait.yml
    ;;
  stop | down)
    "${demo_dir}/scripts/local.sh" "$1"
    ;;
  *)
    die "usage: infra.sh up | down | stop | start"
    ;;
esac
