# Troubleshooting

[Back to the README](../README.md)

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
  [switch to containerd](installation.md#switch-to-containerd). `doctor` shows the runtime.
- **`create` takes many minutes or stops at "virtual cluster API not reachable", or virtual
  cluster servers are in `CrashLoopBackOff`.** Usually a slow disk: run `./rank3k.sh doctor
  --perf`, see [Disk performance](storage-and-disk.md#disk-performance).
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
  [Storage](storage-and-disk.md#storage).
- **`NotReady` nodes, or the Rancher agent cannot resolve `rancher.my.lab`, after a Rancher
  Desktop restart** (virtual mode). Run `./rank3k.sh recover`; see
  [After a Rancher Desktop restart](clusters.md#after-a-rancher-desktop-restart).
- **A pool node stays NotReady.** Look at the pool's pods on the host:
  `kubectl -n k3k-<name> get pods -l rank3k.io/pool=<pool>`.
