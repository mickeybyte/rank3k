#!/usr/bin/env bats
# Unit tests for rank3k.sh: logic that needs no cluster (versions, option parsing,
# validation). Run with: bats tests/

setup() {
  # shellcheck source=../rank3k.sh
  source "$BATS_TEST_DIRNAME/../rank3k.sh"
  # Reset the create defaults that sourcing took from the environment.
  MODE=shared; MODE_SET=""; AGENTS=1; AGENTS_SET=""; SERVERS=1; ZONES=""; IMPORT=auto; EXPOSE=true; MERGE=false; CA_DIR="$BATS_TEST_TMPDIR/ca"; EXPOSE_DOMAIN=my.lab; REGISTRIES=""; K3S_VERSION=""; K3S_TAG=""; STORAGE=emptydir; STORAGE_SET=""; ASSUME_YES=false; DRY_RUN=false
  # Never read or write the real ~/.kube/config.
  MAIN_KUBECONFIG="$BATS_TEST_TMPDIR/config"; KUBECONFIG_DIR="$BATS_TEST_TMPDIR"
  # Temporary files stay inside the test: sourced, the script's exit trap never runs.
  TMPDIR="$BATS_TEST_TMPDIR"
}

# Fails when grep finds something; bats ignores a failing "! grep" that is not the last line.
absent() { if grep "$@"; then return 1; fi; }

# ---- ver_cmp ----------------------------------------------------------------

@test "ver_cmp: equal with and without v" {
  [ "$(ver_cmp 1.2.0 v1.2.0)" = 0 ]
}

@test "ver_cmp: numeric, not alphabetic (1.10 > 1.9)" {
  [ "$(ver_cmp v1.10.0 v1.9.3)" = 1 ]
  [ "$(ver_cmp v1.21.2 v1.21.10)" = -1 ]
}

@test "ver_cmp: pre-release sorts before its release" {
  [ "$(ver_cmp 1.2.0-rc4 1.2.0)" = -1 ]
  [ "$(ver_cmp 1.2.0 1.2.0-rc4)" = 1 ]
  [ "$(ver_cmp 1.2.0-rc1 1.2.0-rc2)" = -1 ]
}

@test "ver_cmp: missing parts count as 0" {
  [ "$(ver_cmp 2.15 2.15.0)" = 0 ]
}

# ---- plan_version -----------------------------------------------------------

@test "plan_version: not installed, no version -> install latest known" {
  plan_version x "" "" 1.2.0
  [ "$PLAN" = install ]; [ "$PLAN_VERSION" = 1.2.0 ]
}

@test "plan_version: not installed, offline -> install, Helm picks version" {
  plan_version x "" latest ""
  [ "$PLAN" = install ]; [ -z "$PLAN_VERSION" ]
}

@test "plan_version: installed, no version -> keep" {
  plan_version x v1.1.1 "" 1.2.0
  [ "$PLAN" = keep ]
}

@test "plan_version: installed, latest is newer -> upgrade" {
  plan_version x v1.1.1 latest 1.2.0
  [ "$PLAN" = upgrade ]; [ "$PLAN_VERSION" = 1.2.0 ]
}

@test "plan_version: installed, same version -> keep" {
  plan_version x v1.2.0 latest 1.2.0
  [ "$PLAN" = keep ]
}

@test "plan_version: downgrade is refused" {
  run plan_version x v1.2.0 1.1.1 1.2.0
  [ "$status" -ne 0 ]
  [[ "$output" == *"downgrades are not supported"* ]]
}

@test "plan_version: latest while offline and installed is refused" {
  run plan_version x v1.1.1 latest ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not look up the latest"* ]]
}

# ---- validate_name ----------------------------------------------------------

@test "validate_name: accepts a DNS label" {
  validate_name vc-blue-1
}

@test "validate_name: rejects uppercase, underscores and edge dashes" {
  run validate_name VC; [ "$status" -ne 0 ]
  run validate_name vc_1; [ "$status" -ne 0 ]
  run validate_name -vc; [ "$status" -ne 0 ]
  run validate_name vc-; [ "$status" -ne 0 ]
}

@test "validate_name: at most 36 characters (pod host names stay within 63)" {
  validate_name "$(printf 'a%.0s' {1..36})"
  run validate_name "$(printf 'a%.0s' {1..37})"
  [ "$status" -ne 0 ]; [[ "$output" == *"at most 36"* ]]
}

@test "validate_name: refuses the name that maps to the k3k controller namespace" {
  run validate_name system
  [ "$status" -ne 0 ]; [[ "$output" == *"clashes with the k3k controller namespace"* ]]
}

# ---- parse_create_opts ------------------------------------------------------

@test "create: defaults are shared mode, 1 server, import when Rancher is installed" {
  parse_create_opts
  [ "$MODE" = shared ]; [ "$SERVERS" = 1 ]; [ "$IMPORT" = auto ]
}

@test "create: --import forces import, an invalid IMPORT is an error" {
  parse_create_opts --import
  [ "$IMPORT" = true ]
  IMPORT=yes
  run parse_create_opts
  [ "$status" -ne 0 ]; [[ "$output" == *"IMPORT must be true, false or auto"* ]]
}

@test "create: --agents selects virtual mode" {
  parse_create_opts --agents 3 --servers 1 >/dev/null
  [ "$MODE" = virtual ]; [ "$AGENTS" = 3 ]
}

@test "create: --zones selects virtual mode; k3k itself then runs no agents" {
  parse_create_opts --zones 3 --agents 2 >/dev/null
  [ "$MODE" = virtual ]; [ "$ZONES" = 3 ]; [ "$AGENTS" = 2 ]; [ "$(new_own_agents)" = 0 ]
}

@test "create: --zones is a number, at most MAX_AGENTS agents in all zones together" {
  local z
  for z in 0 03 a zone-a 21 -1; do run parse_create_opts --zones "$z"; [ "$status" -ne 0 ]; done
  run parse_create_opts --zones 5 --agents 5
  [ "$status" -ne 0 ]; [[ "$output" == *"is 25 agents; the maximum is 20"* ]]
  parse_create_opts --zones 20 >/dev/null
  run parse_create_opts --mode shared --zones 2
  [ "$status" -ne 0 ]; [[ "$output" == *"need virtual mode"* ]]
}

@test "create: --zone is gone and points to --zones" {
  run parse_create_opts --zone zone-a
  [ "$status" -ne 0 ]; [[ "$output" == *"use --zones N"* ]]
}

@test "create: --zones refuses a cluster name that leaves no room for the pool names" {
  stub_create
  run main --dry-run create "$(printf 'a%.0s' {1..36})" --zones 2
  [ "$status" -ne 0 ]; [[ "$output" == *"at most 36 characters together"* ]]
}

@test "create: --zones --dry-run names the zones" {
  stub_create
  rancher_installed() { return 1; }; need_containerd() { :; }
  run main --dry-run create vc-a --zones 3
  [ "$status" -eq 0 ]; [[ "$output" == *"zone-a to zone-c"* ]]
}

# create_zones with apply_pool and wait_pool recorded; $1 = the pools that exist
stub_zones() {
  EXISTING_POOLS="$1"; CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"
  agent_template() { echo '{}'; }
  load_cluster() { CL_ZONE="${OWN_ZONE:-}"; CL_AGENTS="${OWN:-0}"; CL_DOWN=""; }
  pool_table() { echo "$EXISTING_POOLS"; }
  spread_coredns() { :; }
  apply_pool() { echo "apply $*" >>"$CALLS"; POOL_WAIT="$4"; }
  wait_pool() { echo "wait $*" >>"$CALLS"; }
}

@test "create_zones: one pool per zone, all started before the first wait" {
  stub_zones ""; ZONES=3; AGENTS=2
  run create_zones vc
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "apply vc a --agents 2 --zone zone-a
apply vc b --agents 2 --zone zone-b
apply vc c --agents 2 --zone zone-c
wait vc a 2
wait vc b 2
wait vc c 2" ]
}

@test "create_zones: a rerun adds only the missing zones and leaves the others alone" {
  stub_zones 'a|1||--agents 1 --zone zone-a
own-name|0|2|--agents 2 --zone zone-b'
  ZONES=3; AGENTS=4
  run create_zones vc
  [ "$status" -eq 0 ]
  # zone-b exists under another pool name and is down: not created, not waited for
  [ "$(cat "$CALLS")" = "apply vc c --agents 4 --zone zone-c
wait vc a 1
wait vc c 4" ]
}

@test "create_zones: a pool with a zone's name in another zone stops; agents without a zone warn" {
  stub_zones 'a|1||--agents 1 --zone eu-1'; ZONES=1
  run create_zones vc
  [ "$status" -ne 0 ]; [[ "$output" == *"already has a pool 'a', but not in zone-a"* ]]
  stub_zones ""; OWN=2
  run create_zones vc
  [ "$status" -eq 0 ]; [[ "$output" == *"2 agent(s) without a zone"*"scale vc 0"* ]]
}

@test "create: --servers alone keeps shared mode (HA servers)" {
  parse_create_opts --servers 3
  [ "$MODE" = shared ]; [ "$SERVERS" = 3 ]
}

@test "create: --mode shared with --agents is an error" {
  run parse_create_opts --mode shared --agents 2
  [ "$status" -ne 0 ]; [[ "$output" == *"need virtual mode"* ]]
}

@test "create: labels end up in REST, --no-import disables import" {
  parse_create_opts demo=x --no-import team=lab
  [ "$IMPORT" = false ]
  [ "${REST[*]}" = "demo=x team=lab" ]
}

# Stubs for a create dry run without a cluster.
stub_create() {
  need_host() { :; }
  preflight() { :; }
  traefik_ip() { echo 10.43.0.10; }
  create_checks() { RESUME=""; }
  # Not empty: bash 3.2 treats an empty array as unbound under set -u.
  create_args() { CREATE_ARGS=(--mode shared); }
  import_preflight() { echo "IMPORT PREFLIGHT"; }
}

@test "create: without Rancher, the default skips the import and the Rancher steps" {
  stub_create
  rancher_installed() { return 1; }
  run main --dry-run create vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"Rancher is not installed"* ]]
  [[ "$output" != *"IMPORT PREFLIGHT"* ]]
  [[ "$output" != *"into Rancher"* ]]
  [[ "$output" != *"allow-egress-to-traefik"* ]]
}

@test "create: with Rancher, the default imports" {
  stub_create
  rancher_installed() { return 0; }
  run main --dry-run create vc-a team=lab
  [ "$status" -eq 0 ]
  [[ "$output" == *"IMPORT PREFLIGHT"* ]]
  [[ "$output" == *"allow-egress-to-traefik"* ]]
  [[ "$output" == *"import 'vc-a' into Rancher with labels team=lab"* ]]
}

@test "create: --no-import skips the Rancher steps even when Rancher is installed" {
  stub_create
  rancher_installed() { return 0; }
  run main --dry-run create vc-a --no-import
  [ "$status" -eq 0 ]
  [[ "$output" != *"IMPORT PREFLIGHT"* ]]
  [[ "$output" != *"into Rancher"* ]]
  [[ "$output" != *"Rancher is not installed"* ]]
}

@test "create: virtual mode is refused when the host runs dockerd, shared mode is not" {
  stub_create
  rancher_installed() { return 1; }
  host_runtime() { echo docker://28.1.1; }
  run main --dry-run create vc-a --agents 2
  [ "$status" -ne 0 ]
  [[ "$output" == *"host runs dockerd (docker://28.1.1)"* && "$output" == *"containerd"* ]]
  run main --dry-run create vc-a
  [ "$status" -eq 0 ]
  host_runtime() { echo containerd://2.3.7; }
  run main --dry-run create vc-a --agents 2
  [ "$status" -eq 0 ]
}

@test "pool: refused when the host runs dockerd" {
  host_runtime() { echo docker://28.1.1; }
  hk() { echo "SHOULD NOT BE CALLED"; return 1; }
  run apply_pool vc-a p1 --agents 1
  [ "$status" -ne 0 ]; [[ "$output" == *"host runs dockerd"* ]]
  [[ "$output" != *"SHOULD NOT BE CALLED"* ]]
}

@test "host_runtime: reads the runtime of the host node" {
  hk() { [[ "$*" == *containerRuntimeVersion* ]] && echo containerd://2.3.7; }
  [ "$(host_runtime)" = containerd://2.3.7 ]
}

@test "networktest: refuses when Rancher is not installed" {
  need_host() { :; }
  rancher_installed() { return 1; }
  run main networktest vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"Rancher is not installed"* ]]
}

@test "main: per-cluster commands stop when the host cluster is unreachable" {
  hk() { return 1; }
  local c
  for c in "delete vc-a" "--dry-run delete vc-a" "import vc-a" "pools vc-a" "expose vc-a" "networktest vc-a"; do
    run main $c
    [ "$status" -ne 0 ]; [[ "$output" == *"cannot reach host cluster"* ]]
    [[ "$output" != *"nothing to delete"* ]]
  done
}

@test "rancher_installed: only NotFound means not installed, other errors stop" {
  hk() { return 0; };                                              rancher_installed
  hk() { echo 'Error from server (NotFound): deployments.apps "rancher" not found'; return 1; }
  run rancher_installed; [ "$status" -eq 1 ]; [ -z "$output" ]
  hk() { echo "Unable to connect to the server: dial tcp: i/o timeout"; return 1; }
  run rancher_installed; [ "$status" -ne 0 ]; [[ "$output" == *"cannot check whether Rancher is installed"* ]]
}

@test "create: option without a value is an error" {
  run parse_create_opts --mode
  [ "$status" -ne 0 ]; [[ "$output" == *"needs a value"* ]]
}

@test "create: unknown option and bad values are errors" {
  run parse_create_opts --bogus;        [ "$status" -ne 0 ]
  run parse_create_opts --agents 0;     [ "$status" -ne 0 ]
  run parse_create_opts --mode cloud;   [ "$status" -ne 0 ]
}

@test "create_args: virtual mode adds the cgroup kubelet args" {
  MODE=virtual; AGENTS=2
  create_args
  [[ " ${CREATE_ARGS[*]} " == *" --agents 2 "* ]]
  [[ " ${CREATE_ARGS[*]} " == *"--kubelet-arg=cgroups-per-qos=false"* ]]
  [[ " ${CREATE_ARGS[*]} " != *"--server-args"* ]]
}

@test "create_args: --zones creates no own agents and taints the servers" {
  MODE=virtual; AGENTS=2; ZONES=3
  create_args
  [[ " ${CREATE_ARGS[*]} " == *" --agents 0 "* ]]
  [[ " ${CREATE_ARGS[*]} " == *" --server-args --node-taint=node-role.kubernetes.io/control-plane:NoSchedule "* ]]
}

@test "create_args: shared mode has no agent args" {
  create_args
  [[ " ${CREATE_ARGS[*]} " != *"--agents"* ]]
}

# CoreDNS with $1 = "wanted ready" pods; scale calls go to $CALLS
stub_dns() {
  DNS="$1"; CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"
  sleep() { :; }
  vk() { case "$*" in *"get deploy coredns"*) echo "$DNS" ;; *scale*) echo "$*" >>"$CALLS" ;; esac; }
}

@test "spread_coredns: a pod per zone, at most 3, and never fewer than there are" {
  local z
  for z in "1 0" "2 2" "3 3" "5 3"; do
    stub_dns "1 1"; ZONES="${z% *}"
    run spread_coredns vc
    [ "$status" -eq 0 ]
    if [ "${z#* }" = 0 ]; then [ ! -s "$CALLS" ]; else grep -q -- "scale deploy coredns --replicas=${z#* }\$" "$CALLS"; fi
  done
  stub_dns "4 4"; ZONES=3
  run spread_coredns vc
  [ "$status" -eq 0 ]; [ ! -s "$CALLS" ]
}

@test "wait_coredns: one Ready pod is enough, none is not" {
  stub_dns "3 1"; wait_coredns vc
  stub_dns "3 "; run wait_coredns vc; [ "$status" -ne 0 ]
  ZONES=3; run spread_coredns vc
  [ "$status" -eq 0 ]; [[ "$output" == *"does not start"* ]]; [ ! -s "$CALLS" ]
}

# ---- pools ------------------------------------------------------------------

@test "pool: options are stored in canonical order" {
  parse_pool_opts --taint hw=gpu:NoSchedule --zone zone-b --label hw=gpu --agents 2
  [ "$POOL_AGENTS" = 2 ]; [ "$POOL_ZONE" = zone-b ]
  [ "$POOL_OPTS" = "--agents 2 --zone zone-b --label hw=gpu --taint hw=gpu:NoSchedule" ]
}

@test "pool: defaults to 1 agent" {
  parse_pool_opts
  [ "$POOL_OPTS" = "--agents 1" ]
}

@test "pool: invalid taint, label and host selector are errors" {
  run parse_pool_opts --taint hw=gpu;              [ "$status" -ne 0 ]
  run parse_pool_opts --taint hw=gpu:Sometimes;    [ "$status" -ne 0 ]
  run parse_pool_opts --label 'a="b"';             [ "$status" -ne 0 ]
  run parse_pool_opts --host-selector nolabel;     [ "$status" -ne 0 ]
}

@test "pool: the pool label cannot be set by hand" {
  run parse_pool_opts --label rank3k.io/pool=other
  [ "$status" -ne 0 ]; [[ "$output" == *"set by the pool itself"* ]]
}

@test "pool: unknown option and missing value are errors" {
  run parse_pool_opts --size 2;  [ "$status" -ne 0 ]
  run parse_pool_opts --agents;  [ "$status" -ne 0 ]
}

# Host with k3k agents (none when $1 is "none") whose args carry a zone, and the pool
# table $POOLS. Records what apply_pool feeds to "kubectl patch --local", and other calls.
stub_agents() {
  AGENTS_EXIST="$1"; CL_UID=uid-1; CL_DOWN=""; CL_ZONE=""; POOLS="${2:-}"; CALLS="$BATS_TEST_TMPDIR/calls"
  host_runtime() { echo containerd://2.3.7; }
  sleep() { :; }
  vk() { echo "vk $*" >>"$CALLS"; }
  hk() {
    case "$*" in
      *"get statefulset -l rank3k.io/pool"*) echo "$POOLS" ;;
      *"get statefulset k3k-vc-agent"*)
        [[ "$AGENTS_EXIST" != none ]] || return 1
        case "$*" in
          *"jsonpath={.spec.template}"*)
            echo '{"metadata":{"labels":{"cluster":"vc","type":"agent"}},"spec":{"containers":[{"name":"k3k-agent","args":["agent","--node-label=topology.kubernetes.io/zone=zone-a"]}]}}' ;;
          *"jsonpath={range"*) printf 'agent\n--node-label=topology.kubernetes.io/zone=zone-a\n' ;;
        esac ;;
      *"patch --local"*) cat >>"$BATS_TEST_TMPDIR/patch.in"; echo "$*" >>"$BATS_TEST_TMPDIR/patch.args" ;;
      *"apply "*"-f -"*) cat >/dev/null; echo "apply" >>"$CALLS" ;;
      *"patch clusters.k3k.io"*|*"wait "*|*"rollout status"*|*"scale "*) echo "$*" >>"$CALLS" ;;
      *) return 0 ;;
    esac
  }
}

@test "pool: built as a StatefulSet from the agents' pod template" {
  stub_agents yes
  run apply_pool vc p1 --agents 2 --zone zone-b
  [ "$status" -eq 0 ]
  # The base is a new StatefulSet holding only the copied template.
  grep -q '"kind":"StatefulSet","metadata":{"name":"k3k-vc-pool-p1","namespace":"k3k-vc"},"spec":{"podManagementPolicy":"Parallel"' "$BATS_TEST_TMPDIR/patch.in"
  grep -q '"template":{"metadata":{"labels":{"cluster":"vc","type":"agent"}}' "$BATS_TEST_TMPDIR/patch.in"
  # The cluster's zone arg (index 1) is removed; the pool's labels are added.
  grep -q '"op":"remove","path":"/spec/template/spec/containers/0/args/1"' "$BATS_TEST_TMPDIR/patch.args"
  grep -q 'rank3k.io/pool=p1' "$BATS_TEST_TMPDIR/patch.args"
  grep -q 'topology.kubernetes.io/zone=zone-b' "$BATS_TEST_TMPDIR/patch.args"
  grep -q '"replicas":2' "$BATS_TEST_TMPDIR/patch.args"
  grep -q "\"rank3k.io/agent-template\":\"$(template_sum "$(agent_template vc)")\"" "$BATS_TEST_TMPDIR/patch.args"
  # A new pool has no nodes to replace.
  [ "$(cat "$CALLS")" = apply ]
}

@test "pool: refused when the cluster has no k3k agents" {
  stub_agents none
  run apply_pool vc p1
  [ "$status" -ne 0 ]; [[ "$output" == *"k3k agents k3k-vc-agent not found"* ]]
}

@test "pool: a changed zone, label or taint replaces the nodes, before the pool is updated" {
  stub_agents yes 'p1|1||--agents 1 --zone zone-b'
  run apply_pool vc p1 --agents 1 --zone zone-c
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "-n k3k-vc scale statefulset k3k-vc-pool-p1 --replicas=0
vk vc delete nodes -l rank3k.io/pool=p1 --wait=true --timeout=60s
apply" ]
}

@test "pool: a new size or host selector keeps the nodes" {
  stub_agents yes 'p1|1||--agents 1 --zone zone-b --host-selector disk=ssd'
  run apply_pool vc p1 --agents 3 --zone zone-b
  [ "$status" -eq 0 ]; [ "$(cat "$CALLS")" = apply ]
}

@test "pool: --dry-run says that the nodes are replaced, and replaces nothing" {
  stub_agents yes 'p1|1||--agents 1'; DRY_RUN=true
  run apply_pool vc p1 --agents 1 --taint a=b:NoSchedule
  [ "$status" -eq 0 ]; [[ "$output" == *"would stop pool 'p1' and delete its nodes first"* ]]
  absent -qE "scale|delete" "$CALLS"
}

@test "pool: nodes are not deleted while a pod of the pool still runs" {
  stub_agents yes 'p1|1||--agents 1'
  wait_pod_count() { :; }
  eval "stub_$(declare -f hk)"
  hk() { case "$*" in *"get pods"*) echo pod/k3k-vc-pool-p1-0 ;; *) stub_hk "$@" ;; esac; }
  run apply_pool vc p1 --label a=b
  [ "$status" -ne 0 ]; [[ "$output" == *"do not stop"* ]]
  absent -qE "delete|apply" "$CALLS"
}

@test "opts_node: only what nodes register with" {
  [ "$(opts_node "--agents 2 --zone zone-b --label a=b --taint c=d:NoSchedule --host-selector e=f")" = " --zone zone-b --label a=b --taint c=d:NoSchedule" ]
  [ -z "$(opts_node "--agents 2 --host-selector e=f")" ]
}

@test "scale: waits for k3k's agent StatefulSet" {
  stub_agents yes
  run set_agents vc 3
  [ "$status" -eq 0 ]
  grep -q '"spec":{"agents":3}' "$CALLS"
  grep -q "wait --for=jsonpath={.spec.replicas}=3 statefulset/k3k-vc-agent" "$CALLS"
  grep -q "rollout status statefulset/k3k-vc-agent" "$CALLS"
  stub_agents none
  run set_agents vc 3
  [ "$status" -ne 0 ]; [[ "$output" == *"k3k-vc-agent not found"* ]]
}

@test "scale: warns that new agents get no zone when the zones are pools" {
  DRY_RUN=true; CL_ZONE=""; CL_DOWN=""; CL_AGENTS=0
  pool_table() { echo 'a|1||--agents 1 --zone zone-a'; }
  run scale_agents vc 2
  [ "$status" -eq 0 ]; [[ "$output" == *"these agents get no zone"* ]]
  pool_table() { echo 'gpu|1||--agents 1'; }
  run scale_agents vc 2
  [ "$status" -eq 0 ]; [[ "$output" != *"get no zone"* ]]
}

@test "k3k before 1.3 is refused by create, install-k3k and doctor's check" {
  local v
  k3k_too_old v1.2.0
  for v in v1.3.0 v1.10.1 ""; do run k3k_too_old "$v"; [ "$status" -ne 0 ]; done
  run install_k3k 1.2.0
  [ "$status" -ne 0 ]; [[ "$output" == *"needs 1.3.0 or newer"* ]]
  need() { :; }; need_host() { :; }; k3kcli() { echo "k3kcli version v1.2.0"; }
  controller_installed() { :; }; controller_version() { echo v1.2.0; }
  run preflight
  [ "$status" -ne 0 ]; [[ "$output" == *"k3k v1.2.0 is not supported"*"install-k3k latest"* ]]
}

@test "pool: names are DNS labels; cluster + pool at most 36 characters" {
  valid_pool_name zone-a vc-multi
  run valid_pool_name Bad_Name vc-multi;                              [ "$status" -ne 0 ]
  valid_pool_name "$(printf 'a%.0s' {1..28})" vc-multi                # 8 + 28 = 36
  run valid_pool_name "$(printf 'a%.0s' {1..29})" vc-multi;           [ "$status" -ne 0 ]
}

# ---- main (no cluster needed) -----------------------------------------------

@test "main: --version prints the version" {
  run main --version
  [ "$status" -eq 0 ]; [ "$output" = "rank3k $RANK3K_VERSION" ]
}

@test "main: version prints the version" {
  run main version
  [ "$status" -eq 0 ]; [ "$output" = "rank3k $RANK3K_VERSION" ]
}

@test "main: removed aliases up and test show usage" {
  run main up vc-x;   [ "$status" -eq 1 ]; [[ "$output" == *"Usage:"* ]]
  run main test vc-x; [ "$status" -eq 1 ]; [[ "$output" == *"Usage:"* ]]
}

@test "main: --help exits 0, no arguments exits 1" {
  run main --help;  [ "$status" -eq 0 ]; [[ "$output" == *"Usage:"* ]]
  run main;         [ "$status" -eq 1 ]
}

@test "main: --dry-run is refused for commands that cannot preview" {
  run main --dry-run import vc-x
  [ "$status" -ne 0 ]; [[ "$output" == *"not supported for 'import'"* ]]
  run main --dry-run networktest vc-x
  [ "$status" -ne 0 ]; [[ "$output" == *"not supported for 'networktest'"* ]]
}

@test "main: an invalid cluster name is refused" {
  run main create Bad_Name
  [ "$status" -ne 0 ]; [[ "$output" == *"lowercase"* ]]
}

# ---- zones and scale ----------------------------------------------------------

@test "valid_zone: accepts zone names, rejects spaces and quotes" {
  valid_zone eu-west-1a
  run valid_zone 'zone a';  [ "$status" -ne 0 ]
  run valid_zone 'a"b';     [ "$status" -ne 0 ]
}

@test "scale: a negative or non-numeric count is refused" {
  run scale_agents vc-x -1;   [ "$status" -ne 0 ]
  run scale_agents vc-x two;  [ "$status" -ne 0 ]
}

# ---- expose -------------------------------------------------------------------

@test "expose: domain defaults to the domain of RANCHER_HOST" {
  RANCHER_HOST=rancher.my.lab; EXPOSE_DOMAIN=""
  source "$BATS_TEST_DIRNAME/../rank3k.sh"
  [ "$EXPOSE_DOMAIN" = my.lab ]
  RANCHER_HOST=rancher.home.example.org; EXPOSE_DOMAIN=""
  source "$BATS_TEST_DIRNAME/../rank3k.sh"
  [ "$EXPOSE_DOMAIN" = home.example.org ]
}

@test "create: exposes by default, --no-expose turns it off" {
  parse_create_opts
  [ "$EXPOSE" = true ]
  parse_create_opts --no-expose demo=x
  [ "$EXPOSE" = false ]; [ "${REST[*]}" = "demo=x" ]
}

@test "create: an invalid EXPOSE value is refused" {
  EXPOSE=yes
  run parse_create_opts
  [ "$status" -ne 0 ]; [[ "$output" == *"expose must be http, https, both or redirect: 'yes'"* ]]
}

@test "create: --expose takes a choice, and leaves labels and options alone" {
  parse_create_opts --expose redirect demo=x
  [ "$EXPOSE" = redirect ]; [ "${REST[*]}" = "demo=x" ]
  parse_create_opts --expose demo=x
  [ "$EXPOSE" = true ]; [ "${REST[*]}" = "demo=x" ]
  parse_create_opts --expose --no-import
  [ "$EXPOSE" = true ]; [ "$IMPORT" = false ]
  run parse_create_opts --expose tls
  [ "$status" -ne 0 ]; [[ "$output" == *"must be http, https, both or redirect"* ]]
}

# ---- settings validation ---------------------------------------------------------

@test "settings: defaults are valid" {
  validate_settings
}

@test "settings: RANCHER_HOST that would break CoreDNS or Helm is refused" {
  RANCHER_HOST='rancher.my.lab }'
  run validate_settings; [ "$status" -ne 0 ]
  RANCHER_HOST='rancher.my.lab,ingress.tls.source=secret'
  run validate_settings; [ "$status" -ne 0 ]
  RANCHER_HOST='rancher'
  run validate_settings; [ "$status" -ne 0 ]
}

@test "settings: EXPOSE_DOMAIN, FLEET_NS and versions are checked" {
  EXPOSE_DOMAIN='x", "rancher.my.lab'
  run validate_settings; [ "$status" -ne 0 ]
  EXPOSE_DOMAIN=my.lab; FLEET_NS='fleet default'
  run validate_settings; [ "$status" -ne 0 ]
  FLEET_NS=fleet-default; K3K_VERSION='v1.2.0/../../x'
  run validate_settings; [ "$status" -ne 0 ]
  K3K_VERSION=latest
  validate_settings
}

@test "settings: EXTRA_MGMT_ANNOTATIONS cannot inject flags or globs" {
  EXTRA_MGMT_ANNOTATIONS='--context=other a=b'
  run parse_extra_annotations; [ "$status" -ne 0 ]
  EXTRA_MGMT_ANNOTATIONS='*'
  run parse_extra_annotations; [ "$status" -ne 0 ]
  EXTRA_MGMT_ANNOTATIONS='team=lab example.com/owner=me'
  parse_extra_annotations
  [ "${#EXTRA_ANN[@]}" -eq 2 ]
}

@test "labels: Kubernetes label syntax, no flags" {
  valid_label demo=spaceinvaders
  valid_label example.com/team=lab
  run valid_label -n=kube-system;   [ "$status" -ne 0 ]
  run valid_label 'a=b c';          [ "$status" -ne 0 ]
}

@test "ver_cmp: pre-release numbers compare numerically (rc9 < rc10)" {
  [ "$(ver_cmp 1.3.0-rc10 1.3.0-rc9)" = 1 ]
  [ "$(ver_cmp 1.3.0-rc9 1.3.0-rc10)" = -1 ]
  [ "$(ver_cmp 1.3.0-alpha1 1.3.0-rc1)" = -1 ]
}

@test "chart_latest: no lookup when a version is pinned" {
  helm() { echo "helm must not be called" >&2; return 1; }
  [ -z "$(chart_latest https://example.invalid x v1.2.0)" ]
}

# ---- nodes and pods (stubs) ---------------------------------------------------

# Stub: three agent pods. Nodes: pod 0 Ready; pod 1 Ready, but still with the IP of the pod
# it replaced; pod 2 NotReady; a node whose pod is gone (scaled down); and the server.
stub_cluster() {
  hk() { case "$*" in *"get pods"*) echo "k3k-vc-agent-0=10.0.0.1 k3k-vc-agent-1=10.0.0.2 k3k-vc-agent-2=10.0.0.3 ";; esac; }
  vk() {
    case "$*" in
      *"get nodes"*)
        printf '%s\n' \
          "2026-10-01T10:00:00Z k3k-vc-agent-0 10.0.0.1 True" \
          "2026-10-01T10:00:00Z k3k-vc-agent-1 10.0.0.8 True" \
          "2026-10-01T10:00:00Z k3k-vc-agent-2 10.0.0.3 Unknown" \
          "2026-10-01T09:00:00Z k3k-vc-agent-3 10.0.0.9 Unknown" \
          "2026-10-01T08:00:00Z k3k-vc-server-0 10.0.0.5 True" ;;
      *delete*) echo "DELETED ${*: -2:1}" >&2 ;;
    esac
  }
}

@test "prune_nodes: removes only nodes whose pod is gone, never the node of an existing pod" {
  stub_cluster
  run prune_nodes vc "cluster=vc,type=agent" "" "k3k-vc-agent-"
  [ "$(grep -c "removed stale node" <<<"$output")" = 1 ]
  [[ "$output" == *"removed stale node k3k-vc-agent-3"* ]]
}

@test "prune_nodes: removes nothing when the pods cannot be listed" {
  stub_cluster
  hk() { return 1; }
  run prune_nodes vc "cluster=vc,type=agent" "" "k3k-vc-agent-"
  [[ "$output" != *"removed stale node"* ]]
  [[ "$output" == *"cannot list the agent pods"* ]]
}

@test "count_current_ready: a node counts when it is Ready with the IP of its current pod" {
  stub_cluster
  [ "$(count_current_ready vc "cluster=vc,type=agent" "" "k3k-vc-agent-")" = 1 ]
}

@test "opts_zone and zone_from_args read zones" {
  [ "$(opts_zone "--agents 2 --zone zone-b --label hw=gpu")" = zone-b ]
  [ -z "$(opts_zone "--agents 1")" ]
  [ "$(zone_from_args '["--x","--node-label=topology.kubernetes.io/zone=zone-a"]')" = zone-a ]
}

# ---- ownership (stubs) ----------------------------------------------------------

@test "rancher_cluster_state: ours, deleting, absent, foreign and error" {
  hk() { case "$*" in *provisioning*) echo "vc-a|";; esac; }
  [ "$(rancher_cluster_state vc-a)" = ours ]
  hk() { case "$*" in *provisioning*) echo "vc-a|2026-12-24T10:00:00Z";; esac; }
  [ "$(rancher_cluster_state vc-a)" = deleting ]
  hk() { echo 'Error from server (NotFound): clusters.provisioning.cattle.io "vc-a" not found'; return 1; }
  [ "$(rancher_cluster_state vc-a)" = absent ]
  hk() { echo 'error: the server doesn'"'"'t have a resource type "clusters"'; return 1; }
  [ "$(rancher_cluster_state vc-a)" = absent ]
  hk() { echo 'Unable to connect to the server: dial tcp: i/o timeout'; return 1; }
  [ "$(rancher_cluster_state vc-a)" = error ]
  hk() { case "$*" in *provisioning*) echo "|";; *) return 0;; esac; }
  [ "$(rancher_cluster_state vc-a)" = foreign ]
  hk() { case "$*" in *provisioning*) echo "vc-b|";; esac; }
  [ "$(rancher_cluster_state vc-a)" = foreign ]
}

@test "import: refuses while Rancher still removes the cluster, or when it cannot be read" {
  run import_state_check vc-a deleting ""
  [ "$status" -ne 0 ]; [[ "$output" == *"still removing"* ]]
  run import_state_check vc-a error ""
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot read the Rancher cluster"* ]]
  run import_state_check vc-a foreign ""
  [ "$status" -ne 0 ]; [[ "$output" == *"that rank3k did not create"* ]]
  import_state_check vc-a ours ""; import_state_check vc-a absent ""
}

@test "delete: refuses a namespace that has no k3k cluster" {
  hk() { case "$*" in *"get clusters.k3k.io"*) echo "Error from server (NotFound)" >&2; return 1;; *"get ns"*) return 0;; *) return 1;; esac; }
  kk() { echo "k3kcli must not be called" >&2; return 1; }
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"leaves it alone"* ]]
}

# ---- expose ---------------------------------------------------------------------

@test "check_ingress_hosts: warns for hosts outside the cluster's domain" {
  run check_ingress_hosts vc-a "$(printf '%s\n' web.vc-a.my.lab rancher.my.lab app.vc-b.my.lab)"
  [[ "$output" == *"Rancher host name rancher.my.lab"* ]]
  [[ "$output" == *"app.vc-b.my.lab"* ]]
  [[ "$output" != *"web.vc-a.my.lab"* ]]
}

# ---- confirmation before deleting -------------------------------------------------

@test "confirm: --yes / ASSUME_YES=true skips the question" {
  ASSUME_YES=true
  run confirm vc-a "the k3k cluster 'vc-a'"
  [ "$status" -eq 0 ]; [[ "$output" == *"This permanently removes"* ]]; [[ "$output" == *"confirmed with --yes"* ]]
}

@test "confirm: refuses when there is no terminal to ask on" {
  run confirm vc-a "the k3k cluster 'vc-a'" </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"rerun with --yes"* ]]
}

@test "delete: without confirmation nothing is deleted" {
  hk() { case "$*" in *"get clusters.k3k.io"*) return 0;; *provisioning*) echo "vc-a";; *) return 0;; esac; }
  kk() { echo "K3KCLI CALLED" >&2; }
  vc_kubeconfig() { echo /nonexistent; }
  run delete_cluster vc-a </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"the Rancher cluster 'vc-a'"* ]]
  [[ "$output" != *"K3KCLI CALLED"* ]]
  [[ "$output" != *"Removing"* ]]
}

@test "delete: --dry-run lists the plan and never asks" {
  hk() { case "$*" in *"get clusters.k3k.io"*) return 0;; *provisioning*) echo "vc-a";; *) return 0;; esac; }
  vc_kubeconfig() { echo /nonexistent; }
  DRY_RUN=true
  run delete_cluster vc-a </dev/null
  [ "$status" -eq 0 ]; [[ "$output" == *"would delete the k3k cluster 'vc-a'"* ]]; [[ "$output" != *"Type"* ]]
}

# ---- Rancher Desktop diagnosis (stubs) ----------------------------------------------

# Settings as rdctl list-settings prints them; $1 = kubernetes.enabled, $2 = integration
rd_json() {
  cat <<JSON
{
  "version": 19,
  "WSL": {
    "integrations": {
      "Other": true,
      "my-distro": $2
    }
  },
  "kubernetes": {
    "version": "1.36.5",
    "enabled": $1,
    "options": {
      "enabled": true
    }
  }
}
JSON
}

stub_rd() {
  HOST_CONTEXT=rancher-desktop; WSL_DISTRO_NAME=my-distro
  platform() { echo wsl; }
  find_rdctl() { echo fake_rdctl; }
  fake_rdctl() { rd_json true true; }
  context_exists() { return 0; }
}

@test "host_cause: tells why the host cluster does not answer" {
  stub_rd
  [ "$(host_cause)" = starting ]
  context_exists() { return 1; };    [ "$(host_cause)" = no-context ]
  fake_rdctl() { rd_json true false; }; [ "$(host_cause)" = wsl-off ]
  WSL_DISTRO_NAME=not-listed; fake_rdctl() { rd_json true true; }; [ "$(host_cause)" = wsl-off ]
  fake_rdctl() { rd_json false true; }; [ "$(host_cause)" = k8s-off ]
  fake_rdctl() { echo "Error: connection refused"; return 1; }; [ "$(host_cause)" = not-running ]
  find_rdctl() { return 1; };        [ "$(host_cause)" = no-rdctl ]
  HOST_CONTEXT=other;                [ "$(host_cause)" = other-context ]
}

@test "need_host: WSL integration off, no terminal: explains and changes nothing" {
  stub_rd
  hk() { return 1; }
  fake_rdctl() { [[ "$1" == api ]] && echo "PUT CALLED"; rd_json true false; }
  run need_host </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"WSL integration for 'my-distro' is off"* ]]
  [[ "$output" == *"Preferences > WSL > Integrations"* ]]
  [[ "$output" != *"PUT CALLED"* ]]
}

@test "need_host: Rancher Desktop not running says so" {
  stub_rd
  hk() { return 1; }
  fake_rdctl() { return 1; }
  run need_host
  [ "$status" -ne 0 ]; [[ "$output" == *"Rancher Desktop is not running"* ]]
}

# ---- Rancher server-url ---------------------------------------------------------------

@test "import_preflight: refuses when Rancher has no server-url" {
  workstation_reaches_rancher() { return 0; }
  server_url() { echo ""; }
  run import_preflight vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"Rancher has no server URL yet"* ]]
}

# ---- import_cluster labels ----------------------------------------------------

# Import with a stubbed Rancher. $1 = state of the Rancher cluster (absent/ours/foreign),
# $2 = labels JSON of the Fleet cluster, $3/$4 = AgentDeployed/Connected conditions
# (default: neither, as before a first import). hk calls go to $CALLS, manifests to
# $MANIFEST; register_cluster is stubbed and logs "register".
stub_import() {
  CALLS="$BATS_TEST_TMPDIR/calls"; MANIFEST="$BATS_TEST_TMPDIR/manifest"
  STATE="$1"; FLEET_JSON="$2"; DEPLOYED="${3:-}"; CONNECTED="${4:-}"
  touch "$(vc_kubeconfig vc-a)"
  rancher_cluster_state() { echo "$STATE"; }
  workstation_reaches_rancher() { return 0; }
  mgmt_id() { echo c-m-1; }
  disable_ops_id() { :; }
  register_cluster() { echo "register" >>"$CALLS"; }
  agent_log_check() { :; }
  vk() { return 1; }
  sleep() { :; }
  hk() {
    case "$*" in
      *"get clusters.k3k.io"*) return 0 ;;
      *'get clusters.management.cattle.io c-m-1 -o jsonpath={.status.conditions[?(@.type=="AgentDeployed")].status}') echo "$DEPLOYED" ;;
      *'get clusters.management.cattle.io c-m-1 -o jsonpath={.status.conditions[?(@.type=="Connected")].status}') echo "$CONNECTED" ;;
      *"get clusterregistrationtokens"*) echo "https://rancher.my.lab/v3/import/x.yaml|" ;;
      *"get clusters.fleet.cattle.io"*) echo "$FLEET_JSON" ;;
      *"wait --for=condition=Ready"*) return 0 ;;
      *"create -f -"*|*"apply -f -"*) echo "$*" >>"$CALLS"; cat >"$MANIFEST" ;;
      *) echo "$*" >>"$CALLS" ;;
    esac
  }
}

@test "labels_yaml: keys and values are quoted YAML strings" {
  run labels_yaml demo=true n=123 empty= example.com/team=lab
  [ "${lines[0]}" = '    "demo": "true"' ]
  [ "${lines[1]}" = '    "n": "123"' ]
  [ "${lines[2]}" = '    "empty": ""' ]
  [ "${lines[3]}" = '    "example.com/team": "lab"' ]
}

@test "fleet_missing_labels: exact key and value" {
  stub_import ours '{"demo":"spaceinvaders","site":"vc-ab","empty":""}'
  [ -z "$(fleet_missing_labels vc-a demo=spaceinvaders empty=)" ]
  [ "$(fleet_missing_labels vc-a site=vc-a mode=x demo=spaceinvaders)" = "site=vc-a mode=x" ]
}

@test "import: a new cluster gets its labels in the manifest and on the management cluster" {
  stub_import absent '{"demo":"true","site":"vc-a","rank3k.io/k3k-cluster":"vc-a"}'
  run import_cluster vc-a demo=true site=vc-a
  [ "$status" -eq 0 ]
  grep -q '^create -f -' "$CALLS"
  [ "$(grep -c 'apply -f -' "$CALLS" || true)" = 0 ]
  grep -qx '    "rank3k.io/k3k-cluster": "vc-a"' "$MANIFEST"
  grep -qx '    "demo": "true"' "$MANIFEST"
  grep -qx '    "site": "vc-a"' "$MANIFEST"
  grep -qx 'label clusters.management.cattle.io c-m-1 demo=true site=vc-a --overwrite' "$CALLS"
  [[ "$output" == *"labels set: demo=true site=vc-a (on the Fleet cluster too)"* ]]
}

@test "import: rerun without labels changes no labels and does not apply" {
  stub_import ours '{"demo":"x"}' True False
  run import_cluster vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"Using the existing Rancher cluster object"* ]]
  [ ! -e "$MANIFEST" ]
  [ "$(cat "$CALLS")" = register ]   # no create, apply, label or annotate
  [[ "$output" != *"labels set"* ]]
}

@test "import: rerun with labels labels the provisioning and the management cluster" {
  stub_import ours '{"demo":"x"}'
  run import_cluster vc-a demo=x
  [ "$status" -eq 0 ]
  [ ! -e "$MANIFEST" ]
  grep -qx -- '-n fleet-default label clusters.provisioning.cattle.io vc-a demo=x --overwrite' "$CALLS"
  grep -qx 'label clusters.management.cattle.io c-m-1 demo=x --overwrite' "$CALLS"
  [[ "$output" == *"labels set: demo=x"* ]]
}

@test "import: labels that never reach Fleet give a warning naming them, not a failure" {
  stub_import ours '{"demo":"x"}'
  run import_cluster vc-a demo=x site=vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"labels not on clusters.fleet.cattle.io/vc-a after 2 minutes: site=vc-a;"* ]]
  [[ "$output" != *"labels set"* ]]
  grep -q 'annotate clusters.provisioning.cattle.io vc-a rank3k.io/resync=' "$CALLS"
}

@test "import: rerun on a connected cluster leaves its agent alone, but sets the labels" {
  stub_import ours '{"demo":"x"}' True True
  run import_cluster vc-a demo=x
  [ "$status" -eq 0 ]
  [[ "$output" == *"already registered and connected in Rancher; its agent is left as it is"* ]]
  [[ "$output" == *"labels set: demo=x"* ]]
  [ "$(grep -c register "$CALLS" || true)" = 0 ]
  grep -qx 'label clusters.management.cattle.io c-m-1 demo=x --overwrite' "$CALLS"
}

@test "import: after registering a cluster again, Ready must hold for a while" {
  stub_import ours '{}' True False
  stays_connected() { echo "stays_connected" >>"$CALLS"; return 1; }
  agent_log_check() { :; }
  run import_cluster vc-a
  [ "$status" -eq 0 ]
  grep -qx register "$CALLS"; grep -qx stays_connected "$CALLS"
  [[ "$output" == *"not Ready yet"* && "$output" != *"is Ready in Rancher"* ]]
}

@test "import: a first import does not wait for Ready to hold" {
  stub_import absent '{}'
  stays_connected() { echo "stays_connected" >>"$CALLS"; return 1; }
  run import_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"is Ready in Rancher"* ]]
  [ "$(grep -c stays_connected "$CALLS" || true)" = 0 ]
}

# register_cluster with a stubbed download; $1 = AgentDeployed condition, $2 = features
stub_register() {
  CALLS="$BATS_TEST_TMPDIR/calls"; DEPLOYED="$1"; FEATURES="$2"
  rancher_ca() { :; }
  curl() { echo "kind: List"; }
  mgmt_id() { echo c-m-1; }
  mgmt_condition() { [[ "$2" == AgentDeployed ]] && echo "$DEPLOYED"; return 0; }
  hk() { case "$*" in *go-template*) printf '%s' "$FEATURES" ;; esac; }
  vk() { shift; echo "$*" >>"$CALLS"; [[ "$*" != *"apply -f -"* ]] || cat >/dev/null; }
}

@test "register: an agent Rancher deployed before gets its CATTLE_FEATURES back" {
  stub_register True 'fleet=false,multi-cluster-management-agent=true,'
  run register_cluster vc-a "https://rancher.my.lab/v3/import/a.yaml" quick
  [ "$status" -eq 0 ]
  grep -qx -- '-n cattle-system set env deploy/cattle-cluster-agent CATTLE_FEATURES=fleet=false,multi-cluster-management-agent=true' "$CALLS"
  [[ "$output" == *"agent features set again"* ]]
}

@test "register: a first registration leaves the agent to Rancher" {
  stub_register "" 'fleet=false,'
  run register_cluster vc-a "https://rancher.my.lab/v3/import/a.yaml" quick
  [ "$status" -eq 0 ]
  [ "$(grep -c 'set env' "$CALLS" || true)" = 0 ]
}

@test "agent_features: only k=true/false pairs, anything else gives nothing" {
  hk() { printf '%s' "$FEATURES"; }
  FEATURES='a=true,b-c=false,'; [ "$(agent_features c-m-1)" = "a=true,b-c=false" ]
  FEATURES='a=true,b=$(x),';   [ -z "$(agent_features c-m-1)" ]
  FEATURES='';                 [ -z "$(agent_features c-m-1)" ]
}

@test "import: refuses a Rancher cluster that rank3k did not create, and an invalid label" {
  stub_import foreign '{}'
  run import_cluster vc-a demo=x
  [ "$status" -ne 0 ]; [[ "$output" == *"that rank3k did not create"* ]]
  [ ! -e "$CALLS" ]
  stub_import absent '{}'
  run import_cluster vc-a 'demo=a"b'
  [ "$status" -ne 0 ]; [[ "$output" == *"invalid label"* ]]
  [ ! -e "$CALLS" ]
}

@test "set_server_url: sets it only when empty" {
  local calls="$BATS_TEST_TMPDIR/calls"
  hk() { case "$*" in *patch*) echo "$*" >>"$calls";; *jsonpath*) echo "";; *) return 0;; esac; }
  run set_server_url
  grep -q 'https://rancher.my.lab' "$calls"
  rm -f "$calls"
  hk() { case "$*" in *patch*) echo "$*" >>"$calls";; *jsonpath*) echo "https://other";; *) return 0;; esac; }
  run set_server_url
  [ ! -e "$calls" ]; [[ "$output" == *"https://other"* ]]
}

# ---- recover (stubs) ------------------------------------------------------------------

stub_recover() {
  vc_kubeconfig() { echo "$BATS_TEST_TMPDIR/kc"; }; touch "$BATS_TEST_TMPDIR/kc"
  CALLS="$BATS_TEST_TMPDIR/calls"
  settle_agents() { echo "settle $*" >>"$CALLS"; }
  coredns_pods() { echo "1 1"; }
  wait_pool() { echo "pool $*" >>"$CALLS"; }
  vk() { case "$*" in *readyz*) return 0;; *cattle-cluster-agent*) return 1;; *) return 0;; esac; }
  sleep() { :; }
}

@test "recover: shared mode needs nothing" {
  stub_recover
  load_cluster() { CL_MODE=shared; }
  run recover_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"shared mode: nothing to recover"* ]]
  [ ! -e "$CALLS" ]
}

@test "recover: settles the agents and the pools, skips a pool whose zone is down" {
  stub_recover
  load_cluster() { CL_MODE=virtual; CL_AGENTS=2; CL_DOWN=""; CL_ZONE=zone-a; }
  pool_table() { printf '%s\n' "pool-a|1||--agents 1" "pool-b|0|1|--agents 1 --zone zone-b"; }
  run recover_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"skipped pool 'pool-b'"* ]]
  grep -qx "settle vc-a 2" "$CALLS"
  grep -qx "pool vc-a pool-a 1" "$CALLS"
  absent -q "pool-b" "$CALLS"
}

@test "recover: leaves the cluster's own agents alone while their zone is down" {
  stub_recover
  load_cluster() { CL_MODE=virtual; CL_AGENTS=0; CL_DOWN=2; CL_ZONE=zone-a; }
  pool_table() { :; }
  run recover_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"zone zone-a is down"* ]]
  [ ! -e "$CALLS" ]
}

# Recover with a running Rancher agent; $1 = Rancher cluster id (empty: none), $2 = how
# many "wait --for=condition=Ready" calls fail before one succeeds (99: never Ready).
stub_recover_rancher() {
  stub_recover
  load_cluster() { CL_MODE=virtual; CL_AGENTS=0; CL_DOWN=""; }
  pool_table() { :; }
  RID="$1"; FAILS="$2"; echo 0 >"$BATS_TEST_TMPDIR/waits"
  mgmt_id() { echo "$RID"; }
  vk() {
    case "$*" in
      *readyz*) return 0 ;;
      *"get deploy cattle-cluster-agent -o jsonpath={.spec.replicas}"*) echo 1 ;;
      *"get deploy cattle-cluster-agent -o jsonpath={.status.readyReplicas}"*) echo 1 ;;
      *"rollout restart deploy/cattle-cluster-agent"*) echo "agent restart" >>"$CALLS" ;;
      *) return 0 ;;
    esac
  }
  hk() {
    case "$*" in
      *"wait --for=condition=Ready clusters.management.cattle.io/"*)
        local n; n=$(($(cat "$BATS_TEST_TMPDIR/waits") + 1)); echo "$n" >"$BATS_TEST_TMPDIR/waits"
        ((n > FAILS)) ;;
      *) return 0 ;;
    esac
  }
}

@test "recover: says connected only when Rancher shows the cluster Ready" {
  stub_recover_rancher c-m-1 0
  run recover_cluster vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"'vc-a' is connected and Ready in Rancher"* ]]
  [[ "$output" == *"OK: 'vc-a' recovered"* ]]
  [ ! -e "$CALLS" ]
}

@test "recover: restarts the Rancher agent once when Rancher does not show it Ready" {
  stub_recover_rancher c-m-1 1
  run recover_cluster vc-a
  [ "$status" -eq 0 ]
  [ "$(grep -c "agent restart" "$CALLS")" = 1 ]
  [[ "$output" == *"connected and Ready in Rancher"* && "$output" == *"OK: 'vc-a' recovered"* ]]
}

@test "recover: warns instead of OK when the cluster never becomes Ready in Rancher" {
  stub_recover_rancher c-m-1 99
  run recover_cluster vc-a
  [ "$status" -eq 0 ]
  [ "$(grep -c "agent restart" "$CALLS")" = 1 ]
  [[ "$output" == *"Rancher does not show 'vc-a' as Ready"* ]]
  [[ "$output" == *"not connected in Rancher yet"* ]]
  [[ "$output" != *"OK: 'vc-a' recovered"* && "$output" != *"connected and Ready"* ]]
}

@test "recover: without a Rancher cluster object it only checks the agent" {
  stub_recover_rancher "" 0
  run recover_cluster vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"no Rancher cluster named 'vc-a'"* && "$output" == *"OK: 'vc-a' recovered"* ]]
}

@test "recover: --dry-run lists NotReady nodes and changes nothing" {
  stub_recover
  DRY_RUN=true
  load_cluster() { CL_MODE=virtual; CL_AGENTS=2; CL_DOWN=""; }
  node_list() { printf '%s\n' "t2 new-node 10.0.0.2 True" "t1 old-node 10.0.0.1 Unknown"; }
  run recover_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"would remove stale node old-node"* ]]
  [[ "$output" != *"new-node"* ]]
  [ ! -e "$CALLS" ]
}

@test "host_cause: a VM in error or stopped state is not 'starting'" {
  stub_rd
  fake_rdctl() { case "$1" in api) echo '{"vmState":"ERROR","locked":false}';; *) rd_json true true;; esac; }
  [ "$(host_cause)" = vm-error ]
  fake_rdctl() { case "$1" in api) echo '{"vmState":"STOPPED","locked":false}';; *) rd_json true true;; esac; }
  [ "$(host_cause)" = not-running ]
  fake_rdctl() { case "$1" in api) echo '{"vmState":"STARTING","locked":false}';; *) rd_json true true;; esac; }
  [ "$(host_cause)" = starting ]
}

@test "need_host: VM error, no terminal: says to restart and restarts nothing" {
  stub_rd
  hk() { return 1; }
  fake_rdctl() {
    case "$1" in
      api) echo '{"vmState":"ERROR"}' ;;
      shutdown|start) echo "RDCTL $1 CALLED" ;;
      *) rd_json true true ;;
    esac
  }
  run need_host </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"error state"*"wsl --shutdown"* ]]
  [[ "$output" != *"RDCTL"* ]]
}

# ---- merge / unmerge --------------------------------------------------------------

# A kubeconfig as k3kcli writes it: everything named "default"; $1 = cluster name.
# These tests run the real kubectl on files in BATS_TEST_TMPDIR.
fake_k3k_kubeconfig() {
  command -v kubectl >/dev/null || skip "needs kubectl"
  local b; b="$(printf 'not a real cert' | base64)"
  cat >"$(vc_kubeconfig "$1")" <<YAML
apiVersion: v1
kind: Config
clusters:
- cluster:
    certificate-authority-data: $b
    server: https://127.0.0.1:31000
  name: default
contexts:
- context:
    cluster: default
    user: default
  name: default
current-context: default
users:
- name: default
  user:
    client-certificate-data: $b
    client-key-data: $b
YAML
}

@test "create: --merge adds the cluster to ~/.kube/config, an invalid MERGE is refused" {
  parse_create_opts --merge; [ "$MERGE" = true ]
  MERGE=maybe; run parse_create_opts; [ "$status" -ne 0 ]
}

@test "merge: adds k3k-<name> with its own cluster and user, keeps the current context" {
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-context host >/dev/null
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" use-context host >/dev/null
  fake_k3k_kubeconfig vc-a
  merge_cluster vc-a
  is_merged vc-a
  [ "$(merged_server vc-a)" = https://127.0.0.1:31000 ]
  [ "$(kcfg current-context)" = host ]
  [ "$(kcfg view --raw -o jsonpath='{.users[?(@.name=="k3k-vc-a")].user.client-key-data}' | base64 --decode)" = "not a real cert" ]
  merge_cluster vc-a   # again: updates in place
}

@test "merge: never overwrites an entry rank3k did not add" {
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-cluster k3k-vc-a --server=https://mine >/dev/null
  fake_k3k_kubeconfig vc-a
  run merge_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"did not add"* ]]
  [ "$(merged_server vc-a)" = https://mine ]
}

@test "merge: --dry-run changes nothing" {
  fake_k3k_kubeconfig vc-a
  DRY_RUN=true
  run merge_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"would add context k3k-vc-a"* ]]
  [ ! -f "$MAIN_KUBECONFIG" ]
}

@test "unmerge: removes only what rank3k merged and leaves no dangling current context" {
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-context k3k-mine --cluster=other --user=other >/dev/null
  fake_k3k_kubeconfig vc-a
  merge_cluster vc-a
  kcfg use-context k3k-vc-a >/dev/null
  HOST_CONTEXT=k3k-mine
  unmerge_all
  run is_merged vc-a; [ "$status" -ne 0 ]
  [ "$(kcfg_names contexts)" = k3k-mine ]
  [ -z "$(kcfg_names clusters)" ]
  [ "$(kcfg current-context)" = k3k-mine ]
}

@test "delete: --dry-run lists a merged context" {
  hk() { case "$*" in *"get clusters.k3k.io"*) return 0;; *provisioning*) echo "vc-a";; *) return 0;; esac; }
  fake_k3k_kubeconfig vc-a
  merge_cluster vc-a
  DRY_RUN=true
  run delete_cluster vc-a </dev/null
  [ "$status" -eq 0 ]; [[ "$output" == *"would delete context k3k-vc-a in ~/.kube/config"* ]]
}

# ---- doctor --perf ----------------------------------------------------------

@test "perf_disk_verdict: etcd limits at 10 ms and 100 ms" {
  [ "$(perf_disk_verdict 2700)" = ok ]
  [ "$(perf_disk_verdict 9999)" = ok ]
  [ "$(perf_disk_verdict 10000)" = slow ]
  [ "$(perf_disk_verdict 99999)" = slow ]
  [ "$(perf_disk_verdict 1300000)" = bad ]
}

@test "perf_us: microseconds, milliseconds and seconds" {
  [ "$(perf_us 850)" = "850 us" ]
  [ "$(perf_us 2700)" = "2.7 ms" ]
  [ "$(perf_us 1300000)" = "1.3 s" ]
}

@test "doctor settings: DOCTOR_PERF and PERF_SECONDS are validated" {
  DOCTOR_PERF=yes; run validate_settings; [ "$status" -ne 0 ]
  DOCTOR_PERF=false; PERF_SECONDS=0; run validate_settings; [ "$status" -ne 0 ]
  PERF_SECONDS=121; run validate_settings; [ "$status" -ne 0 ]
  PERF_SECONDS=10; run validate_settings; [ "$status" -eq 0 ]
}

@test "doctor --perf: --dry-run starts no test pod" {
  hk() { echo "hk $*" >>"$BATS_TEST_TMPDIR/hk.log"; return 0; }
  DRY_RUN=true
  run doctor_perf
  [ "$status" -eq 0 ]
  [[ "$output" == *"would start test pod rank3k-perf"* ]]
  absent -qE 'hk (apply|delete|run)' "$BATS_TEST_TMPDIR/hk.log"
}

# ---- registration URL -------------------------------------------------------

@test "valid_registration_url: a Rancher import URL passes" {
  valid_registration_url "https://rancher.my.lab/v3/import/abc123_c-m-x7k2.yaml"
  valid_registration_url "https://rancher.my.lab:8443/v3/import/abc.yaml?x=1&y=2"
}

@test "valid_registration_url: refuses http, other hosts and characters that change curl's config" {
  run valid_registration_url "http://rancher.my.lab/v3/import/a.yaml";  [ "$status" -ne 0 ]
  run valid_registration_url "https://evil.example/v3/import/a.yaml";   [ "$status" -ne 0 ]
  run valid_registration_url "https://rancher.my.lab.evil.example/a";   [ "$status" -ne 0 ]
  run valid_registration_url 'https://rancher.my.lab/a"'$'\n''output = "/tmp/x'; [ "$status" -ne 0 ]
  run valid_registration_url 'https://rancher.my.lab/a\b';              [ "$status" -ne 0 ]
  run valid_registration_url 'https://rancher.my.lab/a b';              [ "$status" -ne 0 ]
}

@test "register: downloads with Rancher's CA, never --insecure" {
  hk() { case "$*" in *cacerts*) echo "-----BEGIN CERTIFICATE-----";; esac; }
  vk() { return 0; }
  curl() { echo "$*" >"$BATS_TEST_TMPDIR/curl.args"; cat >/dev/null; echo "kind: List"; }
  register_cluster vc-a "https://rancher.my.lab/v3/import/a.yaml" quick
  grep -q -- '--cacert' "$BATS_TEST_TMPDIR/curl.args"
  absent -qE -- '--insecure|(^| )-k( |$)' "$BATS_TEST_TMPDIR/curl.args"
}

# ---- install-cli ------------------------------------------------------------

# curl that serves a fake k3kcli; checksums fail to download.
stub_cli_download() {
  K3K_VERSION=v1.3.0; INSTALL_DIR="$BATS_TEST_TMPDIR/bin"
  curl() {
    local out="" a
    for a in "$@"; do [[ "$prev" == -o ]] && out="$a"; prev="$a"; done
    if [[ -n "$out" ]]; then printf '#!/bin/sh\necho "k3kcli version v1.3.0"\n' >"$out"; return 0; fi
    return 22
  }
}

@test "install-cli: refuses a k3kcli without a published checksum" {
  stub_cli_download
  run install_cli
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot be verified"* ]]
  [ ! -e "$INSTALL_DIR/k3kcli" ]
}

@test "install-cli: K3KCLI_UNVERIFIED=true installs it anyway, with a warning" {
  stub_cli_download
  K3KCLI_UNVERIFIED=true
  run install_cli
  [ "$status" -eq 0 ]; [[ "$output" == *"unverified"* ]]
  [ -x "$INSTALL_DIR/k3kcli" ]
}

@test "install-cli: warns when another k3kcli comes first in PATH, and says where" {
  stub_cli_download
  K3KCLI_UNVERIFIED=true
  mkdir -p "$BATS_TEST_TMPDIR/old"
  printf '#!/bin/sh\necho "k3kcli version v1.1.0"\n' >"$BATS_TEST_TMPDIR/old/k3kcli"
  chmod +x "$BATS_TEST_TMPDIR/old/k3kcli"
  PATH="$BATS_TEST_TMPDIR/old:$INSTALL_DIR:$PATH"
  run install_cli
  [ "$status" -eq 0 ]
  [[ "$output" == *"runs $BATS_TEST_TMPDIR/old/k3kcli (k3kcli version v1.1.0)"* ]]
  [[ "$output" != *"rm "* ]]
}

@test "install-cli: no PATH warning when the installed k3kcli comes first" {
  stub_cli_download
  K3KCLI_UNVERIFIED=true
  PATH="$INSTALL_DIR:$PATH"
  run install_cli
  [ "$status" -eq 0 ]; [[ "$output" != *"comes before"* ]]
}

# ---- rdctl on WSL -----------------------------------------------------------

@test "find_rdctl (WSL): uses this Windows user's install, never another user's" {
  platform() { echo wsl; }
  RD_WIN_MACHINE_DIR="$BATS_TEST_TMPDIR/none"
  mkdir -p "$BATS_TEST_TMPDIR/Users/other/AppData/Local/Programs/Rancher Desktop/resources/resources/win32/bin"
  touch "$BATS_TEST_TMPDIR/Users/other/AppData/Local/Programs/Rancher Desktop/$RD_WIN_RDCTL"
  chmod +x "$BATS_TEST_TMPDIR/Users/other/AppData/Local/Programs/Rancher Desktop/$RD_WIN_RDCTL"
  win_localappdata() { echo "$BATS_TEST_TMPDIR/Users/me/AppData/Local"; }
  run find_rdctl; [ "$status" -ne 0 ]
  mkdir -p "$BATS_TEST_TMPDIR/Users/me/AppData/Local/Programs/Rancher Desktop/resources/resources/win32/bin"
  touch "$BATS_TEST_TMPDIR/Users/me/AppData/Local/Programs/Rancher Desktop/$RD_WIN_RDCTL"
  chmod +x "$BATS_TEST_TMPDIR/Users/me/AppData/Local/Programs/Rancher Desktop/$RD_WIN_RDCTL"
  [ "$(find_rdctl)" = "$BATS_TEST_TMPDIR/Users/me/AppData/Local/Programs/Rancher Desktop/$RD_WIN_RDCTL" ]
}

# ---- kubeconfig backup ------------------------------------------------------

@test "merge: the backup of ~/.kube/config is removed after a successful run, kept after a failure" {
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-context host >/dev/null
  fake_k3k_kubeconfig vc-a
  merge_cluster vc-a
  [ -f "$MAIN_KUBECONFIG.rank3k.bak" ]
  drop_kubeconfig_backup 0
  [ ! -f "$MAIN_KUBECONFIG.rank3k.bak" ]
  KCFG_BACKUP=""; merge_cluster vc-a
  run drop_kubeconfig_backup 1
  [ -f "$MAIN_KUBECONFIG.rank3k.bak" ]; [[ "$output" == *"holds credentials"* ]]
}

# ---- k3k_clusters -----------------------------------------------------------

@test "k3k_clusters: only clusters in rank3k's layout, with or without extra fields" {
  hk() { printf '%s\n' 'k3k-vc-a|vc-a|virtual|x' 'other-ns|vc-b|shared|y' 'k3k-vc-c|vc-c|shared|'; }
  [ "$(k3k_clusters | tr '\n' ' ')" = "vc-a vc-c " ]
  [ "$(k3k_clusters '{.spec.mode}' | tr '\n' ' ')" = "vc-a|virtual|x vc-c|shared| " ]
}

@test "k3k_clusters: fails when the clusters cannot be listed" {
  hk() { return 1; }
  run k3k_clusters
  [ "$status" -ne 0 ]
}

@test "recover and merge without a name: skip clusters without a kubeconfig" {
  hk() { printf '%s\n' 'k3k-vc-a|vc-a|' 'other|vc-b|'; }
  vc_kubeconfig() { echo "$BATS_TEST_TMPDIR/none-$1"; }
  recover_cluster() { echo "RECOVER $1"; }
  merge_cluster() { echo "MERGE $1"; }
  run recover_all
  [[ "$output" == *"skipped 'vc-a': no kubeconfig"* ]]; [[ "$output" != *RECOVER* ]]; [[ "$output" != *vc-b* ]]
  run merge_all
  [[ "$output" == *"skipped 'vc-a': no kubeconfig"* ]]; [[ "$output" != *MERGE* ]]
}

# ---- status -----------------------------------------------------------------

@test "zone_summary: adds up agents per zone, marks down zones, '-' without zones" {
  [ "$(printf '%s\n' 'zone-a|1|' 'zone-b|2|2' '|1|' 'zone-a|2|' | zone_summary)" = "zone-a(3),zone-b(2,DOWN)" ]
  [ "$(printf '%s\n' '|1|' | zone_summary)" = "-" ]
  [ "$(printf '' | zone_summary)" = "-" ]
}

@test "status_table: aligns the columns" {
  run status_table <<<"$(printf 'A\tBB\tC\nlonger\tx\ty')"
  [ "${lines[0]}" = "    A       BB  C" ]
  [ "${lines[1]}" = "    longer  x   y" ]
}

# A virtual cluster vc-a (own agents in zone-a, pool zone-b down, a pool without zone; imported,
# exposed) and a shared cluster vc-b (exposed, merged); vc-c is not in rank3k's layout.
stub_status() {
  need() { :; }; need_host() { :; }
  vc_kubeconfig() { echo "$BATS_TEST_TMPDIR/kc-$1"; }
  touch "$BATS_TEST_TMPDIR/kc-vc-a" "$BATS_TEST_TMPDIR/kc-vc-b"
  # name|mode|zone-down|phase|ingress sync|agents|agentArgs, after the namespace
  CLUSTERS='k3k-vc-a|vc-a|virtual||Ready||1|1|["--node-label=topology.kubernetes.io/zone=zone-a"]
k3k-vc-b|vc-b|shared||Ready|true||1|
other|vc-c|shared||Ready|||1|'
  POOLS='k3k-vc-a|zone-b|0|2|--agents 2 --zone zone-b
k3k-vc-a|gpu|1||--agents 1 --label hw=gpu'
  PROV='vc-a|vc-a|c-m-1'; TEMPLATES='k3k-vc-a|{"a":"1|2"}'
  hk() {
    case "$*" in
      *"get clusters.k3k.io -A"*)        echo "$CLUSTERS" ;;
      *"get statefulset -A -l rank3k.io/pool"*) echo "$POOLS" ;;
      *"get statefulset -A -l type=agent"*) echo "$TEMPLATES" ;;
      *"get ingress -A"*)                echo k3k-vc-a ;;
      *"deploy rancher -o name"*)        echo deployment.apps/rancher ;;
      *"deploy rancher -o jsonpath"*)    echo rancher/rancher:v2.15.2 ;;
      *provisioning*)                    echo "$PROV" ;;
      *clusters.management*)             echo "c-m-1|True" ;;
      *"get nodes --no-headers"*)        echo "node1 Ready control-plane 1d v1.35.9+k3s1" ;;
      *"$K3K_NAMESPACE get deploy"*)     echo rancher/k3k:v1.3.0 ;;
    esac
  }
  # vc-a: one NotReady node (its zone-b is down); vc-b: one Ready node
  vk() {
    echo "$*" >>"$BATS_TEST_TMPDIR/vk.log"
    case "$1" in vc-a) printf 'True\nTrue\nFalse\n' ;; vc-b) echo True ;; *) return 1 ;; esac
  }
  kcfg() { echo "k3k-vc-b|k3k-vc-b|k3k-vc-b"; }
}

@test "status: one row per cluster, with state, API, nodes, zones, Rancher, expose, merge" {
  stub_status
  run main status
  [ "$status" -eq 0 ]
  local out; out="$(tr -s ' ' <<<"$output")"
  [[ "$out" == *" CLUSTER MODE STATE API NODES ZONES RANCHER EXPOSED MERGED"* ]]
  [[ "$out" == *" vc-a virtual Ready up 2/3 zone-a(1),zone-b(2,DOWN) ready yes no"* ]]
  [[ "$out" == *" vc-b shared Ready up 1/1 - no yes yes"* ]]
  [[ "$out" != *vc-c* ]]
  [[ "$out" == *"k3k: v1.3.0"* ]]; [[ "$out" == *"Rancher: v2.15.2 at https://rancher.my.lab"* ]]
  # NotReady nodes in a cluster with a zone down are expected: no hint
  [[ "$output" != *WARN* ]]
}

@test "status: each cluster's API is asked with a timeout" {
  stub_status
  STATUS_TIMEOUT=3
  run main status
  [ "$status" -eq 0 ]
  grep -q -- '--request-timeout=3s' "$BATS_TEST_TMPDIR/vk.log"
}

@test "status: NotReady nodes without a zone down suggest recover" {
  stub_status
  POOLS=''
  run main status
  [ "$status" -eq 0 ]
  [[ "$output" == *"'vc-a' has 1 NotReady node(s)"*"recover vc-a"*"see which nodes with '"*"status vc-a'"* ]]
  # status <name> already lists the nodes
  load_cluster() { CL_MODE=virtual; }
  list_pools() { :; }
  run main status vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"recover vc-a"* ]]; [[ "$output" != *"see which nodes"* ]]
}

@test "status: API down, missing kubeconfig, Rancher not connected and foreign" {
  stub_status
  CLUSTERS='k3k-vc-a|vc-a|virtual||Ready||1|1|
k3k-vc-b|vc-b|shared||Provisioning|||3|
k3k-vc-e|vc-e|shared||Provisioning|||3|
k3k-vc-f|vc-f|shared||Ready|||1|
k3k-vc-d|vc-d|shared||Failed|||1|'
  PROV='vc-a|vc-a|c-m-2
vc-b|other|c-m-3'
  touch "$BATS_TEST_TMPDIR/kc-vc-f"
  vk() { return 1; }
  run main status
  [ "$status" -eq 0 ]
  local out; out="$(tr -s ' ' <<<"$output")"
  [[ "$out" == *" vc-a virtual Ready down ? zone-b(2,DOWN) not-ready yes no"* ]]
  [[ "$out" == *" vc-b shared Provisioning down ? - foreign no yes"* ]]
  [[ "$out" == *" vc-d shared Failed no-kubeconfig ? - no no no"* ]]
  [[ "$output" == *"the API of 'vc-a' does not answer"*"recover vc-a"* ]]
  # Only without a kubeconfig: k3k also reports Provisioning when servers lost each other.
  [[ "$output" == *"'vc-e' is still being created (k3k phase Provisioning)"* ]]
  [[ "$output" != *"'vc-b' is still being created"* ]]
  [[ "$output" == *"the API of 'vc-b' does not answer; with 3 servers"*"recover vc-b'"* ]]
  [[ "$output" == *"the API of 'vc-f' does not answer"* ]]; [[ "$output" != *"recover vc-f"* ]]
  [[ "$output" == *"Rancher has a cluster 'vc-b' that rank3k did not create"* ]]
  [[ "$output" == *"'vc-d' has no kubeconfig"*"k3kcli kubeconfig generate -n k3k-vc-d --out '$(vc_kubeconfig vc-d)' vc-d"* ]]
  [[ "$output" == *"k3k reports 'vc-d' as Failed"* ]]
  # The agent hint only makes sense when the API answers.
  [[ "$output" != *"agent in 'vc-a' is not connected"* ]]
}

@test "status: names pools built from an older agent template" {
  stub_status
  local sum; sum="$(template_sum '{"a":"1|2"}')"
  POOLS="k3k-vc-a|a|1||--agents 1 --zone zone-a|$sum
k3k-vc-a|b|1||--agents 1 --zone zone-b|1-1
k3k-vc-a|c|1||--agents 1 --zone zone-c|2-2
k3k-vc-a|own|1||--agents 1|"
  run main status
  [ "$status" -eq 0 ]
  [[ "$output" == *"not its pools: b, c; run"*"refresh-pools vc-a"* ]]
}

@test "status: Rancher not connected suggests recover only where it helps" {
  stub_status
  CLUSTERS='k3k-vc-a|vc-a|virtual||Ready||1|1|
k3k-vc-b|vc-b|shared||Ready|||1|'
  PROV='vc-a|vc-a|c-m-2
vc-b|vc-b|c-m-3'
  run main status
  [ "$status" -eq 0 ]
  [[ "$output" == *"agent in 'vc-a' is not connected"*"recover vc-a'"* ]]
  [[ "$output" == *"agent in 'vc-b' is not connected"*"networktest vc-b'"* ]]; [[ "$output" != *"recover vc-b"* ]]
}

@test "status: without Rancher the column shows '-'" {
  stub_status
  rancher_installed() { return 1; }
  run main status
  [ "$status" -eq 0 ]
  [[ "$(tr -s ' ' <<<"$output")" == *" vc-b shared Ready up 1/1 - - yes yes"* ]]
  [[ "$output" == *"Rancher:  not installed"* ]]
}

@test "status: no clusters, and a host without k3k" {
  stub_status
  CLUSTERS=''
  run main status
  [ "$status" -eq 0 ]; [[ "$output" == *"no k3k clusters yet"* ]]
  hk() { return 1; }
  run main status
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot list the k3k clusters"* ]]
}

@test "status <name>: the row, where to find the cluster, and its nodes" {
  stub_status
  run main status vc-b
  [ "$status" -eq 0 ]
  [[ "$(tr -s ' ' <<<"$output")" == *" vc-b shared Ready up 1/1 - no yes yes"* ]]
  [[ "$output" != *"vc-a"* ]]
  [[ "$output" == *"kubeconfig: $BATS_TEST_TMPDIR/kc-vc-b"* ]]
  [[ "$output" == *"context:    k3k-vc-b in ~/.kube/config"* ]]
  [[ "$output" == *"Rancher:    not imported"* ]]
  [[ "$output" == *"apps:       http://<app>.vc-b.my.lab"* ]]
  [[ "$output" == *"Nodes in 'vc-b'"* ]]
}

@test "status <name>: a virtual cluster lists its pools; unknown names are refused" {
  stub_status
  load_cluster() { CL_MODE=virtual; }
  list_pools() { echo "POOLS OF $1"; }
  run main status vc-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"Rancher:    https://rancher.my.lab/dashboard/c/c-m-1/explorer (ready)"* ]]
  [[ "$output" == *"POOLS OF vc-a"* ]]
  run main status vc-x
  [ "$status" -ne 0 ]; [[ "$output" == *"no k3k cluster 'vc-x'"* ]]
}

@test "status: list is an alias; --dry-run changes nothing and still shows the overview" {
  stub_status
  run main list
  [ "$status" -eq 0 ]; [[ "$output" == *"CLUSTER"* ]]
  run main --dry-run status
  [ "$status" -eq 0 ]; [[ "$output" == *"CLUSTER"* ]]
}

@test "status settings: STATUS_TIMEOUT is validated" {
  STATUS_TIMEOUT=0;  run validate_settings; [ "$status" -ne 0 ]
  STATUS_TIMEOUT=61; run validate_settings; [ "$status" -ne 0 ]
  STATUS_TIMEOUT=5s; run validate_settings; [ "$status" -ne 0 ]
  STATUS_TIMEOUT=5;  validate_settings
}

# ---- audit 2026-12: validation, Rancher state, DNS, pools, merge, arguments --------

@test "settings: versions need three parts, numbers no leading zeros" {
  run valid_version v2.16 RANCHER_VERSION;   [ "$status" -ne 0 ]
  valid_version v2.16.0 RANCHER_VERSION; valid_version 1.3.0-rc1 K3K_VERSION; valid_version latest X
  POLICY_SETTLE_SECONDS=08
  run validate_settings; [ "$status" -ne 0 ]; [[ "$output" == *POLICY_SETTLE_SECONDS* ]]
}

@test "controller_version: a digest-pinned image gives the tag; anything else nothing" {
  hk() { echo "rancher/k3k:v1.3.0@sha256:0123abcd"; }
  [ "$(controller_version)" = v1.3.0 ]
  hk() { echo "rancher/k3k:main"; }
  [ -z "$(controller_version)" ]
}

@test "traefik_ip: only an IP address" {
  hk() { echo "10.43.12.7"; }; [ "$(traefik_ip)" = 10.43.12.7 ]
  hk() { echo "None"; };       run traefik_ip; [ "$status" -ne 0 ]
  hk() { return 1; };          run traefik_ip; [ "$status" -ne 0 ]
}

# coredns-custom stub: $1 = current rancher.server value ("" = no ConfigMap); calls to $CALLS
stub_coredns() {
  CALLS="$BATS_TEST_TMPDIR/calls"; CUR="$1"
  hk() {
    case "$*" in
      *"get configmap coredns -o"*) echo "import /etc/coredns/custom/*.server" ;;
      *"get configmap coredns-custom -o name"*) [[ -n "$CUR" ]] ;;
      *"get configmap coredns-custom -o jsonpath"*) printf '%s' "$CUR" ;;
      *) echo "$*" >>"$CALLS" ;;
    esac
  }
}

@test "apply_coredns_entry: patches only its own key, restarts only on a change" {
  stub_coredns "old"
  run apply_coredns_entry hk 10.43.0.5
  [ "$status" -eq 0 ]
  grep -q 'patch configmap coredns-custom --type merge' "$CALLS"
  [ "$(grep -c 'apply' "$CALLS" || true)" = 0 ]
  grep -q 'rollout restart deployment coredns' "$CALLS"
  # the patch is valid JSON with the entry as one string
  sed -n 's/.*-p //p' "$CALLS" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert "10.43.0.5 rancher.my.lab" in d["data"]["rancher.server"]'
}

@test "apply_coredns_entry: unchanged entry, no restart; no ConfigMap, create it" {
  RANCHER_HOST=rancher.my.lab
  stub_coredns "$(printf 'rancher.my.lab:53 {\n  errors\n  hosts {\n    10.43.0.5 rancher.my.lab\n  }\n}')"
  run apply_coredns_entry hk 10.43.0.5
  [ "$status" -eq 0 ]; [[ "$output" == *unchanged* ]]; [ ! -e "$CALLS" ]
  stub_coredns ""
  run apply_coredns_entry hk 10.43.0.5
  grep -q 'create configmap coredns-custom' "$CALLS"
}

@test "apply_coredns_entry: refuses an empty or odd IP" {
  stub_coredns "old"
  run apply_coredns_entry hk ""
  [ "$status" -ne 0 ]; [ ! -e "$CALLS" ]
  run apply_coredns_entry hk "1.2.3.4 evil"
  [ "$status" -ne 0 ]; [ ! -e "$CALLS" ]
}

@test "nslookup_has: the answer counts, the DNS server address does not" {
  nx=$'Server:\t\t10.43.5.17\nAddress:\t10.43.5.17:53\n\n** server can\'t find rancher.my.lab: NXDOMAIN'
  run nslookup_has 10.43.5.1 "$nx"; [ "$status" -ne 0 ]
  ok=$'Server:\t\t10.43.0.10\nAddress:\t10.43.0.10:53\n\nName:\trancher.my.lab\nAddress: 10.43.5.1'
  nslookup_has 10.43.5.1 "$ok"
}

@test "import: the rank3k ownership label cannot be passed as a label" {
  run valid_rancher_label rank3k.io/k3k-cluster=vc-b
  [ "$status" -ne 0 ]; [[ "$output" == *"set by rank3k"* ]]
  valid_rancher_label demo=x
}

@test "import_preflight: refuses a server URL on another host" {
  workstation_reaches_rancher() { return 0; }
  server_url() { echo "https://localhost:8443"; }
  rancher_cluster_state() { echo absent; }
  run import_preflight vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"server URL is https://localhost:8443"* ]]
  server_url() { echo "https://rancher.my.lab"; }
  import_preflight vc-a
}

@test "disable-ops: refuses a Rancher cluster that rank3k did not create" {
  rancher_cluster_state() { echo foreign; }
  hk() { echo "hk must not be called" >&2; return 1; }
  run disable_ops prod
  [ "$status" -ne 0 ]; [[ "$output" == *"did not create"* ]]
}

@test "agent_log_check: a log that cannot be read is a warning, not OK" {
  vk() { echo 'Error from server (NotFound): deployments.apps "cattle-cluster-agent" not found'; return 1; }
  run agent_log_check vc-a 60s
  [[ "$output" == *"cannot read the Rancher agent's log"* && "$output" != *OK* ]]
}

@test "load_cluster: a stray '|' in the zone-down annotation is refused" {
  hk() { echo 'virtual|1|2|3|x|bad|uid|[]'; }
  run load_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"unexpected fields"* ]]
  hk() { echo 'virtual|1|2||0f1e2d3c-aaaa-bbbb-cccc-1234567890ab|["--node-label=topology.kubernetes.io/zone=zone-a"]'; }
  load_cluster vc-a; [ "$CL_ZONE" = zone-a ]
}

@test "refresh-pools: a pool without its options annotation is skipped, not shrunk" {
  pool_table() { echo "gpu|3||"; }
  apply_pool() { echo "APPLY $*"; }
  run refresh_pools vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"skipped pool 'gpu'"* && "$output" != *APPLY* ]]
}

@test "zone-down: stops when the pools cannot be listed" {
  CL_ZONE=zone-a; CL_DOWN=""; CL_AGENTS=1
  hk() { return 1; }
  set_agents() { echo "SET_AGENTS" ; }
  run zone_down vc-a zone-a
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot list the pools"* ]]
  [[ "$output" != *SET_AGENTS* && "$output" != *"zone 'zone-a' is down"* ]]
}

@test "scale: no leading zeros, and at most MAX_AGENTS" {
  CL_DOWN=""; CL_AGENTS=1
  run scale_agents vc-a 05;  [ "$status" -ne 0 ]
  run scale_agents vc-a 300; [ "$status" -ne 0 ]
  run parse_pool_opts --agents 21; [ "$status" -ne 0 ]
}

@test "recover and merge without a name: one failing cluster does not stop the others" {
  hk() { printf '%s\n' 'k3k-vc-a|vc-a|' 'k3k-vc-b|vc-b|'; }
  vc_kubeconfig() { touch "$BATS_TEST_TMPDIR/kc-$1"; echo "$BATS_TEST_TMPDIR/kc-$1"; }
  run_for_cluster() { echo "RUN $*"; [[ "$2" != vc-a ]]; }
  run recover_all
  [ "$status" -ne 0 ]
  [[ "$output" == *"RUN recover vc-a"* && "$output" == *"RUN recover vc-b"* ]]
  [[ "$output" == *"recover failed for: vc-a"* ]]
}

@test "run_for_cluster: passes --dry-run and --yes to the run for one cluster" {
  BASH=echo; DRY_RUN=true; ASSUME_YES=true
  [ "$(run_for_cluster recover vc-a)" = "$RANK3K_SCRIPT --dry-run --yes recover vc-a" ]
  [[ "$RANK3K_SCRIPT" == /*/rank3k.sh ]]
}

@test "check_ingress_hosts: a rule without a host or a default backend is a warning" {
  run check_ingress_hosts vc-a "$(printf '%s\n' web.vc-a.my.lab -)"
  [[ "$output" == *"rule without a host"* ]]
}

@test "delete: refuses when another k3k cluster lives in the namespace" {
  hk() {
    case "$*" in
      *"get clusters.k3k.io vc-a"*) return 0 ;;
      *"get clusters.k3k.io -o jsonpath"*) printf '%s\n' vc-a extra ;;
      *) return 1 ;;
    esac
  }
  kk() { echo "k3kcli must not be called" >&2; return 1; }
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"also holds k3k cluster(s) extra"* ]]
}

@test "delete: stops when the Rancher cluster cannot be read" {
  hk() { case "$*" in *"get clusters.k3k.io vc-a"*) return 0 ;; *"get clusters.k3k.io -o"*) echo vc-a ;; *) return 1 ;; esac; }
  rancher_cluster_state() { echo error; }
  kk() { echo "k3kcli must not be called" >&2; return 1; }
  run delete_cluster vc-a --yes
  [ "$status" -ne 0 ]; [[ "$output" == *"cannot read the Rancher cluster"* ]]
}

@test "backup: a backup kept by an earlier failed run is not overwritten" {
  echo "first" >"$MAIN_KUBECONFIG"
  echo "kept" >"$MAIN_KUBECONFIG.rank3k.bak"
  KCFG_BACKUP=""; backup_main_kubeconfig
  [ "$(cat "$MAIN_KUBECONFIG.rank3k.bak")" = kept ]
  [[ "$KCFG_BACKUP" == "$MAIN_KUBECONFIG".rank3k.*.bak ]]; [ "$(cat "$KCFG_BACKUP")" = first ]
}

@test "unmerge: removes the context last, and says so when no context could be set" {
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-cluster k3k-vc-a --server=https://x >/dev/null
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-credentials k3k-vc-a --token=t >/dev/null
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" set-context k3k-vc-a --cluster=k3k-vc-a --user=k3k-vc-a >/dev/null
  kubectl config --kubeconfig "$MAIN_KUBECONFIG" use-context k3k-vc-a >/dev/null
  HOST_CONTEXT=no-such-context
  run unmerge_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"no current context is set now"* ]]
  [ -z "$(kcfg_names contexts)$(kcfg_names clusters)$(kcfg_names users)" ]
}

@test "main: extra arguments, options before the name and command typos" {
  need_host() { :; }
  run main status a b;            [ "$status" -ne 0 ]; [[ "$output" == *"too many arguments"* ]]
  run main install-cli foo;       [ "$status" -ne 0 ]; [[ "$output" == *"takes no arguments"* ]]
  run main delete vc-a extra;     [ "$status" -ne 0 ]; [[ "$output" == *"takes only a cluster name"* ]]
  run main scale vc-a 3 4;        [ "$status" -ne 0 ]; [[ "$output" == *"too many arguments"* ]]
  run main create --agents 2 vc;  [ "$status" -ne 0 ]; [[ "$output" == *"put the cluster name first"* ]]
  run main craete Foo;            [ "$status" -ne 0 ]; [[ "$output" != *"name must be"* ]]
}

@test "create: labels are checked also with --no-import" {
  stub_create
  run main --dry-run create vc-a --no-import -x
  [ "$status" -ne 0 ]; [[ "$output" == *"invalid label"* ]]
}

@test "import: stops before touching DNS when the Traefik IP cannot be read" {
  need_host() { :; }; need() { :; }
  vc_kubeconfig() { touch "$BATS_TEST_TMPDIR/kc"; echo "$BATS_TEST_TMPDIR/kc"; }
  hk() { case "$*" in *"get svc traefik"*) return 1 ;; *) return 0 ;; esac; }
  import_preflight() { :; }
  rancher_path() { echo "RANCHER_PATH ip=[$2]"; }
  run main import vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"could not read Traefik"* && "$output" != *RANCHER_PATH* ]]
}

@test "register: reads the URL from stdin, so the token is not in ps" {
  need_host() { :; }; need() { :; }
  traefik_ip() { echo 10.43.0.10; }; cluster_mode() { echo shared; }
  rancher_path() { :; }
  register_cluster() { echo "REGISTER $1 $2"; }
  run main register vc-a <<<"https://rancher.my.lab/v3/import/tok.yaml"
  [ "$status" -eq 0 ]; [[ "$output" == *"REGISTER vc-a https://rancher.my.lab/v3/import/tok.yaml"* ]]
  run main register vc-a <<<"https://evil.example/x.yaml"
  [ "$status" -ne 0 ]; [[ "$output" == *"must point to https://rancher.my.lab"* ]]
  run main register vc-a </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"give the registration URL"* ]]
}

# ---- create --registries -----------------------------------------------------------

@test "create --registries: implies virtual mode, refuses shared, a missing or huge file" {
  f="$BATS_TEST_TMPDIR/reg.yaml"; printf 'mirrors: {}\n' >"$f"
  parse_create_opts --registries "$f"
  [ "$MODE" = virtual ] && [ "$REGISTRIES" = "$f" ]
  MODE=shared; MODE_SET=1; REGISTRIES=""
  run parse_create_opts --mode shared --registries "$f"; [ "$status" -ne 0 ]
  MODE=shared; MODE_SET=""
  run parse_create_opts --registries "$BATS_TEST_TMPDIR/none.yaml"; [ "$status" -ne 0 ]; [[ "$output" == *"cannot read"* ]]
  head -c 70000 /dev/zero >"$BATS_TEST_TMPDIR/big.yaml"
  run parse_create_opts --registries "$BATS_TEST_TMPDIR/big.yaml"; [ "$status" -ne 0 ]; [[ "$output" == *"64 KiB"* ]]
  run parse_create_opts --registries; [ "$status" -ne 0 ]; [[ "$output" == *"needs a value"* ]]
}

@test "cluster_manifest: what k3kcli would create, plus the registries mount" {
  MODE=virtual; SERVERS=1; AGENTS=2; create_args
  run cluster_manifest vc-a
  [[ "$output" == *'namespace: "k3k-vc-a"'* && "$output" == *"agents: 2"* ]]
  [[ "$output" == *'"--kubelet-arg=cgroups-per-qos=false"'* && "$output" == *"serverArgs: []"* ]]
  [[ "$output" == *"secretName: rank3k-registries"* && "$output" == *"mountPath: /etc/rancher/k3s/registries.yaml"* ]]
  # the same agent arguments as the k3kcli path
  [[ " ${CREATE_ARGS[*]} " == *" --agent-args --kubelet-arg=cgroups-per-qos=false "* ]]
  ZONES=3; create_args
  run cluster_manifest vc-a
  [[ "$output" == *"agents: 0"* && "$output" == *'serverArgs: ["--node-taint=node-role.kubernetes.io/control-plane:NoSchedule"]'* ]]
}

@test "create --registries on an existing cluster: waits for the server restart before going on" {
  sleep() { :; }
  CALLS="$BATS_TEST_TMPDIR/calls"
  hk() {
    echo "$*" >>"$CALLS"
    # k3k updates the server only at the third look
    [[ "$*" != *"get statefulset k3k-vc-a-server"* ]] || (($(grep -c "get statefulset" "$CALLS") < 3)) || echo '[{"name":"rank3k-registries"}]'
  }
  run wait_registries_restart vc-a
  [ "$status" -eq 0 ]; [ "$(grep -c "get statefulset" "$CALLS")" = 3 ]
  [[ "$(tail -1 "$CALLS")" == *"rollout status statefulset/k3k-vc-a-server"* ]]
}

@test "create --registries on an existing cluster: the pools get the mount once k3k's agents have it" {
  sleep() { :; }
  refresh_pools() { echo "REFRESH $1"; }
  pool_table() { echo 'a|1||--agents 1'; }
  agent_template() { echo '{"volumes":["rank3k-registries"]}'; }
  run registries_to_pools vc-a; [ "$output" = "REFRESH vc-a" ]
  agent_template() { echo '{}'; }
  run registries_to_pools vc-a; [[ "$output" != *"REFRESH"* && "$output" == *"refresh-pools vc-a"* ]]
  pool_table() { :; }
  run registries_to_pools vc-a; [ -z "$output" ]
}

# create with stubs; hk calls (and what is applied) go to $CALLS, k3kcli calls to $CALLS too
stub_create_registries() {
  CALLS="$BATS_TEST_TMPDIR/calls"; f="$BATS_TEST_TMPDIR/reg.yaml"; printf 'mirrors: {}\n' >"$f"
  MODE=virtual; AGENTS=1; SERVERS=1; ZONES=""; REGISTRIES="$f"
  need_containerd() { :; }
  load_cluster() { CL_MODE="${EXISTING:-}"; CL_SERVERS=1; CL_AGENTS=1; }
  kk() { echo "k3kcli $*" >>"$CALLS"; [[ "$*" != *"kubeconfig generate"* ]] || touch "$(vc_kubeconfig vc-a)"; }
  vk() { case "$*" in *readyz*) return 0 ;; esac; return 0; }
  count_ready_nodes() { echo 2; }
  sleep() { :; }
  hk() {
    case "$*" in
      *"get ns"*) [[ -n "${NS_EXISTS:-}" ]] ;;
      *"get secret"*) [[ -z "${LEFTOVER:-}" ]] || echo secret/x ;;
      *"get clusters.k3k.io -o name"*) return 0 ;;
      *"--dry-run=client -o yaml"*) echo "kind: X  # $*" ;;
      *"apply -f -"*) echo "APPLY: $(cat)" >>"$CALLS" ;;
      *) echo "$*" >>"$CALLS" ;;
    esac
  }
}

@test "create --registries: rank3k creates the Cluster with the mount, k3kcli only writes the kubeconfig" {
  stub_create_registries
  run create_cluster vc-a
  [ "$status" -eq 0 ]
  grep -q 'create secret generic rank3k-registries --from-file=registries.yaml=' "$CALLS"
  grep -q 'APPLY: apiVersion: k3k.io/v1beta1' "$CALLS"
  grep -qF "k3kcli kubeconfig generate -n k3k-vc-a --out $(vc_kubeconfig vc-a) vc-a" "$CALLS"
  [ "$(grep -c 'k3kcli cluster create' "$CALLS" || true)" = 0 ]
  grep -q 'rollout status statefulset/k3k-vc-a-server' "$CALLS"
}

@test "create: k3kcli is told where to write the kubeconfig" {
  stub_create_registries; REGISTRIES=""
  kk() { echo "k3kcli $*" >>"$CALLS"; touch "$(vc_kubeconfig vc-a)"; }
  run create_cluster vc-a
  [ "$status" -eq 0 ]
  grep -q 'k3kcli cluster create .*--out '"$(vc_kubeconfig vc-a)"' vc-a$' "$CALLS"
}

@test "create --registries: continues after an interrupted run that left only the Secret" {
  stub_create_registries
  NS_EXISTS=1; LEFTOVER=1
  run create_cluster vc-a
  [ "$status" -eq 0 ]; grep -q 'APPLY: apiVersion: k3k.io/v1beta1' "$CALLS"
  LEFTOVER=""
  run create_checks vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"has no k3k cluster"* ]]
}

@test "create --registries on an existing cluster: updates the file, mounts it only once" {
  stub_create_registries
  MOUNTS=""
  hk() {
    case "$*" in
      *"--dry-run=client -o yaml"*) echo "kind: X" ;;
      *"apply -f -"*) cat >/dev/null ;;
      *"jsonpath={.spec.secretMounts"*) echo "$MOUNTS" ;;
      *) echo "$*" >>"$CALLS" ;;
    esac
  }
  run update_registries vc-a
  grep -q 'patch clusters.k3k.io vc-a --type merge' "$CALLS"; [[ "$output" == *"restarts the nodes"* ]]
  rm -f "$CALLS"; MOUNTS="other"
  run update_registries vc-a
  grep -q 'patch clusters.k3k.io vc-a --type json' "$CALLS"
  rm -f "$CALLS"; MOUNTS="other rank3k-registries"
  run update_registries vc-a
  [ "$(grep -c patch "$CALLS" || true)" = 0 ]; [[ "$output" == *"registries updated"* ]]
  MODE=shared; run update_registries vc-a; [ "$status" -ne 0 ]
}

@test "create --registries --dry-run: says what it would create" {
  stub_create
  f="$BATS_TEST_TMPDIR/reg.yaml"; printf 'mirrors: {}\n' >"$f"
  rancher_installed() { return 1; }
  need_containerd() { :; }
  run main --dry-run create vc-a --registries "$f"
  [ "$status" -eq 0 ]; [[ "$output" == *"with $f mounted as /etc/rancher/k3s/registries.yaml"* ]]
}

# ---- expose: retry on the host --------------------------------------------------------

# $1 = non-empty when the host has Traefik's Middleware CRD; applied YAML goes to $APPLIED
stub_expose() {
  APPLIED="$BATS_TEST_TMPDIR/applied"; CALLS="$BATS_TEST_TMPDIR/calls"; HAS_CRD="$1"
  expose_hint() { :; }
  ensure_cert() { echo cert >>"$CALLS"; }
  cluster_field() { echo "${WAS:-}"; }
  ingress_hosts() { :; }
  sleep() { :; }
  : >"$APPLIED"; : >"$CALLS"
  hk() {
    case "$*" in
      *"get crd "*) [[ -n "$HAS_CRD" ]] ;;
      *"apply -f -"*) cat >>"$APPLIED"; echo "---" >>"$APPLIED" ;;
      *) echo "$*" >>"$CALLS" ;;
    esac
  }
}

@test "expose (virtual): a retry Middleware, used by the Ingress, so a starting node pod is skipped" {
  stub_expose 1
  run expose_cluster vc-a virtual http
  [ "$status" -eq 0 ]
  grep -q 'kind: Middleware' "$APPLIED"
  grep -q 'retry: {attempts: 3' "$APPLIED"
  grep -q 'router.middlewares: k3k-vc-a-rank3k-expose-retry@kubernetescrd' "$APPLIED"
  # The annotation belongs to the Ingress's metadata: indented by two, after "metadata:" and
  # before "spec:" (no kubectl here: the tests run without a cluster or kubectl).
  ing="$(awk '/kind: Ingress/,/^---$/' "$APPLIED")"
  [ "$(awk '/^metadata:/ {m=1} /^spec:/ {m=0} m && /^  annotations: \{.*router.entrypoints: web, .*router.middlewares: / {f=1} END {print f+0}' <<<"$ing")" = 1 ]
  [ "$(grep -c '^$' <<<"$ing" || true)" = 0 ]
}

@test "expose (virtual): without Traefik's CRD no Middleware and no annotation, with a warning" {
  stub_expose ""
  run expose_cluster vc-a virtual http
  [ "$status" -eq 0 ]; [[ "$output" == *"no Traefik Middleware CRD"* ]]
  [ "$(grep -c 'kind: Middleware\|router.middlewares' "$APPLIED" || true)" = 0 ]
}

@test "unexpose (virtual): also removes the retry Middleware" {
  stub_expose 1
  cluster_mode() { echo virtual; }
  run unexpose_cluster vc-a
  [ "$status" -eq 0 ]
  grep -q 'delete middlewares.traefik.io rank3k-expose-retry' "$CALLS"
  grep -q 'delete secret rank3k-expose-tls' "$CALLS"
  grep -q 'annotate clusters.k3k.io vc-a rank3k.io/expose-' "$CALLS"
}

@test "expose: without a choice it stays as it was, a new cluster gets both" {
  cluster_field() { echo "$WAS"; }
  WAS=redirect; [ "$(expose_choice vc-a true)" = redirect ]; [ "$(expose_choice vc-a http)" = http ]
  WAS="";       [ "$(expose_choice vc-a "")" = both ]
  WAS="x; y";   [ "$(expose_choice vc-a "")" = both ]
}

@test "expose: https without Traefik's CRDs is refused before anything changes" {
  stub_expose ""
  for m in "virtual https" "virtual both" "shared http" "shared redirect"; do
    run expose_cluster vc-a $m
    [ "$status" -ne 0 ]; [[ "$output" == *"Traefik's CRDs are not on the host"* ]]
  done
  [ ! -s "$APPLIED" ]; [ ! -s "$CALLS" ]
}

@test "expose (virtual): each choice opens its own ports" {
  stub_expose 1; expose_cluster vc-a virtual both
  [ "$(grep -c 'kind: Ingress$' "$APPLIED")" = 2 ]; grep -q '^cert$' "$CALLS"
  grep -q 'secretName: rank3k-expose-tls' "$APPLIED"
  grep -q 'annotate clusters.k3k.io vc-a rank3k.io/expose=both' "$CALLS"
  stub_expose 1; expose_cluster vc-a virtual http
  [ "$(grep -c 'kind: Ingress$' "$APPLIED")" = 1 ]; absent -q '^cert$\|websecure' "$CALLS" "$APPLIED"
  grep -q 'delete ingress,service rank3k-expose-tls' "$CALLS"
  stub_expose 1; expose_cluster vc-a virtual https
  [ "$(grep -c 'kind: Ingress$' "$APPLIED")" = 1 ]; grep -q 'router.entrypoints: websecure' "$APPLIED"
  grep -q 'delete ingress,service rank3k-expose --ignore' "$CALLS"
  stub_expose 1; expose_cluster vc-a virtual redirect
  grep -q 'redirectScheme: {scheme: https, permanent: false}' "$APPLIED"
  grep -q 'router.entrypoints: web, .*k3k-vc-a-rank3k-expose-redirect@kubernetescrd' "$APPLIED"
}

@test "expose (shared): the other port is closed before the Ingresses are copied" {
  stub_expose 1; expose_cluster vc-a shared https
  grep -q 'entryPoints: \[web\]' "$APPLIED"; absent -q 'middlewares:' "$APPLIED"
  stub_expose 1; expose_cluster vc-a shared http
  grep -q 'entryPoints: \[websecure\]' "$APPLIED"; grep -q 'delete ingressroutes.traefik.io rank3k-expose-tls' "$CALLS"
  stub_expose 1; expose_cluster vc-a shared redirect
  grep -q 'middlewares: \[{name: rank3k-expose-redirect}\]' "$APPLIED"
  stub_expose 1; expose_cluster vc-a shared both
  absent -q 'name: rank3k-expose-port' "$APPLIED"; grep -q 'delete ingressroutes.traefik.io rank3k-expose-port' "$CALLS"
  stub_expose 1; expose_shared() { echo ROUTES >>"$CALLS"; }; expose_cluster vc-a shared https
  [ "$(grep -n ROUTES "$CALLS" | cut -d: -f1)" -lt "$(grep -n '"enabled":true' "$CALLS" | cut -d: -f1)" ]
}

@test "expose (shared): the closed port matches only this cluster's names, also with a dot at the end" {
  stub_expose 1; expose_cluster vc-a shared https
  re="$(sed -n 's/.*HostRegexp(`\(.*\)`).*/\1/p' "$APPLIED")"
  [[ web.vc-a.my.lab =~ $re ]]; [[ web.vc-a.my.lab. =~ $re ]]; [[ a.b.vc-a.my.lab =~ $re ]]
  for h in web.vc-b.my.lab rancher.my.lab web.vc-a.my.lab.org web.vc-aXmy.lab webvc-a.my.lab; do
    ! [[ "$h" =~ $re ]] || { echo "matches $h"; return 1; }
  done
}

@test "unexpose (shared): deletes a copy that k3k puts back, before the closed port opens" {
  CALLS="$BATS_TEST_TMPDIR/calls"; COPIES="$BATS_TEST_TMPDIR/copies"; echo 2 >"$COPIES"
  cluster_mode() { echo shared; }; sleep() { :; }
  hk() {
    echo "$*" >>"$CALLS"
    case "$*" in
      *"get ingress"*) [ "$(cat "$COPIES")" = 0 ] || echo ingress/x ;;
      *"delete ingress -l"*) echo $(($(cat "$COPIES") - 1)) >"$COPIES" ;;
    esac
  }
  run unexpose_cluster vc-a
  [ "$status" -eq 0 ]; [ "$(grep -c 'delete ingress -l' "$CALLS")" = 2 ]
  [ "$(grep -n 'delete ingress -l' "$CALLS" | tail -1 | cut -d: -f1)" -lt "$(grep -n 'rank3k-expose-port' "$CALLS" | cut -d: -f1)" ]
  echo 1000 >"$COPIES"; : >"$CALLS"
  run unexpose_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"still reachable"* ]]; absent -q 'rank3k-expose-port' "$CALLS"
}

# ---- certificates and trust --------------------------------------------------------

# The Secret that ensure_cert applies is kept and given back, like the cluster would
stub_secret() {
  SECRET="$BATS_TEST_TMPDIR/secret"
  hk() {
    case "$*" in
      *"get secret"*) [[ ! -f "$SECRET" ]] || sed -n 's/^  tls.crt: //p' "$SECRET" ;;
      *"apply -f -"*) cat >"$SECRET" ;;
    esac
  }
}

@test "certificate: from rank3k's own CA, for this cluster's names, kept while it is valid" {
  stub_secret; ensure_cert vc-a
  crt="$BATS_TEST_TMPDIR/leaf"; sed -n 's/^  tls.crt: //p' "$SECRET" | base64 --decode >"$crt"
  openssl verify -CAfile "$(ca_cert)" "$crt"
  openssl x509 -in "$crt" -noout -text >"$crt.txt"
  grep -q 'DNS:\*.vc-a.my.lab$' "$crt.txt"; grep -q 'CA:FALSE' "$crt.txt"
  [ "$(openssl x509 -in "$crt" -noout -pubkey)" = "$(sed -n 's/^  tls.key: //p' "$SECRET" | base64 --decode | openssl pkey -pubout)" ]
  before="$(cat "$SECRET")"; ensure_cert vc-a; [ "$(cat "$SECRET")" = "$before" ]
  # Another CA: a new certificate
  CA_DIR="$BATS_TEST_TMPDIR/ca2"; ensure_cert vc-a; [ "$(cat "$SECRET")" != "$before" ]
}

@test "CA: limited to the domain, and its key is only readable by you and never sent" {
  stub_secret; ensure_cert vc-a
  openssl x509 -in "$(ca_cert)" -noout -text >"$BATS_TEST_TMPDIR/ca.txt"
  grep -q 'Name Constraints: critical' "$BATS_TEST_TMPDIR/ca.txt"; grep -q 'DNS:my.lab' "$BATS_TEST_TMPDIR/ca.txt"
  grep -q 'pathlen:0' "$BATS_TEST_TMPDIR/ca.txt"
  [ "$(ls -l "$(ca_key)" | cut -c1-10)" = "-rw-------" ]; [ "$(ls -ld "$CA_DIR" | cut -c1-10)" = "drwx------" ]
  absent -qF "$(base64 <"$(ca_key)" | tr -d '\n')" "$SECRET"
}

@test "CA: a name outside the domain is refused" {
  ensure_ca
  cat >"$BATS_TEST_TMPDIR/c" <<<"$(printf '[req]\nprompt=no\ndistinguished_name=d\n[d]\nCN=x\n[leaf]\nsubjectAltName=DNS:www.example.com')"
  new_key "$BATS_TEST_TMPDIR/k"
  openssl req -new -config "$BATS_TEST_TMPDIR/c" -key "$BATS_TEST_TMPDIR/k" -out "$BATS_TEST_TMPDIR/r"
  openssl x509 -req -in "$BATS_TEST_TMPDIR/r" -CA "$(ca_cert)" -CAkey "$(ca_key)" -set_serial 1 -extfile "$BATS_TEST_TMPDIR/c" -extensions leaf -out "$BATS_TEST_TMPDIR/l"
  run openssl verify -CAfile "$(ca_cert)" "$BATS_TEST_TMPDIR/l"
  [ "$status" -ne 0 ]
}

@test "CA: an incomplete one is never replaced, and not made for a public top-level domain" {
  ensure_ca; rm "$(ca_key)"; before="$(cat "$(ca_cert)")"
  run ensure_ca
  [ "$status" -ne 0 ]; [[ "$output" == *"incomplete"* ]]; [ "$(cat "$(ca_cert)")" = "$before" ]
  EXPOSE_DOMAIN=dev
  run ensure_ca
  [ "$status" -ne 0 ]; [[ "$output" == *"not for all of '.dev'"* ]]
  EXPOSE_DOMAIN=local; ensure_ca
}

@test "trust and untrust: this Linux's store, undone completely" {
  platform() { echo linux; }; as_root() { "$@"; }
  LINUX_CA_ROOT="$BATS_TEST_TMPDIR/root"; mkdir -p "$LINUX_CA_ROOT/usr/local/share/ca-certificates"
  update-ca-certificates() { :; }
  run trust_ca
  [ "$status" -eq 0 ]; cmp "$(ca_cert)" "$LINUX_CA_ROOT/usr/local/share/ca-certificates/rank3k-ca-my.lab.crt"
  run untrust_ca
  [ "$status" -eq 0 ]; [ -z "$(ls "$LINUX_CA_ROOT/usr/local/share/ca-certificates")" ]
}

@test "trust and untrust: macOS and Windows get the certificate, never the key" {
  LOG="$BATS_TEST_TMPDIR/log"; platform() { echo macos; }
  security() { echo "$*" >>"$LOG"; }
  trust_ca; untrust_ca
  grep -q "add-trusted-cert .*rank3k-ca-my.lab.crt" "$LOG"; grep -Eq 'delete-certificate -Z [0-9A-F]{40} ' "$LOG"
  absent -qE '[.]key( |$)' "$LOG"
  security() { return 1; }
  run trust_ca
  [ "$status" -ne 0 ]; [[ "$output" == *"not everything on this computer"* ]]
}

@test "trust: --dry-run makes and changes nothing" {
  DRY_RUN=true; run trust_ca
  [ "$status" -eq 0 ]; [ ! -e "$CA_DIR" ]
}

@test "doctor: certificates that expire or are from another CA are reported" {
  stub_secret; ensure_cert vc-a >/dev/null
  note() { echo "NOTE $*"; }; pass() { echo "PASS $*"; }
  C="$(sed -n 's/^  tls.crt: //p' "$SECRET")"
  hk() { echo "k3k-vc-a $C"; }
  [[ "$(check_certs)" == "PASS"* ]]
  CA_DIR="$BATS_TEST_TMPDIR/other"
  [[ "$(check_certs)" == *"NOTE"*"'vc-a' is not from the CA"* ]]
  C=bm9uc2Vuc2U=
  [[ "$(check_certs)" == *"NOTE"*"'vc-a' expires within 30 days"* ]]
}

# ---- create --k3s-version -------------------------------------------------------------

# curl for resolve_k3s_version: $CHANNEL answers the release channel, $HUB Docker Hub
stub_k3s_releases() {
  CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"
  CHANNEL="302 https://github.com/k3s-io/k3s/releases/tag/v1.34.13+k3s1"; HUB=200
  curl() {
    echo "$*" >>"$CALLS"
    case "$*" in *update.k3s.io*) printf '%s' "$CHANNEL" ;; *hub.docker.com*) printf '%s' "$HUB" ;; esac
  }
}

@test "create --k3s-version: accepts a minor or an exact version, refuses anything else" {
  for v in v1.34 1.34 v1.34.3 1.34.3 v1.34.3+k3s1 v1.34.3-k3s2 v1.34.3-rc1+k3s1; do
    K3S_VERSION=""; parse_create_opts --k3s-version "$v"; [ "$K3S_VERSION" = "$v" ]
  done
  for v in "" latest 1 v2.0 v1.34.x "v1.34 " 'v1.34"' v1.34+k3s1 v1.34.3+rke2r1; do
    run parse_create_opts --k3s-version "$v"; [ "$status" -ne 0 ]
  done
  # From the environment it is checked too, and it does not select virtual mode.
  K3S_VERSION=nope; run parse_create_opts; [ "$status" -ne 0 ]
  K3S_VERSION=v1.34; MODE=shared; parse_create_opts; [ "$MODE" = shared ]
}

@test "resolve_k3s_version: a minor version becomes its newest release" {
  stub_k3s_releases
  K3S_VERSION=1.34; resolve_k3s_version; [ "$K3S_TAG" = v1.34.13-k3s1 ]
  grep -q 'channels/v1.34$' "$CALLS"
  CHANNEL="302 https://github.com/k3s-io/k3s/releases/tag/v1.33.13%2Bk3s2"
  K3S_VERSION=v1.33; resolve_k3s_version; [ "$K3S_TAG" = v1.33.13-k3s2 ]
  CHANNEL="404 "; run resolve_k3s_version; [ "$status" -ne 0 ]; [[ "$output" == *"no K3s release v1.33"* ]]
  CHANNEL="000 "; run resolve_k3s_version; [ "$status" -ne 0 ]; [[ "$output" == *"offline?"* ]]
}

@test "resolve_k3s_version: an exact version needs an image; offline it goes on" {
  stub_k3s_releases
  K3S_VERSION=1.34.3; resolve_k3s_version; [ "$K3S_TAG" = v1.34.3-k3s1 ]
  [ "$(grep -c update.k3s.io "$CALLS" || true)" = 0 ]
  K3S_VERSION=v1.34.3+k3s2; resolve_k3s_version; [ "$K3S_TAG" = v1.34.3-k3s2 ]
  HUB=404; run resolve_k3s_version; [ "$status" -ne 0 ]; [[ "$output" == *"no K3s image rancher/k3s:v1.34.3-k3s2"* ]]
  HUB=000; run resolve_k3s_version; [ "$status" -eq 0 ]; [[ "$output" == *"could not check"* ]]
  : >"$CALLS"; K3S_VERSION=""; resolve_k3s_version; [ -z "$K3S_TAG" ]; [ ! -s "$CALLS" ]
}

@test "create_args and cluster_manifest: carry the K3s version only when given" {
  create_args; [[ " ${CREATE_ARGS[*]} " != *" --version "* ]]
  K3S_TAG=v1.34.3-k3s1; create_args; [[ " ${CREATE_ARGS[*]} " == *" --version v1.34.3-k3s1 "* ]]
  MODE=virtual; create_args
  run cluster_manifest vc-a; grep -qxF '  version: "v1.34.3-k3s1"' <<<"$output"
  K3S_TAG=""; run cluster_manifest vc-a; [[ "$output" != *$'\n'"  version:"* ]]
}

@test "create --k3s-version: an existing cluster keeps its version" {
  cluster_field() { echo "$FIELDS"; }
  FIELDS="v1.34.13-k3s1|v1.35.9"
  for K3S_VERSION in "" v1.34 1.34 v1.34.13 v1.34.13+k3s1; do check_k3s_version vc-a; done
  for K3S_VERSION in v1.3 v1.35 v1.34.1 v1.34.13+k3s2; do
    run check_k3s_version vc-a; [ "$status" -ne 0 ]; [[ "$output" == *"already exists with K3s v1.34.13-k3s1"* ]]
  done
  # Created without a version: the host's
  FIELDS="|v1.35.9"; K3S_VERSION=v1.35; check_k3s_version vc-a
  K3S_VERSION=v1.34; run check_k3s_version vc-a; [ "$status" -ne 0 ]
}

# ---- stop and start -------------------------------------------------------------------

# A cluster vc with pool a (2 agents) and pool b (zone down). $STOPPED: is it stopped,
# $CLASS: its PriorityClass, $K3K: the state k3k reports, $PVS: its volumes, $PODS: pods left
stub_stop() {
  CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"; touch "$(vc_kubeconfig vc)"
  STOPPED=""; CLASS=""; OLD_CLASS=""; PODS=""; SERVER_COUNT=1; KIND=virtual
  K3K='Pending cluster validation error: priorityClass "rank3k-stopped" not found'
  PVS='default/data|k3k-vc-pool-a-0|/var/lib/rancher/k3s/storage/pvc-1
default/kept|k3k-vc-server-0|/var/lib/rancher/k3s/storage/pvc-2
default/other|k3k-vc-pool-a-0|/mnt/x'
  sleep() { :; }
  load_cluster() { CL_MODE="$KIND"; CL_SERVERS="$SERVER_COUNT"; CL_AGENTS=0; CL_DOWN=""; CL_ZONE=""; CL_UID=u; }
  recover_cluster() { echo RECOVER; }
  vk() { case "$*" in *"get pv"*) [[ "$PVS" != down ]] && echo "$PVS" ;; esac; }
  hk() {
    echo "$*" >>"$CALLS"
    case "$*" in
      *labels.rank3k*stopped*)               echo "$STOPPED" ;;
      *annotations.rank3k*priority-class*)   echo "$OLD_CLASS" ;;
      *'jsonpath={.spec.priorityClass}'*)    echo "$CLASS" ;;
      *status.phase*conditions*)             echo "$K3K" ;;
      *"get statefulset -l rank3k.io/pool"*zone-down*) printf 'a|2||--agents 2 --zone zone-a\nb|0|1|--agents 1 --zone zone-b\n' ;;
      *"get statefulset -l rank3k.io/pool"*) printf 'k3k-vc-pool-a|2\nk3k-vc-pool-b|\n' ;;
      *"get pods"*)                          echo "$PODS" ;;
    esac
  }
}

@test "stop: asks before data on agents is lost, and names only that data" {
  stub_stop
  run stop_cluster vc </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"volume default/data (on k3k-vc-pool-a-0)"* && "$output" == *"not confirmed"* ]]
  [[ "$output" != *default/kept* && "$output" != *default/other* ]]
  [ "$(grep -cE 'patch|scale' "$CALLS" || true)" = 0 ]
  # An API that does not answer is not "no volumes".
  PVS=down; run stop_cluster vc </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"could not check"* ]]
  DRY_RUN=true; run stop_cluster vc
  [ "$status" -eq 0 ]; [ "$(grep -cE 'patch|scale' "$CALLS" || true)" = 0 ]
}

@test "stop: takes the cluster from k3k first, then stops agents and server" {
  stub_stop; PVS=""
  run stop_cluster vc
  [ "$status" -eq 0 ]; [[ "$output" == *"'vc' is stopped"* ]]
  run grep -E 'patch|scale' "$CALLS"
  [[ "${lines[0]}" == *'patch clusters.k3k.io vc'*'"rank3k.io/stopped":"true"'*'"priorityClass":"rank3k-stopped"'* ]]
  # Pool a remembers its size; pool b, whose zone is down, is left alone.
  [[ "${lines[1]}" == *'patch statefulset k3k-vc-pool-a'*'"rank3k.io/stopped":"2"'*'"replicas":0'* ]]
  [[ "${lines[2]}" == *'scale statefulset k3k-vc-agent --replicas=0'* ]]
  [[ "${lines[3]}" == *'scale statefulset k3k-vc-server --replicas=0'* ]]
  [ "${#lines[@]}" = 4 ]
}

@test "stop: shared mode deletes the running pods on the host only after the server stopped" {
  stub_stop; KIND=shared; PVS=down
  run stop_cluster vc
  [ "$status" -eq 0 ]
  run grep -E 'patch daemonset|scale|delete pods' "$CALLS"
  [[ "${lines[0]}" == *"patch daemonset k3k-vc-kubelet"* && "${lines[1]}" == *"scale statefulset k3k-vc-server"* ]]
  [[ "${lines[2]}" == *"delete pods -l k3k.io/clusterName=vc --field-selector status.phase!=Succeeded,status.phase!=Failed"* ]]
}

@test "stop: gives the cluster back when k3k does not let go of it" {
  stub_stop; PVS=""; K3K="Ready"; OLD_CLASS=high
  run stop_cluster vc
  [ "$status" -ne 0 ]; [[ "$output" == *"nothing was stopped"* ]]
  grep -q '"priorityClass":"high"' "$CALLS"; grep -q 'label clusters.k3k.io vc rank3k.io/stopped-' "$CALLS"
  [ "$(grep -c scale "$CALLS" || true)" = 0 ]
}

@test "stop_servers: removes k3k's finalizer only when the API does not answer" {
  stub_stop; UP=0
  eval "$(declare -f hk | sed '1s/hk/stop_hk/')"
  hk() {
    case "$*" in
      *go-template*) echo k3k-vc-server-1 ;;
      *"get pods"*"-o name"*) [ -f "$BATS_TEST_TMPDIR/seen" ] || echo pod/k3k-vc-server-1; [ "$UP" = 1 ] || return 0; : >"$BATS_TEST_TMPDIR/seen" ;;
      *"patch pod"*) echo "$*" >>"$CALLS"; : >"$BATS_TEST_TMPDIR/seen" ;;
      *) stop_hk "$@" ;;
    esac
  }
  vk() { return 1; }
  run stop_servers vc; [ "$status" -eq 0 ]
  grep -q 'patch pod k3k-vc-server-1 .*"finalizers":null' "$CALLS"
  rm "$BATS_TEST_TMPDIR/seen"; : >"$CALLS"; UP=1; vk() { :; }
  run stop_servers vc; [ "$status" -eq 0 ]; [ "$(grep -c 'patch pod' "$CALLS" || true)" = 0 ]
}

@test "start: with more servers, prepares their volumes before k3k starts them" {
  stub_stop; STOPPED=true; CLASS=rank3k-stopped; SERVER_COUNT=3
  rejoin_servers() { echo "REJOIN $*" >>"$CALLS"; }; wait_servers() { echo "WAIT $*" >>"$CALLS"; }
  run start_cluster vc
  [ "$status" -eq 0 ]
  run grep -E 'REJOIN|WAIT|patch clusters|label cl' "$CALLS"
  [[ "${lines[0]}" == "REJOIN vc 3" && "${lines[1]}" == *"patch clusters.k3k.io vc"* && "${lines[2]}" == "WAIT vc 3" && "${lines[3]}" == *"label"* ]]
  : >"$CALLS"; wait_servers() { return 1; }
  run start_cluster vc; [ "$status" -ne 0 ]; [[ "$output" == *"not all 3 servers"* ]]
  : >"$CALLS"; SERVER_COUNT=1; run start_cluster vc
  [ "$(grep -c REJOIN "$CALLS" || true)" = 0 ]
}

@test "rejoin_servers: resets server 0, keeps one old copy of the etcd data of the others" {
  PVCS="0 1 2"
  hk() {
    case "$*" in
      *"get statefulset"*) echo rancher/k3s:x ;;
      *"get pvc"*) for i in $PVCS; do echo "persistentvolumeclaim/varlibrancherk3s-k3k-vc-server-$i"; done ;;
      *"apply "*) cat >"$BATS_TEST_TMPDIR/pod" ;;
    esac
  }
  # A server that never started has no volume yet.
  PVCS="0 1"; rejoin_servers vc 3
  grep -q 'server-1}' "$BATS_TEST_TMPDIR/pod"; [ "$(grep -c 's2' "$BATS_TEST_TMPDIR/pod" || true)" = 0 ]
  PVCS="0 1 2"; rejoin_servers vc 3
  grep -q 'touch /s0/server/db/restore-flag; if \[ -d /s1/server/db \]; then rm -rf /s1/server/db-old-\*; mv /s1/server/db /s1/server/db-old-[0-9]*; fi; if \[ -d /s2' "$BATS_TEST_TMPDIR/pod"
  grep -q 'claimName: varlibrancherk3s-k3k-vc-server-2' "$BATS_TEST_TMPDIR/pod"
  # Server 0 has the data: nothing there is moved or deleted.
  [ "$(grep -cE '(mv|rm -rf) /s0' "$BATS_TEST_TMPDIR/pod" || true)" = 0 ]
}

@test "wait_servers: gives a node the address of its new pod, in virtual mode only" {
  sleep() { :; }; CL_MODE=virtual; N="$BATS_TEST_TMPDIR/n"; : >"$N"
  hk() {
    case "$*" in
      *readyReplicas*) echo x >>"$N"; if [ "$(grep -c x "$N")" -gt 1 ]; then echo 3; else echo 1; fi ;;
      *podIP*) printf 'k3k-vc-server-0 10.0.0.1\nk3k-vc-server-1 10.0.0.9\nk3k-vc-server-2 \n' ;;
    esac
  }
  node_list() { printf 't k3k-vc-server-0 10.0.0.1 True\nt k3k-vc-server-1 10.0.0.2 False\nt k3k-vc-server-2 10.0.0.3 False\n'; }
  vk() { echo "$*" >>"$BATS_TEST_TMPDIR/vk"; }
  wait_servers vc 3
  [ "$(grep -c 'patch node' "$BATS_TEST_TMPDIR/vk")" = 1 ]
  grep -q 'patch node k3k-vc-server-1 --subresource=status.*"address":"10.0.0.9"' "$BATS_TEST_TMPDIR/vk"
  rm "$BATS_TEST_TMPDIR/vk"; : >"$N"; CL_MODE=shared; wait_servers vc 3; [ ! -e "$BATS_TEST_TMPDIR/vk" ]
}

@test "recover: repairs servers that lost each other, in shared mode too" {
  touch "$(vc_kubeconfig vc)"; is_stopped() { return 1; }
  load_cluster() { CL_MODE=shared; CL_SERVERS=3; }; repair_servers() { echo "REPAIR $1"; }
  servers_ready() { return 1; }
  run recover_cluster vc; [ "$status" -eq 0 ]; [[ "$output" == *"REPAIR vc"* ]]
  DRY_RUN=true; run recover_cluster vc; [[ "$output" == *"would"*"repair the 3 servers"* && "$output" != *REPAIR* ]]; DRY_RUN=false
  servers_ready() { return 0; }
  run recover_cluster vc; [[ "$output" == *"nothing to recover"* && "$output" != *REPAIR* ]]
}

@test "delete: does not wait for Rancher when it cannot reach the cluster" {
  sleep() { :; }; ASSUME_YES=true; CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"; CONNECTED=False
  rancher_cluster_state() { echo ours; }; is_stopped() { return 1; }; is_merged() { return 1; }; mgmt_id() { echo c-m-1; }
  kk() { :; }
  hk() {
    echo "$*" >>"$CALLS"
    case "$*" in
      *'"Connected"'*) echo "$CONNECTED" ;;
      *"get ns"*) return 1 ;;
    esac
  }
  run delete_cluster vc
  [ "$status" -eq 0 ]; [[ "$output" == *"disappears by itself"* && "$output" != *"partly removed"* ]]
  grep -q 'delete clusters.provisioning.cattle.io vc --wait=false' "$CALLS"
  : >"$CALLS"; CONNECTED=True; run delete_cluster vc
  [ "$status" -eq 0 ]; [[ "$output" != *"disappears by itself"* ]]
  grep -q 'delete clusters.provisioning.cattle.io vc --wait=true' "$CALLS"
}

@test "start: gives the cluster back to k3k, restores the pools, and drops the label last" {
  stub_stop; STOPPED=true; CLASS=rank3k-stopped
  run start_cluster vc
  [ "$status" -eq 0 ]; [[ "$output" == *RECOVER* && "$output" == *"'vc' is started"* ]]
  run grep -E ' patch | label ' "$CALLS"
  [[ "${lines[0]}" == *"patch clusters.k3k.io vc"*'"priorityClass":null'* ]]
  [[ "${lines[1]}" == *"patch statefulset k3k-vc-pool-a"*'"rank3k.io/stopped":null'*'"replicas":2'* ]]
  [[ "${lines[2]}" == *"label clusters.k3k.io vc rank3k.io/stopped-"* ]]; [ "${#lines[@]}" = 3 ]
  # An interrupted start had already given it back.
  : >"$CALLS"; CLASS=""; run start_cluster vc
  [ "$status" -eq 0 ]; [ "$(grep -c 'patch clusters' "$CALLS" || true)" = 0 ]
  # Not stopped: nothing to do
  : >"$CALLS"; STOPPED=""; run start_cluster vc
  [ "$status" -eq 0 ]; [[ "$output" == *"is not stopped"* ]]; [ "$(grep -cE 'patch|label c' "$CALLS" || true)" = 0 ]
}

@test "a stopped cluster: other commands say to start it, recover skips it" {
  need_host() { :; }; hk() { [[ "$*" != *labels.rank3k*stopped* ]] || echo true; }
  for c in "import vc" "networktest vc" "register vc"; do
    # shellcheck disable=SC2086
    run main $c; [ "$status" -ne 0 ]; [[ "$output" == *"'vc' is stopped; start it first"* ]]
  done
  touch "$(vc_kubeconfig vc)"; load_cluster() { CL_MODE=virtual; }
  run pool_preflight vc; [ "$status" -ne 0 ]; [[ "$output" == *"is stopped"* ]]
  run recover_cluster vc; [ "$status" -eq 0 ]; [[ "$output" == *"nothing to recover"* ]]
}

@test "status: a stopped cluster shows as Stopped, without asking its API" {
  stub_status
  eval "$(declare -f hk | sed '1s/hk/status_hk/')"
  hk() { case "$*" in *"-l rank3k.io/stopped"*) echo k3k-vc-a ;; *) status_hk "$@" ;; esac; }
  POOLS='k3k-vc-a|zone-b|0||--agents 2 --zone zone-b||2'
  run status_all
  [[ "$output" == *"vc-a"*"Stopped"*"-"*"zone-a(1),zone-b(2)"*"offline"* && "$output" == *"start vc-a"* ]]
  [ "$(grep -c '^vc-a' "$BATS_TEST_TMPDIR/vk.log" || true)" = 0 ]
}

# ---- --storage emptydir, node and shared ------------------------------------------------

@test "create --storage: node and shared give virtual mode and agents in a pool" {
  for st in node shared; do
    MODE=shared; STORAGE=emptydir; SERVER_ARGS=()
    parse_create_opts --storage $st --agents 2 >/dev/null
    [ "$MODE" = virtual ]; [ "$STORAGE" = "$st" ]; [ "$(new_own_agents)" = 0 ]
    create_args; [[ " ${CREATE_ARGS[*]} " == *" --agents 0 "* ]]
  done
  # Only shared replaces K3s' own storage, and keeps apps off the servers.
  [[ "${CREATE_ARGS[*]}" == *"--server-args --disable=local-storage"* && "${CREATE_ARGS[*]}" == *"--node-taint=$SERVER_TAINT"* ]]
  [[ "$(cluster_manifest vc)" == *"serverArgs: [\"--node-taint=$SERVER_TAINT\", \"--disable=local-storage\"]"* ]]
  STORAGE=node; create_args; [[ "${CREATE_ARGS[*]}" != *local-storage* && "${CREATE_ARGS[*]}" != *node-taint* ]]
}

@test "create --storage: emptydir is the default and changes nothing" {
  parse_create_opts --storage emptydir >/dev/null; [ "$MODE" = shared ]
  parse_create_opts --agents 2 >/dev/null; [ "$STORAGE" = emptydir ]; [ "$(new_own_agents)" = 2 ]
  create_args; [[ "${CREATE_ARGS[*]}" != *local-storage* && "${CREATE_ARGS[*]}" != *node-taint* ]]
  run parse_create_opts --storage disk; [ "$status" -ne 0 ]; [[ "$output" == *"emptydir, node or shared"* ]]
  run parse_create_opts --storage; [ "$status" -ne 0 ]
  MODE_SET=""; run parse_create_opts --mode shared --storage node; [ "$status" -ne 0 ]
}

@test "check_storage: a rerun of create keeps the storage a cluster has" {
  MODE=virtual; TABLE=""; pool_table() { echo "$TABLE"; }; has_shared_storage() { true; }
  check_storage vc; [ "$STORAGE" = shared ]
  STORAGE=node; STORAGE_SET=1; run check_storage vc; [ "$status" -ne 0 ]
  has_shared_storage() { false; }
  STORAGE=shared; run check_storage vc; [ "$status" -ne 0 ]; [[ "$output" == *"new cluster"* ]]
  STORAGE=emptydir; STORAGE_SET=""; check_storage vc; [ "$STORAGE" = emptydir ]
  TABLE='a|1||--agents 1 --storage node --zone zone-a'; check_storage vc; [ "$STORAGE" = node ]
  STORAGE=emptydir; STORAGE_SET=1; check_storage vc; [ "$STORAGE" = emptydir ]
}

@test "has_shared_storage: reads the server arguments of the cluster" {
  cluster_field() { echo '["--node-taint=x","--disable=local-storage"]'; }; has_shared_storage vc
  cluster_field() { echo '["--disable=traefik"]'; }; ! has_shared_storage vc || false
  cluster_field() { :; }; ! has_shared_storage vc || false
}

@test "parse_pool_opts: only node storage is stored, and it is not a node change" {
  parse_pool_opts --zone zone-b --storage node --agents 2
  [ "$POOL_OPTS" = "--agents 2 --storage node --zone zone-b" ]
  has_node_storage "$POOL_OPTS"; [ "$(opts_zone "$POOL_OPTS")" = zone-b ]
  [ "$(opts_node "$POOL_OPTS")" = "$(opts_node "--agents 5 --zone zone-b")" ]
  parse_pool_opts --storage emptydir; [ "$POOL_OPTS" = "--agents 1" ]
  run parse_pool_opts --storage x; [ "$status" -ne 0 ]
}

# apply_pool on a cluster without pools; keeps the pod template ($IN) and its patch ($ARGS)
stub_pool_storage() {
  stub_agents yes; IN="$BATS_TEST_TMPDIR/in"; ARGS="$BATS_TEST_TMPDIR/args"
  hk() {
    case "$*" in
      *"get statefulset -l rank3k.io/pool"*) echo "$POOLS" ;;
      *"jsonpath={.spec.template}"*) echo '{"spec":{"containers":[{"name":"k3k-agent","volumeMounts":[]}]}}' ;;
      *"patch --local"*) cat >>"$IN"; echo "$*" >>"$ARGS" ;;
      *"apply "*) cat >/dev/null ;;
    esac
  }
}

@test "apply_pool: node storage is a volume per node, kept when scaled down" {
  stub_pool_storage; has_shared_storage() { false; }
  apply_pool vc p1 --storage node >/dev/null
  grep -q '"volumeClaimTemplates":\[{"metadata":{"name":"rank3k-storage"}' "$IN"
  grep -q '"whenScaled":"Retain","whenDeleted":"Delete"' "$IN"
  grep -q '"mountPath":"/var/lib/rancher/k3s/storage"' "$ARGS"
  head -1 "$IN" | python3 -c 'import json,sys; json.loads(sys.stdin.readline())'
  : >"$IN"; : >"$ARGS"
  apply_pool vc p1 >/dev/null; [ "$(cat "$IN" "$ARGS" | grep -c rank3k-storage || true)" = 0 ]
  run apply_pool vc p1 --storage shared; [ "$status" -ne 0 ]; [[ "$output" == *"no shared storage"* ]]
}

@test "apply_pool: a cluster with shared storage gives every pool its volume" {
  stub_pool_storage; has_shared_storage() { true; }
  apply_pool vc p1 >/dev/null
  grep -q '"claimName":"rank3k-storage"' "$ARGS"; grep -q '"mountPath":"/var/lib/rank3k/storage"' "$ARGS"
  [ "$(grep -c volumeClaimTemplates "$IN" || true)" = 0 ]
  run apply_pool vc p1 --storage shared; [ "$status" -eq 0 ]
  for st in node emptydir; do run apply_pool vc p1 --storage $st; [ "$status" -ne 0 ]; done
}

@test "apply_pool: an existing pool cannot gain or lose its volumes" {
  has_shared_storage() { false; }
  stub_agents yes 'p1|1||--agents 1 --storage node'
  run apply_pool vc p1 --agents 2; [ "$status" -ne 0 ]; [[ "$output" == *"add --storage node"* ]]
  run apply_pool vc p1 --agents 2 --storage node; [ "$status" -eq 0 ]
  POOLS='p1|1||--agents 1'
  run apply_pool vc p1 --agents 1 --storage node; [ "$status" -ne 0 ]; [[ "$output" == *"without --storage node"* ]]
}

@test "scale: refused with shared storage, a warning with node storage" {
  stub_agents yes; has_shared_storage() { true; }
  run scale_agents vc 2; [ "$status" -ne 0 ]; [[ "$output" == *"add-pool vc <pool>"* ]]
  has_shared_storage() { false; }; pool_table() { echo 'p1|1||--agents 1 --storage node'; }
  DRY_RUN=true; run scale_agents vc 9; [[ "$output" == *"--storage node"* ]]
}

@test "create_storage_pool: makes the pool once, and create_zones passes node storage on" {
  sleep() { :; }; agent_template() { echo '{}'; }; load_cluster() { CL_AGENTS=0; CL_ZONE=""; }
  apply_pool() { echo "APPLY $*"; POOL_WAIT=""; }; spread_coredns() { :; }
  AGENTS=2; TABLE=""; pool_table() { echo "$TABLE"; }
  STORAGE=shared; run create_storage_pool vc; [ "$output" = "APPLY vc agents --agents 2" ]
  TABLE='x|1||--agents 1'; run create_storage_pool vc; [[ "$output" != *APPLY* ]]
  STORAGE=node; run create_storage_pool vc; [ "$output" = "APPLY vc agents --agents 2 --storage node" ]
  TABLE='x|1||--agents 1 --storage node'; run create_storage_pool vc; [[ "$output" != *APPLY* ]]
  ZONES=2; TABLE='a|0|1|--agents 1 --zone zone-a'
  run create_zones vc
  [[ "$output" == *"pool 'a' in zone-a was made without --storage node"* && "$output" == *"APPLY vc b --agents 2 --zone zone-b --storage node"* ]]
}

@test "storage_manifest: shared directory, default class, images from the settings" {
  STORAGE_IMAGE=img/a:1; STORAGE_HELPER_IMAGE=img/b:2
  run storage_manifest
  [[ "$output" == *'{"sharedFileSystemPath": "/var/lib/rank3k/storage"}'* && "$output" == *'"img/a:1"'* && "$output" == *'"img/b:2"'* ]]
  [[ "$output" == *'is-default-class: "true"'* && "$output" == *'rm -rf "${VOL_DIR}"'* ]]
  STORAGE_IMAGE='a b'; run validate_settings; [ "$status" -ne 0 ]
}

@test "stop: volumes on node or shared storage are not lost" {
  stub_stop
  pool_table() { printf 'a|2||--agents 2 --storage node --zone zone-a\nab|1||--agents 1\n'; }
  PVS='default/kept|k3k-vc-pool-a-1|/var/lib/rancher/k3s/storage/pvc-1
default/shared||/var/lib/rank3k/storage/pvc-3
default/lost|k3k-vc-pool-ab-0|/var/lib/rancher/k3s/storage/pvc-2'
  run agent_volumes vc
  [ "$output" = "default/lost (on k3k-vc-pool-ab-0)" ]
}

# ---- values from inside a cluster ----------------------------------------------------

@test "recover: a replica count from the cluster is never run as a command" {
  HIT="$BATS_TEST_TMPDIR/hit"; EVIL="a[\$(touch $HIT)0]"
  : >"$(vc_kubeconfig vc-a)"
  load_cluster() { CL_MODE=virtual; CL_SERVERS=1; CL_AGENTS=0; CL_DOWN=""; CL_ZONE=""; }
  is_stopped() { return 1; }; pool_table() { :; }
  wait_coredns() { :; }; rancher_wait_ready() { :; }
  vk() { case "$*" in *jsonpath*) echo "$EVIL" ;; esac; }
  run recover_cluster vc-a
  [ "$status" -eq 0 ]; [ ! -e "$HIT" ]; [[ "$output" == *"'vc-a' recovered"* ]]
}

@test "messages: control characters from a cluster do not reach the terminal" {
  evil=$'x\033]0;title\007\r\bend'
  [ "$(plain "$evil")" = "x]0;titleend" ]
  [ "$(clean <<<$'a\n\tb é')" = $'a\n\tb é' ]
  [ "$(clean <<<$'a\302\2332Jb')" = a2Jb ]
  # On one line, so it cannot look like another message
  [ "$(plain $'x\n    OK: fake')" = "x     OK: fake" ]
  run warn "$evil"
  [[ "$output" == *"x]0;titleend"* ]]
}

@test "load_cluster: a number of servers or agents that is not a number is refused" {
  hk() { echo 'virtual|a[$(touch x)0]|1|||'; }
  run load_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"unexpected number"* ]]
}

@test "node_list: a node name that looks like an option is ignored" {
  vk() { printf '%s\n' "t --all 10.0.0.1 True" "t node-1 10.0.0.2 True"; }
  [ "$(node_list vc-a "" "" "")" = "t node-1 10.0.0.2 True" ]
}

@test "delete: stops when it cannot see which clusters share the namespace" {
  hk() { case "$*" in *jsonpath*) return 1 ;; *) return 0 ;; esac; }
  kk() { echo "K3KCLI CALLED"; }; ASSUME_YES=true
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"nothing was deleted"* ]]; [[ "$output" != *"K3KCLI CALLED"* ]]
}

@test "expose: a cluster name that covers Rancher's host name is refused" {
  RANCHER_HOST=rancher.lab.example; EXPOSE_DOMAIN=example
  hk() { echo "HK CALLED"; }
  run expose_cluster lab virtual http
  [ "$status" -ne 0 ]; [[ "$output" == *"includes rancher.lab.example"* ]]; [[ "$output" != *"HK CALLED"* ]]
  refuse_rancher_name other
}

@test "CA: not for a shared public domain, and never one without the limit or with another key" {
  for EXPOSE_DOMAIN in co.uk com.au github.io; do
    run check_ca_domain; [ "$status" -ne 0 ]; [[ "$output" == *"shared by many"* ]]
  done
  for EXPOSE_DOMAIN in my.lab example.nl lab.co.uk; do check_ca_domain; done
  EXPOSE_DOMAIN=my.lab; ensure_ca; ensure_ca
  cp "$(ca_key)" "$BATS_TEST_TMPDIR/k"; new_key "$(ca_key).2"; mv "$(ca_key).2" "$(ca_key)"
  run ensure_ca; [ "$status" -ne 0 ]; [[ "$output" == *"do not belong together"* ]]
  printf '[req]\nprompt=no\ndistinguished_name=d\n[d]\nCN=x\n' >"$BATS_TEST_TMPDIR/c"
  openssl req -x509 -new -days 90 -config "$BATS_TEST_TMPDIR/c" -key "$(ca_key)" -out "$(ca_cert)"
  run ensure_ca; [ "$status" -ne 0 ]; [[ "$output" == *"not limited to names in my.lab"* ]]
}

@test "vk: errors of the cluster are cleaned; output, exit status and stdin are kubectl's" {
  kubectl() { cat; printf 'bad\033[2J\n' >&2; return 3; }
  run vk vc-a <<<"in"
  [ "$status" -eq 3 ]; [[ "$output" == *in* ]]; [[ "$output" == *"bad[2J"* ]]; [[ "$output" != *$'\033'* ]]
  [ "$(echo data | vk vc-a 2>/dev/null)" = data ]
  kubectl() { return 0; }; vk vc-a
}

@test "delete: an error that is not NotFound deletes nothing" {
  kk() { echo "K3KCLI CALLED"; }; ASSUME_YES=true
  hk() { echo "HK $*" >>"$BATS_TEST_TMPDIR/calls"; echo "connection refused" >&2; return 1; }
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"nothing was deleted"*"connection refused"* ]]
  hk() { echo "HK $*" >>"$BATS_TEST_TMPDIR/calls"; case "$*" in *clusters.k3k.io*) echo NotFound ;; *) echo "timed out" ;; esac; return 1; }
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"nothing was deleted"*"timed out"* ]]
  absent -q ' delete ' "$BATS_TEST_TMPDIR/calls"
}

@test "CA: a limit that does not permit only this domain is not accepted" {
  mkdir -p "$CA_DIR"; new_key "$(ca_key)"
  for ext in 'nameConstraints=critical,excluded;DNS:my.lab' 'subjectAltName=DNS:my.lab'; do
    printf '[req]\nprompt=no\ndistinguished_name=d\nx509_extensions=e\n[d]\nCN=x\n[e]\nbasicConstraints=critical,CA:TRUE\n%s\n' "$ext" >"$BATS_TEST_TMPDIR/c"
    openssl req -x509 -new -days 90 -config "$BATS_TEST_TMPDIR/c" -key "$(ca_key)" -out "$(ca_cert)"
    run ensure_ca; [ "$status" -ne 0 ]; [[ "$output" == *"not limited to names in my.lab"* ]]
  done
}

@test "untrust: also when the CA's own files are gone" {
  platform() { echo linux; }; as_root() { "$@"; }; update-ca-certificates() { :; }
  LINUX_CA_ROOT="$BATS_TEST_TMPDIR/root"; d="$LINUX_CA_ROOT/usr/local/share/ca-certificates"; mkdir -p "$d"
  trust_ca; rm "$(ca_cert)" "$(ca_key)"
  run untrust_ca; [ "$status" -eq 0 ]; [ -z "$(ls "$d")" ]
  run untrust_ca; [ "$status" -eq 0 ]; [[ "$output" == *"found"* ]]
  platform() { echo macos; }
  run untrust_ca; [ "$status" -eq 0 ]; [[ "$output" == *"Keychain Access"* ]]
}

@test "delete: a namespace left by an interrupted create goes, one being removed is waited for" {
  kk() { echo "K3KCLI CALLED"; }; ASSUME_YES=true; stamp=""
  hk() {
    echo "$*" >>"$BATS_TEST_TMPDIR/calls"
    case "$*" in
      *"get clusters.k3k.io vc-a"*) echo "Error from server (NotFound)" >&2; return 1 ;;
      *deletionTimestamp*) echo "$stamp" ;;
      *"get secret"*) echo secret/x ;;
      *"get ns k3k-vc-a -o name"*) echo namespace/k3k-vc-a ;;
    esac
  }
  rancher_cluster_state() { echo none; }
  run delete_cluster vc-a
  [ "$status" -eq 0 ]; [[ "$output" == *"left by an interrupted create"* ]]
  grep -q '^delete ns k3k-vc-a' "$BATS_TEST_TMPDIR/calls"
  : >"$BATS_TEST_TMPDIR/calls"; stamp=2026-01-01T00:00:00Z
  run delete_cluster vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"still being removed"* ]]
  absent -q '^delete ' "$BATS_TEST_TMPDIR/calls"
}

@test "create: the kubeconfig of an earlier cluster with the name is not used again" {
  mkdir -p "$KUBECONFIG_DIR"; echo old >"$(vc_kubeconfig vc-a)"
  hk() { return 1; }; resolve_k3s_version() { :; }
  kk() { return 1; }   # interrupted before k3kcli wrote the new one
  MODE=shared; run create_cluster vc-a
  [ "$status" -ne 0 ]; [ ! -f "$(vc_kubeconfig vc-a)" ]
}

@test "create on an existing cluster: its own number of servers counts, node storage needs virtual mode" {
  hk() { return 0; }; check_k3s_version() { :; }; refuse_stopped() { :; }; check_storage() { :; }
  load_cluster() { CL_MODE=shared; CL_SERVERS=1; }
  MODE=shared; SERVERS=3; STORAGE=emptydir
  create_checks vc-a >"$BATS_TEST_TMPDIR/out" 2>&1
  [ "$SERVERS" = 1 ]; grep -q "already exists with 1 server" "$BATS_TEST_TMPDIR/out"
  STORAGE=node; run create_checks vc-a
  [ "$status" -ne 0 ]; [[ "$output" == *"needs a virtual-mode cluster"* ]]
}

@test "need_containerd: names the command to switch, rdctl.exe in WSL" {
  host_runtime() { echo docker://28.1.1; }
  platform() { echo wsl; }; run need_containerd
  [ "$status" -ne 0 ]; [[ "$output" == *"rdctl.exe set --container-engine.name=containerd"* ]]
  platform() { echo macos; }; run need_containerd
  [ "$status" -ne 0 ]; [[ "$output" == *"or: rdctl set --container-engine.name=containerd"* ]]
}

# ---- documentation ------------------------------------------------------------

# Anchors of the headings in a Markdown file, as GitHub makes them; $1 = file
anchors() {
  awk '/^```/ {code = !code} !code && /^#+ / {sub(/^#+ /, ""); print tolower($0)}' "$1" \
    | LC_ALL=C sed -e 's/[^a-z0-9_ -]//g' -e 's/ /-/g'
}

@test "documentation: every link to a file or heading exists, also those in the script" {
  root="$BATS_TEST_DIRNAME/.."; bad=""; n=0
  while IFS='|' read -r from link; do
    [ -n "$link" ] || continue
    n=$((n + 1)); file="${link%%#*}"; anchor=""
    case "$link" in *'#'*) anchor="${link#*#}" ;; esac
    if [ -z "$file" ]; then target="$root/$from"; else target="$root/$(dirname "$from")/$file"; fi
    if [ ! -e "$target" ]; then bad="$bad $from:$link"; continue; fi
    [ -z "$anchor" ] || anchors "$target" | grep -xF -- "$anchor" >/dev/null || bad="$bad $from:$link"
  done <<EOF
$(cd "$root"; for f in README.md CONTRIBUTING.md docs/*.md; do
    grep -oE '\]\([^)]+\)' "$f" | sed -e 's/^](//' -e 's/)$//' | grep -vE '^https?:' | sed "s#^#$f|#"
  done
  grep -oE '[$]DOCS_URL/[a-z0-9-]+[.]md(#[a-z0-9-]+)?' rank3k.sh | sed 's#^[$]DOCS_URL/#rank3k.sh|docs/#')
EOF
  [ "$n" -gt 40 ] || { echo "only $n links found"; false; }
  [ -z "$bad" ] || { echo "broken:$bad"; false; }
}

@test "documentation: every file in docs is linked from the README, and every command is described" {
  root="$BATS_TEST_DIRNAME/.."
  for f in "$root"/docs/*.md; do grep -qF "](docs/$(basename "$f"))" "$root/README.md" || { echo "$f"; false; }; done
  for c in $(sed -n 's/^#   \.\/rank3k\.sh \([a-z0-9-]*\).*/\1/p' "$root/rank3k.sh" | sort -u); do
    [ "$c" != version ] || continue   # with the global flags
    for f in README.md docs/commands.md; do
      grep -qE "^[|].*\`$c[ \`]" "$root/$f" || { echo "$c is not in $f"; false; }
    done
  done
}
