# mdatp release demo

A release of Microsoft Defender for Endpoint on Linux (`mdatp`) goes from packages.microsoft.com,
through Katello (standing in for Red Hat Satellite), to a test host that an OpenVox server (standing
in for Puppet) manages in agent mode. It is tested with
[`libre_devops.mde_linux_checks`](https://github.com/libre-devops/ansible-role-mde-linux-checks) and
promoted to Prod on approval, by the playbooks in
[`ansible-mde-satellite-release`](https://github.com/libre-devops/ansible-mde-satellite-release).
It runs on a laptop with libvirt (`DEMO_TARGET=local`) or in Azure (`DEMO_TARGET=azure`), through
`just` or the GitHub workflows, in four scenarios: install the latest version, install a given
version, upgrade to the latest, and roll back.

Every scenario ends with a report of what happened at each step, when, and the evidence: in the run's
`report` directory, in each job's summary in CI, and in the `mde-release-demo-report` artefact.

The diagrams are in [`docs/diagrams/mde-release-demo.drawio`](../docs/diagrams/mde-release-demo.drawio),
four pages: the release, the local target, the Azure target, and the four scenarios with their
times. GitHub does not draw `.drawio` files: open it in [draw.io](https://app.diagrams.net) or the
desktop app.

## What it shows

- `mdatp` reaches the test host only through Katello and a normal agent run against the OpenVox
  server: not masterless, not a Bolt task, not the Ansible install role. Katello decides what is
  available; Puppet decides what is installed.
- The test host has no repository of its own and no route out. Katello is its only source.
- The release is checked before anything trusts it: the repository's signature and every checksum
  on the way down, then the agent on a real host (real-time protection and the EICAR test file, a
  scan, a reboot, and after an upgrade or a roll back, a comparison with the host before it).
- Nothing reaches Prod without a person's approval: the production environment in GitHub, or the
  version typed in at the prompt.
- A roll back is a release like any other: an earlier content view version back in Test, the same
  tests, the same approval.
- Every step is a `just` recipe and a job of its own in GitHub Actions, and leaves a record, its
  log and its evidence, so the report can say what happened at each step, when, and show it.

## How a release moves

```mermaid
flowchart LR
    pmc(["packages.microsoft.com"]) --> dl["3 Download and verify<br/>rpm_repo_download"]
    dl --> lib

    subgraph katello["Katello (for Satellite): content view MDE release"]
        direction LR
        lib["Library"] --> test["Test"] --> prod["Prod"]
    end

    subgraph openvox["OpenVox server (for Puppet)"]
        direction LR
        dev["dev environment<br/>the pinned version"] --> production["production environment"]
    end

    subgraph host["Test host: no repository, no route out"]
        agent["4 Agent run<br/>installs mdatp"]
    end

    test -->|packages| agent
    dev -->|catalogue| agent
    agent --> checks["5 Test<br/>mde_linux_checks"]
    checks --> report["Report<br/>test_results_report"]
    report --> approve{"Approve"}
    approve -->|"6 promote"| prod
    approve -->|"6 copy dev over production"| production

    classDef role fill:#e1d5e7,stroke:#9673a6,color:#000
    classDef people fill:#fff2cc,stroke:#d6b656,color:#000
    classDef live fill:#d5e8d4,stroke:#82b366,color:#000
    class dl,checks,report role
    class approve people
    class prod,production live
```

| Step | What happens | What to show (Katello's UI unless it says otherwise) |
|---|---|---|
| 1. Build the test host | A VM with no repository and no route out, from AlmaLinux 9. It checks that the host cannot reach the internet. Any test host left over from an earlier run is removed first. | The test VM, with no repository and no route out |
| 2. Check Katello and the OpenVox server | Katello's ping and the OpenVox server's status. | Monitor, Dashboard; Content, Products and Content Views; the OpenVox server's status |
| 3. Download, verify and stage | The release playbooks download the version (`latest`, `previous` or an exact one) on the control node, check the repository's signature and every checksum, and stage it in Test: they upload it and publish a content view version, or promote a version that already holds it and nothing newer. An older release staged after a newer one is published through a temporary filter that leaves the newer versions out, so there is always a version to roll back to. | Content, Content Views, MDE release: the version in Test; Content, Products: its package |
| 4. Install through the OpenVox server | The first time, the test host registers to Katello with the activation key (the content view in Test), installs the OpenVox agent from Katello and gets its certificate signed. Then the version is pinned in the dev environment's Hiera data and the agent runs once: the `mde_linux` class installs it from Katello. | Hosts, the test host: its Packages and Content view; the pin in the dev environment's `data/pin.yaml` |
| Snapshot | Before an upgrade or a roll back: `mde_linux_checks` records the host, for step 5 to compare with. | The test host's report before the change |
| 5. Test the release | `mde_linux_checks`, release profile: the package's signature and dependencies, the service, real-time protection and the EICAR test file, a scan, a reboot and the checks after it. After an upgrade or a roll back, it compares with the snapshot. `test_results_report` writes the report. | The report (`test-results.html`) |
| 6. Release to Prod | After the approval, the release playbooks promote the tested content view version to Prod, with the test summary in its description, and the OpenVox server's production environment gets dev's code and data. | The content view version in Prod, with the test summary in its description |
| 7. Remove the test host | Its host record in Katello, its certificate on the OpenVox server, and the VM. Step 7 writes the scenario's report. | The test VM gone, from Hosts and from the OpenVox server's certificates |

## The four scenarios

| Scenario | Steps | `just` | Workflow input |
|---|---|---|---|
| Install the latest version | 1, 2, 3 latest, 4 latest, 5, 6, 7 | `just demo-install-mdatp-latest` | `scenario=install-latest` |
| Install a given version | 1, 2, 3 version, 4 version, 5, 6, 7 | `just demo-install-mdatp-version 101.26091.0004` | `scenario=install-version`, `version` |
| Upgrade to the latest | 1, 2, 3 previous, 4 previous, snapshot, 3 latest, 4 latest, 5, 6, 7 | `just demo-upgrade-mdatp-latest` (or a `from` version) | `scenario=upgrade-latest`, `from_version` |
| Roll back | 1, 2, 3 previous, 3 latest, 4 latest, snapshot, 3 previous, 4 previous, 5, 6, 7 | `just demo-rollback-mdatp` (or a `to` version) | `scenario=rollback`, `to_version` |

A roll back stages the earlier version first, so that a content view version offering only it
exists to go back to; step 3 for it then promotes that version again rather than publishing a new
one. Its step 5 expects an older version, and accepts one thing it cannot avoid: the older package
brings its own, older security intelligence, and the test host has no route out and no offline
definitions mirror to update it from (`rollback_waivers` in `settings.yml`, decided on 1 December
2026, to review by 1 December 2027).

## Where it runs

**Locally** (`DEMO_TARGET=local`, the default), on Linux or Windows with WSL2: libvirt (QEMU and
KVM) runs two AlmaLinux 9 VMs from the cloud image, its checksum file checked by AlmaLinux's key, on
a NAT network of their own, `mde-demo` (192.168.150.0/24), whose DNS serves
`internal.libredevops.org`.

| VM | Address | Size | What it runs |
|---|---|---|---|
| `katello` (and `openvox`) | 192.168.150.10 | 4 vCPU, 16 GiB, 120 GiB | Katello 5.0 (deployed with foremanctl) and the OpenVox server 8.18 (Vox Pupuli's container, as a podman quadlet, port 8140) |
| `mde-test` | 192.168.150.20 | 2 vCPU, 4 GiB, 20 GiB | Nothing but what Katello and the agent run give it: no default gateway, no vendor repository |

**On Azure** (`DEMO_TARGET=azure`), in UK South, `stacks/mde-release-demo`, which Ansible applies
through Terraform:

```mermaid
flowchart LR
    runner["GitHub Actions runner,<br/>or a laptop through just"]

    subgraph rg["rg-mrd-ldo-uks-dev-001"]
        subgraph vnet["Virtual network 10.70.0.0/24"]
            bastion["Bastion, Standard<br/>(the only public address in)"]
            subgraph standing["Subnet standing"]
                katello["katello<br/>Katello and the OpenVox server<br/>Standard_D4s_v5"]
            end
            subgraph test["Subnet test: no route out"]
                mdetest["mde-test<br/>Standard_D2s_v5"]
            end
        end
        kv["Key Vault<br/>SSH key and passwords"]
        dns["Private DNS zone<br/>internal.libredevops.org"]
        nat["NAT gateway<br/>(outbound only)"]
    end

    runner -->|"tunnels: 2210 to SSH, 8443 to HTTPS"| bastion
    bastion --> katello
    katello -->|"SSH, as the jump host"| mdetest
    mdetest -->|"443 content, 8140 catalogues"| katello
    katello --> nat
    runner -.->|"the key, its IP let in for the read"| kv
```

- The VMs have no public address. The runner (or a laptop) reaches Katello through `az network
  bastion tunnel` (local ports 2210 for SSH and 8443 for HTTPS, `azure.tunnels`), and the test host
  over SSH with Katello as its jump host, so the test host's reboot never breaks a tunnel.
- The test subnet's NSG lets the test host reach Katello on 443 and 8140, and Azure's WireServer,
  and nothing else; it has no NAT gateway and no default outbound access. Katello's subnet has a NAT
  gateway, outbound only, for Katello's installs and syncs.
- The Key Vault holds the SSH key and the generated passwords. Its firewall denies everything, and
  each read lets the reader's IP in and closes it again.
- Both VMs stop (deallocated) at 19:00 each evening, a safety net for a forgotten demo.
- The bastion is Standard, for its native client tunnels. `just bastion-close` (or the bastion
  workflow) removes it between demos, so it stops billing, and `just bastion-open` brings it back.

## Running it

### What you need

- Locally: Linux or WSL2 with KVM, `just`, `uv`, and `sudo` (the first `just infra-up` installs
  libvirt, QEMU and their Python bindings, and the demo's names go into `/etc/hosts`). The two VMs
  take 20 GiB of memory between them. Under WSL2, `socat` for `just ui`.
- On Azure, besides: the Azure CLI, signed in, with its `bastion` extension; Terraform; PowerShell 7
  with [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers) 3.0.1;
  and the Terraform state's storage account in `TFSTATE_RESOURCE_GROUP`, `TFSTATE_STORAGE_ACCOUNT`
  and `TFSTATE_BLOB_CONTAINER`.

`just demo-deps` (which the recipes run first) installs the pinned Python tools and collections, and
clones the release playbooks at their pinned tag, checked against its commit.

### Locally, or on Azure from a laptop

```bash
export DEMO_TARGET=local      # or azure, with the TFSTATE_* variables
just infra-up                 # Katello and the OpenVox server; safe to run again
just bootstrap                # products, repositories, the content view, Test and Prod, the activation key, the OpenVox environments
just demo-install-mdatp-latest
just demo-install-mdatp-version 101.26091.0004
just demo-upgrade-mdatp-latest
just demo-rollback-mdatp
just infra-down               # everything, and the names in /etc/hosts
```

- `DEMO_PAUSE=1` waits for Enter after each step's "Show now" line, for a live demo.
- Step 6 asks for the version to be typed. `DEMO_RELEASE_CONFIRM=<version>` gives it beforehand.
- A failed scenario still runs step 7 to remove the test host; `KEEP=1` keeps it for a look.
- The steps run alone too, in order: `just step-1`, `just step-3 previous`, `just snapshot`, and so
  on. `just report` writes the current run's report again.
- `just infra-stop` and `just infra-start` stop and start the standing VMs between demos.

### On Azure, through GitHub Actions

| Workflow | What it does |
|---|---|
| MDE release demo - infrastructure | `up`, `bootstrap`, `start`, `stop` or `down` |
| MDE release demo | One scenario: `scenario`, and `version`, `from_version` or `to_version`. A job per step. |
| MDE release demo - bastion | Opens or closes the bastion |

```bash
gh workflow run mde-release-demo-infra.yml -f action=up
gh workflow run mde-release-demo-infra.yml -f action=bootstrap
gh workflow run mde-release-demo.yml -f scenario=upgrade-latest
gh workflow run mde-release-demo-infra.yml -f action=down
```

- Step 6 runs in the `production` environment, so it waits for a reviewer's approval. With
  `demo: true`, every step waits in `demo-pause` for the presenter.
- The jobs sign in to Azure with OIDC: the repository variables `AZURE_CLIENT_ID`,
  `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID` name the identity, and the secrets `TFSTATE_*` the
  state. GitHub's token lasts five minutes and the Azure CLI cannot renew it, so the steps ask GitHub
  for a fresh one before they use the CLI.
- Each job writes a summary: the scenario's facts and a table of the steps so far. After step 7, or
  a failure, the whole report follows. The `mde-release-demo-report` artefact has the run's files.

### Browsing Katello

```bash
DEMO_TARGET=azure just ui     # or local
```

It opens the way to Katello's web UI (on Azure the bastion tunnel, locally under WSL2 a port
forward), and under WSL2 puts `127.0.0.1 katello.internal.libredevops.org` in Windows' hosts file:
Windows asks for administrator rights first. `just ui-hosts-remove` takes the line out again. Then
browse to `https://katello.internal.libredevops.org:8443` and sign in as `admin`, with the password
in `.cache/mde-release-demo/secrets/<target>/secrets.yml`.

The browser will not trust Katello's own CA. `just ca` fetches it, checks it against the one on
Katello and prints its fingerprint, which should match the one `just bootstrap` printed; then trust
it for your user only (on Windows, `certutil -user -addstore Root katello-ca.crt`), or click through
the warning.

## The report

Each scenario's run has a directory, `.cache/mde-release-demo/runs/<time>-<scenario>/`:

| Path | What |
|---|---|
| `report/scenario-report.html` | The report: open it first. Also `.md`, `.json` and `.xml` (JUnit). |
| `steps/NN-<step>.json` | Each step's record: when it started and finished, how long it took, what to show, its evidence |
| `logs/NN-<step>.log` | Each step's lines from Ansible's log |
| `releases/NN-<version>/` | Each version staged: its `manifest.json`, the test report (`test-results/`), the release report, and the evidence |
| `releases/NN-<version>/evidence/<host>/` | What `mde_linux_checks` read (`probes.json`), `mdatp health`, and Microsoft's diagnostic package (`mdatp-diagnostic.zip`: mdatp's own logs) |
| `snapshots/` | The snapshot before an upgrade or a roll back, with its evidence |

The report starts with the facts: the version on the test host, what Test and Prod offer after the
run, and how long the steps took. Then a panel for each step: when it ran, how long it took, links to
its Ansible log, the release manifest, the test report and the mdatp evidence, and its checks. A
failed step opens with the tasks that failed and their error. A step that failed and then passed
when run again stays in the report, as a warning that names the run that passed. In CI, a last
panel has the workflow's jobs.

## What it cannot show

- Onboarding, the cloud connectivity test, security intelligence updates and a detection reaching
  the portal: there is no Defender tenant, so the test host is not onboarded. The report lists those
  checks as skipped, each with its reason.
- Red Hat Enterprise Linux: Katello cannot serve RHEL's content without a subscription, so AlmaLinux
  9 stands in. The release playbooks themselves are written for Satellite and RHEL.
- An offline definitions mirror: a roll back keeps the older package's security intelligence (see
  [The four scenarios](#the-four-scenarios)).

## What security tooling may see

- **The EICAR test file** on the test host, in step 5: real-time protection detects and quarantines
  it, as it should. On an onboarded host it would raise an alert; scope any suppression to the test
  host.
- **Firewall changes**: each run lets its own IP through the Key Vault's firewall and the Terraform
  state account's, and closes them again. When a hosted runner's traffic does not arrive from its
  public address (a subnet with a storage service endpoint), the state account allows all networks
  for that run, with Entra ID sign-in only and shared keys off, and goes back to how it was. Azure's
  Activity log records each change; Defender for Cloud may report the account's public access while
  it lasts.
- **SSH from GitHub's runners**, through the bastion, to VMs with no public address.
- **Windows' hosts file** written by an elevated PowerShell, from `just ui` under WSL2.

## Settings

Everything an adopter would change is in [`settings.yml`](./settings.yml): the domain; the VMs'
names and sizes; the AlmaLinux image and its checksum and signing key; the Foreman version and its
release packages' checksums; the OpenVox server's image (by digest) and the agent's version; what
the bootstrap makes in Katello; the Forge modules (by SHA-256); the release playbooks' tag and
commit; the roll back's waivers; and the Azure target's location, names, network, VM sizes, evening
shutdown and tunnel ports. The release playbooks' own settings, such as the install method and the
Puppet pin, are in `ansible/inventory/common/release.yml`.

## What a run costs in time

The demo starts from nothing: no network, no Katello, no Puppet server, no test host. Most of its
time goes on building what an estate already has, and on waiting for the platform, which would be
just as slow done by hand. So the times below separate three things:

- **Waiting on the platform:** Terraform building or removing VMs, a VM's first boot, the test
  host's reboot, the bastion's tunnels, the firewalls of the vault and the Terraform state, and
  signing in.
- **CI around the steps:** each GitHub Actions job preparing, and the wait between jobs.
- **The automation's own work:** everything else. That is downloading and checking the release,
  Katello's API calls, the agent run that installs it, and the checks.

All times are measured on real runs, not estimated: each step's time is split by the timestamps of
the tasks in its Ansible log, and CI's from the jobs' times. Azure is UK South, with a
Standard_D4s_v5 for Katello and the OpenVox server and a Standard_D2s_v5 test host, both AlmaLinux
9, driven from GitHub's hosted runners (measured on 2 December 2026). The local target is libvirt
(QEMU and KVM) under WSL2, driven through `just` (measured on 1 December 2026).

### A whole scenario

| Scenario | Azure, end to end | CI around the steps | Waiting on the platform | The automation's work | Local, end to end |
|---|---|---|---|---|---|
| install-latest | 41 min 6 s | 14 min 26 s | 18 min 31 s | 8 min 0 s | 3 min 12 s |
| install-version | 48 min 7 s | 16 min 15 s | 22 min 52 s, 4 min of it a first attempt at step 7 that could not reach the Terraform state, run again | 8 min 49 s | 3 min 30 s |
| upgrade-latest | 56 min 51 s | 26 min 9 s | 21 min 52 s | 8 min 39 s | 4 min 58 s |
| rollback | 63 min 39 s | 31 min 17 s | 22 min 35 s | 9 min 36 s | 5 min 21 s |
| upgrade-latest, through `just` from a laptop in the UK | 18 min 48 s | None (25 s between steps) | 11 min 5 s | 7 min 18 s | |

- The automation's own work is 7 to 10 minutes on Azure, whatever the scenario.
- Most of the platform's time is building the test host (7 to 9 minutes of Terraform) and removing
  it (about 5). The rest is about a minute in every job to reach the VMs: checking the bastion,
  opening the tunnels, the vault's firewall and the SSH key. Each CI job connects afresh, so a
  scenario pays it 7 to 11 times.
- CI's share grows with the number of jobs: 7 for an install, 10 for an upgrade, 11 for a roll
  back. Each job spends 1 to 3 minutes preparing (the runner, uv, Terraform, the Azure sign-in, the
  Galaxy installs, the run's files from the jobs before). These times include the approval before
  step 6, which took under a minute here.
- Locally the platform's share is small: about 20 seconds to build the test host from a cached
  cloud image, 3 to remove it, and the reboot. So nearly all of a local scenario is the work.

The same work takes longer on Azure than locally, and not because of where it is driven from:
through `just` from a laptop in the UK, upgrade-latest's work took 7 min 18 s against 8 min 39 s
through CI from runners in the US. Most of the rest is the Azure test host itself: the Puppet
agent's run, which installs the package from Katello, took 84 to 103 s on a Standard_D2s_v5
however it was started, against about 60 s on the laptop's VM, and the reboot 46 s. What `just`
saves is CI's preparation and the minute each CI job spends reaching the VMs: the whole scenario
took 18 min 48 s against 56 min 51 s.

### What an estate already has (once)

Built by `just infra-up` and `just bootstrap` (or the infrastructure workflow), and kept between
scenarios. With your own Satellite and Puppet servers, none of this runs.

| Phase | Azure | Local | What an estate has instead |
|---|---|---|---|
| The network, NAT gateway, private DNS zone, Key Vault, bastion and the Katello VM (Terraform, 37 resources), then Katello 5.0 (foremanctl) and the OpenVox server container | 27 min: 1 min to plan, 14 min 16 s to apply, 11 min 40 s to configure | 6 min 20 s, with the AlmaLinux cloud image already downloaded | Its own network, access, Satellite and Puppet servers |
| Bootstrap: products, the AlmaLinux repositories (synced on demand), the release's content view, Test and Prod, the activation key, the OpenVox environments and modules | 6 min 5 s | 3 min 38 s | Satellite's content and the Puppet code |
| Remove it all (`just infra-down`) | 10 min 40 s from a laptop, 11 min 8 s through CI | Not measured | Nothing to remove |

So about 33 minutes to stand Azure up from nothing, plus a minute or two for CI to prepare each
job, and 11 to take it down.

### Each step

| Step | Azure, the whole step | Of it, the automation's work | Local, the whole step | What an estate does instead |
|---|---|---|---|---|
| 1. Build the test host, with no repository and no way out | 8 min 7 s to 9 min 48 s | 46 to 51 s, 42 s of it checking that the host cannot reach the internet | About 20 s | Uses its test host |
| 2. Check Katello and the OpenVox server | About 1 min | 5 to 6 s | 2 to 3 s | Optional: a health check |
| 3. Stage the release in Test, when Katello already holds it (it promotes that content view version) | 1 min 21 s to 1 min 44 s | 27 to 49 s | 8 to 28 s | The same |
| 3. Stage the release in Test, uploading it | 4 min 19 s to 4 min 37 s | 3 min 19 s to 3 min 45 s: 14 s downloading it from packages.microsoft.com, 2 min 24 s to 2 min 38 s sending the 150 MB package to Katello through the bastion tunnel | 83 to 91 s | The same, without the tunnel |
| 4. Install it by an agent run, the first time (registering the test host to Katello and the OpenVox server's CA) | 3 min 40 s to 4 min 2 s | 2 min 39 s to 2 min 56 s | 70 to 77 s | Already registered |
| 4. Install it by an agent run, later | 3 min 4 s | About 2 min, mostly the agent's run installing the package from Katello | 58 to 62 s | The same |
| Snapshot of the test host, before an upgrade or a roll back | 1 min 41 s to 1 min 42 s | 45 s | 39 to 43 s | The same |
| 5. Test it (`mde_linux_checks`, release profile: EICAR, a scan, a reboot and the checks after it) | 2 min 20 s to 2 min 42 s, 33 s of it the reboot and Defender protecting the host again | 44 to 49 s, 30 s of it sampling Defender's CPU use | 64 to 74 s | The same |
| 6. Release it to Prod, after approval | 1 min 10 s to 1 min 27 s | 19 to 25 s | 4 to 10 s | The same |
| 7. Remove the test host | About 5 min, nearly all of it Terraform removing the VM, its disk and its network interface | 3 s | 3 s | Keeps it |

So an estate with Satellite and Puppet servers and a registered test host runs steps 3 to 6 for
each new version: about 3 to 4 minutes of the automation's work on Azure through CI (6 to 7 when
it uploads the package), and 2 to 3 minutes locally (3 to 4 when it uploads).

## What a run costs in money

On Azure, about £0.43 an hour with everything up and the bastion open (`cost.yml` reads Azure's
retail prices after `just infra-up` and `just infra-start`). Closing the bastion between demos and
the evening shutdown keep that down; `just infra-down` removes everything, leaving nothing that
bills. Locally, nothing.

## What the Azure runs found

- GitHub's OIDC token lasts five minutes and the Azure CLI cannot renew it, so a step that signed in
  at the start of its job failed to read the Key Vault after a long Terraform apply
  (`AADSTS700024`). The steps now ask GitHub for a fresh token first (`tasks/azure_login.yml`).
- A hosted runner's IP rule on the state account did not let it in: Microsoft's documentation says
  traffic from a subnet with a storage service endpoint does not use a public address, so IP rules
  have no effect on it. See [What security tooling may see](#what-security-tooling-may-see).
- The test host's own bastion tunnel never came back after its reboot in step 5, though the VM was
  up in 10 seconds. The test host is now reached through Katello as a jump host.
- Microsoft's diagnostic package never reached the evidence: `mde_linux_checks` took its path from
  `mdatp diagnostic create`'s output, as its test stand-in prints it, and a real `mdatp` did not
  match. It now finds the package by looking for it (`mde_linux_checks` 1.2.1).
- Staging an older release through the content view filter recorded no content view version in the
  manifest, though the release itself was right (`ansible-mde-satellite-release` 1.2.4 records it).
