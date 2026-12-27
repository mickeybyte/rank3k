# Working with clusters

[Back to the README](../README.md)

## How k3k clusters differ

A k3k virtual cluster looks like a normal Kubernetes cluster, but it runs as pods inside
Rancher Desktop, and that shows in a few places. The two modes differ a lot:

| | Shared mode (default) | Virtual mode (`--agents`, `--zones`) |
|---|---|---|
| **Nodes** | One virtual node, named after the Rancher Desktop node | Real K3s agents, each running as a pod on the host |
| **Where pods run** | Directly on the host, in namespace `k3k-<name>` with translated names | Inside the agent pods (nested containers) |
| **Pod and service networks** | The host's (`10.42.0.0/16`, `10.43.0.0/16`) | Separate (`10.52.0.0/16`, `10.53.0.0/16`) |
| **StorageClass** | None inside the cluster; PVCs are copied to the host and use its `local-path` | `local-path`, stored inside the agent pod, or on the host with `--storage` |
| **Volume data survives a replaced node** | Yes, it lives on the Rancher Desktop disk | With `--storage node` or `shared`, see [Storage](storage-and-disk.md#storage) |
| **Service `type: LoadBalancer`** | Copied to the host: reachable on `localhost:<port>` from your laptop | Internal IPs only; use an Ingress or `port-forward` instead, see [Reaching your apps](apps-and-https.md#reaching-your-apps) |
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

## Seeing your clusters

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

## K3s version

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
this replaces the nodes, so `local-path` data on agents is lost, except with `--storage node` or `shared` (see [Storage](storage-and-disk.md#storage)).

Tested with v1.33, v1.34, v1.36 and v1.37 on a v1.35 host.

## Registry mirrors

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

## Stopping a cluster

An idle cluster still uses CPU and memory. `stop` ends all its pods, and `start` brings the
cluster back as it was: its apps, settings, pools, zones (also those that are down) and
Rancher registration.

```bash
./rank3k.sh stop vc-blue
./rank3k.sh start vc-blue
```

In our tests stopping took about half a minute and starting one and a half.

- **Data on agents is lost** in virtual mode with `emptydir` storage, as with every replaced agent (see
  [Storage](storage-and-disk.md#storage)). `stop` lists those volumes and asks first. Shared-mode volumes stay.
- **With `--servers 3`** it takes longer: about 1.5 minutes to stop and 3 to 4 to start, because
  the servers start one by one (see [below](#clusters-with-more-than-one-server)).
- **A stopped cluster** shows as `Stopped` in `status`. Rancher shows it as disconnected after
  a few minutes. `delete`, `merge` and `status` work; most other commands ask you to start it first.
- **How it works:** k3k has no stop function. rank3k sets a `priorityClass` that does not exist
  (`rank3k-stopped`), so k3k leaves the cluster alone (it reports it as `Pending`), and then
  scales everything to 0. So do not create a PriorityClass with that name.

## After a Rancher Desktop restart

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

### Clusters with more than one server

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
