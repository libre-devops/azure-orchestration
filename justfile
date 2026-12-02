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
# default, VMs on libvirt) or azure. The VMs, the infrastructure and the steps are Ansible
# playbooks; these recipes only run them. A scenario that fails runs step 7 to remove the test VM,
# unless KEEP=1. DEMO_PAUSE=1 waits after each step.

demo_target := env("DEMO_TARGET", "local")
demo_cache := ".cache/mde-release-demo"
demo_ansible := "mde-release-demo/ansible"
demo_playbook := "ANSIBLE_CONFIG=" + demo_ansible + "/ansible.cfg uv run --quiet ansible-playbook -i " + demo_ansible + "/inventory/" + demo_target + " -e demo_target=" + demo_target
demo_vms := demo_playbook + " " + demo_ansible + "/vms-" + demo_target + ".yml"

# Install the demo's pinned Python tools and collections, and the release playbooks at their pinned tag with their roles.
demo-deps:
    uv sync --locked --quiet
    {{ demo_playbook }} {{ demo_ansible }}/deps.yml

# Make the standing infrastructure (Katello and the OpenVox server) and configure it. Safe to run again.
infra-up: demo-deps
    {{ demo_vms }}
    {{ demo_playbook }} {{ demo_ansible }}/hosts.yml
    {{ demo_playbook }} {{ demo_ansible }}/standing.yml
    {{ demo_playbook }} {{ demo_ansible }}/cost.yml

# Delete the standing infrastructure and the test VM.
infra-down:
    {{ demo_playbook }} {{ demo_ansible }}/hosts.yml -e demo_hosts_state=absent
    {{ demo_vms }} -e demo_vms_action=down -e '{"demo_vms_roles": ["test_host", "standing"]}'

# Stop the standing infrastructure (locally, shut the VM down; on Azure, deallocate it).
infra-stop:
    {{ demo_vms }} -e demo_vms_action=stop -e '{"demo_vms_roles": ["test_host", "standing"]}'

# Start the standing infrastructure again, and wait until Katello and the OpenVox server answer.
infra-start: demo-deps
    {{ demo_vms }}
    {{ demo_playbook }} {{ demo_ansible }}/hosts.yml
    {{ demo_playbook }} {{ demo_ansible }}/wait.yml
    {{ demo_playbook }} {{ demo_ansible }}/cost.yml

# Open the Azure target's Standard bastion for a demo window (about 12 minutes), through its workflow.
bastion-open:
    gh workflow run mde-release-demo-bastion.yml -f action=open
    just _watch mde-release-demo-bastion.yml

# Close the Azure target's bastion so it stops billing, through its workflow.
bastion-close:
    gh workflow run mde-release-demo-bastion.yml -f action=close
    just _watch mde-release-demo-bastion.yml

# The bastion workflow's own step (Azure only): open or close the bastion, then show what runs.
_bastion action: demo-deps
    {{ demo_playbook }} {{ demo_ansible }}/vms-{{ demo_target }}.yml -e demo_vms_action=apply -e 'demo_bastion={{ if action == "open" { "open" } else { "closed" } }}'
    {{ demo_playbook }} {{ demo_ansible }}/cost.yml

# Follow the newest run of a workflow, and fail if it fails.
_watch workflow:
    sleep 5
    gh run watch "$(gh run list --workflow '{{ workflow }}' --limit 1 --json databaseId -q '.[0].databaseId')" --exit-status

# Configure Katello and the OpenVox server for the demo. Safe to run again. Prints Katello's CA fingerprint.
bootstrap: demo-deps
    {{ demo_playbook }} {{ demo_ansible }}/bootstrap.yml

# Show how to browse Katello's web UI (locally on WSL, forward port to it; Ctrl+C to stop; on Azure, through the bastion tunnel). From WSL it puts Katello's name in Windows' hosts file, asking for administrator rights. Example: just ui 8443
ui port="8443":
    {{ demo_playbook }} {{ demo_ansible }}/ui.yml -e 'demo_ui_local_port={{ port }}'

# Take Katello's name out of Windows' hosts file again, which just ui put there from WSL.
ui-hosts-remove:
    {{ demo_playbook }} {{ demo_ansible }}/ui.yml -e demo_ui_hosts=absent -e demo_connect_enabled=false

# Fetch Katello's CA, check it against the one on Katello, and show how to trust it.
ca:
    {{ demo_playbook }} {{ demo_ansible }}/ca.yml

# 1. Build the test VM (no route out, no vendor repository) and start a run, removing any test VM left over.
step-1:
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-1.yml || {{ just_executable() }} _failed step-1

# 2. Check Katello and the OpenVox server, and show what Katello holds.
step-2:
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-2.yml || {{ just_executable() }} _failed step-2

# 3. Download and verify a version, and stage it in Katello's Test. Example: just step-3 previous
step-3 version="latest":
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-3.yml -e 'release_version={{ version }}' || {{ just_executable() }} _failed step-3

# 4. Register the test VM (first run), pin the version in the dev environment and run the agent. Example: just step-4 previous
step-4 version="latest":
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-4.yml -e 'demo_version={{ version }}' || {{ just_executable() }} _failed step-4

# Record the test VM before a change, for step 5 to compare with.
snapshot:
    {{ demo_playbook }} {{ demo_ansible }}/steps/snapshot.yml || {{ just_executable() }} _failed snapshot

# 5. Run the checks and write the report, compared with the run's snapshot when it has one.
step-5:
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-5.yml || {{ just_executable() }} _failed step-5

# 6. Release to Prod (type the version; DEMO_RELEASE_CONFIRM=<version>, or approved after CI's approval), and copy OpenVox dev over production.
step-6:
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-6.yml -e "demo_release_confirm=${DEMO_RELEASE_CONFIRM:-}" || {{ just_executable() }} _failed step-6

# 7. Remove the test VM, its Katello host record and its certificate. The standing infrastructure stays.
step-7:
    {{ demo_playbook }} {{ demo_ansible }}/steps/step-7.yml || {{ just_executable() }} _failed step-7

# Record a failed step in the run, with its log (and after step 7, write the report), then fail.
_failed step:
    {{ demo_playbook }} {{ demo_ansible }}/steps/_failed.yml -e 'demo_step={{ step }}'
    exit 1

# Write the current run's report again: what happened at each step, when, and the evidence.
report:
    {{ demo_playbook }} {{ demo_ansible }}/report.yml

# Install the latest mdatp: steps 1 to 7. Example: DEMO_PAUSE=1 just demo-install-mdatp-latest
demo-install-mdatp-latest: demo-deps
    DEMO_SCENARIO=install-latest just _demo-scenario _demo-install latest

# Install a pinned mdatp version: steps 1 to 7. Example: just demo-install-mdatp-version 101.26091.0004
demo-install-mdatp-version version: demo-deps
    DEMO_SCENARIO=install-version just _demo-scenario _demo-install '{{ version }}'

# Upgrade from an earlier version (previous by default) to the latest, compared with a snapshot. Example: just demo-upgrade-mdatp-latest
demo-upgrade-mdatp-latest from="previous": demo-deps
    DEMO_SCENARIO=upgrade-latest just _demo-scenario _demo-upgrade '{{ from }}'

# Roll back from the latest to an earlier version (previous by default), through the same tests and release. Example: just demo-rollback-mdatp
demo-rollback-mdatp to="previous": demo-deps
    DEMO_SCENARIO=rollback just _demo-scenario _demo-rollback '{{ to }}'

# Run a scenario's steps; when one fails, remove the test VM unless KEEP=1.
_demo-scenario recipe version:
    just '{{ recipe }}' '{{ version }}' || { [ "${KEEP:-0}" = 1 ] || just step-7; exit 1; }

_demo-install version:
    just step-1 _demo-pause step-2 _demo-pause
    just step-3 '{{ version }}'
    just _demo-pause
    just step-4 '{{ version }}'
    just _demo-pause step-5 _demo-pause step-6 _demo-pause step-7

_demo-upgrade from:
    just step-1 _demo-pause step-2 _demo-pause
    just step-3 '{{ from }}'
    just step-4 '{{ from }}'
    just _demo-pause snapshot _demo-pause
    just step-3 latest
    just _demo-pause
    just step-4 latest
    just step-5 _demo-pause step-6 _demo-pause step-7

# The earlier version is staged first, so a content view version that offers only it exists to roll back to.
_demo-rollback to:
    just step-1 _demo-pause step-2 _demo-pause
    just step-3 '{{ to }}'
    just step-3 latest
    just step-4 latest
    just _demo-pause snapshot _demo-pause
    just step-3 '{{ to }}'
    just _demo-pause
    just step-4 '{{ to }}'
    just step-5 _demo-pause step-6 _demo-pause step-7

# With DEMO_PAUSE=1, wait for Enter after the step's "Show now" line.
_demo-pause:
    @if [ "${DEMO_PAUSE:-0}" = "1" ]; then read -rp "[Enter] to go on " _; fi

# draw.io's own exporter (draw.io desktop, packaged to export), for the diagrams' SVGs.
# renovate: datasource=docker depName=docker.io/rlespinasse/drawio-export
drawio_export := "docker.io/rlespinasse/drawio-export:v4.60.0@sha256:2c133c2bbb42ba97fb3c8aca83fd62be3927fef8c7caeba2673d4092b7f6c578"

# Export each page of the diagrams in docs/diagrams as an SVG GitHub shows (docs/diagrams/export), with the diagram embedded so draw.io still edits it. Needs podman.
diagrams:
    podman run --rm -v "{{ justfile_directory() }}/docs/diagrams:/data:Z" -w /data {{ drawio_export }} --format svg --output export --embed-diagram --embed-svg-images --embed-svg-fonts false --border 10 .

# Lint the demo: yamllint and ansible-lint (production profile).
demo-lint: demo-deps
    uv run --quiet yamllint .
    ANSIBLE_CONFIG={{ demo_ansible }}/ansible.cfg uv run --quiet ansible-lint
