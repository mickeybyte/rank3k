# Storage and disk performance

[Back to the README](../README.md)

## Storage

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
