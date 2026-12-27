# Commands and settings

[Back to the README](../README.md)

## Commands

| Command | What it does |
|---|---|
| `doctor [--perf]` | Checks the workstation, Rancher Desktop, k3k, Rancher and DNS, and says how to fix what is missing. `--perf` also measures disk latency, I/O wait, CPU and memory, and names likely bottlenecks (about 15 seconds; see [Disk performance](storage-and-disk.md#disk-performance)) |
| `status [name]` | Read-only overview of every cluster: k3k state, whether its API answers, Ready nodes, zones (and which are down), Rancher import, expose and merge, plus hints for what needs attention. With a name, also where to find the cluster (kubeconfig, context, Rancher, apps) and its pools and nodes. Alias: `list`. See [Seeing your clusters](clusters.md#seeing-your-clusters). |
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
| `stop <name>` | Stops a cluster to free its CPU and memory. Asks first when data stored on agents would be lost. See [Stopping a cluster](clusters.md#stopping-a-cluster). |
| `start <name>` | Starts a stopped cluster again |
| `expose <name> [http\|https\|both\|redirect]` | Makes the cluster's Ingresses reachable from your laptop as `http://` and `https://<app>.<name>.my.lab` (done by `create`), or changes how. See [HTTPS](apps-and-https.md#https). |
| `unexpose <name>` | Undoes `expose` |
| `trust` | Lets this computer trust rank3k's https certificates, so browsers do not warn. Once per computer; `untrust` undoes it. |
| `merge [name]` | Adds the cluster to `~/.kube/config` as context `k3k-<name>`, so you can switch to it (all clusters without a name). See [Seeing your clusters](clusters.md#seeing-your-clusters). |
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

## Create options

| Option | |
|---|---|
| `--mode shared\|virtual` | Default `shared`. Shared mode runs workloads on the host; virtual mode runs real K3s agents. |
| `--agents N` | Agent (worker) nodes; with `--zones`, per zone. Default 1. Implies virtual mode. |
| `--servers N` | Control-plane nodes, in both modes (shared mode supports HA servers). In shared mode the servers do not show up as nodes: you see one node, your Rancher Desktop. With more than one, run `recover` after every Rancher Desktop restart, see [Clusters with more than one server](clusters.md#clusters-with-more-than-one-server). |
| `--k3s-version V` | The K3s (Kubernetes) version, in both modes: `v1.34` for its newest patch release, or an exact one like `v1.34.3+k3s1`. Default: the version of Rancher Desktop. See [K3s version](clusters.md#k3s-version). |
| `--zones N` | N zones with `--agents` nodes each, at most 20 nodes in total. Implies virtual mode. See [Node pools and zones](zones-and-pools.md#node-pools-and-zones). |
| `--storage S` | Where a virtual cluster keeps its volumes: `emptydir` (default, lost when a node is replaced), `node` or `shared` (both kept). `node` and `shared` imply virtual mode. See [Storage](storage-and-disk.md#storage). |
| `--no-import` | Do not import into Rancher, and skip the Rancher DNS entry, NetworkPolicy and connection test. Run `import` later. Default: import when Rancher is installed. |
| `--import` | Import, and fail if Rancher is not installed or cannot be reached. |
| `--expose MODE` | How the cluster's Ingresses are reachable: `http`, `https`, `both` (default) or `redirect` (http goes to https). See [HTTPS](apps-and-https.md#https). |
| `--no-expose` | Do not expose the cluster's Ingresses. Run `expose` later. |
| `--merge` | Also add the cluster to `~/.kube/config` as context `k3k-<name>` (same as `merge`). |
| `--registries FILE` | A K3s `registries.yaml` for the cluster's nodes, for example to pull through a local registry (offline). Implies virtual mode. See [Registry mirrors](clusters.md#registry-mirrors). |
| `key=value` | Labels for the cluster in Rancher and Fleet (for GitRepo `clusterSelector`s). `import <name> key=value` adds or changes labels later; labels you leave out stay. |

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
