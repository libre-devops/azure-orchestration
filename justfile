# Libre DevOps orchestration task runner. Run `just` to list recipes.
#
# The pipelines in .github/workflows are the supported way to deploy; these recipes cover the
# offline checks, starting the pipelines, and closing a bastion session a failed local apply left.

set shell := ["bash", "-euo", "pipefail", "-c"]

# List available recipes.
default:
    @just --list

# Offline checks as CI runs them: fmt, validate, tflint, trivy.
validate:
    terraform fmt -check -recursive
    for d in stacks/*/; do \
      echo "== ${d%/} =="; \
      terraform -chdir="${d%/}" init -backend=false -input=false >/dev/null; \
      terraform -chdir="${d%/}" validate; \
      (cd "${d%/}" && tflint --init >/dev/null && tflint --recursive); \
    done
    trivy config --quiet --ignorefile .trivyignore.yaml --severity HIGH,CRITICAL --exit-code 1 .

# Run the MDE Linux deploy pipeline. Example: just deploy dev key true (key sign-in, destroy afterwards)
deploy workspace="dev" ssh_auth="entra" destroy_after="false":
    gh workflow run mde-linux-deploy.yml -f workspace='{{ workspace }}' -f ssh_auth='{{ ssh_auth }}' -f destroy_after='{{ destroy_after }}'

# Close a leftover bastion session in Azure now rather than waiting for the hourly sweep.
close-access workspace="dev":
    gh workflow run mde-linux-close-access.yml -f workspace='{{ workspace }}'

# Run the MDE RHEL offline deploy pipeline (RHEL 7, 8 and 9 unless releases says). Example: just deploy-offline dev latest true 9 (RHEL 9 alone, destroy afterwards)
deploy-offline workspace="dev" mde_version="latest" destroy_after="false" releases="7,8,9":
    gh workflow run mde-rhel-offline-deploy.yml -f workspace='{{ workspace }}' -f mde_version='{{ mde_version }}' -f destroy_after='{{ destroy_after }}' -f rhel_releases='{{ releases }}'

# Close a leftover bastion session from the offline stack now rather than waiting for the hourly sweep.
close-access-offline workspace="dev":
    gh workflow run mde-rhel-offline-close-access.yml -f workspace='{{ workspace }}'

# Close the bastion session a failed local apply left open (az login first; nothing to do is fine). Example: just close mde-rhel-offline mde-rhel-offline
close stack="mde-linux" session="mde-linux":
    stacks/{{ stack }}/.terraform/modules/bastion_session/scripts/close.sh stacks/{{ stack }}/.terraform/bastion-session/{{ session }}

# --- The mdatp release demo (mde-release-demo/). DEMO_TARGET picks the target: local (the
# default, VMs on libvirt) or azure. Recipes call scripts rather than shebang recipes, which fail
# where XDG_RUNTIME_DIR is mounted noexec, as on WSL.

# Install the demo's pinned Python tools, collections and roles.
demo-deps:
    uv sync --locked --quiet
    uv run --quiet ansible-galaxy collection install -r requirements.yml -p .ansible/collections
    uv run --quiet ansible-galaxy role install -r requirements.yml -p .ansible/roles

# Make the standing infrastructure (Katello and the OpenVox server) and configure it. Safe to run again.
infra-up: demo-deps
    mde-release-demo/scripts/infra.sh up

# Delete the standing infrastructure.
infra-down:
    mde-release-demo/scripts/infra.sh down

# Stop the standing infrastructure (locally, shut the VM down; on Azure, deallocate it).
infra-stop:
    mde-release-demo/scripts/infra.sh stop

# Start the standing infrastructure again, and wait until Katello and the OpenVox server answer.
infra-start: demo-deps
    mde-release-demo/scripts/infra.sh start

# Configure Katello and the OpenVox server for the demo. Safe to run again. Prints Katello's CA fingerprint.
bootstrap: demo-deps
    mde-release-demo/scripts/playbook.sh bootstrap.yml

# Show how to browse Katello's web UI (on WSL, forward a local port to it; Ctrl+C to stop). Example: just ui 8443
ui port="8443":
    mde-release-demo/scripts/ui.sh '{{ port }}'

# Fetch Katello's CA, check its fingerprint, and show how to trust it. Example: just ca
ca port="8443":
    mde-release-demo/scripts/ca.sh '{{ port }}'

# Lint the demo: yamllint, ansible-lint (production profile), shellcheck and ruff.
demo-lint: demo-deps
    uv run --quiet yamllint .
    ANSIBLE_CONFIG=mde-release-demo/ansible/ansible.cfg uv run --quiet ansible-lint
    shellcheck -S warning -x mde-release-demo/scripts/*.sh
    uv run --quiet ruff check mde-release-demo
    uv run --quiet ruff format --check mde-release-demo
