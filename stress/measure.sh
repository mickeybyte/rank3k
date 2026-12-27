#!/usr/bin/env bash
# One SUMMARY line for the host + one line per st-v* cluster.  usage: measure.sh <label>
label="$1"
read -r _ _ used _ _ _ avail < <(free -m | awk '/^Mem:/')
swap=$(free -m | awk '/^Swap:/{print $3}')
load=$(cut -d' ' -f1-3 /proc/loadavg)
cpu=$(kubectl top node --no-headers 2>/dev/null | awk '{print $2"("$3")"}')
hostpods=$(kubectl get pods -A --no-headers --field-selector=status.phase!=Succeeded,status.phase!=Failed 2>/dev/null | wc -l)
pending=$(kubectl get pods -A --no-headers --field-selector=status.phase=Pending 2>/dev/null | wc -l)
s=$(date +%s%N); kubectl get --raw /readyz >/dev/null 2>&1; hostapi=$(( ($(date +%s%N)-s)/1000000 ))
s=$(date +%s%N); code=$(curl -sk -o /dev/null -w '%{http_code}' -m 10 https://rancher.my.lab/ping); rping=$(( ($(date +%s%N)-s)/1000000 ))
rready=$(kubectl get clusters.management.cattle.io -o jsonpath='{range .items[*]}{.spec.displayName}={.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null | grep '^st-v')
rok=$(grep -c '=True' <<<"$rready"); rtot=$(grep -c . <<<"$rready")
ncl=$(kubectl get clusters.k3k.io -A --no-headers 2>/dev/null | grep -c ' st-v')
vnodes=0
out=""
for k in ~/.kube/k3k-st-v*-kubeconfig.yaml; do
  [ -f "$k" ] || continue
  n=$(basename "$k" | sed -E 's/^k3k-(st-v[0-9]+)-.*/\1/')
  t=20s
  s=$(date +%s%N); kubectl --kubeconfig "$k" --request-timeout=$t get --raw /readyz >/dev/null 2>&1 && api=$(( ($(date +%s%N)-s)/1000000 ))ms || api=DOWN
  nodes=$(kubectl --kubeconfig "$k" --request-timeout=$t get nodes --no-headers 2>/dev/null | awk '{t++; if($2=="Ready")r++} END{print r+0"/"t+0}')
  vnodes=$(( vnodes + ${nodes%%/*} ))
  pods=$(kubectl --kubeconfig "$k" --request-timeout=$t get pods -n default --no-headers 2>/dev/null | awk '{t++; split($2,a,"/"); if($3=="Running" && a[1]==a[2])r++; rs+=$4} END{print r+0"/"t+0" restarts="rs+0}')
  st=$(kubectl --kubeconfig "$k" --request-timeout=$t logs deploy/loadgen -c http-redis --tail 1 2>/dev/null | grep STATS | sed 's/STATS //')
  pg=$(kubectl --kubeconfig "$k" --request-timeout=$t logs deploy/loadgen -c pgbench --tail 5 2>/dev/null | grep progress | tail -1 | sed -E 's/.*s, ([0-9.]+) tps, lat ([0-9.]+) ms.*/tps=\1 lat=\2ms/')
  kc=$(kubectl --kubeconfig "$k" --request-timeout=$t logs deploy/loadgen -c kc-login --tail 1 2>/dev/null | grep KCSTATS | sed 's/KCSTATS //')
  hmem=$(kubectl top pods -n "k3k-$n" --no-headers 2>/dev/null | awk '{gsub("Mi","",$3); m+=$3; gsub("m","",$2); c+=$2} END{printf "%dMi/%dm", m, c}')
  ing=$(curl -s -o /dev/null -w '%{http_code}' -m 5 --resolve "web.$n.my.lab:80:127.0.0.1" "http://web.$n.my.lab/")
  out+="  $n api=$api nodes=$nodes pods=$pods host=$hmem http-redis[$st] pg[$pg] kc[$kc] ingress=$ing"$'\n'
done
echo "SUMMARY $label $(date +%T) clusters=$ncl vnodes=$vnodes memavail=${avail}M used=${used}M swap=${swap}M load=[$load] cpu=$cpu hostpods=$hostpods pending=$pending hostapi=${hostapi}ms rancher=$code/${rping}ms rancherReady=$rok/$rtot"
printf '%s' "$out"
