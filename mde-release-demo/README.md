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

## What a run costs in time

The demo starts from nothing: no network, no Katello, no Puppet server, no test host. Most of its
time goes on building what an estate already has. So the times below come in three parts: what an
estate already has, the demo's own scaffolding around the test host, and the release itself, which
is all an estate with Satellite and Puppet servers would run for each new version.

All times are measured on real runs, not estimated. Azure is UK South, with a Standard_D4s_v5 for
Katello and the OpenVox server and a Standard_D2s_v5 test host, both AlmaLinux 9, driven from
GitHub's hosted runners. The local target is libvirt under WSL2. A step's time here is its own work;
what each CI job adds around it is under [What CI adds](#what-ci-adds).

### What an estate already has (once)

Built by `just infra-up` and `just bootstrap` (or the infrastructure workflow), and kept between
scenarios. With your own Satellite and Puppet servers, none of this runs.

| Phase | Azure | What an estate has instead |
|---|---|---|
| Terraform: the network, NAT gateway, private DNS zone, Key Vault, bastion and the Katello VM (37 resources) | 1 min to plan, 14 min 16 s to apply | Its own network, access and servers |
| Configure the Katello VM: Katello 5.0 (foremanctl) and the OpenVox server container | 11 min 40 s | Satellite and Puppet servers |
| Bootstrap: products, the AlmaLinux repositories (synced on demand), the release's content view, Test and Prod, the activation key, the OpenVox environments and modules | 6 min 5 s | Satellite's content and the Puppet code |
| Remove it all (`just infra-down`) | 11 min 8 s | Nothing to remove |

So about 33 minutes to stand Azure up from nothing, plus a minute or two for each CI job to
prepare, and 11 to take it down. The local target's
one-off times are not given here: they have not yet been measured from a clean start.

### The demo's scaffolding (each scenario)

Each scenario builds a throwaway test host with no repository and no way out, and removes it at the
end, so that every run starts clean. An estate's test host is already there and registered.

| Step | Azure | Local | What an estate does instead |
|---|---|---|---|
| 1. Build the test host | 9 min 34 s: 4 min 4 s checking for a leftover test host to remove (a Terraform apply, even when there is none), 4 min 42 s building it, 48 s for its first boot and the isolation checks | About 20 s (a VM from a cached cloud image) | Uses its test host |
| 2. Check Katello and the OpenVox server | 7 s | 2 to 3 s | Optional: a health check |
| 4. Register the test host to Katello and the OpenVox server's CA (its first run only) | 1 min 5 s | Within step 4 below | Already registered |
| 7. Remove the test host | 5 min 4 s, nearly all of it Terraform removing the VM, its disk and its network interface | 3 s | Keeps it |

### The release (each version)

What an estate with Satellite and Puppet servers runs for each new `mdatp` version.

| Step | Azure | Local |
|---|---|---|
| 3. Download and verify the release, and stage it in Test | 18 s when Katello already holds the version (it promotes that content view version); 3 min 17 s when it uploads it, 2 min 33 s of that sending the 150 MB package through the bastion tunnel | 8 to 28 s |
| 4. Install it by an agent run against the OpenVox server | 1 min 48 s | 58 to 75 s, registration included |
| Snapshot of the test host, before an upgrade or a roll back | Not yet measured | 41 to 43 s |
| 5. Test it (`mde_linux_checks`, release profile: EICAR, a scan, a reboot and the checks after it) | 1 min 33 s, 34 s of it the reboot and 14 s waiting for Defender to protect the host again | 64 to 74 s |
| 6. Release it to Prod, after approval | 19 s: 15 s promoting the content view version, 4 s copying the OpenVox dev environment over production | 9 to 10 s |

So the release itself takes about 4 minutes on Azure and about 3 locally, from download to Prod, out of a whole scenario.

### What CI adds

In GitHub Actions each step is a job of its own, so that a person can approve the release before
step 6 and each step has its own summary. Each job spends 1 to 3 minutes preparing (the runner, uv,
Terraform, the Azure sign-in, the Galaxy installs, the run's files from the jobs before) and about a
minute opening its bastion tunnel and fetching its key from the vault, before the step's own work.
A scenario has 8 to 11 jobs. A runner with the tools already installed, and one that stays
connected, would save most of this.

End to end, the install-latest scenario through the workflow took 40 min 17 s on Azure: about 20
minutes of the steps' own work (above), of which 4 were the release, and about 20 of CI around them.
Through `just` on a laptop, the tunnels stay open between steps and nothing is prepared again.
