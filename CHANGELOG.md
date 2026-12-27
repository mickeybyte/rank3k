# Changelog

All notable changes to rank3k are listed here. Versions follow
[Semantic Versioning](https://semver.org).

## [Unreleased]

## [1.0.1] - 2026-12-27

First stable release: k3k virtual clusters on Rancher Desktop, with node pools, simulated
zones, https for your apps, and optional import into Rancher. The features are listed under
[1.0.0-rc3](https://github.com/mickeybyte/rank3k/blob/v1.0.1/CHANGELOG.md#100-rc3---2026-12-27).

Not tested yet: `trust` on macOS, and shared mode when Rancher Desktop uses dockerd.

Changes since 1.0.0-rc5:

- Documentation: in shared mode, `--servers` does not add nodes.

## [1.0.0] - 2026-12-27

Published without its download, because of a mistake in the release procedure. Use 1.0.1,
which is the same script.

## [1.0.0-rc5] - 2026-12-27

- The README is short now; the details are in the `docs` folder. Messages of the script link
  to the documentation of their own version.

## [1.0.0-rc4] - 2026-12-27

- README: how to switch Rancher Desktop from dockerd, its default, to containerd, which
  virtual mode needs, with the command for each system.
- `create` and `doctor` name that command when Rancher Desktop uses dockerd.
- README: says what is not tested yet (`trust` on macOS, shared mode under dockerd).

## [1.0.0-rc3] - 2026-12-27

First public version, as a release candidate for 1.0.0.

### Clusters

- `create`, `delete`, `status` and `doctor` for k3k virtual clusters on Rancher Desktop, in
  shared or virtual mode, with a K3s version of your choice (`--k3s-version`) and one or more
  servers.
- `stop` and `start` free the CPU and memory of a cluster and bring it back as it was.
- `recover` repairs clusters after a Rancher Desktop restart, also those with more than one
  server.
- `--storage` keeps volumes when a node is replaced, per node or shared by all nodes.
- `--registries` gives the nodes a K3s `registries.yaml`.
- `merge` and `unmerge` add a cluster to `~/.kube/config` and remove it.

### Zones and node pools

- `create --zones N` makes a cluster with N zones; `zone-down` and `zone-up` simulate an outage.
- `add-pool`, `remove-pool`, `pools`, `refresh-pools` and `scale` manage groups of nodes with
  their own size, zone, labels and taints.

### Apps

- `expose` makes a cluster's Ingresses reachable as `<app>.<cluster>.my.lab`, over http, https,
  both, or with http redirected to https.
- `trust` lets your computer trust the https certificates, `untrust` undoes it.

### Rancher (optional)

- `install-rancher` installs Rancher, and `create` or `import` adds clusters to it, with labels.
- `install-k3k` and `install-cli` install the k3k controller and the matching `k3kcli`.

[1.0.1]: https://github.com/mickeybyte/rank3k/releases/tag/v1.0.1
[1.0.0]: https://github.com/mickeybyte/rank3k/releases/tag/v1.0.0
[1.0.0-rc5]: https://github.com/mickeybyte/rank3k/releases/tag/v1.0.0-rc5
[1.0.0-rc4]: https://github.com/mickeybyte/rank3k/releases/tag/v1.0.0-rc4
[1.0.0-rc3]: https://github.com/mickeybyte/rank3k/releases/tag/v1.0.0-rc3
