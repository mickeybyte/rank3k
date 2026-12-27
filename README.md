# rank3k

**Rancher Desktop + k3k on your laptop.** rank3k was built to make it easy to run several clusters,
spread over several zones, on the single node of [Rancher Desktop](https://rancherdesktop.io).
It creates [k3k](https://github.com/rancher/k3k) virtual Kubernetes clusters, with node pools
and simulated zones. [Rancher](https://www.rancher.com) is optional: when it runs on the same
machine, rank3k also imports every cluster into it.

```console
$ ./rank3k.sh install-k3k
$ ./rank3k.sh install-rancher                    # optional
$ ./rank3k.sh create vc-blue demo=spaceinvaders
```

Three commands later you have a virtual cluster that runs inside Rancher Desktop and, with
Rancher installed, shows up in Rancher's Cluster Management as **Ready**.

> [!WARNING]
> **Lab use only.** rank3k uses a self-signed certificate, `curl --insecure`, and privileged
> pods for virtual-mode agents. Do not point it at a cluster you care about, and read
> [Security notes](docs/security.md) before you give anyone else access.
>
> **Written by AI, no warranty.** All of rank3k's code was written by AI and was tested for
> security issues at the time of release. The ideas and features for this script come from
> myself and from other people's input. I accept no responsibility for its use: you are
> responsible for every action it takes on your systems. Read the shell script code before you
> run it.

## Why

Running k3k virtual clusters next to Rancher on a single Rancher Desktop VM sounds simple,
but out of the box it fails in several places. rank3k applies the fixes that make it work.
Fixes 1–3 are only needed to import into Rancher, so rank3k skips them when it does not
import:

1. **DNS.** `rancher.my.lab` only exists in your hosts file, where it points to
   `127.0.0.1`; inside a pod that address is the pod itself. rank3k adds a CoreDNS entry, on
   the host and in every virtual cluster, that sends the Rancher hostname to the Traefik
   ClusterIP.
2. **NetworkPolicy.** k3k isolates virtual-cluster pods, which also blocks them from reaching
   Traefik. rank3k adds one policy per cluster that allows exactly that.
3. **Import settings.** k3k manages the K3s version of a virtual cluster, so rank3k imports
   it with Rancher's version management and day-2 operations turned off, *before* the agent
   connects.
4. **Nested agents.** In virtual mode, the agents' kubelet shares the host's cgroups, kills
   its own containerd and restarts in a loop. rank3k passes the kubelet arguments that
   prevent this.

```mermaid
flowchart LR
  subgraph rd["Rancher Desktop (one node)"]
    traefik["Traefik<br/>ClusterIP"] --> rancher["Rancher<br/>cattle-system"]
    subgraph vc["k3k virtual cluster"]
      agent["cattle-cluster-agent"]
      dns["CoreDNS<br/>rancher.my.lab → Traefik IP"]
    end
    agent -- "1. resolve" --> dns
    agent -- "2. HTTPS (allowed by NetworkPolicy)" --> traefik
  end
  browser["Browser / CLI<br/>hosts: rancher.my.lab → 127.0.0.1"] --> traefik
```

## Requirements

- **[Rancher Desktop](https://rancherdesktop.io)** with Kubernetes and Traefik enabled (the
  defaults), on Windows (WSL 2), Linux or macOS.
- **containerd** as its container engine, for zones and more than one node. Rancher Desktop
  uses dockerd unless you chose containerd:
  [switch to containerd](docs/installation.md#switch-to-containerd).
- **bash** 3.2 or newer, `curl` and `openssl`. `kubectl` and `helm` come with Rancher Desktop.
- **Memory and a fast disk.** Each virtual cluster uses about 1–1.5 GB, Rancher about 1.7 GB.
  A slow disk is the most common problem:
  [disk performance](docs/storage-and-disk.md#disk-performance).
- **With Rancher:** the line `127.0.0.1 rancher.my.lab` in your
  [hosts file](docs/installation.md#hostname).

Only WSL has been tested end to end; see
[tested versions](docs/installation.md#tested-versions).

## Quick start

Switch Rancher Desktop to containerd first, if you want zones or more than one node; dockerd
is its default (see [Switch to containerd](docs/installation.md#switch-to-containerd)).

```bash
# a specific release; there are only release candidates until 1.0.0
curl -fsSLO https://github.com/mickeybyte/rank3k/releases/download/v1.0.0-rc5/rank3k.sh
chmod +x rank3k.sh

./rank3k.sh doctor             # what is missing?
./rank3k.sh install-k3k        # k3k controller (Helm) + matching k3kcli
./rank3k.sh install-rancher    # optional: cert-manager + Rancher (Helm) + host DNS entry
```

`install-rancher` ends with the bootstrap password and a first-login link. Open it once in
your browser to set the admin password. It also sets Rancher's server URL to
`https://rancher.my.lab` (your `RANCHER_HOST`) when it is empty, so imports work before that
first login. Without Rancher, `doctor` reports it as optional and
`create` skips the import. Then:

```bash
./rank3k.sh doctor                                 # all checks should pass now
./rank3k.sh create vc-blue                         # shared mode, Ingresses exposed, imported if Rancher runs
./rank3k.sh create vc-multi --agents 3             # virtual mode, 1 server + 3 agents
kubectl --kubeconfig ~/.kube/k3k-vc-blue-vc-blue-kubeconfig.yaml get nodes
./rank3k.sh delete vc-blue                         # asks, then removes it from Rancher and deletes it
```

Not sure what a command will do? Add `--dry-run`: it runs every check and shows what would
change, without changing anything.

If `create` stops halfway (for example at the connection test), fix the cause and run the
same `create` command again: it continues with the existing cluster.

## Commands

| Set up | |
|---|---|
| `doctor [--perf]` | Check everything and say how to fix what is missing; `--perf` measures the disk |
| `install-k3k`, `install-cli` | Install the k3k controller and `k3kcli`, or only `k3kcli` |
| `install-rancher` | Install cert-manager and Rancher (optional) |
| `host-setup` | Add or repair the DNS entry for Rancher on the host |
| `trust`, `untrust` | Let this computer trust the https certificates, or undo it |

| Clusters | |
|---|---|
| `create <name> [options] [key=value ...]` | Create a cluster, expose it, and import it when Rancher is installed |
| `status [name]` | Show every cluster, or one in detail |
| `stop <name>`, `start <name>` | Free the CPU and memory of a cluster, and bring it back |
| `recover [name]` | Repair clusters after a Rancher Desktop restart |
| `delete <name>` | Delete a cluster, also from Rancher (asks first) |
| `merge [name]`, `unmerge [name]` | Add a cluster to `~/.kube/config`, or remove it |
| `expose <name>`, `unexpose <name>` | Make its apps reachable from your laptop over http and https, or undo it |

| Zones and node pools | |
|---|---|
| `zone-down <name> <zone>`, `zone-up <name> <zone>` | Simulate a zone outage, and end it |
| `add-pool <name> <pool>`, `remove-pool <name> <pool>` | Add, change or remove a group of nodes |
| `pools <name>`, `refresh-pools <name>` | List the pools, or update them after a k3k upgrade |
| `scale <name> <N>` | Set the number of the cluster's own agents |

| Rancher | |
|---|---|
| `import <name> [key=value ...]` | Import an existing cluster, or change its labels |
| `networktest <name>` | Test the connection from a cluster to Rancher |
| `register`, `disable-ops`, `annotations` | Import by hand, and Rancher's settings of a cluster |

All options and settings: [commands and settings](docs/commands.md), or
`./rank3k.sh --help`.

## Documentation

| | |
|---|---|
| [Installation](docs/installation.md) | Requirements, containerd, hosts file, upgrades, tested versions |
| [Commands and settings](docs/commands.md) | Every command, the options of `create`, environment variables |
| [Working with clusters](docs/clusters.md) | Shared and virtual mode, `status`, K3s version, registry mirrors, stopping, after a restart |
| [Zones and node pools](docs/zones-and-pools.md) | Clusters with zones, and simulating an outage |
| [Apps and HTTPS](docs/apps-and-https.md) | Reaching your apps, certificates, `trust` |
| [Storage and disk performance](docs/storage-and-disk.md) | Keeping data, and what to do about a slow disk |
| [Troubleshooting](docs/troubleshooting.md) | Known problems and their solutions |
| [Security notes](docs/security.md) | Read this before you give anyone else access |

Want to change something? See [Contributing](CONTRIBUTING.md). Changes per version are in the
[changelog](CHANGELOG.md).

## License

[Apache License 2.0](LICENSE)

rank3k is an independent project. It is not affiliated with or endorsed by SUSE. Rancher and
SUSE are trademarks of SUSE LLC; other names belong to their owners.
