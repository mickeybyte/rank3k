#!/usr/bin/env bash
# usage: ramp.sh <start> <max> [create options...]
# Adds st-vNN clusters one by one with the workload; stops at the first hard failure.
# Per-cluster create logs go to stress/logs/.
start=$1 max=$2; shift 2
D=$(cd "$(dirname "$0")" && pwd)
L="$D/logs"; mkdir -p "$L"
cd "$D/.." || exit 1
for ((i=start; i<=max; i++)); do
  n=$(printf 'st-v%02d' "$i")
  echo "=== $(date +%T) creating $n $*"
  t0=$(date +%s)
  if ! timeout 1200 ./rank3k.sh create "$n" "$@" stress=true > "$L/create-$n.log" 2>&1; then
    echo "STOP: create $n failed after $(( $(date +%s)-t0 ))s"; grep -E "ERROR|WARN|error" "$L/create-$n.log" | tail -8; "$D/measure.sh" "fail-$n"; exit 1
  fi
  echo "    created in $(( $(date +%s)-t0 ))s; $(grep -cE 'WARN' "$L/create-$n.log") warning(s)"; grep WARN "$L/create-$n.log" | sed 's/^/    /'
  K=~/.kube/k3k-$n-$n-kubeconfig.yaml
  t1=$(date +%s)
  sed "s/CLUSTER/$n/" "$D/workload.yaml" | kubectl --kubeconfig "$K" apply -f - >/dev/null
  sleep 5
  if ! kubectl --kubeconfig "$K" wait --for=condition=Ready pods --all -n default --timeout=900s >/dev/null 2>&1; then
    echo "STOP: workload in $n not ready after 15 min"; kubectl --kubeconfig "$K" get pods -o wide; "$D/measure.sh" "fail-$n"; exit 5
  fi
  echo "    workload ready in $(( $(date +%s)-t1 ))s"
  sleep 90
  out=$("$D/measure.sh" "after-$n"); echo "$out"
  avail=$(grep -o 'memavail=[0-9]*' <<<"$out" | cut -d= -f2)
  pend=$(grep -o 'pending=[0-9]*' <<<"$out" | cut -d= -f2)
  if (( avail < 2000 )); then echo "STOP: memory available below 2 GB"; exit 2; fi
  if (( pend > 0 )); then sleep 60; pend=$(kubectl get pods -A --no-headers --field-selector=status.phase=Pending | wc -l); fi
  if (( pend > 0 )); then echo "STOP: host pods pending"; kubectl get pods -A --field-selector=status.phase=Pending; exit 3; fi
  if grep '^  st-' <<<"$out" | awk '
      /api=DOWN/ {b=1}
      { if (match($0,/nodes=[0-9]+\/[0-9]+/)) {split(substr($0,RSTART+6,RLENGTH-6),c,"/"); if (c[1]!=c[2]) b=1}
        if (match($0,/pods=[0-9]+\/[0-9]+/))  {split(substr($0,RSTART+5,RLENGTH-5),a,"/"); if (a[1]!=a[2] || a[2]==0) b=1}
        if ($0 ~ /kc\[ok=0 / || $0 ~ /kc\[\]/) b=1 }
      END {exit !b}'; then
    echo "STOP: a cluster is unhealthy"; exit 4; fi
done
echo "DONE: reached max $max"
