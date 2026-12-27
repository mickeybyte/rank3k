# Stress test

Finds how many virtual clusters a machine can run with a realistic workload. `ramp.sh` adds
clusters one at a time, deploys `workload.yaml` in each, waits for it, and measures
everything with `measure.sh`. It stops at the first hard failure.

```bash
stress/ramp.sh 1 25 --agents 2      # st-v01 .. st-v25, 1 server + 2 agents each
stress/measure.sh now               # one-off measurement of all st-v* clusters
```

Any `create` option can follow the range. Each cluster gets the Rancher label `stress=true`.
Create logs go to `stress/logs/`. Clean up afterwards with
`for n in st-v{01..25}; do ./rank3k.sh delete $n --yes; done`.

## Workload

Per cluster, about 1.3 GB at rest:

| | |
|---|---|
| `web` | 2x nginx and an Ingress at `web.<cluster>.my.lab` |
| `redis` | cache |
| `db` | Postgres 18 on a PVC; also the Keycloak database |
| `keycloak` | Keycloak 26.8 (JVM) |
| `loadgen` | ~10 HTTP req/s and Redis SET/GET, pgbench at 5 tx/s, a Keycloak login every 2 s |

Docker Hub images come from `mirror.gcr.io`: in virtual mode every agent pulls its own
copy, which would hit the Docker Hub rate limit during a ramp.

## Reading the output

```
SUMMARY after-st-v05 20:10:02 clusters=5 vnodes=15 memavail=24243M ... cpu=2641m(33%) ... rancherReady=4/5
  st-v05 api=241ms nodes=3/3 pods=6/6 restarts=0 host=1460Mi/183m http-redis[ok=273 fail=0] pg[tps=4.8 lat=4.016ms] kc[ok=15 fail=0 avgms=52] ingress=200
```

- `memavail`/`used`/`load` are for the WSL or Rancher Desktop VM; `cpu` is from `kubectl top node`.
- `host=` undercounts: with the virtual-mode kubelet arguments, nested containers sit
  outside the agent pod's cgroup. Use the drop in `memavail` per cluster instead.
- `http-redis` and `kc` count per 30 s; `ok=` falling while `fail=0` means the loop is slowed
  down, which is the first sign of CPU saturation.
- `ramp.sh` stops when memory drops below 2 GB, when host pods stay Pending, when a cluster
  API is down, or when any node, pod or Keycloak login fails. It does **not** stop on latency, so
  watch the summary lines.

## Results

2026-10-03, WSL 2 with 8 CPUs and 40 GB, Rancher 2.15.2, Kubernetes 1.35.9, `--agents 2`:

| Clusters (nodes) | Host CPU | Memory free | Postgres latency | Keycloak login | Health |
|---|---|---|---|---|---|
| 1 (3) | 11% | 34.4 GB | 3.5 ms | 30 ms | OK |
| 3 (9) | 18% | 29.3 GB | 3.8 ms | 46 ms | OK |
| 5 (15) | 33% | 24.2 GB | 4 ms | 50 ms | OK |
| 7 (21) | 54% | 19.1 GB | 4–6 ms | 50–85 ms | OK |
| 8 (24) | 70% | 16.3 GB | 10–15 ms | 70–106 ms | OK but slow; workload start 4 min |
| 9 (27) | 93–96% | 12–16 GB | 15–785 ms | 200–550 ms | API timeouts, Ingress 502s, 4/9 Ready in Rancher |
| 10 | | | | | `create` failed |

CPU is the limit, not memory (about 2.6 GB per cluster). The 10th create failed because the
local-path provisioner didn't create the server's volume in time, and k3k marks the cluster
`Failed` on that first timeout instead of retrying.
