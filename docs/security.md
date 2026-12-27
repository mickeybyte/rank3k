# Security notes

[Back to the README](../README.md)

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
