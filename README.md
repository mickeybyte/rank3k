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
> [Security notes](#security-notes) before you give anyone else access.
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

| | |
|---|---|
| **Kubernetes** | [Rancher Desktop](https://rancherdesktop.io) with Kubernetes and Traefik enabled (the defaults). Other clusters are not supported. |
| **Container engine** | containerd for virtual mode (`--agents`, `--zones`, node pools). Shared mode should work with either, but is only tested with containerd. **Rancher Desktop uses dockerd (moby) unless you chose containerd**, see [Switch to containerd](#switch-to-containerd). |
| **Workstation** | WSL 2 on Windows, Linux, or macOS, with bash 3.2 or newer |
| **Tools** | `kubectl` and `helm` (both ship with Rancher Desktop), `curl`, and `openssl` for https; `k3kcli` is installed by rank3k |
| **Resources** | Tested with 4 CPUs and 16 GB for the Rancher Desktop VM. Rancher uses about 1.7 GB; each virtual cluster about 1–1.5 GB. |
| **Disk** | A fast, quiet disk: every virtual cluster runs etcd, which needs synced writes under 10 ms. See [Disk performance](#disk-performance); `doctor --perf` measures it. |
| **k3k** | v1.3 or newer (controller and `k3kcli`); `install-k3k` installs it. |
| **Rancher** | Optional, only needed to import clusters. `install-rancher` installs it. |
| **Hostname** | With Rancher: `rancher.my.lab` (or your `RANCHER_HOST`) pointing to `127.0.0.1`, see below |

### Switch to containerd

With Rancher Desktop running, choose containerd in Preferences > Container Engine, or run:

| | |
|---|---|
| **Windows, in WSL** | `rdctl.exe set --container-engine.name=containerd` |
| **Windows, in PowerShell** | `rdctl set --container-engine.name=containerd` |
| **Linux and macOS** | `rdctl set --container-engine.name=containerd` (not found? try `~/.rd/bin/rdctl`) |

This needs no `sudo` or administrator rights. Rancher Desktop restarts Kubernetes: the cluster
keeps its state, but every pod pulls its images again. Your images and containers in dockerd do
not show in containerd, and `docker` stops working; use `nerdctl` instead. To go back, set
`moby`.

Virtual mode does not work under dockerd because the k3k pods get a private cgroup namespace,
and their kubelet fails with "cannot enter cgroupv2 … kubepods … invalid state".

### Hostname

Add this line to your hosts file:

```
127.0.0.1 rancher.my.lab
```

- **Linux and macOS:** `/etc/hosts`
- **WSL:** both `C:\Windows\System32\drivers\etc\hosts` (for the browser) and `/etc/hosts`
  inside WSL (for the command line)

## Quick start

Switch Rancher Desktop to containerd first, if you want zones or more than one node; dockerd
is its default (see [Switch to containerd](#switch-to-containerd)).

```bash
# a specific release; there are only release candidates until 1.0.0
curl -fsSLO https://github.com/mickeybyte/rank3k/releases/download/v1.0.0-rc4/rank3k.sh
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

| Command | What it does |
|---|---|
| `doctor [--perf]` | Checks the workstation, Rancher Desktop, k3k, Rancher and DNS, and says how to fix what is missing. `--perf` also measures disk latency, I/O wait, CPU and memory, and names likely bottlenecks (about 15 seconds; see [Disk performance](#disk-performance)) |
| `status [name]` | Read-only overview of every cluster: k3k state, whether its API answers, Ready nodes, zones (and which are down), Rancher import, expose and merge, plus hints for what needs attention. With a name, also where to find the cluster (kubeconfig, context, Rancher, apps) and its pools and nodes. Alias: `list`. See [Seeing your clusters](#seeing-your-clusters). |
| `install-k3k [latest\|version]` | Installs the k3k controller with Helm, plus the matching `k3kcli` |
| `install-rancher [latest\|version]` | Installs cert-manager and Rancher with Helm and adds the host DNS entry |
| `install-cli` | Downloads the `k3kcli` that matches the running controller |
| `host-setup` | Adds (or repairs) the DNS entry on the host cluster |
| `create <name> [options] [key=value ...]` | Creates a virtual cluster and exposes it. When Rancher is installed, it also fixes DNS and networking, tests the path to Rancher and imports the cluster with the given labels. Run it again to continue after a failure. |
| `import <name> [key=value ...]` | Fixes DNS and networking, tests the path to Rancher and imports an existing cluster (after `--no-import`, a failed import, or installing Rancher later) |
| `networktest <name>` | Tests DNS and the connection to Rancher from inside a cluster (needs Rancher) |
| `add-pool <name> <pool> [options]` | Adds or changes a node pool (virtual mode) |
| `remove-pool <name> <pool>` | Removes a node pool and its nodes (asks first) |
| `pools <name>` | Lists pools and nodes, with their zones |
| `refresh-pools <name>` | Updates the pools after a k3k upgrade (replaces their pods) |
| `recover [name]` | After a Rancher Desktop restart: waits for the nodes, DNS and the Rancher agent, removes stale nodes, and repairs clusters with more than one server (all clusters without a name) |
| `scale <name> <N>` | Sets the number of the cluster's own agents (virtual mode) |
| `zone-down <name> <zone>` | Simulates a zone outage: all agents in the zone stop, their nodes go NotReady |
| `zone-up <name> <zone>` | Ends the outage and restores the old sizes |
| `stop <name>` | Stops a cluster to free its CPU and memory. Asks first when data stored on agents would be lost. See [Stopping a cluster](#stopping-a-cluster). |
| `start <name>` | Starts a stopped cluster again |
| `expose <name> [http\|https\|both\|redirect]` | Makes the cluster's Ingresses reachable from your laptop as `http://` and `https://<app>.<name>.my.lab` (done by `create`), or changes how. See [HTTPS](#https). |
| `unexpose <name>` | Undoes `expose` |
| `trust` | Lets this computer trust rank3k's https certificates, so browsers do not warn. Once per computer; `untrust` undoes it. |
| `merge [name]` | Adds the cluster to `~/.kube/config` as context `k3k-<name>`, so you can switch to it (all clusters without a name). See [Seeing your clusters](#seeing-your-clusters). |
| `unmerge [name]` | Removes that context again (all merged contexts without a name), also when the cluster is gone |
| `delete <name>` | Removes the cluster from Rancher, then deletes it, its pools, namespace, kubeconfig and merged context (asks first). It deletes the k3k cluster `<name>` in namespace `k3k-<name>`, also when k3kcli created it; in Rancher only a cluster that rank3k imported. |
| `register <name>` | Manual fallback: applies a registration URL copied from Rancher. It asks for the URL (or reads it from stdin), so its token stays out of the process list and your shell history. |
| `disable-ops <name>` | Turns off version management and day-2 operations for an imported cluster |
| `annotations <name>` | Shows the Rancher annotations of a cluster |

Global flags: `--dry-run` and `--yes` (anywhere on the command line), `--version` (or the
`version` command), `--help`.

**Deleting asks first.** `delete` and `remove-pool` list exactly what will be removed and ask
you to type the cluster or pool name. Use `--yes` (or `ASSUME_YES=true`) in scripts to skip
the question; without a terminal and without `--yes` they refuse instead of deleting.

`--dry-run` works for every command that changes something, except `import`, `register`,
`disable-ops` and `networktest`, which refuse it.

**Names:** cluster names are lowercase letters, digits and `-`, at most 36 characters; a
cluster name and a pool name together are at most 36 characters, so that the names rank3k
and Kubernetes build from them stay within 63 characters.

### Create options

| Option | |
|---|---|
| `--mode shared\|virtual` | Default `shared`. Shared mode runs workloads on the host; virtual mode runs real K3s agents. |
| `--agents N` | Agent (worker) nodes; with `--zones`, per zone. Default 1. Implies virtual mode. |
| `--servers N` | Control-plane nodes, in both modes (shared mode supports HA servers). With more than one, run `recover` after every Rancher Desktop restart, see [below](#clusters-with-more-than-one-server). |
| `--k3s-version V` | The K3s (Kubernetes) version, in both modes: `v1.34` for its newest patch release, or an exact one like `v1.34.3+k3s1`. Default: the version of Rancher Desktop. See [K3s version](#k3s-version). |
| `--zones N` | N zones with `--agents` nodes each, at most 20 nodes in total. Implies virtual mode. See [Node pools and zones](#node-pools-and-zones). |
| `--storage S` | Where a virtual cluster keeps its volumes: `emptydir` (default, lost when a node is replaced), `node` or `shared` (both kept). `node` and `shared` imply virtual mode. See [Storage](#storage). |
| `--no-import` | Do not import into Rancher, and skip the Rancher DNS entry, NetworkPolicy and connection test. Run `import` later. Default: import when Rancher is installed. |
| `--import` | Import, and fail if Rancher is not installed or cannot be reached. |
| `--expose MODE` | How the cluster's Ingresses are reachable: `http`, `https`, `both` (default) or `redirect` (http goes to https). See [HTTPS](#https). |
| `--no-expose` | Do not expose the cluster's Ingresses. Run `expose` later. |
| `--merge` | Also add the cluster to `~/.kube/config` as context `k3k-<name>` (same as `merge`). |
| `--registries FILE` | A K3s `registries.yaml` for the cluster's nodes, for example to pull through a local registry (offline). Implies virtual mode. See [Registry mirrors](#registry-mirrors). |
| `key=value` | Labels for the cluster in Rancher and Fleet (for GitRepo `clusterSelector`s). `import <name> key=value` adds or changes labels later; labels you leave out stay. |

## Node pools and zones

k3k gives every virtual-mode cluster one group of identical agents. rank3k adds **node
pools**: extra agent groups with their own size, labels, taints and host placement. Every
pool node gets the label `rank3k.io/pool=<pool>`.

```bash
./rank3k.sh create vc-mz --zones 3 --agents 2       # 3 zones with 2 nodes each
./rank3k.sh add-pool vc-mz gpu --agents 2 --label hw=gpu --taint hw=gpu:NoSchedule
./rank3k.sh pools vc-mz
```

`create --zones` makes one pool per zone:

| Pool | Zone label | Nodes |
|---|---|---|
| `a` | `zone-a` | `k3k-vc-mz-pool-a-0`, `k3k-vc-mz-pool-a-1` |
| `b` | `zone-b` | `k3k-vc-mz-pool-b-0`, `k3k-vc-mz-pool-b-1` |
| `c` | `zone-c` | `k3k-vc-mz-pool-c-0`, `k3k-vc-mz-pool-c-1` |

- **Your apps run in the zones** (and in pools you add yourself), not on the servers: those
  have no zone and get the taint `node-role.kubernetes.io/control-plane:NoSchedule`. The
  cluster has no agents of its own, so k3k shows 0 agents. K3s' own components, such as CoreDNS and Traefik, tolerate the taint and
  can run on a server.
- **DNS survives a zone outage.** K3s runs one CoreDNS pod; when its zone goes down, the whole
  cluster has no DNS until Kubernetes replaces the pod (almost 6 minutes in our test).
  `create --zones` therefore runs one CoreDNS pod per zone, at most 3. Until Kubernetes
  notices the outage, within about a minute, some lookups still go to the lost pod and fail
  or are slow. To see what happens with a single pod, run
  `kubectl -n kube-system scale deploy coredns --replicas=1` in the cluster.
- **More zones:** run the same `create` with a higher number. Zones that exist stay as they
  are, and a lower number removes nothing.
- **Another size for one zone:** `add-pool vc-mz a --agents 3 --zone zone-a`.
- **A zone with another name:** `add-pool vc-mz west --zone eu-west-1a`.

| Pool option | |
|---|---|
| `--agents N` | Nodes in the pool (default 1). Rerun `add-pool` with all options and a new number to resize. |
| `--storage S` | `emptydir` (default) or `node`: keep the volumes on the pool's nodes when they are replaced. Only for a new pool. In a cluster with `shared` storage every pool uses that. See [Storage](#storage). |
| `--zone Z` | Sets `topology.kubernetes.io/zone=Z` on the pool's nodes |
| `--label k=v` | Extra node label (repeatable) |
| `--taint k=v:Effect` | Node taint, `NoSchedule`, `PreferNoSchedule` or `NoExecute` (repeatable) |
| `--host-selector k=v` | Run the pool's pods only on host nodes with this label (repeatable) |

The cluster's own agents (from `create --agents`) are not a pool; resize them with
`scale <name> <N>`. They have no zone.

Kubernetes nodes keep the labels and taints they registered with. When `add-pool` changes a
pool's zone, labels or taints, rank3k therefore stops the pool, deletes its nodes and starts
it again, instead of replacing its pods one by one.

### Simulating a zone outage

```bash
./rank3k.sh zone-down vc-mz zone-b    # every agent in zone-b stops
./rank3k.sh pools vc-mz               # zone-b shows as DOWN
./rank3k.sh zone-up vc-mz zone-b      # zone-b comes back with its old size
```

`zone-down` stops every agent in the zone: the pools with that `--zone`, and the cluster's
own agents when they carry that zone. The virtual nodes stay registered, so Kubernetes
reacts as in a real outage:

1. After about a minute the nodes are `NotReady` and get the `node.kubernetes.io/unreachable`
   taint.
2. After the toleration (5 minutes by default) their pods are evicted and rescheduled in the
   zones that are still up.

`zone-up` starts the agents again, and the **same nodes** become `Ready`. Changing a pool
with `add-pool` while its zone is down keeps it down, and the new size is used at `zone-up`.
`scale` is refused while the cluster's own agents are down.

**How this differs from a real zone outage:**

| | Real zone outage | `zone-down` / `zone-up` |
|---|---|---|
| During the outage | Nodes `NotReady`, pods evicted after 5 minutes | The same |
| After recovery | The same nodes come back | The same |
| Pods stuck on the nodes | Cleaned up when the node reports back | The same |
| Local data on the nodes | Usually still there | **Gone**, except with `--storage node` or `shared` (see [Storage](#storage)) |

So with `emptydir` storage it behaves like "zone lost and rebuilt" rather than "zone briefly
unreachable". For stateless workloads that makes no difference. Pods with `local-path` volumes
in that zone do not start again: the node is back, but the data is not. See [Storage](#storage).

**What to know:**

- **Zones are simulated.** Rancher Desktop is a single node, so zones work for scheduling
  (topology spread, zone anti-affinity), not for failure isolation.
- **Zones are for agents only; servers have no zone.** `--zones` and pools apply to agents.
  k3k runs all servers (`--servers N`) as one StatefulSet with the same arguments, so they
  cannot be spread one per zone, and `zone-down` never stops a server. You can still run
  `--servers 3` for a 3-member etcd and label the server nodes yourself, e.g.
  `kubectl --context k3k-<name> label node k3k-<name>-server-1 topology.kubernetes.io/zone=zone-b`
  (server nodes keep their names across restarts, so the labels stay). `status` counts
  agents only in its ZONES column. Each extra server costs about 0.5–1 GB of memory and
  adds etcd writes to the same disk.
- **Pool nodes keep no data** when they are replaced, unless you use `--storage`; see
  [Storage](#storage).
- **k3k does not know about pools.** A pool is a StatefulSet built from the pod template of
  k3k's own agents. After a k3k upgrade, `status` names the pools that still use the old
  template; run `refresh-pools <name>` so they pick up the new agent
  image and arguments.
- Pools need a virtual-mode cluster (`create --zones` or `--agents`).

## How k3k clusters differ

A k3k virtual cluster looks like a normal Kubernetes cluster, but it runs as pods inside
Rancher Desktop, and that shows in a few places. The two modes differ a lot:

| | Shared mode (default) | Virtual mode (`--agents`, `--zones`) |
|---|---|---|
| **Nodes** | One virtual node, named after the Rancher Desktop node | Real K3s agents, each running as a pod on the host |
| **Where pods run** | Directly on the host, in namespace `k3k-<name>` with translated names | Inside the agent pods (nested containers) |
| **Pod and service networks** | The host's (`10.42.0.0/16`, `10.43.0.0/16`) | Separate (`10.52.0.0/16`, `10.53.0.0/16`) |
| **StorageClass** | None inside the cluster; PVCs are copied to the host and use its `local-path` | `local-path`, stored inside the agent pod, or on the host with `--storage` |
| **Volume data survives a replaced node** | Yes, it lives on the Rancher Desktop disk | With `--storage node` or `shared`, see [Storage](#storage) |
| **Service `type: LoadBalancer`** | Copied to the host: reachable on `localhost:<port>` from your laptop | Internal IPs only; use an Ingress or `port-forward` instead, see [Reaching your apps](#reaching-your-apps) |
| **Ingress** | Served by Rancher Desktop's Traefik once the cluster is exposed (k3k copies Ingresses to the host) | Served by K3s Traefik inside the cluster, reachable through Rancher Desktop's Traefik once the cluster is exposed |
| **Node pools, zones, `scale`** | Not available | Available |
| **Exposing Ingresses** (`expose`) | k3k copies Ingresses to the host | Host Ingress `*.<cluster>.my.lab` to the cluster's Traefik |
| **Privileged pods on the host** | No | Yes, every agent |

**In both modes:**

- **Kubernetes API.** k3k exposes the API on a NodePort; the kubeconfig in `~/.kube` points to
  `https://127.0.0.1:<port>`.
- **Control plane data is safe.** Each server keeps its data on a 2 GB volume on the host, so
  the cluster itself survives restarts.
- **K3s upgrades go through k3k**, not Rancher. rank3k imports clusters with Rancher's version
  management turned off; Rancher shows the cluster but does not upgrade it. See
  [K3s version](#k3s-version).
- **Resources.** A virtual cluster uses about 1–1.5 GB of memory on top of what it runs.

### Seeing your clusters

`status` lists every cluster with what rank3k knows about it:

```text
$ ./rank3k.sh status
==> Overview (host context rancher-desktop)
    host:     my-laptop Ready v1.35.9+k3s1
    k3k:      v1.3.0
    Rancher:  v2.16.0 at https://rancher.my.lab

    CLUSTER   MODE     STATE  API   NODES  ZONES                      RANCHER    EXPOSED  MERGED
    vc-blue   shared   Ready  up    1/1    -                          ready      yes      no
    vc-multi  virtual  Ready  up    3/4    zone-a(2),zone-b(1,DOWN)   ready      yes      yes
    vc-local  virtual  Ready  down  ?      zone-a(1)                  no         no       no

    WARN: the API of 'vc-local' does not answer; after a Rancher Desktop restart run './rank3k.sh recover vc-local', ...
```

- **STATE** is k3k's own phase of the cluster (`Pending`, `Provisioning`, `Ready`, `Failed`),
  or `Stopped` after `stop`.
- **API** says whether the cluster's API answered within `STATUS_TIMEOUT` seconds (`up`,
  `down`, or `no-kubeconfig`). **NODES** counts Ready nodes out of all nodes.
- **ZONES** lists the agents per zone, of the cluster itself and of its pools; `DOWN` marks a
  zone taken down with `zone-down`, with the number of agents `zone-up` brings back.
- **RANCHER** is `ready` (imported and its agent connected), `not-ready`, `offline` (the
  cluster is stopped), `pending` (import not finished), `no` (not imported), `foreign` (Rancher has a cluster with this name that
  rank3k did not create) or `-` (Rancher is not installed).
- **EXPOSED** and **MERGED** show whether `expose` and `merge` are in place.

Below the table, `status` names what needs attention and the command that fixes it, such as
NotReady nodes after a restart (`recover`). NotReady nodes in a cluster with a zone down are
expected and not reported. `status <name>` adds the kubeconfig, the merged context, the
Rancher URL and the apps URL of that cluster, and its pools and nodes (like `pools`).
`status` changes nothing, and asks each cluster's API once, so a cluster that does not answer
only costs `STATUS_TIMEOUT` seconds.

What you see in the Rancher Desktop dashboard depends on whether Rancher is installed:

- **Without Rancher**, the Rancher Desktop dashboard shows only the host cluster. A virtual
  cluster appears there as what it is on the host: a few pods in namespace `k3k-<name>`
  (its servers, and in virtual mode its agents). Its own nodes, namespaces and workloads
  are behind its own API, which the dashboard does not open.
- **With Rancher**, the Rancher Desktop dashboard switches to Rancher's multi-cluster view,
  and every imported cluster shows up as a cluster of its own.

To work with a virtual cluster without Rancher, use its API directly. Every cluster has its
own kubeconfig in `~/.kube`:

```bash
kubectl --kubeconfig ~/.kube/k3k-vc-blue-vc-blue-kubeconfig.yaml get nodes
```

Those files all name their context `default`, so you cannot list them together in
`KUBECONFIG`. `merge` copies a cluster into `~/.kube/config` instead, as context, cluster
and user `k3k-<name>`. Tools that read `~/.kube/config`, like k9s, Headlamp, Lens, the
VS Code Kubernetes extension and the context menu of Rancher Desktop, then see the cluster:

```bash
./rank3k.sh merge vc-blue                 # or: merge (every cluster), create ... --merge
kubectl config use-context k3k-vc-blue    # or: kubectl --context k3k-vc-blue get nodes
./rank3k.sh unmerge vc-blue               # or: unmerge (every merged cluster)
```

`merge` and `unmerge` leave the current context alone. If you are on a context when it is
removed, they switch back to `rancher-desktop` first. Every change first makes a backup,
`~/.kube/config.rank3k.bak`, which is removed again once the run has succeeded (it holds
credentials); after a failure it stays, and rank3k says where. A backup kept like that is
never overwritten: a later run backs up to a dated name next to it. rank3k never overwrites
an entry `k3k-<name>` it did not write. `delete` removes the merged context together with the cluster. After a factory reset
or after creating a cluster again, `doctor` lists merged contexts that are out of date.
Notes:

- On WSL, `~/.kube/config` is usually a link to the Windows `%USERPROFILE%\.kube\config`
  that Rancher Desktop maintains, so merged contexts also show up in Windows tools, and
  their admin credentials are readable by every Windows program running as you. `merge`
  says so when it writes there.
  Rancher Desktop rewrites its own `rancher-desktop` entry there when it starts; if merged
  contexts ever go missing, run `merge` again.
- kubectl rewrites the whole file when it changes it, so its layout changes. The content
  stays the same.

### Reaching your apps

`create` exposes every cluster, so an Ingress in the virtual cluster is reachable from your
laptop. Use the host name `<app>.<cluster>.my.lab`:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: web
spec:
  rules:
  - host: web.vc-blue.my.lab
    http:
      paths:
      - path: /
        pathType: Prefix
        backend: {service: {name: web, port: {number: 80}}}
```

Add the host name to your hosts file (it does not support wildcards, so one line per app;
on WSL in the Windows hosts file for the browser and in `/etc/hosts` for the command line):

```
127.0.0.1 web.vc-blue.my.lab
```

Then open `http://web.vc-blue.my.lab` or `https://web.vc-blue.my.lab` (a new Ingress can take a few seconds to answer). How
the traffic gets there:

- **Shared mode:** k3k copies the cluster's Ingresses to the host, where Rancher Desktop's
  Traefik serves them. Use `<app>.<cluster>.my.lab`: nothing stops an Ingress from using
  another host name, see [Security notes](#security-notes). `expose` and `doctor` warn about
  host names outside `*.<cluster>.my.lab`.
- **Virtual mode:** Rancher Desktop's Traefik sends `*.<cluster>.my.lab` to the cluster's own
  Traefik (on the agent pods, pools included), which serves the cluster's Ingresses. A node
  pod that was just replaced only serves once K3s runs on it; a retry Middleware
  (`rank3k-expose-retry`) makes Rancher Desktop's Traefik try another node pod meanwhile.

```
laptop ─► Rancher Desktop Traefik (localhost:80 and :443)
            ├─ shared:  the copied Ingress ─► your Service
            └─ virtual: *.<cluster>.my.lab ─► Traefik in the cluster ─► your Ingress ─► your Service
```

**Other ways:**

- `kubectl port-forward` works in both modes, for as long as it runs:
  `kubectl --kubeconfig ~/.kube/k3k-<name>-<name>-kubeconfig.yaml port-forward svc/web 8080:80`
- In shared mode, a Service of `type: LoadBalancer` is reachable on `localhost:<port>`. Ports
  are shared with Rancher Desktop and all other shared clusters, so pick unique ones.

`unexpose <name>` removes the route; in shared mode it also removes the copied Ingresses from
the host.

### HTTPS

Rancher Desktop's Traefik is one load balancer on ports 80 and 443 for Rancher and all your
clusters. You choose per cluster which of the two serve its apps, with `create --expose` or
later with `expose`:

| Choice | `http://` (80) | `https://` (443) |
|---|---|---|
| `both` (default) | your app | your app |
| `http` | your app | closed |
| `https` | closed | your app |
| `redirect` | goes to `https://` | your app |

```bash
./rank3k.sh create vc-blue --expose redirect
./rank3k.sh expose vc-blue https      # change it later
./rank3k.sh trust                     # once per computer: no more browser warnings
```

Your Ingresses need no `tls` section. Each cluster gets a certificate for
`*.<cluster>.my.lab`, signed by rank3k's own certificate authority (CA). `trust` adds that CA
to your computer: on WSL to Windows (your user) and to this Linux, on macOS to your login
keychain, on Linux to the system's CAs. Firefox and Chrome on Linux keep their own list, so
import `~/.local/share/rank3k/rank3k-ca-my.lab.crt` there.

Good to know:

- The certificate covers one level: `web.vc-blue.my.lab`, not `a.web.vc-blue.my.lab`.
- A closed port answers 404 in virtual mode and 418 in shared mode, for
  `*.<cluster>.my.lab`. In shared mode an Ingress with another host name, or none, stays
  reachable on both ports, and so does one with its own, higher
  `traefik.ingress.kubernetes.io/router.priority`. Closing a port is a convenience, not a
  barrier against the cluster's own admin.
- Certificates are valid for 825 days. `doctor` tells you when one is about to expire;
  `expose <name>` renews it and keeps your choice.
- https needs `openssl`, and a domain of your own: with a `RANCHER_HOST` like `rancher.dev`,
  set `EXPOSE_DOMAIN` or use `--expose http`.

### K3s version

By default, a virtual cluster runs the same Kubernetes version as Rancher Desktop. To test
on another one:

```bash
./rank3k.sh create vc-old --k3s-version v1.34               # its newest patch release
./rank3k.sh create vc-old --k3s-version v1.34.3+k3s1        # exactly this one
```

rank3k looks up the newest patch release at `update.k3s.io` and checks on Docker Hub that the
image exists. Offline, give an exact version. `status <name>` shows the version a cluster runs.
In shared mode only the control plane has this version: your pods run on Rancher Desktop.

**Upgrading a cluster.** `create` never changes the version of an existing cluster. To test an
upgrade, set the new version on the k3k Cluster, one minor version at a time (Kubernetes does
not support skipping one, or going back):

```bash
kubectl --context rancher-desktop -n k3k-<name> patch clusters.k3k.io <name> \
  --type merge -p '{"spec":{"version":"v1.35.9-k3s1"}}'     # a "-" before k3s1, not a "+"
```

k3k then restarts the servers and its own agents with the new version, which takes one or two
minutes. In a cluster with pools, run `refresh-pools <name>` when `status` asks for it. All of
this replaces the nodes, so `local-path` data on agents is lost, except with `--storage node` or `shared` (see [Storage](#storage)).

Tested with v1.33, v1.34, v1.36 and v1.37 on a v1.35 host.

### Registry mirrors

The nodes of a virtual-mode cluster pull their own images (CoreDNS, Traefik, the Rancher
agent, your apps). To have them pull through a local registry, for example to work offline,
give `create` a K3s [`registries.yaml`](https://docs.k3s.io/installation/private-registry):

```yaml
mirrors:
  docker.io:
    endpoint:
      - "http://zot.zot.svc.cluster.local:5000"
```

```bash
./rank3k.sh create vc-blue --agents 1 --registries registries.yaml
```

rank3k puts the file in the Secret `rank3k-registries` in `k3k-<name>` and mounts it in
every node as `/etc/rancher/k3s/registries.yaml`; pools get it too. k3kcli cannot mount
files, so with `--registries` rank3k creates the k3k Cluster itself, with the same settings
`k3kcli cluster create` would use, and continues as usual (kubeconfig, expose, import).
The nodes start once, with the mirror from the start.

Running `create` again with `--registries` updates the file; the nodes read it when they
(re)start. On a cluster made without it, the file is mounted, and all nodes restart, pools
included.
Shared-mode clusters do not need it: their pods run on Rancher Desktop and use its images.
Tested with k3k 1.3.0 and a Zot pull-through cache running on Rancher Desktop.

### Storage

In **virtual mode**, volumes are lost when their node is replaced, unless you create the
cluster with `--storage node` or `--storage shared`:

| `--storage` | `emptydir` (default) | `node` | `shared` |
|---|---|---|---|
| **When a node is replaced** | Volumes are lost | Volumes stay | Volumes stay |
| **When a zone is down** | Its pods wait, and their data is gone | Its pods wait until `zone-up` | Its pods can start in another zone, with their data |
| **`ReadWriteMany`** | No | No | Yes |
| **Behaves like** | A scratch disk | A local disk, or a cloud disk that belongs to one zone | Network storage |
| **For an existing cluster** | | Yes, in a new pool | No, only for a new one |
| **Resize the agents with** | `scale` | `add-pool` | `add-pool` |

**`emptydir`:** the K3s `local-path` StorageClass stores volumes in
`/var/lib/rancher/k3s/storage` *inside the agent pod*. That directory is temporary (`emptyDir`)
storage: it lives as long as the pod.

- **When an agent pod is replaced, its volumes are gone.** That happens on `zone-up`, on
  `refresh-pools`, on `stop`, when a pool's options change, and when k3k replaces an agent.
- **When an agent restarts in the same pod** (for example when Rancher Desktop restarts), the
  files survive.
- **A pod whose volume is gone does not start with an empty one.** It stays in
  `ContainerCreating` with the event `path "/var/lib/rancher/k3s/storage/..." does not exist`,
  or in `Pending` when its node was removed. Delete the PVC and the pod to start over.

**`node`:** every agent gets its own volume on the Rancher Desktop disk, mounted at that
directory:

```bash
./rank3k.sh create vc-data --storage node --agents 2            # pool "agents" with 2 nodes
./rank3k.sh create vc-data --storage node --zones 3             # also with zones
./rank3k.sh add-pool vc-other db --agents 1 --storage node      # one pool of another cluster
```

- A volume belongs to one node, and a pod that uses it only runs there.
- **Smaller pools keep their volumes.** After `add-pool` with fewer agents, the data of the
  removed nodes stays on disk, and is back when the pool grows again. `remove-pool` deletes it.
- **Repeat `--storage node`** when you resize such a pool:
  `add-pool <name> agents --agents N --storage node`. A pool cannot get or lose node storage
  later; remove it and add it again.

**`shared`:** all agents share one volume on the Rancher Desktop disk, and the cluster's
volumes are directories on it:

```bash
./rank3k.sh create vc-data --storage shared --zones 3
```

- A volume belongs to no node. When a zone is down, Kubernetes waits 5 minutes and then starts
  its pods in another zone with the same data. It does not move the pods of a StatefulSet by
  itself: they wait for `zone-up`, or until you delete them with `--force`.
- **The StorageClass is still `local-path`** and the default. rank3k turns off the one of K3s
  and runs the same provisioner (`rank3k-storage` in `kube-system`) with a shared directory.
- `scale` refuses, because k3k's own agents cannot have the volume. Pools you add get it too.

**For both:**

- The data stays through `zone-down` and `zone-up`, `stop` and `start`, `refresh-pools`, a K3s
  upgrade and a Rancher Desktop restart. It is deleted with its PVC or with the cluster.
- **The agents are a pool** (`agents`, or one per zone), because k3k cannot give its own agents
  a volume.
- The volumes are PVCs called `rank3k-storage` in `k3k-<name>`. They ask for 10 GB per agent
  (`node`) or 20 GB (`shared`), but Rancher Desktop's `local-path` storage does not limit them.
  Images and `emptyDir` volumes are not kept.

**Shared mode** always keeps its data. Its volumes live on the Rancher
Desktop disk and survive restarts. Leave `storageClassName` empty: shared mode has no
StorageClass of its own, and the host's default is used.

### Stopping a cluster

An idle cluster still uses CPU and memory. `stop` ends all its pods, and `start` brings the
cluster back as it was: its apps, settings, pools, zones (also those that are down) and
Rancher registration.

```bash
./rank3k.sh stop vc-blue
./rank3k.sh start vc-blue
```

In our tests stopping took about half a minute and starting one and a half.

- **Data on agents is lost** in virtual mode with `emptydir` storage, as with every replaced agent (see
  [Storage](#storage)). `stop` lists those volumes and asks first. Shared-mode volumes stay.
- **With `--servers 3`** it takes longer: about 1.5 minutes to stop and 3 to 4 to start, because
  the servers start one by one (see [below](#clusters-with-more-than-one-server)).
- **A stopped cluster** shows as `Stopped` in `status`. Rancher shows it as disconnected after
  a few minutes. `delete`, `merge` and `status` work; most other commands ask you to start it first.
- **How it works:** k3k has no stop function. rank3k sets a `priorityClass` that does not exist
  (`rank3k-stopped`), so k3k leaves the cluster alone (it reports it as `Pending`), and then
  scales everything to 0. So do not create a PriorityClass with that name.

### After a Rancher Desktop restart

The agents, pools included, rejoin under their old names, and clusters need nothing. In our
test (three zones, imported into Rancher) all nodes, DNS and the Rancher connection were back
about 4 minutes after starting Rancher Desktop. When a cluster does not come back by itself, run:

```bash
./rank3k.sh recover            # every cluster
./rank3k.sh recover <name>     # one cluster
```

`recover` waits for the agents, removes nodes whose agent pod is gone, waits until CoreDNS and
the Rancher agent are back, and restarts the Rancher agent when it is stuck. Zones that are
down (`zone-down`) are left alone.

Shared-mode clusters with one server need nothing; their node keeps its name.

#### Clusters with more than one server

**A cluster created with `--servers 3` does not come back by itself**, in either mode: run
`recover <name>` after every restart of Rancher Desktop. Its servers know each other by the IP
address of their pod, and after a restart every pod has another one. k3k does not repair that.

`recover` waits 2 minutes to see if the servers find each other, then stops them, lets server 0
start a new etcd from its own data, and has the others join it. In our tests that took 6 to 8
minutes. Until then the cluster's API is down. In shared mode the apps keep running; in virtual
mode the agents, and so the apps on them, can restart.

- Changes made in the last moments before Rancher Desktop stopped can be missing, if they had
  not reached server 0 yet. After `stop` and `start` nothing is missing.
- `recover` and `start` set the old etcd data of the other servers aside on their volumes, as
  `/var/lib/rancher/k3s/server/db-old-<time>` (about 125 MB per server). Only the latest copy is
  kept.

On one laptop, extra servers do not protect against much: they all stop together. Use them to
test etcd or a server failure, not to make a cluster safer.

## Disk performance

On a laptop the disk usually runs out before CPU or memory. Every virtual cluster's server
runs etcd, which syncs each write to disk and expects that to take a few milliseconds. When
synced writes take more than about 10 ms, servers miss their deadlines, lose leader election
and restart: `create` takes many minutes or stops at "virtual cluster API not reachable", and
existing clusters end up in `CrashLoopBackOff`, while CPU and memory look fine.

Measure it with:

```bash
./rank3k.sh doctor --perf
```

It starts a short-lived pod on the host that measures the latency of synced 4 KB writes on
the disk where etcd keeps its data, and the I/O wait before the test. It also checks the
node's CPU and memory and looks for slow-disk messages in the virtual clusters' servers, then
lists likely bottlenecks with fixes. It is off by default because it starts a pod: about 15
seconds on a healthy host, up to about 1.5 minutes on a very slow one.

| Synced 4 KB write | What to expect |
|---|---|
| under 10 ms | Fine |
| 10–100 ms | Clusters start slowly; fewer clusters fit |
| over 100 ms | Servers restart; clusters fail to start (`doctor --perf` fails) |

**One example**, on a Windows laptop: with Rancher Desktop's disk on the internal SSD, a
synced write took about 1.3 seconds even with no virtual clusters running. `create` failed
after 3 to 7 minutes, and older clusters crash-looped. After moving Rancher Desktop to a
second, idle SSD, a synced write took 2.7 ms and `create` plus two `add-pool` runs took
3 m 44 s.

### Moving Rancher Desktop to another disk (Windows)

If you have a second, faster or less busy disk, put Rancher Desktop's two WSL disks there.
Your images, containers, volumes and clusters move with them.

1. Quit Rancher Desktop (File > Quit, or `rdctl shutdown`).
2. In **Windows PowerShell** (not inside WSL: `wsl --shutdown` stops your WSL session too),
   with `D:` as the target drive, formatted as NTFS:

   ```powershell
   wsl --shutdown
   wsl --manage rancher-desktop-data --move D:\rancher-desktop\distro-data
   wsl --manage rancher-desktop --move D:\rancher-desktop\distro
   wsl -l -v
   ```

   `wsl --manage --move` needs WSL 2.0 or newer (`wsl --version`). `wsl --shutdown` is needed
   even after quitting Rancher Desktop: the data disk stays attached to the WSL VM that all
   distributions share, and the move fails with `ERROR_SHARING_VIOLATION`.
3. Start Rancher Desktop again, then run `./rank3k.sh recover` and `./rank3k.sh doctor --perf`.

Check that it worked: `C:\Users\<you>\AppData\Local\rancher-desktop\distro-data` is empty,
and the `ext4.vhdx` files under `D:\rancher-desktop` get a new modification time while Rancher
Desktop runs. A **factory reset** may create new disks under `%LOCALAPPDATA%` again; move them
the same way.

### Other fixes for a slow disk

- **Antivirus:** exclude Rancher Desktop's `ext4.vhdx` files from scanning (on a managed
  laptop, ask IT). Scanning every write to the virtual disk adds delay to each sync.
- **Run fewer clusters**, and delete clusters that crash-loop: each one keeps writing.
- **macOS:** keep enough free space on the Mac's disk and close disk-heavy programs.
- **Linux:** check what else uses the disk (`iostat -x 2`).

## Reruns and upgrades

`install-k3k` and `install-rancher` are safe to rerun:

| You run | Already installed | Result |
|---|---|---|
| no version | yes | Kept as is; you are told when a newer version exists |
| `latest` or a version | older | Upgraded, keeping your Helm values |
| same version | yes | Nothing |
| older version | yes | Refused: downgrades are not supported |
| anything | installed some other way | Reused, never changed |

After a k3k upgrade, the new controller may restart the servers of existing clusters, about
a minute after `install-k3k` returns; their API is briefly down. Wait until `status` shows
every API as `up` before running other commands, then run `refresh-pools <name>` for the
clusters whose pools it names. That replaces the pods of the pools, so `local-path` data on
them is lost, except with `--storage node` or `shared`.

## Settings

Override with environment variables, for example `RANCHER_HOST=rancher.home.lab ./rank3k.sh doctor`.

| Variable | Default | |
|---|---|---|
| `HOST_CONTEXT` | `rancher-desktop` | kube context of the host cluster |
| `RANCHER_HOST` | `rancher.my.lab` | Rancher hostname |
| `RANCHER_PASSWORD` | *(generated)* | Bootstrap password for the first install (12+ characters, any characters). Passed to Helm through stdin and never printed. |
| `RANCHER_VERSION`, `RANCHER_CHANNEL` | latest, `stable` | Rancher chart version and channel (`stable`, `latest`, `alpha`) |
| `CERT_MANAGER_VERSION` | latest | cert-manager chart version |
| `K3K_VERSION` | latest | k3k chart and CLI version |
| `K3K_NAMESPACE` | `k3k-system` | Namespace of the k3k controller |
| `KUBECONFIG_DIR` | `~/.kube` | Where virtual cluster kubeconfigs are stored |
| `INSTALL_DIR` | `~/.local/bin` | Where `k3kcli` is installed |
| `MODE`, `AGENTS`, `SERVERS`, `ZONES`, `K3S_VERSION`, `STORAGE`, `IMPORT`, `EXPOSE`, `MERGE` | `shared`, `1`, `1`, –, –, `emptydir`, `auto`, `both`, `false` | Defaults for `create`; `EXPOSE` is `http`, `https`, `both`, `redirect` or `false`, `IMPORT=auto` imports when Rancher is installed, and without `K3S_VERSION` a cluster gets the host's version |
| `EXPOSE_DOMAIN` | domain of `RANCHER_HOST` (`my.lab`) | Apps are exposed as `<app>.<cluster>.<EXPOSE_DOMAIN>` |
| `CA_DIR` | `~/.local/share/rank3k` | Where rank3k keeps its certificate authority (certificate and private key) |
| `STORAGE_IMAGE`, `STORAGE_HELPER_IMAGE` | `rancher/local-path-provisioner`, `rancher/mirrored-library-busybox` (pinned) | Images for `--storage shared` |
| `DRY_RUN` | `false` | Same as `--dry-run` |
| `ASSUME_YES` | `false` | Same as `--yes`: delete without asking |
| `TEST_IMAGE` | `curlimages/curl:8.22.0`, pinned by digest | Image for the connection test and `doctor --perf` |
| `K3KCLI_UNVERIFIED` | `false` | `true`: `install-cli` installs a `k3kcli` for which the release publishes no checksum |
| `DOCTOR_PERF` | `false` | `true`: `doctor` also runs the performance test (same as `doctor --perf`) |
| `PERF_SECONDS` | `10` | Longest time `doctor --perf` measures the disk (1–120) |
| `STATUS_TIMEOUT` | `5` | Seconds `status` waits for each cluster's API before it reports the API as down (1–60) |
| `CREATE_TIMEOUT` | `10m` | Longest time `create` waits for the servers of a cluster |
| `EXTRA_MGMT_ANNOTATIONS` | – | Extra `key=value` annotations for imported clusters in Rancher, space separated |

Settings are checked before they are used: host names must be DNS names, versions must look
like `v1.2.3`, and so on, so a typo cannot end up in CoreDNS, YAML or a command line.

rank3k only reads contexts from `~/.kube/config`; a `KUBECONFIG` environment variable is
ignored, so a command can never act on a cluster you did not mean.

## Tested versions

rank3k was developed and tested with the versions below. Other versions may work, but they
are not tested and there is no plan to test every combination. k3k 1.3 is the oldest version
that works; a newer k3k may change how it runs agents. If something breaks on a newer version, please open an issue with the output of `./rank3k.sh doctor`.

| Component | Version |
|---|---|
| rank3k | 1.0.0-rc4 |
| Rancher Desktop | 1.25 (containerd) |
| Kubernetes (Rancher Desktop) | v1.35.9+k3s1 |
| Traefik | v3.7.1 |
| k3k (controller and `k3kcli`) | v1.3.0 |
| Rancher | v2.16.0 |
| cert-manager | v1.22.0 |
| Helm | v4.3.3 |
| kubectl | v1.38.0 |
| Workstation | WSL 2 (openSUSE Tumbleweed), bash 5.3 |

**Linux and macOS** are supported by design, but only WSL has been tested end to end. The
unit tests also run on Linux and macOS, and under bash 3.2, the version that ships with macOS.
Not tested yet: `trust` on macOS, and shared mode when Rancher Desktop uses dockerd.

## Troubleshooting

Start with `./rank3k.sh doctor`; every failed check says how to fix it.

- **"cannot reach host cluster".** rank3k asks Rancher Desktop (through `rdctl`; on WSL the
  Windows `rdctl.exe`) why, and says whether Rancher Desktop is not running, is in an error
  state (after `wsl --shutdown`), has Kubernetes turned off, or is still starting. On a
  terminal it offers to start or restart Rancher Desktop. After a factory reset, WSL
  integration for your distro is off, so `~/.kube/config` has no `rancher-desktop` context:
  rank3k then offers to turn it on (Preferences > WSL > Integrations does the same). The
  first-run dialog after a factory reset still needs a click in Rancher Desktop.
- **After a factory reset**, `doctor` lists kubeconfigs in `~/.kube`, and contexts in
  `~/.kube/config` added by `merge`, whose cluster is gone. `./rank3k.sh unmerge` removes
  those contexts.

- **"virtual mode does not work when the host runs dockerd", or a virtual cluster server in
  `CrashLoopBackOff` with "cannot enter cgroupv2 \"/sys/fs/cgroup/kubepods\" … invalid
  state" in its log.** Rancher Desktop uses the dockerd (moby) engine;
  [switch to containerd](#switch-to-containerd). `doctor` shows the runtime.
- **`create` takes many minutes or stops at "virtual cluster API not reachable", or virtual
  cluster servers are in `CrashLoopBackOff`.** Usually a slow disk: run `./rank3k.sh doctor
  --perf`, see [Disk performance](#disk-performance).
- **`create` fails at the connection test.** Check `kubectl -n kube-system get configmap
  coredns-custom -o yaml` on the host, and run `./rank3k.sh networktest <name>`. Once fixed, run
  the same `create` command again; it continues with the existing cluster.
- **`create` or `import` says Rancher already has a cluster with that name** that rank3k did
  not create. rank3k never takes over or deletes such a cluster. If it really is your k3k
  cluster (imported by hand), mark it: `kubectl -n fleet-default label
  clusters.provisioning.cattle.io <name> rank3k.io/k3k-cluster=<name>`.
- **The import times out.** Check the agent: `kubectl --kubeconfig ~/.kube/k3k-<name>-<name>-kubeconfig.yaml
  -n cattle-system logs deploy/cattle-cluster-agent`. Once fixed, run `./rank3k.sh import <name>`.
- **A cluster stays unavailable in Rancher although its agent runs** (`status` and
  `recover` say it is not connected). If `recover` does not fix it, import it again:
  delete the cluster in Rancher (Cluster Management, or `kubectl -n fleet-default delete
  clusters.provisioning.cattle.io <name>`), **wait until Rancher has removed the agent from
  the cluster** (`kubectl --kubeconfig ~/.kube/k3k-<name>-<name>-kubeconfig.yaml get ns
  cattle-system` says NotFound; this can take a few minutes), then run `./rank3k.sh import
  <name>`. If you import earlier, Rancher's cleanup of the old cluster deletes the new agent
  too. The cluster gets a new id in Rancher. If it already happened: the agent then runs
  without `CATTLE_FEATURES` (Rancher shows `Connected=False`); delete the cluster in Rancher
  again, wait for the cleanup, and import.
- **A cluster stopped connecting after its registration manifest was applied again with
  `kubectl`.** That replaces the agent that Rancher had deployed with `CATTLE_FEATURES`, and
  Rancher does not deploy it again. Run `./rank3k.sh import <name>`: it sets
  `CATTLE_FEATURES` back from what Rancher recorded, and leaves the agent of a connected
  cluster alone.
- **A Fleet GitRepo that selects on a label of the cluster targets nothing** (0/0 bundle
  deployments). Rancher copies the labels of `clusters.provisioning.cattle.io/<name>` to the
  management cluster only when it creates that, and Fleet takes them from the management
  cluster. So labels added to the provisioning cluster by hand do not arrive. Run `./rank3k.sh import <name> key=value ...` with the labels: it
  sets them on the management cluster and waits until `clusters.fleet.cattle.io/<name>`
  has them.
- **A pod stays in `ContainerCreating` or `Pending` after `zone-up` or `refresh-pools`**
  (virtual mode). Its `local-path` volume was lost with the old agent pod; see
  [Storage](#storage).
- **`NotReady` nodes, or the Rancher agent cannot resolve `rancher.my.lab`, after a Rancher
  Desktop restart** (virtual mode). Run `./rank3k.sh recover`; see
  [After a Rancher Desktop restart](#after-a-rancher-desktop-restart).
- **A pool node stays NotReady.** Look at the pool's pods on the host:
  `kubectl -n k3k-<name> get pods -l rank3k.io/pool=<pool>`.

## Security notes

rank3k is a lab tool for one person on one machine. If you share clusters through Rancher,
or your machine is reachable from a network, keep these in mind:

- **Privileged agents.** Virtual-mode agents run as privileged pods on Rancher Desktop.
  Whoever is cluster-admin on a virtual-mode cluster can escape to the Rancher Desktop VM,
  and from there control the host cluster, including Rancher and its secrets. Only give
  admin rights on a virtual-mode cluster to people you would give the host to.
- **Shared-mode Ingresses share one Traefik.** An exposed shared-mode cluster's Ingresses
  are copied to the host. Nothing stops one from using `rancher.my.lab` or another
  cluster's host name, or from leaving out the host (which matches every host name), and
  Traefik prefers the more specific rule, so it could take over (part of) Rancher's
  traffic, including the login. `expose` and `doctor` warn about host names outside
  `*.<cluster>.my.lab` and about rules without a host; use `--no-expose` for shared
  clusters you share with others. Virtual mode does not have this problem: its route only covers `*.<cluster>.my.lab`.
- **What is reachable from your network.** Rancher and every exposed app are served by
  Rancher Desktop's Traefik on ports 80 and 443. Whether that is `127.0.0.1` only depends on
  Rancher Desktop's settings and your OS. Check with `ss -ltn` (Linux, WSL) or
  `lsof -iTCP -sTCP:LISTEN` (macOS); before the first Rancher login, anyone who can reach
  port 443 can set the admin password.
- **rank3k's certificate authority.** After `trust`, your computer accepts what this CA signs.
  Its private key stays in `~/.local/share/rank3k`, readable for you only, and never goes to a
  cluster. The CA carries a limit to names in `EXPOSE_DOMAIN` (`my.lab`), so programs that check
  it refuse a certificate of this CA for any other site. Not every program checks this on a CA
  you trust yourself, so keep the key private: whoever has it could imitate at least
  `rancher.my.lab`. Run `untrust` when you stop using rank3k, and use a domain of your own. A cluster's own certificate and key are a Secret on the host.
- **https ends at Rancher Desktop.** Its Traefik decrypts the traffic. In virtual mode it goes
  on to the cluster's Traefik over https without checking that certificate, and from there, or
  directly in shared mode, to your app over http. All of this stays inside the Rancher Desktop
  VM.
- **What rank3k does to limit risk:**
  - `k3kcli` downloads are checked against the release's published SHA-256 checksums, and
    refused when there is none (unless `K3KCLI_UNVERIFIED=true`);
  - the registration manifest, which runs with cluster-admin rights, is downloaded with
    Rancher's certificate checked against Rancher's own CA (read through the Kubernetes
    API), never with `--insecure`; registration URLs must point to `RANCHER_HOST`;
  - the images rank3k runs are pinned by digest, and what its tests download by commit or
    checksum; Helm charts are the newest version, unless you choose one;
  - on WSL, rank3k only runs the `rdctl.exe` of the machine-wide install or of your own
    Windows profile, never one from another user's profile;
  - the registration token and `RANCHER_PASSWORD` are kept out of the process list and out
    of temporary files, and a password you chose is never printed;
  - kubeconfigs are created readable for you only; `merge` copies a cluster's admin
    credentials into `~/.kube/config` only when you ask for it, and passes them to kubectl
    without temporary files or the process list;
  - the NetworkPolicy only allows HTTPS to Traefik. That is every HTTPS route on Rancher
    Desktop, so pods in a cluster can also reach the apps other clusters expose;
  - the DNS entry is added to `coredns-custom` with a patch of its own key; other keys stay;
  - `delete`, `import` and `disable-ops` only touch Rancher clusters labelled
    `rank3k.io/k3k-cluster` (a label you cannot pass to `create` or `import`); `delete`
    never touches a namespace that holds another k3k cluster, or one without a k3k cluster
    (unless an interrupted `create --registries` left it).

## Development

```bash
shellcheck rank3k.sh       # static analysis, must be clean
bats tests/                # unit tests, no cluster needed
```

The tests source `rank3k.sh` and test its functions directly; the script only runs `main`
when executed. GitHub Actions runs both on every push and pull request, on Linux and macOS
(see [`.github/workflows/ci.yml`](.github/workflows/ci.yml)).

## License

[Apache License 2.0](LICENSE)

rank3k is an independent project. It is not affiliated with or endorsed by SUSE. Rancher and
SUSE are trademarks of SUSE LLC; other names belong to their owners.
