# Installation

[Back to the README](../README.md)

## Requirements

| | |
|---|---|
| **Kubernetes** | [Rancher Desktop](https://rancherdesktop.io) with Kubernetes and Traefik enabled (the defaults). Other clusters are not supported. |
| **Container engine** | containerd for virtual mode (`--agents`, `--zones`, node pools). Shared mode should work with either, but is only tested with containerd. **Rancher Desktop uses dockerd (moby) unless you chose containerd**, see [Switch to containerd](#switch-to-containerd). |
| **Workstation** | WSL 2 on Windows, Linux, or macOS, with bash 3.2 or newer |
| **Tools** | `kubectl` and `helm` (both ship with Rancher Desktop), `curl`, and `openssl` for https; `k3kcli` is installed by rank3k |
| **Resources** | Tested with 4 CPUs and 16 GB for the Rancher Desktop VM. Rancher uses about 1.7 GB; each virtual cluster about 1–1.5 GB. |
| **Disk** | A fast, quiet disk: every virtual cluster runs etcd, which needs synced writes under 10 ms. See [Disk performance](storage-and-disk.md#disk-performance); `doctor --perf` measures it. |
| **k3k** | v1.3 or newer (controller and `k3kcli`); `install-k3k` installs it. |
| **Rancher** | Optional, only needed to import clusters. `install-rancher` installs it. |
| **Hostname** | With Rancher: `rancher.my.lab` (or your `RANCHER_HOST`) pointing to `127.0.0.1`, see [Hostname](#hostname) |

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

## Tested versions

rank3k was developed and tested with the versions below. Other versions may work, but they
are not tested and there is no plan to test every combination. k3k 1.3 is the oldest version
that works; a newer k3k may change how it runs agents. If something breaks on a newer version, please open an issue with the output of `./rank3k.sh doctor`.

| Component | Version |
|---|---|
| rank3k | 1.0.0-rc5 |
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
