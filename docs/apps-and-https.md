# Apps and HTTPS

[Back to the README](../README.md)

## Reaching your apps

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
  another host name, see [Security notes](security.md). `expose` and `doctor` warn about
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

## HTTPS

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
