# Zones and node pools

[Back to the README](../README.md)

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
| `--storage S` | `emptydir` (default) or `node`: keep the volumes on the pool's nodes when they are replaced. Only for a new pool. In a cluster with `shared` storage every pool uses that. See [Storage](storage-and-disk.md#storage). |
| `--zone Z` | Sets `topology.kubernetes.io/zone=Z` on the pool's nodes |
| `--label k=v` | Extra node label (repeatable) |
| `--taint k=v:Effect` | Node taint, `NoSchedule`, `PreferNoSchedule` or `NoExecute` (repeatable) |
| `--host-selector k=v` | Run the pool's pods only on host nodes with this label (repeatable) |

The cluster's own agents (from `create --agents`) are not a pool; resize them with
`scale <name> <N>`. They have no zone.

Kubernetes nodes keep the labels and taints they registered with. When `add-pool` changes a
pool's zone, labels or taints, rank3k therefore stops the pool, deletes its nodes and starts
it again, instead of replacing its pods one by one.

## Simulating a zone outage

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
| Local data on the nodes | Usually still there | **Gone**, except with `--storage node` or `shared` (see [Storage](storage-and-disk.md#storage)) |

So with `emptydir` storage it behaves like "zone lost and rebuilt" rather than "zone briefly
unreachable". For stateless workloads that makes no difference. Pods with `local-path` volumes
in that zone do not start again: the node is back, but the data is not. See [Storage](storage-and-disk.md#storage).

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
  [Storage](storage-and-disk.md#storage).
- **k3k does not know about pools.** A pool is a StatefulSet built from the pod template of
  k3k's own agents. After a k3k upgrade, `status` names the pools that still use the old
  template; run `refresh-pools <name>` so they pick up the new agent
  image and arguments.
- Pools need a virtual-mode cluster (`create --zones` or `--agents`).
