#!/usr/bin/env bash
# shellcheck disable=SC2015  # ok/pass/fail always return 0, so "a && pass || fail" is safe
#
# rank3k.sh (Rancher Desktop + k3k) - create and delete k3k virtual clusters on
#            Rancher Desktop, with node pools and simulated zones; optionally imported
#            into a Rancher running on the same cluster.
#
# Runs on WSL (Windows), Linux and macOS, always against Rancher Desktop; needs
# bash 3.2 or newer. Lab use only.
#
# Built to make it easy to run several clusters, spread over several zones, on the
# single node of Rancher Desktop. All of the code was written by AI and was tested for
# security issues at the time of release. The ideas and features come from myself and from
# other people's input. I accept no responsibility for its use: you are responsible for
# every action it takes on your systems. Read it before you run it.
#
# Usage:
#   ./rank3k.sh [--dry-run] <command> ...                 --dry-run: run all checks, show
#                                                         what would change, change nothing
#   ./rank3k.sh [--yes] delete|remove-pool ...            --yes: delete without asking (scripts)
#   ./rank3k.sh version | --version                       show the rank3k version
#   ./rank3k.sh doctor                                    check all requirements
#   ./rank3k.sh doctor --perf                             also test disk, CPU and memory (~15 s)
#   ./rank3k.sh status      [name]                        overview of all clusters: state, API, nodes,
#                                                         zones, Rancher, expose, merge (alias: list);
#                                                         with a name also its pools and nodes
#   ./rank3k.sh host-setup                                one-time DNS entry on the host cluster
#   ./rank3k.sh install-rancher [latest|version]          install cert-manager + Rancher (Helm) + host DNS
#   ./rank3k.sh install-k3k [latest|version]              install the k3k controller (Helm) + k3kcli
#     (rerun without a version keeps what is installed; "latest" or a version upgrades)
#   ./rank3k.sh install-cli                               download k3kcli matching OS, CPU and controller
#   ./rank3k.sh create      <name> [options] [key=value ...]  create + expose; with Rancher also
#                                                         DNS + NetworkPolicy + test + import
#                                                         (labels optional)
#   ./rank3k.sh import      <name> [key=value ...]        DNS + NetworkPolicy + test + import an
#                                                         existing cluster (after --no-import, a
#                                                         failed import or installing Rancher)
#   ./rank3k.sh add-pool    <name> <pool> [pool options]  add or update a node pool (virtual mode)
#   ./rank3k.sh remove-pool <name> <pool>                 remove a node pool and its nodes (asks first)
#   ./rank3k.sh pools       <name>                        list pools and nodes (with zones)
#   ./rank3k.sh refresh-pools <name>                      update the pools after a k3k upgrade
#   ./rank3k.sh recover     [name]                        after a Rancher Desktop restart: remove
#                                                         stale nodes, wait for DNS and the Rancher
#                                                         agent, repair clusters with more than one
#                                                         server (all clusters without name)
#   ./rank3k.sh scale       <name> <N>                    set the number of the cluster's own agents
#                                                         (also removes stale nodes after a restart)
#   ./rank3k.sh zone-down   <name> <zone>                 simulate a zone outage (agents stop,
#                                                         nodes go NotReady)
#   ./rank3k.sh zone-up     <name> <zone>                 end the outage, restore the old sizes
#   ./rank3k.sh stop        <name>                        stop the cluster to free CPU and memory
#                                                         (asks first when stored data would be lost)
#   ./rank3k.sh start       <name>                        start it again
#   ./rank3k.sh expose      <name> [http|https|both|redirect]  make the cluster's Ingresses reachable
#                                                         as http(s)://<app>.<name>.my.lab
#   ./rank3k.sh unexpose    <name>                        undo expose
#   ./rank3k.sh trust                                     let this computer trust rank3k's https
#                                                         certificates (once; untrust undoes it)
#   ./rank3k.sh register    <name> [-]                    manual fallback: apply a registration URL,
#                                                         read from the terminal or stdin (a URL as
#                                                         argument works too, but shows in ps)
#   ./rank3k.sh networktest <name>                        DNS + connectivity test to Rancher from inside
#   ./rank3k.sh disable-ops <name>                        disable version mgmt + day-2 ops
#   ./rank3k.sh annotations <name>                        show Rancher annotations
#   ./rank3k.sh merge       [name]                        add the cluster to ~/.kube/config as context
#                                                         k3k-<name> (all clusters without name)
#   ./rank3k.sh unmerge     [name]                        remove it again (all merged clusters without name)
#   ./rank3k.sh delete      <name>                        remove from Rancher and delete (asks first)
#
# Create options:
#   --mode shared|virtual   default: shared, or virtual when --agents is given
#   --agents N              worker nodes (with --zones: per zone); implies virtual mode
#                           (default: 1)
#   --servers N             control-plane nodes, both modes (default: 1)
#   --k3s-version V         K3s version, both modes: v1.34 (its newest patch release) or an
#                           exact one, e.g. v1.34.3+k3s1 (default: the host's version). Only
#                           for a new cluster
#   --import                import into Rancher, and stop when it is not installed (IMPORT=true)
#   --no-import             do not import into Rancher (default: import when Rancher is
#                           installed; IMPORT=false)
#   --expose MODE           how the cluster's Ingresses are reachable (default: both; EXPOSE=MODE):
#                           http (port 80), https (port 443), both, or redirect (80 goes to 443)
#   --no-expose             do not expose them (EXPOSE=false)
#   --zones N               N zones with --agents nodes each: pools a, b, c, ... in
#                           zone-a, zone-b, zone-c, ...; implies virtual mode (servers get
#                           no zone, and a taint that keeps your apps in the zones).
#                           CoreDNS gets a pod per zone, at most 3
#   --storage S             where the agents of a virtual cluster keep local-path volumes:
#                             emptydir  in the agent: lost when it is replaced (default)
#                             node      a volume on the host per agent: kept, tied to its node
#                             shared    one volume on the host for all agents: kept, and a pod
#                                       can move to another node with its data; new clusters only
#                           node and shared imply virtual mode, and the agents are a pool then
#                           (without --zones: pool "agents")
#   --merge                 also add the cluster to ~/.kube/config (see merge; MERGE=true)
#   --registries FILE       K3s registries.yaml for the nodes (mirrors, e.g. a local registry
#                           for offline use); implies virtual mode. rank3k then creates the
#                           k3k Cluster itself, because k3kcli cannot mount files
#
# Pool options (add-pool; rerun with the same pool name to change a pool):
#   --agents N              nodes in the pool (default: 1)
#   --storage S             emptydir or node, as for create (default: emptydir); only for a new
#                           pool. In a cluster with shared storage, every pool uses that
#   --zone Z                node label topology.kubernetes.io/zone=Z (simulated zones)
#   --label k=v             extra node label, repeatable
#   --taint k=v:Effect      node taint (NoSchedule|PreferNoSchedule|NoExecute), repeatable
#   --host-selector k=v     run the pool on host nodes with this label (real zones), repeatable
#
# Examples:
#   ./rank3k.sh doctor
#   ./rank3k.sh doctor --perf
#   ./rank3k.sh create vc-blue demo=spaceinvaders
#   ./rank3k.sh create vc-multi --mode virtual --agents 2 demo=spaceinvaders
#   ./rank3k.sh create vc-local --no-import
#   ./rank3k.sh add-pool vc-multi gpu --agents 2 --label hw=gpu --taint hw=gpu:NoSchedule
#   ./rank3k.sh create vc-mz --zones 3 --agents 2
#   ./rank3k.sh zone-down vc-mz zone-b
#
# Settings can be overridden with environment variables, e.g.
#   HOST_CONTEXT=rancher-desktop RANCHER_HOST=rancher.my.lab ./rank3k.sh doctor

RANK3K_VERSION="1.0.0-rc5"
# The documentation of this version
DOCS_URL="https://github.com/mickeybyte/rank3k/blob/v$RANK3K_VERSION/docs"
# This script, by absolute path, to run it again per cluster (see run_for_cluster)
RANK3K_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

# ---- settings (override with environment variables) -------------------------
HOST_CONTEXT="${HOST_CONTEXT:-rancher-desktop}"
RANCHER_HOST="${RANCHER_HOST:-rancher.my.lab}"
KUBECONFIG_DIR="${KUBECONFIG_DIR:-$HOME/.kube}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/bin}"
CREATE_TIMEOUT="${CREATE_TIMEOUT:-10m}"
# create --storage shared: the provisioner K3s uses, and the image for its helper pods
STORAGE_IMAGE="${STORAGE_IMAGE:-rancher/local-path-provisioner:v0.0.37@sha256:e757967a5ec338f6a9b371c5a9688bedaa8c3578ea3dd4db329ea0084be0a86f}"
STORAGE_HELPER_IMAGE="${STORAGE_HELPER_IMAGE:-rancher/mirrored-library-busybox:1.37.0@sha256:101b4afd76732482eff9b95cae5f94bcf295e521fbec4e01b69c5421f3f3f3e5}"
# Pinned by digest, so a re-pushed tag cannot change what runs in the test pods.
TEST_IMAGE="${TEST_IMAGE:-curlimages/curl:8.22.0@sha256:58adaa4e8dca9c988bae2aba4ab3434a0bb2da16bbe3f92dec39ec7785166777}"
# true: install-cli installs a k3kcli that has no published checksum (unverified)
K3KCLI_UNVERIFIED="${K3KCLI_UNVERIFIED:-false}"
# true: doctor also runs the performance test (same as doctor --perf); PERF_SECONDS caps
# the disk measurement
DOCTOR_PERF="${DOCTOR_PERF:-false}"
PERF_SECONDS="${PERF_SECONDS:-10}"
# Seconds status waits for each cluster's API before it reports the API as down
STATUS_TIMEOUT="${STATUS_TIMEOUT:-5}"
# k3k controller Helm chart (install-k3k). K3K_VERSION=vX.Y.Z pins a version;
# empty means the latest chart for install-k3k, the controller's version for install-cli.
K3K_VERSION="${K3K_VERSION:-}"
K3K_HELM_REPO="${K3K_HELM_REPO:-https://rancher.github.io/k3k}"
K3K_NAMESPACE="${K3K_NAMESPACE:-k3k-system}"
# Rancher + cert-manager (install-rancher). Empty versions mean the latest chart.
RANCHER_VERSION="${RANCHER_VERSION:-}"
RANCHER_CHANNEL="${RANCHER_CHANNEL:-stable}"     # stable, latest or alpha
# Bootstrap password for the first login (at least 12 characters); when empty, Rancher
# generates one and install-rancher shows it.
RANCHER_PASSWORD="${RANCHER_PASSWORD:-}"
CERT_MANAGER_VERSION="${CERT_MANAGER_VERSION:-}"
# Seconds to wait after the test pod is Ready before testing. New pods can briefly
# connect before the k3k NetworkPolicy applies to them, which gives a false "pong".
POLICY_SETTLE_SECONDS="${POLICY_SETTLE_SECONDS:-30}"
# Defaults for create (override with --mode, --agents, --servers, --zones, --k3s-version,
# --storage, --[no-]import, --[no-]expose, --merge and --registries)
# Remember what was set explicitly: --agents without --mode selects virtual mode.
MODE_SET="${MODE:+1}"
AGENTS_SET="${AGENTS:+1}"
MODE="${MODE:-shared}"
AGENTS="${AGENTS:-1}"
SERVERS="${SERVERS:-1}"
IMPORT="${IMPORT:-auto}"
ZONES="${ZONES:-}"
EXPOSE="${EXPOSE:-true}"   # http, https, both, redirect or false; true: as it was, or else both
MERGE="${MERGE:-false}"
REGISTRIES=""   # --registries FILE
STORAGE_SET="${STORAGE:+1}"
STORAGE="${STORAGE:-emptydir}"   # emptydir, node or shared
K3S_VERSION="${K3S_VERSION:-}"   # empty: the host's version
# Apps are exposed as <app>.<cluster>.<EXPOSE_DOMAIN>; default: the domain of RANCHER_HOST
EXPOSE_DOMAIN="${EXPOSE_DOMAIN:-${RANCHER_HOST#*.}}"
# rank3k's own certificate authority for https; its private key never leaves this directory
CA_DIR="${CA_DIR:-$HOME/.local/share/rank3k}"
# Namespace where Rancher keeps imported (provisioning v1) clusters
FLEET_NS="${FLEET_NS:-fleet-default}"
# Extra annotations for the Rancher management cluster, space separated key=value.
EXTRA_MGMT_ANNOTATIONS="${EXTRA_MGMT_ANNOTATIONS:-}"
# true: run checks and show what would change (same as --dry-run)
DRY_RUN="${DRY_RUN:-false}"
# true: do not ask before deleting (same as --yes); for scripts and automated runs
ASSUME_YES="${ASSUME_YES:-false}"
# -----------------------------------------------------------------------------

# Labels and annotations rank3k puts on objects
POOL_LABEL="rank3k.io/pool"                       # pool StatefulSets, pods and nodes
POOL_OPTIONS_ANNOTATION="rank3k.io/pool-options"  # a pool's options, for pools/refresh-pools
DOWN_ANNOTATION="rank3k.io/zone-down"             # agents before zone-down, for zone-up
POOL_TEMPLATE_ANNOTATION="rank3k.io/agent-template"  # checksum of the agents' pod template
STOPPED_LABEL="rank3k.io/stopped"                 # on a stopped k3k Cluster; as annotation on its
                                                  # pools: their agents before stop, for start
STOPPED_CLASS="rank3k-stopped"                    # PriorityClass that must not exist, see stop
OLD_CLASS_ANNOTATION="rank3k.io/priority-class"   # the cluster's own PriorityClass, for start
RANCHER_LABEL="rank3k.io/k3k-cluster"             # Rancher clusters created by rank3k
REGISTRIES_SECRET="rank3k-registries"             # --registries: the file, mounted in the nodes
REGISTRIES_PATH="/etc/rancher/k3s/registries.yaml"
ZONE_LABEL="topology.kubernetes.io/zone"
STORAGE_NAME=rank3k-storage             # --storage node and shared: the volume(s) on the host;
                                        # shared: also the provisioner inside the cluster
STORAGE_POOL=agents                     # their pool without --zones
LOCAL_PATH_DIR=/var/lib/rancher/k3s/storage   # node: where K3s keeps local-path volumes
STORAGE_DIR=/var/lib/rank3k/storage     # shared: where every agent mounts the volume
NODE_STORAGE_SIZE=10Gi                  # the host's local-path storage does not enforce these
SHARED_STORAGE_SIZE=20Gi
NO_LOCAL_STORAGE=--disable=local-storage   # K3s argument; also marks such a cluster
EXPOSE_NAME="rank3k-expose"
EXPOSE_ANNOTATION="rank3k.io/expose"              # on the k3k Cluster: http, https, both or redirect
MAX_AGENTS=20   # per cluster or pool, and for all zones of --zones together; a typo like
                # 300 would swamp the laptop
ZONE_LETTERS=abcdefghijklmnopqrst   # create --zones: pool a in zone-a, b in zone-b, ...
SERVER_TAINT="node-role.kubernetes.io/control-plane:NoSchedule"   # servers, with --zones
MAX_DNS_PODS=3   # create --zones: a CoreDNS pod per zone, up to this many
K3K_MIN=1.3.0   # oldest supported k3k: the first that runs agents as a StatefulSet

# Labels / URL left over after option parsing; extra Rancher annotations (validated)
REST=()
EXTRA_ANN=()
ORIG_KUBECONFIG=""   # $KUBECONFIG at start; main() unsets it
MAIN_KUBECONFIG="$HOME/.kube/config"   # where the host context is read and merge writes
HOST_OK=""           # set once the host cluster answered
RANK3K_CMD=""        # the command being run
RESUME=""            # set by create_checks when the k3k cluster already exists
K3S_TAG=""           # rancher/k3s image tag for K3S_VERSION, set by resolve_k3s_version
REGISTRIES_ADDED=""  # set when create --registries mounts the file in an existing cluster

hk() { kubectl --context "$HOST_CONTEXT" "$@"; }

# Text from inside a cluster must not be able to control the terminal. clean is a filter that
# removes control characters except newline and tab (also the two-byte ones, U+0080 to U+009F);
# plain does the same for its arguments, on one line, so nothing can pass for another message.
clean() { LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed $'s/\302[\200-\237]//g'; }
plain() { printf '%s' "$*" | tr '\n' ' ' | clean; }

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$(plain "$*")"; }
ok()   { printf '\033[1;32m    OK: %s\033[0m\n' "$(plain "$*")"; }
warn() { printf '\033[1;33m    WARN: %s\033[0m\n' "$(plain "$*")"; }
die()  { printf '\033[1;31m    ERROR: %s\033[0m\n' "$(plain "$*")" >&2; exit 1; }

dry()   { [[ "$DRY_RUN" == true ]]; }
would() { printf '\033[1;36m    DRY-RUN: would %s\033[0m\n' "$(plain "$*")"; }

# Ask before something irreversible. $1 = the word to type (cluster or pool name),
# remaining arguments = what will be removed, one line each. Skipped with --yes or
# ASSUME_YES=true; refused when nobody can answer (no terminal on stdin).
confirm() {
  local word="$1" line reply
  shift
  printf '\n\033[1;31m    This permanently removes:\033[0m\n'
  for line in "$@"; do printf '      - %s\n' "$(plain "$line")"; done
  if [[ "$ASSUME_YES" == true ]]; then echo "    (confirmed with --yes)"; return 0; fi
  [[ -t 0 ]] || die "not confirmed: no terminal to ask on; rerun with --yes to delete without asking"
  printf '    Type %s to confirm: ' "'$word'"
  read -r reply || reply=""
  [[ "$reply" == "$word" ]] || die "not confirmed; nothing was changed"
}

usage() {
  sed -n '4,/^#[[:space:]]*HOST_CONTEXT=/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit "${1:-1}"
}

need() { command -v "$1" >/dev/null 2>&1 || die "'$1' not found in PATH (run '$0 doctor')"; }

# ---- validation ---------------------------------------------------------------
#
# Every value that ends up in YAML, JSON, CoreDNS config or a command line is checked
# first, so a typo cannot break DNS or inject extra fields or flags.

DNS_LABEL_RE='[a-z0-9]([-a-z0-9]*[a-z0-9])?'
VERSION_RE='^v?[0-9]+(\.[0-9]+){2}(-[0-9A-Za-z.]+)?$'
# A whole number without leading zeros (bash reads 08 as a bad octal number)
NUM_RE='^(0|[1-9][0-9]*)$'
# create --k3s-version: v1.34, or v1.34.3 with optionally -rc1 and +k3s1 (or -k3s1)
K3S_VERSION_RE='^v?1\.[0-9]+(\.[0-9]+(-rc[0-9]+)?([-+]k3s[0-9]+)?)?$'
# Kubernetes label: optional DNS prefix, name, and an optional value
LABEL_RE='^([a-z0-9]([-a-z0-9.]*[a-z0-9])?/)?[A-Za-z0-9]([-A-Za-z0-9_.]*[A-Za-z0-9])?=([A-Za-z0-9]([-A-Za-z0-9_.]*[A-Za-z0-9])?)?$'

valid_label() { [[ "$1" =~ $LABEL_RE ]] || die "invalid label (key=value): $1"; }

valid_dns_name() { # $1 = value, $2 = setting name
  [[ "$1" =~ ^($DNS_LABEL_RE\.)*$DNS_LABEL_RE$ ]] && ((${#1} <= 253)) \
    || die "$2 must be a DNS name (lowercase letters, digits, '-' and '.'): '$1'"
}

valid_version() { # $1 = value, $2 = setting name; empty and "latest" are fine
  [[ -z "$1" || "$1" == latest || "$1" =~ $VERSION_RE ]] || die "$2 must be a version like v1.2.3 or 'latest': '$1'"
}

# Extra annotations for Rancher, split into words without globbing; set EXTRA_ANN.
parse_extra_annotations() {
  local x
  EXTRA_ANN=()
  read -r -a EXTRA_ANN <<<"$EXTRA_MGMT_ANNOTATIONS"
  for x in ${EXTRA_ANN[@]+"${EXTRA_ANN[@]}"}; do
    [[ "$x" =~ ^([a-z0-9]([-a-z0-9.]*[a-z0-9])?/)?[A-Za-z0-9]([-A-Za-z0-9_.]*[A-Za-z0-9])?=[^[:space:]]*$ ]] \
      || die "EXTRA_MGMT_ANNOTATIONS: '$x' is not a key=value annotation"
  done
}

validate_settings() {
  valid_dns_name "$RANCHER_HOST" RANCHER_HOST
  [[ "$RANCHER_HOST" == *.* ]] || die "RANCHER_HOST must contain a domain, e.g. rancher.my.lab"
  valid_dns_name "$EXPOSE_DOMAIN" EXPOSE_DOMAIN
  [[ "$CA_DIR" == /* ]] || die "CA_DIR must be an absolute path: '$CA_DIR'"
  [[ "$FLEET_NS" =~ ^$DNS_LABEL_RE$ ]]      || die "FLEET_NS must be a namespace name: '$FLEET_NS'"
  [[ "$K3K_NAMESPACE" =~ ^$DNS_LABEL_RE$ ]] || die "K3K_NAMESPACE must be a namespace name: '$K3K_NAMESPACE'"
  valid_version "$K3K_VERSION" K3K_VERSION
  valid_version "$RANCHER_VERSION" RANCHER_VERSION
  valid_version "$CERT_MANAGER_VERSION" CERT_MANAGER_VERSION
  case "$RANCHER_CHANNEL" in stable|latest|alpha) ;; *) die "RANCHER_CHANNEL must be stable, latest or alpha" ;; esac
  [[ "$CREATE_TIMEOUT" =~ ^[0-9]+[smh]$ ]]      || die "CREATE_TIMEOUT must look like 10m: '$CREATE_TIMEOUT'"
  [[ "$POLICY_SETTLE_SECONDS" =~ $NUM_RE ]]   || die "POLICY_SETTLE_SECONDS must be a number"
  local v
  for v in "$STORAGE_IMAGE" "$STORAGE_HELPER_IMAGE"; do
    [[ "$v" =~ ^[a-z0-9][-a-z0-9./:@_]*$ ]] || die "STORAGE_IMAGE and STORAGE_HELPER_IMAGE must be image references: '$v'"
  done
  [[ "$TEST_IMAGE" =~ ^[a-z0-9][-a-z0-9./:@_]*$ ]] || die "TEST_IMAGE is not an image reference: '$TEST_IMAGE'"
  [[ "$DOCTOR_PERF" == true || "$DOCTOR_PERF" == false ]] || die "DOCTOR_PERF must be true or false"
  [[ "$K3KCLI_UNVERIFIED" == true || "$K3KCLI_UNVERIFIED" == false ]] || die "K3KCLI_UNVERIFIED must be true or false"
  [[ "$PERF_SECONDS" =~ ^[1-9][0-9]*$ ]] && ((PERF_SECONDS <= 120)) || die "PERF_SECONDS must be a number from 1 to 120"
  [[ "$STATUS_TIMEOUT" =~ ^[1-9][0-9]*$ ]] && ((STATUS_TIMEOUT <= 60)) || die "STATUS_TIMEOUT must be a number from 1 to 60"
  parse_extra_annotations
}

vc_ns()         { echo "k3k-$1"; }
vc_kubeconfig() { echo "$KUBECONFIG_DIR/k3k-$1-$1-kubeconfig.yaml"; }
# Its errors are the cluster's own text, so they go through clean; the exit status is kubectl's.
vk() {
  local name="$1" rc=0
  shift
  { kubectl --kubeconfig "$(vc_kubeconfig "$name")" "$@" 2>&1 >&3 3>&- | clean >&2; rc="${PIPESTATUS[0]}"; } 3>&1 || true
  return "$rc"
}

# ---- platform ---------------------------------------------------------------

platform() {
  case "$(uname -s)" in
    Darwin) echo macos ;;
    Linux)  if grep -qi microsoft /proc/version 2>/dev/null; then echo wsl; else echo linux; fi ;;
    *)      echo unknown ;;
  esac
}

cli_os() { case "$(uname -s)" in Darwin) echo darwin ;; *) echo linux ;; esac; }

cli_arch() {
  case "$(uname -m)" in
    x86_64|amd64)  echo amd64 ;;
    arm64|aarch64) echo arm64 ;;
    *)             uname -m ;;
  esac
}

hosts_hint() {
  case "$(platform)" in
    wsl)   printf '%s\n' "add '127.0.0.1 $RANCHER_HOST' to C:\\Windows\\System32\\drivers\\etc\\hosts (browser) and to /etc/hosts in WSL (CLI)" ;;
    *)     echo "add '127.0.0.1 $RANCHER_HOST' to /etc/hosts" ;;
  esac
}

# Does RANCHER_HOST resolve on this machine? Prints the address it resolves to.
local_resolve() {
  local addr=""
  if command -v getent >/dev/null 2>&1; then
    addr="$(getent hosts "$RANCHER_HOST" 2>/dev/null | awk '{print $1; exit}')"
  elif command -v dscacheutil >/dev/null 2>&1; then
    addr="$(dscacheutil -q host -a name "$RANCHER_HOST" 2>/dev/null | awk '/^ip_address:/{print $2; exit}')"
  else
    addr="$(awk -v h="$RANCHER_HOST" '$1 !~ /^#/ {for (i=2;i<=NF;i++) if ($i==h) {print $1; exit}}' /etc/hosts)"
  fi
  [[ -n "$addr" ]] && echo "$addr"
}

# Explain why https://RANCHER_HOST/ping fails: name resolution or Rancher itself.
reach_hint() {
  if [[ -z "$(local_resolve || true)" ]]; then
    hosts_hint
  elif ! rancher_installed; then
    echo "Rancher is not installed on the host cluster (run '$0 install-rancher')"
  else
    echo "$RANCHER_HOST resolves, but Rancher does not answer; check: kubectl --context $HOST_CONTEXT -n cattle-system get pods"
  fi
}

# ---- k3kcli without changing the user's current kube context -----------------

TMP_KUBECONFIG=""
TMP_CA=""
TMP_TLS=""      # private directory while certificates are made
# Printed when the script fails after this is set (e.g. import after a successful create).
FAIL_HINT=""
cleanup() {
  local rc=$?
  [[ -z "$TMP_KUBECONFIG" ]] || rm -f "$TMP_KUBECONFIG"
  [[ -z "$TMP_CA" ]] || rm -f "$TMP_CA"
  if [[ -n "$TMP_TLS" ]]; then rm -f "$TMP_TLS"/{conf,key,csr,crt,ca}; rmdir "$TMP_TLS" 2>/dev/null || true; fi
  if ((rc)) && [[ -n "$FAIL_HINT" ]]; then
    printf '\033[1;33m    %s\033[0m\n' "$FAIL_HINT" >&2
  fi
  drop_kubeconfig_backup "$rc"
  return 0
}

# Must run in the main shell (not inside $(...) or a subshell), otherwise
# TMP_KUBECONFIG is lost and the trap cannot remove the file.
host_kubeconfig() {
  if [[ -z "$TMP_KUBECONFIG" ]]; then
    TMP_KUBECONFIG="$(mktemp "${TMPDIR:-/tmp}/rank3k.XXXXXX")"
    kubectl config view --minify --flatten --context "$HOST_CONTEXT" > "$TMP_KUBECONFIG" \
      || die "cannot export kube context '$HOST_CONTEXT'"
  fi
}

# Global flag appended at the end; cobra accepts flags after arguments.
kk() {
  [[ -n "$TMP_KUBECONFIG" ]] || die "internal: host_kubeconfig not called before kk"
  k3kcli "$@" --kubeconfig "$TMP_KUBECONFIG"
}

# ---- shared checks ----------------------------------------------------------

kubeconfig_hint() {
  [[ -z "$ORIG_KUBECONFIG" ]] \
    || printf ' (contexts are read from ~/.kube/config; KUBECONFIG=%s is ignored)' "$ORIG_KUBECONFIG"
}

# The host cluster answers; checked once per run.
need_host() {
  local cause
  [[ -z "$HOST_OK" ]] || return 0
  if ! hk get nodes >/dev/null 2>&1; then
    cause="$(host_cause)"
    if [[ "$cause" == wsl-off ]] && offer_wsl_integration; then HOST_OK=1; return 0; fi
    if [[ "$cause" == not-running || "$cause" == vm-error ]] && offer_rd_start "$cause"; then
      HOST_OK=1; return 0
    fi
    die "cannot reach host cluster with context '$HOST_CONTEXT': $(host_hint "$cause")$(kubeconfig_hint)"
  fi
  HOST_OK=1
}

# ---- Rancher Desktop diagnosis --------------------------------------------------
#
# When the host cluster does not answer, ask Rancher Desktop why. On WSL that takes the
# Windows rdctl.exe: the Linux rdctl inside WSL cannot reach Rancher Desktop's API.

# This Windows user's %LOCALAPPDATA% as a WSL path; empty when Windows cannot be asked.
win_localappdata() {
  local d
  # From /mnt/c, so cmd.exe does not warn about a WSL working directory.
  d="$(cd /mnt/c 2>/dev/null && cmd.exe /d /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r' || true)"
  [[ "$d" == [A-Za-z]:\\* ]] || return 0
  wslpath -u "$d" 2>/dev/null || true
}

# Machine-wide Rancher Desktop install on Windows, and rdctl.exe inside an install
RD_WIN_MACHINE_DIR="/mnt/c/Program Files/Rancher Desktop"
RD_WIN_RDCTL="resources/resources/win32/bin/rdctl.exe"

find_rdctl() {
  local c la
  if [[ "$(platform)" == wsl ]]; then
    # The machine-wide install (only admins can write there), else the per-user install
    # of this Windows user. Never another user's profile: rank3k runs what it finds.
    c="$RD_WIN_MACHINE_DIR/$RD_WIN_RDCTL"
    [[ -x "$c" ]] && { echo "$c"; return 0; }
    la="$(win_localappdata)"
    c="$la/Programs/Rancher Desktop/$RD_WIN_RDCTL"
    [[ -n "$la" && -x "$c" ]] && { echo "$c"; return 0; }
    return 1
  fi
  command -v rdctl 2>/dev/null && return 0
  [[ -x "$HOME/.rd/bin/rdctl" ]] && echo "$HOME/.rd/bin/rdctl"
}

# Rancher Desktop settings (JSON) on stdout; fails when Rancher Desktop is not running.
rd_settings() {
  local out
  out="$("$1" list-settings </dev/null 2>/dev/null | tr -d '\r')" && [[ "$out" == "{"* ]] && echo "$out"
}

# The VM state Rancher Desktop reports: STARTED, STARTING, STOPPING, STOPPED, ERROR, ...
# Empty when Rancher Desktop does not tell.
rd_vm_state() {
  "$1" api /v1/backend_state </dev/null 2>/dev/null | tr -d '\r' | sed -n 's/.*"vmState" *: *"\([A-Z_]*\)".*/\1/p'
}

# kubernetes.enabled from the settings on stdin: true or false
rd_kube_enabled() {
  sed -n '/^  "kubernetes": {/,/^  }/p' | awk '/^    "enabled":/ {print ($0 ~ /true/) ? "true" : "false"; exit}'
}

# Is WSL integration on for distro $1? Settings on stdin; prints true or false.
rd_wsl_integration() {
  awk -v d="\"$1\":" '/"integrations": {/ {in_i = 1; next}
    in_i && /}/ {exit}
    in_i && $1 == d {print ($2 ~ /true/) ? "true" : "false"; found = 1; exit}
    END {if (!found) print "false"}'
}

context_exists() { grep -qxF "$HOST_CONTEXT" <<<"$(kubectl config get-contexts -o name 2>/dev/null)"; }

# Why the host cluster does not answer: other-context, no-rdctl, not-running, vm-error,
# k8s-off, wsl-off, no-context or starting.
host_cause() {
  local rd settings
  [[ "$HOST_CONTEXT" == rancher-desktop ]] || { echo other-context; return 0; }
  rd="$(find_rdctl || true)"
  [[ -n "$rd" ]] || { echo no-rdctl; return 0; }
  settings="$(rd_settings "$rd")" || { echo not-running; return 0; }
  # The app (and its API) can run while its VM is stopped or broken, e.g. after
  # 'wsl --shutdown'.
  case "$(rd_vm_state "$rd")" in
    ERROR)            echo vm-error; return 0 ;;
    STOPPED|STOPPING) echo not-running; return 0 ;;
  esac
  [[ "$(rd_kube_enabled <<<"$settings")" == true ]] || { echo k8s-off; return 0; }
  if [[ "$(platform)" == wsl && -n "${WSL_DISTRO_NAME:-}" \
        && "$(rd_wsl_integration "$WSL_DISTRO_NAME" <<<"$settings")" != true ]]; then
    echo wsl-off; return 0
  fi
  context_exists || { echo no-context; return 0; }
  echo starting
}

host_hint() {
  case "$1" in
    other-context) echo "check it with: kubectl --context $HOST_CONTEXT get nodes" ;;
    no-rdctl)      echo "is Rancher Desktop installed and running, with Kubernetes enabled?" ;;
    not-running)   echo "Rancher Desktop is not running; start it and wait until Kubernetes is ready" ;;
    vm-error)      echo "Rancher Desktop is in an error state (this happens after 'wsl --shutdown'); restart it: quit and start Rancher Desktop, or: rdctl shutdown, then rdctl start" ;;
    k8s-off)       echo "Kubernetes is turned off in Rancher Desktop; turn it on under Preferences > Kubernetes (or: rdctl set --kubernetes.enabled=true)" ;;
    wsl-off)       echo "WSL integration for '$WSL_DISTRO_NAME' is off in Rancher Desktop, so ~/.kube/config has no '$HOST_CONTEXT' context; turn it on under Preferences > WSL > Integrations" ;;
    no-context)    echo "the kubeconfig ~/.kube/config has no context '$HOST_CONTEXT'; restart Rancher Desktop, or set HOST_CONTEXT=..." ;;
    *)             echo "Rancher Desktop is running, but Kubernetes does not answer yet; wait until it is ready and try again" ;;
  esac
}

# Rancher Desktop is stopped or in an error state: offer to (re)start it (only on a
# terminal, never in a dry run), then wait for Kubernetes. Returns 0 once it answers.
offer_rd_start() {
  local cause="$1" rd reply i what=Start
  [[ -t 0 ]] && ! dry || return 1
  rd="$(find_rdctl)" || return 1
  [[ "$cause" == vm-error ]] && what=Restart
  warn "$(host_hint "$cause")"
  printf '    %s Rancher Desktop now? [y/N] ' "$what"
  read -r reply || reply=""
  [[ "$reply" == [yY] || "$reply" == [yY][eE][sS] ]] || return 1
  if [[ "$cause" == vm-error ]]; then
    echo "    shutting down Rancher Desktop..."
    "$rd" shutdown </dev/null >/dev/null 2>&1 || true
  fi
  echo "    starting Rancher Desktop and waiting for Kubernetes (up to 10 minutes)..."
  # rdctl start keeps running on some platforms; it is not needed once the app is up.
  ( "$rd" start </dev/null >/dev/null 2>&1 & )
  for ((i = 0; i < 120; i++)); do
    hk get nodes >/dev/null 2>&1 && break
    # After a factory reset the VM starts but WSL integration is off: no context to wait for.
    if ((i % 6 == 5)) && [[ "$(host_cause)" == wsl-off ]]; then
      ok "Rancher Desktop is running"
      offer_wsl_integration && break
      die "cannot reach host cluster with context '$HOST_CONTEXT': $(host_hint wsl-off)"
    fi
    sleep 5
  done
  hk get nodes >/dev/null 2>&1 || die "Kubernetes still does not answer after 10 minutes: $(host_hint "$(host_cause)")"
  ok "Rancher Desktop is running"
  [[ "${RANK3K_CMD:-}" == recover ]] \
    || echo "    note: virtual clusters may need '$0 recover' once their agents are back"
}

# WSL integration is off: offer to turn it on (only on a terminal, never in a dry run),
# then wait for the context. Returns 0 once the host cluster answers.
offer_wsl_integration() {
  local rd settings ver reply i
  [[ -t 0 ]] && ! dry || return 1
  [[ "$WSL_DISTRO_NAME" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  rd="$(find_rdctl)" && settings="$(rd_settings "$rd")" || return 1
  ver="$(awk '/^  "version":/ {gsub(/[^0-9]/, ""); print; exit}' <<<"$settings")"
  [[ -n "$ver" ]] || return 1
  warn "$(host_hint wsl-off)"
  printf '    Turn on WSL integration for %s now? [y/N] ' "'$WSL_DISTRO_NAME'"
  read -r reply || reply=""
  [[ "$reply" == [yY] || "$reply" == [yY][eE][sS] ]] || return 1
  "$rd" api /v1/settings -X PUT </dev/null -b "{\"version\":$ver,\"WSL\":{\"integrations\":{\"$WSL_DISTRO_NAME\":true}}}" >/dev/null \
    || die "rdctl could not change the setting; turn it on under Preferences > WSL > Integrations"
  echo "    waiting for Rancher Desktop to write the '$HOST_CONTEXT' context (up to 2 minutes)..."
  for ((i = 0; i < 60; i++)); do
    hk get nodes >/dev/null 2>&1 && { ok "WSL integration on, host cluster reachable"; return 0; }
    sleep 2
  done
  die "WSL integration is on, but the host cluster still does not answer; check Rancher Desktop"
}

preflight() {
  need kubectl; need k3kcli; need curl
  grep -qi k3kcli <<<"$(k3kcli --version 2>/dev/null)" \
    || die "'k3kcli' is not the k3k CLI (controller binary?); run '$0 install-cli'"
  need_host
  controller_installed || die "k3k controller not found in namespace $K3K_NAMESPACE; run '$0 install-k3k'"
  local ver
  ver="$(controller_version)"
  ! k3k_too_old "$ver" || die "k3k $ver is not supported, rank3k needs $K3K_MIN or newer; run '$0 install-k3k latest'"
  grep -q . <<<"$(hk -n kube-system get pods -l app.kubernetes.io/name=traefik -o name 2>/dev/null)" \
    || die "no Traefik pod with label app.kubernetes.io/name=traefik on the host"
  host_kubeconfig
}

traefik_ip() {
  local ip
  ip="$(hk -n kube-system get svc traefik -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
  [[ -n "$ip" ]] || die "could not read Traefik ClusterIP on the host"
  [[ "$ip" =~ ^[0-9a-f.:]+$ ]] || die "Traefik ClusterIP on the host is not an IP address: '$ip'"
  echo "$ip"
}

workstation_reaches_rancher() {
  [[ "$(curl -sk --max-time 10 "https://$RANCHER_HOST/ping" 2>/dev/null || true)" == "pong" ]]
}

# "kubectl get" returns 0 even when nothing is found, so check for actual output.
# Rancher is optional: without it rank3k creates clusters but does not import them.
# Only a NotFound means "not installed"; any other error stops, so a hiccup never
# silently skips an import.
# Prints installed, absent, or "error <message>"
rancher_install_state() {
  local out
  if out="$(hk -n cattle-system get deploy rancher -o name 2>&1)"; then echo installed
  elif [[ "$out" == *NotFound* ]]; then echo absent
  else echo "error $(head -1 <<<"$out")"; fi
}

rancher_installed() {
  local st
  st="$(rancher_install_state)"
  case "$st" in
    installed) return 0 ;;
    absent) return 1 ;;
    *) die "cannot check whether Rancher is installed: ${st#error }" ;;
  esac
}

# Container runtime of the host node, e.g. containerd://2.3.7 or docker://28.1.1.
host_runtime() {
  hk get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}' 2>/dev/null || true
}

# Rancher Desktop's command line. In WSL the Linux one can fail to reach the app on Windows.
rdctl_name() { if [[ "$(platform)" == wsl ]]; then echo rdctl.exe; else echo rdctl; fi; }

# Virtual mode runs K3s servers and agents, each with its own kubelet, in pods. Under
# dockerd (cgroup v2) a pod gets a private cgroup namespace: k3k then sees cgroup "/" and
# sets cgroup-root=/, and the kubelet fails with "cannot enter cgroupv2
# /sys/fs/cgroup/kubepods ... invalid state". Refuse instead of failing later.
need_containerd() {
  local rt
  rt="$(host_runtime)"
  [[ "$rt" != docker://* ]] \
    || die "virtual mode does not work when the host runs dockerd ($rt): the k3k pods get a private cgroup namespace and their kubelet cannot start; switch Rancher Desktop to containerd (Preferences > Container Engine, or: $(rdctl_name) set --container-engine.name=containerd), or use shared mode"
}

controller_installed() {
  [[ -n "$(hk -n "$K3K_NAMESPACE" get deploy -o name 2>/dev/null || true)" ]]
}

controller_version() {
  local v
  v="$(hk -n "$K3K_NAMESPACE" get deploy -o jsonpath='{.items[*].spec.template.spec.containers[*].image}' 2>/dev/null \
    | tr ' ' '\n' | grep -E '(^|/)k3k:' | head -1 | sed -e 's/@.*//' -e 's/.*://' || true)"
  # Only a version: it goes into download URLs and version checks.
  if [[ "$v" =~ $VERSION_RE ]]; then echo "$v"; fi
}

# Is k3k version $1 older than rank3k supports? An unknown (empty) version is not.
k3k_too_old() { [[ -n "$1" ]] && (($(ver_cmp "$1" "$K3K_MIN") < 0)); }

# ---- DNS ----------------------------------------------------------------------

# Add (or update) the rancher.server key in coredns-custom without touching other keys.
# $1 = kubectl wrapper (hk or "vk <name>"), $2 = Traefik IP
apply_coredns_entry() {
  local ip="$2" block cur
  local -a kc
  [[ "$ip" =~ ^[0-9a-f.:]+$ ]] || die "no valid Traefik IP for the DNS entry: '$ip'"
  read -r -a kc <<<"$1"
  block="${RANCHER_HOST}:53 {
  errors
  hosts {
    ${ip} ${RANCHER_HOST}
  }
}
"
  if ! grep -q 'import /etc/coredns/custom/\*.server' \
       <<<"$("${kc[@]}" -n kube-system get configmap coredns -o jsonpath='{.data.Corefile}')"; then
    die "Corefile has no '*.server' import; coredns-custom would be ignored"
  fi
  # A merge patch changes only the rancher.server key. (kubectl apply would remove keys
  # that an earlier 'kubectl apply' by someone else recorded.) Restart only when the entry
  # changed, so reruns leave DNS alone.
  if "${kc[@]}" -n kube-system get configmap coredns-custom -o name >/dev/null 2>&1; then
    cur="$("${kc[@]}" -n kube-system get configmap coredns-custom -o jsonpath='{.data.rancher\.server}')"
    if [[ "$cur" == "${block%$'\n'}" ]]; then echo "    coredns-custom unchanged"; return 0; fi
    # The block holds only validated host names and an IP: no quotes or backslashes.
    "${kc[@]}" -n kube-system patch configmap coredns-custom --type merge \
      -p "{\"data\":{\"rancher.server\":\"${block//$'\n'/\\n}\"}}" >/dev/null
    echo "    coredns-custom updated"
  else
    "${kc[@]}" -n kube-system create configmap coredns-custom --from-literal=rancher.server="$block" >/dev/null
    echo "    coredns-custom created"
  fi
  "${kc[@]}" -n kube-system rollout restart deployment coredns >/dev/null
  "${kc[@]}" -n kube-system rollout status deployment coredns --timeout=180s
}

host_setup() {
  local ip
  need kubectl
  need_host
  ip="$(traefik_ip)" || exit 1
  if dry; then
    would "add DNS entry $RANCHER_HOST -> $ip to kube-system/coredns-custom on the host"
    return 0
  fi
  log "Adding DNS entry $RANCHER_HOST -> $ip on the host cluster"
  apply_coredns_entry hk "$ip"
  ok "host coredns-custom entry applied"
  workstation_reaches_rancher && ok "workstation reaches https://$RANCHER_HOST" \
    || warn "workstation cannot reach https://$RANCHER_HOST/ping: $(reach_hint)"
}

apply_dns() {
  local name="$1" ip="$2"
  log "Adding DNS entry $RANCHER_HOST -> $ip inside '$name'"
  wait_coredns "$name" || die "CoreDNS in '$name' is not ready; check: kubectl --kubeconfig $(vc_kubeconfig "$name") -n kube-system get pods"
  apply_coredns_entry "vk $name" "$ip"
  ok "coredns-custom applied"
}

# ---- network policy -----------------------------------------------------------

apply_netpol() {
  local name="$1" ns
  ns="$(vc_ns "$name")"
  log "Allowing egress from '$name' pods to Traefik (host namespace $ns)"
  # Virtual-mode agent pods do not carry k3k.io/clusterName, so there the policy is a
  # harmless no-op. The connectivity test afterwards decides pass or fail.
  hk apply -f - >/dev/null <<EOF
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-egress-to-traefik
  namespace: ${ns}
spec:
  podSelector:
    matchExpressions:
    - key: k3k.io/clusterName
      operator: Exists
  policyTypes:
  - Egress
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:
        matchLabels:
          app.kubernetes.io/name: traefik
    # Only HTTPS: the Rancher agent needs nothing else.
    ports:
    - protocol: TCP
      port: websecure
EOF
  ok "NetworkPolicy allow-egress-to-traefik applied"
}

# ---- create / test ------------------------------------------------------------

# --k3s-version. K3s names its releases v1.34.3+k3s1 and its images v1.34.3-k3s1; k3k wants
# the image tag. An exact version as image tag, "+k3s1" added when left out; $1 = version
k3s_tag() {
  local v="v${1#v}"
  v="${v/+/-}"
  [[ "$v" == *-k3s* ]] || v+="-k3s1"
  echo "$v"
}

# Set K3S_TAG for K3S_VERSION: a minor version (v1.34) becomes its newest patch release. Checks
# that the image exists, because with a wrong tag the server pod would only fail to pull it
# until CREATE_TIMEOUT. Without an answer from Docker Hub (offline, a mirror) it goes on.
resolve_k3s_version() {
  local url code
  K3S_TAG=""
  [[ -n "$K3S_VERSION" ]] || return 0
  need curl
  if [[ "$K3S_VERSION" =~ ^v?1\.[0-9]+$ ]]; then
    # K3s' release channels; each redirects to .../releases/tag/<release>
    url="$(curl -sS -m 20 --proto '=https' -o /dev/null -w '%{http_code} %{redirect_url}' \
      "https://update.k3s.io/v1-release/channels/v${K3S_VERSION#v}" 2>/dev/null || true)"
    [[ "$url" != 404* ]] || die "there is no K3s release v${K3S_VERSION#v}"
    url="${url##*/}"; url="${url//%2[Bb]/+}"
    [[ "$url" =~ $K3S_VERSION_RE && "$url" == *k3s* ]] \
      || die "could not look up the newest K3s v${K3S_VERSION#v} (offline?); give an exact version, e.g. v${K3S_VERSION#v}.1+k3s1"
    K3S_TAG="$(k3s_tag "$url")"
  else
    K3S_TAG="$(k3s_tag "$K3S_VERSION")"
  fi
  code="$(curl -sS -m 20 --proto '=https' -o /dev/null -w '%{http_code}' \
    "https://hub.docker.com/v2/repositories/rancher/k3s/tags/$K3S_TAG" 2>/dev/null || true)"
  case "$code" in
    200) ;;
    404) die "there is no K3s image rancher/k3s:$K3S_TAG; see https://github.com/k3s-io/k3s/releases" ;;
    *)   warn "could not check that rancher/k3s:$K3S_TAG exists (Docker Hub does not answer)" ;;
  esac
}

# The K3s version of an existing cluster, as image tag: the one it was created with, or else
# the host's version at that time. Empty while k3k has not set it yet. $1 = name
cluster_k3s_tag() {
  local spec host
  IFS='|' read -r spec host <<<"$(cluster_field "$1" '{.spec.version}{"|"}{.status.hostVersion}')"
  if [[ -n "$spec" ]]; then echo "$spec"
  elif [[ -n "$host" ]]; then echo "$host-k3s1"; fi
}

# create on an existing cluster never changes its K3s version: that would replace every node.
# So --k3s-version must be the version it has (or its minor version). $1 = name
check_k3s_version() {
  local have
  [[ -n "$K3S_VERSION" ]] || return 0
  have="$(cluster_k3s_tag "$1")"
  [[ -n "$have" ]] || return 0
  if [[ "$K3S_VERSION" =~ ^v?1\.[0-9]+$ ]]; then
    [[ "$have" != "v${K3S_VERSION#v}."* ]] || return 0
  else
    [[ "$have" != "$(k3s_tag "$K3S_VERSION")" ]] || return 0
  fi
  die "'$1' already exists with K3s $have; create does not change the version of an existing cluster (see $DOCS_URL/clusters.md#k3s-version)"
}

# Agents k3k itself runs in a new cluster: none with --zones, where every zone is a pool, or
# with --storage node or shared, because k3k cannot give its agents a volume.
new_own_agents() { if [[ -n "$ZONES" || "$STORAGE" != emptydir ]]; then echo 0; else echo "$AGENTS"; fi; }

# k3kcli arguments for MODE/SERVERS/AGENTS/ZONES/K3S_TAG; sets CREATE_ARGS, AGENT_ARGS, SERVER_ARGS.
create_args() {
  local a
  SERVER_ARGS=()
  CREATE_ARGS=(--mode "$MODE" --servers "$SERVERS" --timeout "$CREATE_TIMEOUT")
  [[ -z "$K3S_TAG" ]] || CREATE_ARGS+=(--version "$K3S_TAG")
  # Without the first two, the agents' kubelet shares the host cgroup root, treats host
  # pods as orphans, gets its own containerd killed and restarts in a loop.
  AGENT_ARGS=(--kubelet-arg=cgroups-per-qos=false --kubelet-arg=enforce-node-allocatable=)
  # Servers have no zone. Without the taint, apps could land there and escape a zone outage.
  # K3s' own components (CoreDNS, Traefik, ...) tolerate it.
  # With shared storage too: servers do not have the volume.
  [[ -z "$ZONES" && "$STORAGE" != shared ]] || SERVER_ARGS+=("--node-taint=$SERVER_TAINT")
  [[ "$STORAGE" != shared ]] || SERVER_ARGS+=("$NO_LOCAL_STORAGE")
  if [[ "$MODE" == virtual ]]; then
    CREATE_ARGS+=(--agents "$(new_own_agents)")
    for a in ${SERVER_ARGS[@]+"${SERVER_ARGS[@]}"}; do CREATE_ARGS+=(--server-args "$a"); done
    for a in "${AGENT_ARGS[@]}"; do CREATE_ARGS+=(--agent-args "$a"); done
  fi
}

# --registries: a readable file of reasonable size. Its content goes into a Secret as it
# is (K3s reads it); it never reaches YAML, JSON or a command line.
valid_registries_file() {
  [[ -f "$1" && -r "$1" ]] || die "--registries: cannot read the file '$1'"
  (($(wc -c <"$1") <= 65536)) || die "--registries: '$1' is larger than 64 KiB; is it a registries.yaml?"
}

# The k3k Cluster that 'k3kcli cluster create' makes from CREATE_ARGS in virtual mode,
# plus the --registries file as a secret mount. k3kcli cannot mount files, so with
# --registries rank3k creates the Cluster itself. Needs create_args. $1 = name
cluster_manifest() {
  local a x version=""
  [[ -z "$K3S_TAG" ]] || version=$'\n'"  version: \"$K3S_TAG\""
  cat <<EOF
apiVersion: k3k.io/v1beta1
kind: Cluster
metadata:
  name: "$1"
  namespace: "$(vc_ns "$1")"
spec:
  mode: virtual$version
  servers: $SERVERS
  agents: $(new_own_agents)
  serverArgs: [$(x=""; for a in ${SERVER_ARGS[@]+"${SERVER_ARGS[@]}"}; do printf '%s"%s"' "$x" "$a"; x=", "; done)]
  agentArgs:
$(for a in "${AGENT_ARGS[@]}"; do printf '  - "%s"\n' "$a"; done)
  expose:
    nodePort: {}
  tlsSANs:
  - 127.0.0.1
  persistence:
    type: dynamic
    storageRequestSize: 2G
  secretMounts:
  - secretName: $REGISTRIES_SECRET
    mountPath: $REGISTRIES_PATH
    subPath: registries.yaml
EOF
}

# Namespace and Secret with the --registries file (created or updated); $1 = name
apply_registries_secret() {
  local ns
  ns="$(vc_ns "$1")"
  hk create namespace "$ns" --dry-run=client -o yaml | hk apply -f - >/dev/null
  hk -n "$ns" create secret generic "$REGISTRIES_SECRET" --from-file=registries.yaml="$REGISTRIES" \
    --dry-run=client -o yaml | hk apply -f - >/dev/null
  hk -n "$ns" label secret "$REGISTRIES_SECRET" app.kubernetes.io/managed-by=rank3k --overwrite >/dev/null
}

# --registries on an existing cluster: update the file, and mount it when the cluster does
# not have it yet (k3k then restarts the nodes). $1 = name
update_registries() {
  local name="$1" ns mounts
  ns="$(vc_ns "$name")"
  [[ "$MODE" == virtual ]] || die "--registries needs a virtual-mode cluster; '$name' is $MODE"
  apply_registries_secret "$name"
  mounts="$(hk -n "$ns" get clusters.k3k.io "$name" -o jsonpath='{.spec.secretMounts[*].secretName}')"
  if [[ " $mounts " == *" $REGISTRIES_SECRET "* ]]; then
    ok "registries updated from $REGISTRIES; the nodes read it when they (re)start"
    return 0
  fi
  local m="{\"secretName\":\"$REGISTRIES_SECRET\",\"mountPath\":\"$REGISTRIES_PATH\",\"subPath\":\"registries.yaml\"}"
  if [[ -z "$mounts" ]]; then
    hk -n "$ns" patch clusters.k3k.io "$name" --type merge -p "{\"spec\":{\"secretMounts\":[$m]}}" >/dev/null
  else
    hk -n "$ns" patch clusters.k3k.io "$name" --type json -p "[{\"op\":\"add\",\"path\":\"/spec/secretMounts/-\",\"value\":$m}]" >/dev/null
  fi
  REGISTRIES_ADDED=1
  warn "registries from $REGISTRIES mounted; k3k restarts the nodes of '$name' for it"
}

# After update_registries added the mount: wait until k3k has restarted the servers with it,
# so the next steps do not run into that restart. $1 = name
wait_registries_restart() {
  local ns sts="k3k-$1-server" i
  ns="$(vc_ns "$1")"
  echo "    waiting for the server(s) to restart..."
  for ((i = 0; i < 30; i++)); do
    [[ "$(hk -n "$ns" get statefulset "$sts" -o jsonpath='{.spec.template.spec.volumes}' 2>/dev/null || true)" != *"$REGISTRIES_SECRET"* ]] || break
    sleep 2
  done
  hk -n "$ns" rollout status "statefulset/$sts" --timeout="$CREATE_TIMEOUT" >/dev/null \
    || die "the server of '$1' did not restart within $CREATE_TIMEOUT; check: kubectl --context $HOST_CONTEXT -n $ns get pods"
}

# After update_registries added the mount: wait until k3k put it in the agents' pod
# template, then give it to the pools too. $1 = name; needs load_cluster.
registries_to_pools() {
  local i table
  table="$(pool_table "$1")" || exit 1
  [[ -n "$table" ]] || return 0
  for ((i = 0; i < 30; i++)); do
    [[ "$(agent_template "$1")" != *"$REGISTRIES_SECRET"* ]] || { refresh_pools "$1"; return 0; }
    sleep 2
  done
  warn "k3k has not updated the agents yet; run '$0 refresh-pools $1' in a minute, so the pools get the registries too"
}

# kubeconfig of an existing k3k cluster, written by k3kcli; $1 = name
generate_kubeconfig() {
  # It holds admin credentials; umask 077 makes it private from the start.
  ( umask 077; mkdir -p "$KUBECONFIG_DIR" \
      && kk kubeconfig generate -n "$(vc_ns "$1")" --out "$(vc_kubeconfig "$1")" "$1" >/dev/null )
}

# Wait for the server of a k3k cluster that rank3k created itself; $1 = name
wait_server() {
  local ns sts i
  ns="$(vc_ns "$1")"; sts="k3k-$1-server"
  for ((i = 0; i < 60; i++)); do
    hk -n "$ns" get statefulset "$sts" >/dev/null 2>&1 && break
    sleep 2
  done
  hk -n "$ns" rollout status "statefulset/$sts" --timeout="$CREATE_TIMEOUT" >/dev/null \
    || die "the server of '$1' did not start within $CREATE_TIMEOUT; check: kubectl --context $HOST_CONTEXT -n $ns get pods"
}

# An interrupted create with --registries left a namespace with only rank3k's registries
# Secret in it, and no k3k cluster. $1 = name
only_registries() {
  local ns out
  ns="$(vc_ns "$1")"
  [[ -n "$(hk -n "$ns" get secret -l app.kubernetes.io/managed-by=rank3k --field-selector "metadata.name=$REGISTRIES_SECRET" -o name 2>/dev/null)" ]] || return 1
  out="$(hk -n "$ns" get clusters.k3k.io -o name 2>/dev/null)" && [[ -z "$out" ]]
}

# Stops when the namespace of a deleted cluster is still being removed; $1 = name
refuse_terminating() {
  local ns
  ns="$(vc_ns "$1")"
  [[ -z "$(hk get ns "$ns" -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null)" ]] \
    || die "namespace $ns is still being removed; wait until it is gone: kubectl --context $HOST_CONTEXT get ns $ns"
}

# Sets RESUME when the k3k cluster already exists: create then continues with the steps
# after the cluster itself (DNS, NetworkPolicy, test, expose, import), so a failed create
# can simply be run again. The mode then comes from the existing cluster.
create_checks() {
  local name="$1"
  RESUME=""
  hk get ns "$(vc_ns "$name")" >/dev/null 2>&1 || return 0
  load_cluster "$name"
  if [[ -z "$CL_MODE" ]]; then
    refuse_terminating "$name"
    if only_registries "$name"; then
      [[ -z "$REGISTRIES" ]] || return 0
      die "an earlier create of '$name' with --registries was interrupted; run it again with --registries, or run '$0 delete $name' first"
    fi
    die "namespace $(vc_ns "$name") exists but has no k3k cluster '$name'; choose another name"
  fi
  RESUME=1
  [[ "$CL_MODE" == "$MODE" ]] || warn "'$name' already exists in $CL_MODE mode; continuing in $CL_MODE mode"
  MODE="$CL_MODE"
  [[ -z "$ZONES" || "$MODE" == virtual ]] || die "--zones needs a virtual-mode cluster; '$name' is $MODE"
  [[ "$STORAGE" != node || "$MODE" == virtual ]] || die "--storage node needs a virtual-mode cluster; '$name' is $MODE"
  [[ "$SERVERS" == 1 || "$SERVERS" == "${CL_SERVERS:-1}" ]] \
    || warn "'$name' already exists with ${CL_SERVERS:-1} server(s); --servers is only for a new cluster"
  SERVERS="${CL_SERVERS:-1}"
  check_k3s_version "$name"
  refuse_stopped "$name"
  check_storage "$name"
  echo "    '$name' already exists; continuing with the remaining steps"
}

# The storage of an existing cluster for a rerun of create: sets STORAGE. $1 = name
check_storage() {
  local table
  if has_shared_storage "$1"; then
    [[ -z "$STORAGE_SET" || "$STORAGE" == shared ]] \
      || die "'$1' already exists with shared storage; every pool in it uses that"
    STORAGE=shared; return 0
  fi
  [[ "$STORAGE" != shared ]] \
    || die "'$1' already exists without shared storage, and cannot get it later; create a new cluster"
  [[ -z "$STORAGE_SET" && "$MODE" == virtual ]] || return 0
  table="$(pool_table "$1")" || exit 1
  if [[ "$table" == *" --storage node"* ]]; then STORAGE=node; fi
}

create_cluster() {
  local name="$1" kcfg ready=0 want i what
  REGISTRIES_ADDED=""
  kcfg="$(vc_kubeconfig "$name")"
  create_checks "$name"
  K3S_TAG=""
  [[ -n "$RESUME" ]] || resolve_k3s_version
  create_args
  what="$SERVERS server(s), $AGENTS agent(s)"
  [[ -z "$ZONES" ]] || what="$SERVERS server(s), $ZONES zone(s) with $AGENTS agent(s) each"
  what+="${K3S_TAG:+, K3s $K3S_TAG}"
  [[ "$STORAGE" == emptydir ]] || what+=", $STORAGE storage"
  # The kubeconfig holds admin credentials; umask 077 makes it private from the start.
  if [[ -n "$RESUME" ]]; then
    log "Using the existing k3k cluster '$name' ($MODE mode)"
    [[ -z "$REGISTRIES" ]] || update_registries "$name"
    [[ -z "$REGISTRIES_ADDED" ]] || wait_registries_restart "$name"
    [[ -f "$kcfg" ]] || generate_kubeconfig "$name"
  elif [[ -n "$REGISTRIES" ]]; then
    need_containerd
    rm -f "$kcfg"   # of an earlier cluster with this name; a rerun would use it
    log "Creating k3k cluster '$name' (virtual mode, $what, registries from $REGISTRIES)"
    apply_registries_secret "$name"
    cluster_manifest "$name" | hk apply -f - >/dev/null
    wait_server "$name"
    generate_kubeconfig "$name"
  else
    [[ "$MODE" != virtual ]] || need_containerd
    if [[ "$MODE" == virtual ]]; then
      log "Creating k3k cluster '$name' (virtual mode, $what)"
    else
      log "Creating k3k cluster '$name' (shared mode, $SERVERS server(s)${K3S_TAG:+, K3s $K3S_TAG})"
    fi
    rm -f "$kcfg"
    ( umask 077; mkdir -p "$KUBECONFIG_DIR" && kk cluster create "${CREATE_ARGS[@]}" --out "$kcfg" "$name" )
  fi
  [[ -f "$kcfg" ]] || die "expected kubeconfig not found: $kcfg"
  chmod 600 "$kcfg"
  vk "$name" get --raw /readyz >/dev/null || die "virtual cluster API not reachable with $kcfg"

  # Nodes register after the API is up: virtual mode runs servers + agents as nodes,
  # shared mode a virtual kubelet node.
  if [[ -n "$RESUME" && "$MODE" == virtual ]]; then
    want=$(( ${CL_SERVERS:-1} + ${CL_AGENTS:-0} ))
  elif [[ "$MODE" == virtual ]]; then
    want=$((SERVERS + $(new_own_agents)))
  else
    want=1
  fi
  echo "    waiting for $want node(s) to be Ready..."
  for ((i = 0; i < 60; i++)); do
    ready="$(count_ready_nodes "$name" "")"
    (( ready >= want )) && break
    sleep 5
  done
  (( ready >= want )) \
    || die "only $ready of $want node(s) Ready after 5 minutes; check: kubectl --context $HOST_CONTEXT -n $(vc_ns "$name") get pods"
  [[ -z "$REGISTRIES_ADDED" ]] || registries_to_pools "$name"
  [[ "$STORAGE" != shared ]] || shared_storage "$name"
  if [[ -n "$ZONES" ]]; then create_zones "$name"
  elif [[ "$STORAGE" != emptydir ]]; then create_storage_pool "$name"; fi
  [[ "$STORAGE" != shared ]] || wait_storage "$name"
  vk "$name" get nodes -L "$ZONE_LABEL" | clean | sed 's/^/    /'
  ok "cluster ready, kubeconfig: $kcfg"
  [[ "$SERVERS" == 1 ]] || warn "with $SERVERS servers this cluster does not come back by itself after a Rancher Desktop restart; run '$0 recover $name' then"
}

# Pods of the cluster's CoreDNS: "wanted ready"; $1 = name
coredns_pods() {
  vk "$1" -n kube-system get deploy coredns -o jsonpath='{.spec.replicas}{" "}{.status.readyReplicas}' 2>/dev/null || true
}

# Wait until at least one CoreDNS pod is Ready, up to 5 minutes. Not all of them: with
# zones down there can be too few nodes, as K3s never puts two on one node. $1 = name
wait_coredns() {
  local i ready
  for ((i = 0; i < 60; i++)); do
    read -r _ ready <<<"$(coredns_pods "$1")" || true
    [[ ! "$ready" =~ ^[1-9] ]] || return 0
    sleep 5
  done
  return 1
}

# K3s runs one CoreDNS pod. When its zone goes down, the whole cluster has no DNS until
# Kubernetes replaces the pod, almost 6 minutes later. So run one per zone, at most
# MAX_DNS_PODS; K3s' own manifest spreads them over the nodes, and over zones where it can.
# Only ever raises the number. $1 = name; uses ZONES
spread_coredns() {
  local want=$((ZONES < MAX_DNS_PODS ? ZONES : MAX_DNS_PODS)) have
  wait_coredns "$1" || { warn "CoreDNS in '$1' does not start; check: kubectl --kubeconfig $(vc_kubeconfig "$1") -n kube-system get pods"; return 0; }
  read -r have _ <<<"$(coredns_pods "$1")" || true
  [[ "$have" =~ $NUM_RE ]] && ((have < want)) || return 0
  vk "$1" -n kube-system scale deploy coredns --replicas="$want" >/dev/null
  if vk "$1" -n kube-system rollout status deploy/coredns --timeout=120s >/dev/null 2>&1; then
    ok "CoreDNS runs $want pods, so DNS survives a zone outage"
  else
    warn "CoreDNS has $want pods, but not all are Ready (is a zone down?)"
  fi
}

# create --zones: a pool per zone (a in zone-a, b in zone-b, ...), all started together.
# Zones the cluster already has are left as they are, so a rerun adds only what is missing.
create_zones() {
  local name="$1" i l zone pool replicas down opts found w table
  local -a waits=() keep=()
  [[ "$STORAGE" != node ]] || keep=(--storage node)
  for ((i = 0; i < 30; i++)); do [[ -z "$(agent_template "$name")" ]] || break; sleep 2; done
  load_cluster "$name"
  table="$(pool_table "$name")" || exit 1
  for ((i = 0; i < ZONES; i++)); do
    l="${ZONE_LETTERS:i:1}"; zone="zone-$l"; found=""
    [[ "$CL_ZONE" != "$zone" ]] || found=1
    while IFS='|' read -r pool replicas down opts; do
      [[ -n "$pool" ]] || continue
      if [[ "$(opts_zone "$opts")" == "$zone" ]]; then
        found=1
        [[ -n "$down" || "$replicas" == 0 ]] || waits+=("$pool=$replicas")
        [[ "$STORAGE" != node ]] || has_node_storage "$opts" \
          || warn "pool '$pool' in $zone was made without --storage node: its volumes are lost when a node is replaced"
      elif [[ "$pool" == "$l" ]]; then
        die "'$name' already has a pool '$pool', but not in $zone; remove it or add the zone with add-pool --zone $zone"
      fi
    done <<<"$table"
    if [[ -n "$found" ]]; then ok "$zone already exists"; continue; fi
    apply_pool "$name" "$l" --agents "$AGENTS" --zone "$zone" ${keep[@]+"${keep[@]}"}
    [[ -z "$POOL_WAIT" ]] || waits+=("$l=$POOL_WAIT")
  done
  for w in ${waits[@]+"${waits[@]}"}; do wait_pool "$name" "${w%%=*}" "${w#*=}"; done
  spread_coredns "$name"
  [[ -n "$CL_ZONE" || "${CL_AGENTS:-0}" == 0 ]] \
    || warn "'$name' also has ${CL_AGENTS} agent(s) without a zone; remove them with '$0 scale $name 0'"
}

# create --storage node or shared, without --zones: the agents as a pool, unless there is one
# with that storage. $1 = name
create_storage_pool() {
  local name="$1" i table
  local -a keep=()
  for ((i = 0; i < 30; i++)); do [[ -z "$(agent_template "$name")" ]] || break; sleep 2; done
  load_cluster "$name"
  table="$(pool_table "$name")" || exit 1
  if [[ "$STORAGE" == node ]]; then
    keep=(--storage node)
    [[ "$table" == *" --storage node"* ]] || table=""
  fi
  if [[ -n "$table" ]]; then ok "'$name' already has a pool with $STORAGE storage"; return 0; fi
  apply_pool "$name" "$STORAGE_POOL" --agents "$AGENTS" ${keep[@]+"${keep[@]}"}
  [[ -z "$POOL_WAIT" ]] || wait_pool "$name" "$STORAGE_POOL" "$POOL_WAIT"
  [[ "${CL_AGENTS:-0}" == 0 ]] \
    || warn "'$name' also has ${CL_AGENTS} agent(s) that lose their volumes when they are replaced; remove them with '$0 scale $name 0'"
}

# ---- shared storage (create --storage shared) ---------------------------------
#
# One volume on the host, mounted at STORAGE_DIR in every pool node (see apply_pool). Inside
# the cluster, rank3k runs the provisioner that K3s also uses, set to one shared path, and
# K3s' own is turned off (NO_LOCAL_STORAGE). The StorageClass is called local-path as usual.
# Its volumes belong to no node, so every node that runs such pods must have the mount: the
# servers have a taint, and k3k's own agents (scale) are refused.

has_shared_storage() { [[ "$(cluster_field "$1" '{.spec.serverArgs}')" == *"$NO_LOCAL_STORAGE"* ]]; }

# The volume on the host and the provisioner in the cluster; $1 = name
shared_storage() {
  local ns
  ns="$(vc_ns "$1")"
  hk apply -f - >/dev/null <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: $STORAGE_NAME
  namespace: $ns
  labels: {app.kubernetes.io/managed-by: rank3k}
spec:
  accessModes: [ReadWriteOnce]
  resources: {requests: {storage: $SHARED_STORAGE_SIZE}}
EOF
  storage_manifest | vk "$1" apply -f - >/dev/null
}

storage_manifest() {
  cat <<EOF
apiVersion: v1
kind: ServiceAccount
metadata: {name: $STORAGE_NAME, namespace: kube-system}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata: {name: $STORAGE_NAME}
rules:
- {apiGroups: [""], resources: [nodes, persistentvolumeclaims, configmaps, pods/log], verbs: [get, list, watch]}
- {apiGroups: [""], resources: [persistentvolumes], verbs: [get, list, watch, create, patch, update, delete]}
- {apiGroups: [""], resources: [events], verbs: [create, patch]}
- {apiGroups: [storage.k8s.io], resources: [storageclasses], verbs: [get, list, watch]}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata: {name: $STORAGE_NAME}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: $STORAGE_NAME}
subjects:
- {kind: ServiceAccount, name: $STORAGE_NAME, namespace: kube-system}
---
# The pods that make and remove a volume's directory, and the leader election
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata: {name: $STORAGE_NAME, namespace: kube-system}
rules:
- {apiGroups: [""], resources: [pods, endpoints], verbs: [get, list, watch, create, patch, update, delete]}
- {apiGroups: [coordination.k8s.io], resources: [leases], verbs: [get, list, watch, create, patch, update]}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: {name: $STORAGE_NAME, namespace: kube-system}
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: $STORAGE_NAME}
subjects:
- {kind: ServiceAccount, name: $STORAGE_NAME, namespace: kube-system}
---
apiVersion: v1
kind: ConfigMap
metadata: {name: $STORAGE_NAME, namespace: kube-system}
data:
  config.json: '{"sharedFileSystemPath": "$STORAGE_DIR"}'
  setup: |-
    #!/bin/sh
    set -eu
    mkdir -m 0777 -p "\${VOL_DIR}"
  teardown: |-
    #!/bin/sh
    set -eu
    rm -rf "\${VOL_DIR}"
  # Only on nodes that have the shared volume: those of the pools
  helperPod.yaml: |-
    apiVersion: v1
    kind: Pod
    metadata:
      name: helper-pod
    spec:
      affinity: {nodeAffinity: {requiredDuringSchedulingIgnoredDuringExecution: {nodeSelectorTerms: [{matchExpressions: [{key: $POOL_LABEL, operator: Exists}]}]}}}
      tolerations: [{operator: Exists, effect: NoSchedule}]
      containers:
      - name: helper-pod
        image: "$STORAGE_HELPER_IMAGE"
        imagePullPolicy: IfNotPresent
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: $STORAGE_NAME, namespace: kube-system}
spec:
  selector: {matchLabels: {app: $STORAGE_NAME}}
  template:
    metadata: {labels: {app: $STORAGE_NAME}}
    spec:
      priorityClassName: system-node-critical
      serviceAccountName: $STORAGE_NAME
      tolerations:
      - {key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule}
      containers:
      - name: provisioner
        image: "$STORAGE_IMAGE"
        command: [local-path-provisioner, start, --config, /etc/config/config.json, --service-account-name, $STORAGE_NAME, --configmap-name, $STORAGE_NAME]
        env:
        - {name: POD_NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
        volumeMounts: [{name: config, mountPath: /etc/config/}]
      volumes: [{name: config, configMap: {name: $STORAGE_NAME}}]
---
# hostPath: a "local" volume must belong to a node
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: local-path
  annotations: {storageclass.kubernetes.io/is-default-class: "true", defaultVolumeType: hostPath}
provisioner: rancher.io/local-path
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Delete
EOF
}

wait_storage() {
  vk "$1" -n kube-system rollout status "deploy/$STORAGE_NAME" --timeout=180s >/dev/null 2>&1 \
    || { warn "the storage provisioner of '$1' does not start; check: kubectl --kubeconfig $(vc_kubeconfig "$1") -n kube-system get pods"; return 0; }
  ok "volumes are kept on the host, in the PersistentVolumeClaim $STORAGE_NAME in $(vc_ns "$1")"
}

TEST_POD="rancher-path-test"
TEST_READY_AT=""

# Start the test pod. In shared mode also wait until it is Ready: the NetworkPolicy settle
# time counts from then, and runs while create does the DNS step. $1 = name, $2 = mode
test_start() {
  # A leftover pod on a node that went away stays Terminating; force it after a minute.
  vk "$1" delete pod "$TEST_POD" --ignore-not-found --wait=true --timeout=60s >/dev/null 2>&1 \
    || vk "$1" delete pod "$TEST_POD" --ignore-not-found --grace-period=0 --force >/dev/null 2>&1 || true
  vk "$1" run "$TEST_POD" --image="$TEST_IMAGE" --restart=Never --command -- sleep 600 >/dev/null
  TEST_READY_AT=""
  if [[ "$2" == shared ]]; then
    vk "$1" wait --for=condition=Ready "pod/$TEST_POD" --timeout=180s >/dev/null
    TEST_READY_AT="$SECONDS"
  fi
}

# nslookup output $2 has address $1 in the answer (after "Name:"), not only as the server
nslookup_has() {
  grep -qxF "$1" < <(awk '/^Name:/ {n = 1; next} n {for (i = 1; i <= NF; i++) print $i}' <<<"$2")
}

# Test DNS and https://RANCHER_HOST/ping from the test pod; $1 = name, $2 = Traefik IP
test_finish() {
  local name="$1" ip="$2" result left i
  [[ -n "$ip" ]] || die "no Traefik IP to test against"
  log "Testing DNS and connectivity from inside '$name'"
  vk "$name" wait --for=condition=Ready "pod/$TEST_POD" --timeout=180s >/dev/null
  # Shared mode: the pod runs on the host, where a new pod can briefly connect before the
  # k3k NetworkPolicy applies to it, which gives a false "pong". Virtual mode: the pod
  # runs inside an agent pod, which no policy selects, so there is nothing to wait for.
  if [[ -n "$TEST_READY_AT" ]]; then
    left=$((POLICY_SETTLE_SECONDS - (SECONDS - TEST_READY_AT)))
    if ((left > 0)); then
      echo "    waiting ${left}s so the NetworkPolicy applies to the test pod..."
      sleep "$left"
    fi
  fi

  # CoreDNS was just restarted; give it a few seconds to answer.
  for ((i = 0; i < 6; i++)); do
    result="$(vk "$name" exec "$TEST_POD" -- nslookup "$RANCHER_HOST" 2>/dev/null || true)"
    nslookup_has "$ip" "$result" && break
    sleep 2
  done
  if nslookup_has "$ip" "$result"; then ok "$RANCHER_HOST resolves to $ip"
  else warn "DNS did not return $ip:"; clean <<<"$result"; fi

  result="$(vk "$name" exec "$TEST_POD" -- curl -sk --max-time 10 "https://$RANCHER_HOST/ping" 2>/dev/null || true)"
  vk "$name" delete pod "$TEST_POD" --wait=false >/dev/null
  [[ "$result" == "pong" ]] || die "https://$RANCHER_HOST/ping did not return 'pong' (got: '${result}')"
  ok "Rancher reachable (pong)"
}

test_path() { test_start "$1" "$3"; test_finish "$1" "$2"; }

# Let pods in <name> reach Rancher, then test it; $1 = name, $2 = Traefik IP, $3 = mode.
# Only needed to import, and safe to rerun. The NetworkPolicy only adds permissions and
# does not depend on DNS, so the test pod can start (and, in shared mode, settle) while
# CoreDNS restarts.
rancher_path() {
  apply_netpol "$1"
  test_start "$1" "$3"
  apply_dns "$1" "$2"
  test_finish "$1" "$2"
}

# $1 = name, $2 = labels, $3 = non-empty when Rancher is not installed
print_import_steps() {
  local name="$1" why="--no-import" first=""
  [[ -z "${3:-}" ]] || { why="Rancher is not installed"; first="  $0 install-rancher
"; }
  cat <<EOF

Not imported into Rancher ($why). To import later:
${first}  $0 import $name${2:+ $2}
  (or by hand: Cluster Management > Import Existing > Generic, version and
   day-2 management Disabled, then: $0 register $name and paste the registration URL)
EOF
}

# ---- Rancher import -----------------------------------------------------------

# Is the Rancher cluster <name> one that rank3k created? Prints:
#   absent    no Rancher cluster with that name (or Rancher is not installed)
#   ours      carries the rank3k label
#   deleting  ours, but Rancher is still removing it
#   foreign   anything else: never touched
#   error     it could not be read (callers stop; never guess "absent")
rancher_cluster_state() {
  local name="$1" out label gone
  if ! out="$(hk -n "$FLEET_NS" get clusters.provisioning.cattle.io "$name" \
               -o jsonpath='{.metadata.labels.rank3k\.io/k3k-cluster}|{.metadata.deletionTimestamp}' 2>&1)"; then
    case "$out" in
      *NotFound*|*"doesn't have a resource type"*) echo absent ;;
      *) echo error ;;
    esac
    return 0
  fi
  IFS='|' read -r label gone <<<"$out"
  if [[ "$label" != "$name" ]]; then echo foreign
  elif [[ -n "$gone" ]]; then echo deleting
  else echo ours; fi
}

# Can Rancher reach cluster $1? Only no when Rancher says so.
rancher_connected() {
  local id
  id="$(mgmt_id "$1")"
  [[ -z "$id" ]] || [[ "$(hk get clusters.management.cattle.io "$id" -o jsonpath='{.status.conditions[?(@.type=="Connected")].status}' 2>/dev/null)" != False ]]
}

# Stop on the states import cannot work with; $1 = name, $2 = state, $3 = extra advice
import_state_check() {
  case "$2" in
    absent|ours) ;;
    deleting) die "Rancher is still removing its cluster '$1'; wait until it is gone, then retry$3" ;;
    error)    die "cannot read the Rancher cluster '$1' in $FLEET_NS; check that Rancher is running$3" ;;
    *)        die "Rancher already has a cluster named '$1' that rank3k did not create; $(adopt_hint "$1")$3" ;;
  esac
}

# Labels for the Rancher cluster: valid, and not the label that marks it as rank3k's
valid_rancher_label() {
  valid_label "$1"
  [[ "${1%%=*}" != "$RANCHER_LABEL" ]] || die "$RANCHER_LABEL is set by rank3k; do not pass it as a label"
}

adopt_hint() {
  echo "if it really is this k3k cluster, mark it with: kubectl --context $HOST_CONTEXT -n $FLEET_NS label clusters.provisioning.cattle.io $1 $RANCHER_LABEL=$1"
}

mgmt_id() {
  # Rancher's internal cluster id (c-m-xxxx) for a provisioning cluster
  hk -n "$FLEET_NS" get clusters.provisioning.cattle.io "$1" \
    -o jsonpath='{.status.clusterName}' 2>/dev/null || true
}

# Disable Rancher version management (K3s upgrades) and day-2 operations
# (rancher-system-agent). k3k manages the K3s lifecycle itself, and day-2
# operations need version management to work anyway.
disable_ops_id() {
  local id="$1"
  hk annotate clusters.management.cattle.io "$id" --overwrite \
    rancher.io/imported-cluster-version-management=false \
    rancher.io/operations-enabled=false ${EXTRA_ANN[@]+"${EXTRA_ANN[@]}"}
  ok "version management and day-2 operations disabled on $id${EXTRA_MGMT_ANNOTATIONS:+ (extra: $EXTRA_MGMT_ANNOTATIONS)}"
}

disable_ops() {
  local name="$1" id state
  state="$(rancher_cluster_state "$name")"
  case "$state" in
    ours) ;;
    absent) die "no Rancher cluster named '$name' in $FLEET_NS" ;;
    *) import_state_check "$name" "$state" "" ;;
  esac
  id="$(mgmt_id "$name")"
  [[ -n "$id" ]] || die "no Rancher cluster named '$name' in $FLEET_NS"
  log "Disabling version management and day-2 operations for '$name'"
  disable_ops_id "$id"
  hk get clusters.management.cattle.io "$id" -o jsonpath='{.metadata.annotations}' \
    | tr ',' '\n' | grep -E 'operations-enabled|version-management' | sed 's/^/    /'
}

# Rancher only fills in registration URLs once server-url is set. The first browser login
# normally sets it; install-rancher sets it when it is empty, so imports work before that.
server_url() { hk get settings.management.cattle.io server-url -o jsonpath='{.value}' 2>/dev/null; }

set_server_url() {
  local i
  if dry; then
    [[ -n "$(server_url || true)" ]] || would "set Rancher's server-url to https://$RANCHER_HOST"
    return 0
  fi
  for ((i = 0; i < 30; i++)); do
    hk get settings.management.cattle.io server-url >/dev/null 2>&1 && break; sleep 2
  done
  if [[ -n "$(server_url || true)" ]]; then ok "Rancher server-url: $(server_url)"; return 0; fi
  hk patch settings.management.cattle.io server-url --type merge \
    -p "{\"value\":\"https://$RANCHER_HOST\"}" >/dev/null
  ok "Rancher server-url set to https://$RANCHER_HOST"
}

# Checks before a create that imports, so a cluster is not created only to fail
# the import afterwards.
# $2 = extra advice for the error messages, e.g. "; or create with --no-import"
import_preflight() {
  local name="$1" also="${2:-}" label url host
  for label in ${REST[@]+"${REST[@]}"}; do valid_rancher_label "$label"; done
  workstation_reaches_rancher \
    || die "cannot reach https://$RANCHER_HOST/ping: $(reach_hint)$also"
  url="$(server_url || true)"
  [[ -n "$url" ]] \
    || die "Rancher has no server URL yet, so it cannot create registration tokens; log in once at https://$RANCHER_HOST or run '$0 install-rancher' (which sets it)$also"
  # Agents connect to the server URL, and only RANCHER_HOST resolves inside the clusters.
  host="${url#*://}"; host="${host%%[/:?#]*}"
  [[ "$host" == "$RANCHER_HOST" ]] \
    || die "Rancher's server URL is $url, but clusters can only reach https://$RANCHER_HOST; change it in Rancher (Global Settings > server-url)$also"
  import_state_check "$name" "$(rancher_cluster_state "$name")" "$also"
}

# Cluster labels (key=value) as YAML entries under metadata.labels. Keys and values are
# quoted, so values like true, 123 or an empty one stay strings; valid_label allows no
# quotes or backslashes.
labels_yaml() {
  local l
  for l in "$@"; do printf '    "%s": "%s"\n' "${l%%=*}" "${l#*=}"; done
}

# The labels from $2... that clusters.fleet.cattle.io/$1 does not have (or has with another
# value), separated by spaces; empty when it has them all.
fleet_missing_labels() {
  local name="$1" json l missing=()
  shift
  json="$(hk -n "$FLEET_NS" get clusters.fleet.cattle.io "$name" -o jsonpath='{.metadata.labels}' 2>/dev/null || true)"
  for l in "$@"; do
    [[ "$json" == *"\"${l%%=*}\":\"${l#*=}\""* ]] || missing+=("$l")
  done
  echo "${missing[*]+${missing[*]}}"
}

# Wait until the Fleet cluster has the labels: that is where GitRepos select clusters.
# Fleet reconciles its cluster when the provisioning cluster changes, not when the
# management cluster does, so labels added on a rerun may need a nudge.
wait_fleet_labels() {
  local name="$1" missing i
  shift
  for ((i = 0; i < 40; i++)); do
    missing="$(fleet_missing_labels "$name" "$@")"
    if [[ -z "$missing" ]]; then ok "labels set: $* (on the Fleet cluster too)"; return 0; fi
    if ((i == 5)); then
      hk -n "$FLEET_NS" annotate clusters.provisioning.cattle.io "$name" \
        rank3k.io/resync="$(date +%s)" --overwrite >/dev/null 2>&1 || true
    fi
    sleep 3
  done
  warn "labels not on clusters.fleet.cattle.io/$name after 2 minutes: $missing; Fleet GitRepos that select on them do not target '$name' yet"
}

# Status of condition $2 on clusters.management.cattle.io/$1: True, False or empty
mgmt_condition() {
  hk get clusters.management.cattle.io "$1" \
    -o jsonpath="{.status.conditions[?(@.type==\"$2\")].status}" 2>/dev/null || true
}

# Connected stays True for 30 seconds. Rancher checks the connection every 15 seconds.
stays_connected() {
  local i
  for ((i = 0; i < 3; i++)); do
    sleep 15
    [[ "$(mgmt_condition "$1" Connected)" == True ]] || return 1
  done
}

# Rancher's agent features for clusters.management.cattle.io/$1 as k=v,k=v (empty if none)
agent_features() {
  local f
  # shellcheck disable=SC2016 # a kubectl go-template, not shell
  f="$(hk get clusters.management.cattle.io "$1" \
        -o go-template='{{range $k, $v := .status.agentFeatures}}{{$k}}={{$v}},{{end}}' 2>/dev/null || true)"
  f="${f%,}"
  if [[ "$f" =~ ^[a-z0-9-]+=(true|false)(,[a-z0-9-]+=(true|false))*$ ]]; then echo "$f"; fi
}

# Once the cluster connects, Rancher deploys its agent again with CATTLE_FEATURES (without
# multi-cluster-management-agent=true the agent never opens the tunnel Rancher checks the
# connection through) and records AgentDeployed. A registration manifest applied after
# that replaces the agent without the variable, and Rancher does not deploy it again.
# So it is set here, from the features Rancher recorded. $1 = name, $2 = cluster id
restore_agent_features() {
  local name="$1" id="$2" f
  f="$(agent_features "$id")"
  if [[ -z "$f" ]]; then
    warn "Rancher has no agent features for $id; if '$name' does not connect, see $DOCS_URL/troubleshooting.md"
    return 0
  fi
  vk "$name" -n cattle-system set env deploy/cattle-cluster-agent "CATTLE_FEATURES=$f" >/dev/null
  vk "$name" -n cattle-system rollout status deploy/cattle-cluster-agent --timeout=300s >/dev/null
  ok "agent features set again (CATTLE_FEATURES=$f)"
}

import_cluster() {
  local name="$1"; shift
  local id="" url token secret label info i state redeploy=""
  for label in "$@"; do valid_rancher_label "$label"; done
  [[ -f "$(vc_kubeconfig "$name")" ]] || die "kubeconfig not found: $(vc_kubeconfig "$name")"
  hk -n "$(vc_ns "$name")" get clusters.k3k.io "$name" >/dev/null 2>&1 || die "no k3k cluster '$name'"
  # Never take over a Rancher cluster that rank3k did not create.
  state="$(rancher_cluster_state "$name")"
  import_state_check "$name" "$state" ""
  # The registration manifest is downloaded from this machine.
  workstation_reaches_rancher || die "cannot reach https://$RANCHER_HOST/ping from this machine: $(reach_hint)"
  # Rancher copies the labels of the provisioning cluster to the management cluster only
  # when it creates that one, and Fleet takes its labels from the management cluster. So
  # the labels go into the manifest. 'create', not 'apply': without a last-applied
  # annotation, no later apply removes labels that are not in its manifest.
  if [[ "$state" == absent ]]; then
    log "Creating Rancher cluster object '$name' in $FLEET_NS"
    hk create -f - <<EOF
apiVersion: provisioning.cattle.io/v1
kind: Cluster
metadata:
  name: "${name}"
  namespace: ${FLEET_NS}
  labels:
    "${RANCHER_LABEL}": "${name}"
$(labels_yaml "$@")
spec: {}
EOF
  else
    log "Using the existing Rancher cluster object '$name' in $FLEET_NS"
    if (($#)); then
      hk -n "$FLEET_NS" label clusters.provisioning.cattle.io "$name" "$@" --overwrite >/dev/null
    fi
  fi

  echo "    waiting for Rancher to assign a cluster id..."
  for ((i = 0; i < 60; i++)); do id="$(mgmt_id "$name")"; [[ -n "$id" ]] && break; sleep 2; done
  [[ -n "$id" ]] || die "Rancher did not assign a cluster id to '$name'"
  ok "cluster id: $id"
  # Rancher does not copy labels added later; this also repairs clusters imported before.
  if (($#)); then
    hk label clusters.management.cattle.io "$id" "$@" --overwrite >/dev/null
  fi

  # Before the agent connects, so Rancher never deploys upgrade plans or the system agent.
  disable_ops_id "$id"

  # A rerun leaves a connected cluster's agent alone: the registration manifest would
  # replace the agent Rancher deployed (see restore_agent_features).
  if [[ "$state" == ours && "$(mgmt_condition "$id" AgentDeployed)" == True \
        && "$(mgmt_condition "$id" Connected)" == True ]]; then
    ok "'$name' is already registered and connected in Rancher; its agent is left as it is"
    if (($#)); then wait_fleet_labels "$name" "$@"; fi
    return 0
  fi
  [[ "$(mgmt_condition "$id" AgentDeployed)" != True ]] || redeploy=1

  echo "    waiting for the registration token..."
  for ((i = 0; i < 60; i++)); do
    info="$(hk -n "$id" get clusterregistrationtokens.management.cattle.io default-token \
             -o jsonpath='{.status.manifestUrl}{"|"}{.status.tokenSecretName}' 2>/dev/null || true)"
    IFS='|' read -r url secret < <(printf '%s\n' "$info")   # can hold the token: no here-string
    [[ -n "$url" ]] && break
    # A token made while server-url was still empty keeps an empty URL until something
    # changes it; touching it makes Rancher fill it in.
    if ((i == 5)) && [[ -n "$secret" ]]; then
      hk -n "$id" annotate clusterregistrationtokens.management.cattle.io default-token \
        rank3k.io/resync="$(date +%s)" --overwrite >/dev/null 2>&1 || true
    fi
    sleep 2
  done
  [[ -n "$url" ]] || die "no registration URL on the token in namespace $id (Rancher server-url: '$(server_url || true)')"

  # Rancher 2.15+: manifestUrl holds a literal {token}; the value is in a Secret.
  if [[ "$url" == *"{token}"* ]]; then
    [[ -n "$secret" ]] || die "manifestUrl has {token} but no tokenSecretName"
    token="$(hk -n "$id" get secret "$secret" -o jsonpath='{.data.token}' | base64 --decode)"
    [[ -n "$token" ]] || die "token secret $secret is empty"
    url="${url//\{token\}/$token}"
  fi
  register_cluster "$name" "$url" quick

  echo "    waiting for '$name' to become Ready in Rancher (up to 5 min)..."
  # After replacing an agent, Rancher's conditions can still be the old ones for a while.
  if hk wait --for=condition=Ready "clusters.management.cattle.io/$id" --timeout=300s >/dev/null 2>&1 \
     && { [[ -z "$redeploy" ]] || stays_connected "$id"; }; then
    ok "'$name' is Ready in Rancher"
    if (($#)); then wait_fleet_labels "$name" "$@"; fi
    return 0
  fi
  agent_log_check "$name" 60s
  warn "'$name' not Ready yet; check Cluster Management and '$0 annotations $name'"
  # Rancher creates the Fleet cluster only for a Ready cluster.
  if (($#)); then
    warn "labels $* are on the Rancher cluster; Fleet gets them once '$name' is Ready (check: kubectl --context $HOST_CONTEXT -n $FLEET_NS get clusters.fleet.cattle.io $name --show-labels)"
  fi
}

show_annotations() {
  local name="$1" id
  id="$(mgmt_id "$name")"
  [[ -n "$id" ]] || die "no Rancher cluster named '$name' in $FLEET_NS"
  log "Annotations on clusters.provisioning.cattle.io/$name"
  hk -n "$FLEET_NS" get clusters.provisioning.cattle.io "$name" -o jsonpath='{.metadata.annotations}' | tr ',' '\n'
  log "Annotations on clusters.management.cattle.io/$id"
  hk get clusters.management.cattle.io "$id" -o jsonpath='{.metadata.annotations}' | tr ',' '\n'
  echo
}

# Warn when the Rancher agent in the cluster cannot connect; $1 = name, $2 = log period
agent_log_check() {
  local logs
  # Right after a rollout kubectl can pick a pod of the old one that is going away: retry.
  if ! logs="$(vk "$1" -n cattle-system logs deploy/cattle-cluster-agent --since="$2" 2>&1)" \
     && { sleep 5; ! logs="$(vk "$1" -n cattle-system logs deploy/cattle-cluster-agent --since="$2" 2>&1)"; }; then
    warn "cannot read the Rancher agent's log in '$1': $(grep -v '^Found [0-9]* pods' <<<"$logs" | tail -1)"
  elif grep -qi 'Failed to dial' <<<"$logs"; then
    warn "agent reports dial errors; check: kubectl --kubeconfig $(vc_kubeconfig "$1") -n cattle-system logs deploy/cattle-cluster-agent"
  else
    ok "agent running without dial errors"
  fi
}

# Rancher's own CA (the cacerts setting), read through the Kubernetes API rather than the
# network. Empty when Rancher uses a publicly trusted certificate.
rancher_ca() { hk get settings.management.cattle.io cacerts -o jsonpath='{.value}' 2>/dev/null || true; }

# Characters a registration URL may contain. No quotes, backslashes, spaces or newlines:
# the URL goes into curl's config, where those could add options.
URL_RE='^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~!$&()*+,;=:@%/?#-]*)?$'

# Check a registration URL: https, only URL characters, and pointing to RANCHER_HOST.
valid_registration_url() {
  local host
  [[ "$1" =~ $URL_RE ]] || die "registration URL must start with https:// and contain only URL characters"
  host="${1#https://}"; host="${host%%[/:?#]*}"
  [[ "$host" == "$RANCHER_HOST" ]] || die "registration URL must point to https://$RANCHER_HOST, not $host"
}

# $3 = "quick": skip the agent log check (import waits for Rancher's Ready instead)
register_cluster() {
  local name="$1" url="$2" manifest ca trust="the system's trusted CAs" id redeploy=""
  local -a tls=()
  valid_registration_url "$url"
  log "Registering '$name' with Rancher"
  # Registered before: the manifest replaces the agent Rancher deployed (see
  # restore_agent_features).
  id="$(mgmt_id "$name")"
  [[ -z "$id" || "$(mgmt_condition "$id" AgentDeployed)" != True ]] || redeploy=1
  # The manifest runs with cluster-admin rights in the cluster, so its download is
  # verified: against Rancher's own CA when it has one (self-signed in this lab), else
  # against the system's trusted CAs. Never --insecure.
  ca="$(rancher_ca)"
  if [[ -n "$ca" ]]; then
    TMP_CA="$(mktemp "${TMPDIR:-/tmp}/rank3k-ca.XXXXXX")"
    printf '%s\n' "$ca" >"$TMP_CA"
    tls=(--cacert "$TMP_CA")
    trust="Rancher's CA"
  fi
  # Download first so a bad URL fails loudly instead of piping nothing into kubectl.
  # The URL holds the registration token: pass it on stdin so it does not show in ps,
  # and only follow redirects to https.
  # Pipes, not here-strings: bash before 5.1 writes those to a temporary file.
  manifest="$(printf 'url = "%s"\n' "$url" \
    | curl -q -sSfL ${tls[@]+"${tls[@]}"} --proto '=https' --proto-redir '=https' --config -)" \
    || die "could not download the registration manifest (certificate checked against $trust)"
  printf '%s\n' "$manifest" | vk "$name" apply -f - | clean
  vk "$name" -n cattle-system rollout status deploy/cattle-cluster-agent --timeout=300s | clean
  [[ -z "$redeploy" ]] || restore_agent_features "$name" "$id"
  [[ "${3:-}" != quick ]] || return 0
  # Give the agent time to connect (or fail to), then look at its log.
  sleep 15
  agent_log_check "$name" 15s
}

# ---- node pools ---------------------------------------------------------------
#
# k3k runs all agents of a virtual-mode cluster as one StatefulSet, k3k-<name>-agent, with
# the same arguments. A pool is an extra StatefulSet, built from the pod template of k3k's
# agents, that joins the same virtual cluster with its own size, node labels, taints and
# host placement. Every pool node gets the label rank3k.io/pool=<pool>. k3k does not manage
# pools; after a k3k upgrade run 'refresh-pools <name>'.

pool_sts() { echo "k3k-$1-pool-$2"; }

# Pod template of k3k's agents, as JSON on one line (empty when there are none, e.g. in
# shared mode); $1 = name
agent_template() {
  hk -n "$(vc_ns "$1")" get statefulset "k3k-$1-agent" -o jsonpath='{.spec.template}' 2>/dev/null || true
}

# Checksum of a pod template. A pool stores that of the agents' template it was built
# from, so status can tell when k3k has changed its agents since.
template_sum() { cksum <<<"$1" | awk '{print $1 "-" $2}'; }

# The k3k clusters in rank3k's layout (cluster <name> in namespace k3k-<name>), one per
# line: the name, or with a jsonpath template $1 "name|<fields of $1>". Fails when the
# clusters cannot be listed (host down, no k3k), so callers can tell that from "none".
k3k_clusters() {
  local out line ns c rest
  out="$(hk get clusters.k3k.io -A -o jsonpath="{range .items[*]}{.metadata.namespace}{\"|\"}{.metadata.name}{\"|\"}${1:-}{\"\\n\"}{end}")" || return 1
  # Split by hand: read would drop a trailing empty field.
  while IFS= read -r line; do
    ns="${line%%|*}"; rest="${line#*|}"; c="${rest%%|*}"; rest="${rest#*|}"
    [[ -n "$c" && "$ns" == "$(vc_ns "$c")" ]] || continue
    echo "$c${1:+|$rest}"
  done <<<"$out"
}

# A jsonpath field of the k3k Cluster; $1 = name, $2 = jsonpath
cluster_field() {
  hk -n "$(vc_ns "$1")" get clusters.k3k.io "$1" -o jsonpath="$2" 2>/dev/null || true
}

# Zone in a list of k3s agent args (JSON or plain), from --node-label=<zone label>=<zone>
zone_from_args() {
  tr ',' '\n' <<<"$1" | sed -n "s|.*--node-label=$ZONE_LABEL=\([^\"]*\).*|\1|p" | head -1 || true
}

# Reads the k3k Cluster once and sets CL_MODE, CL_SERVERS, CL_AGENTS, CL_DOWN (agents
# before zone-down, empty when up), CL_UID and CL_ZONE (zone of the cluster's own agents).
load_cluster() {
  local info args
  info="$(hk -n "$(vc_ns "$1")" get clusters.k3k.io "$1" -o jsonpath='{.spec.mode}{"|"}{.spec.servers}{"|"}{.spec.agents}{"|"}{.metadata.annotations.rank3k\.io/zone-down}{"|"}{.metadata.uid}{"|"}{.spec.agentArgs}' 2>/dev/null || true)"
  IFS='|' read -r CL_MODE CL_SERVERS CL_AGENTS CL_DOWN CL_UID args <<<"$info"
  # The uid goes into pool ownerReferences; a stray '|' in the annotation shifts the fields.
  [[ -z "$CL_UID" || "$CL_UID" =~ ^[0-9a-f-]+$ ]] \
    || die "unexpected fields on the k3k Cluster '$1' (check its $DOWN_ANNOTATION annotation)"
  # Bash runs a command inside a "number", so only real ones go into (( )).
  [[ -z "$CL_SERVERS" || "$CL_SERVERS" =~ $NUM_RE ]] && [[ -z "$CL_AGENTS" || "$CL_AGENTS" =~ $NUM_RE ]] \
    || die "unexpected number of servers or agents on the k3k Cluster '$1'"
  CL_ZONE="$(zone_from_args "$args")"
}

# Checks shared by the pool, scale and zone commands; $1 = cluster name.
pool_preflight() {
  local name="$1"
  need kubectl
  [[ -f "$(vc_kubeconfig "$name")" ]] || die "kubeconfig not found: $(vc_kubeconfig "$name")"
  load_cluster "$name"
  [[ -n "$CL_MODE" ]] || die "no k3k cluster '$name' in namespace $(vc_ns "$name")"
  [[ "$CL_MODE" == virtual ]] || die "this needs a virtual-mode cluster; '$name' is $CL_MODE (create with --agents N)"
  refuse_stopped "$name"
}

# $1 = pool, $2 = cluster name. Kubernetes labels the pods with the StatefulSet's name plus
# a hash, k3k-<name>-pool-<pool>-<10>, which must stay within 63 characters.
valid_pool_name() {
  [[ "$1" =~ ^$DNS_LABEL_RE$ ]] || die "pool name must be lowercase letters, digits and '-'"
  ((${#1} + ${#2} <= 36)) || die "cluster name + pool name must be at most 36 characters together"
}

valid_zone() {
  [[ "$1" =~ ^[A-Za-z0-9]([-A-Za-z0-9_.]*[A-Za-z0-9])?$ ]] || die "invalid zone: $1"
}

# One line per pool: "pool|replicas|agents before zone-down (empty when up)|options"
pool_table() {
  hk -n "$(vc_ns "$1")" get statefulset -l "$POOL_LABEL" -o jsonpath='{range .items[*]}{.metadata.labels.rank3k\.io/pool}{"|"}{.spec.replicas}{"|"}{.metadata.annotations.rank3k\.io/zone-down}{"|"}{.metadata.annotations.rank3k\.io/pool-options}{"\n"}{end}' 2>/dev/null \
    || die "cannot list the pools of '$1' in $(vc_ns "$1")"
}

# Zone in a pool's canonical options (may be empty)
opts_zone() {
  local o=" $1 "
  [[ "$o" == *" --zone "* ]] || return 0
  o="${o#* --zone }"; echo "${o%% *}"
}

# The part of a pool's canonical options that its nodes get when they register: zone,
# labels and taints
opts_node() { sed -e 's/^--agents [0-9]*//' -e 's/^ --storage node//' -e 's/ --host-selector .*//' <<<"$1"; }

# Does each node of a pool with these canonical options have its own volume on the host?
has_node_storage() { [[ " $1 " == *" --storage node "* ]]; }

# Is a zone down? $1 = name, $2 = zone. Needs load_cluster.
zone_is_down() {
  local pool replicas down opts
  [[ -z "$CL_DOWN" || "$CL_ZONE" != "$2" ]] || return 0
  local table; table="$(pool_table "$1")" || exit 1
  while IFS='|' read -r pool replicas down opts; do
    [[ -n "$down" && "$(opts_zone "$opts")" == "$2" ]] && return 0
  done <<<"$table"
  return 1
}

valid_storage() { case "$1" in emptydir|node|shared) ;; *) die "--storage must be emptydir, node or shared: '$1'" ;; esac; }

# Parse and validate pool options. Sets POOL_AGENTS, POOL_ZONE, POOL_LABELS,
# POOL_TAINTS, POOL_HOSTSEL, POOL_STORAGE and POOL_OPTS (canonical form, stored on the StatefulSet).
#   --agents N              number of nodes (default 1)
#   --storage S             emptydir, node or shared (see apply_pool)
#   --zone Z                node label topology.kubernetes.io/zone=Z
#   --label k=v             extra node label (repeatable)
#   --taint k=v:Effect      node taint, Effect NoSchedule|PreferNoSchedule|NoExecute (repeatable)
#   --host-selector k=v     run the pool's pods only on host nodes with this label (repeatable)
parse_pool_opts() {
  local x
  POOL_AGENTS=1; POOL_ZONE=""; POOL_LABELS=(); POOL_TAINTS=(); POOL_HOSTSEL=(); POOL_STORAGE=""
  while (($#)); do
    (($# >= 2)) || die "$1 needs a value"
    case "$1" in
      --storage) valid_storage "$2"; POOL_STORAGE="$2" ;;
      --agents)
        [[ "$2" =~ ^[1-9][0-9]*$ ]] && (($2 <= MAX_AGENTS)) || die "--agents must be a number from 1 to $MAX_AGENTS"
        POOL_AGENTS="$2" ;;
      --zone)
        valid_zone "$2"
        POOL_ZONE="$2" ;;
      --label)
        valid_label "$2"
        [[ "${2%%=*}" != "$POOL_LABEL" && "${2%%=*}" != "$ZONE_LABEL" ]] \
          || die "${2%%=*} is set by the pool itself (use --zone for the zone)"
        POOL_LABELS+=("$2") ;;
      --taint)
        [[ "$2" =~ ^[A-Za-z0-9][-A-Za-z0-9_./]*(=[-A-Za-z0-9_.]*)?:(NoSchedule|PreferNoSchedule|NoExecute)$ ]] \
          || die "invalid taint (key=value:Effect): $2"
        POOL_TAINTS+=("$2") ;;
      --host-selector)
        [[ "$2" =~ $LABEL_RE ]] || die "invalid host selector (key=value): $2"
        POOL_HOSTSEL+=("$2") ;;
      *) die "unknown pool option: $1" ;;
    esac
    shift 2
  done
  POOL_OPTS="--agents $POOL_AGENTS"
  [[ "$POOL_STORAGE" != node ]] || POOL_OPTS+=" --storage node"
  [[ -z "$POOL_ZONE" ]] || POOL_OPTS+=" --zone $POOL_ZONE"
  for x in ${POOL_LABELS[@]+"${POOL_LABELS[@]}"};   do POOL_OPTS+=" --label $x"; done
  for x in ${POOL_TAINTS[@]+"${POOL_TAINTS[@]}"};   do POOL_OPTS+=" --taint $x"; done
  for x in ${POOL_HOSTSEL[@]+"${POOL_HOSTSEL[@]}"}; do POOL_OPTS+=" --host-selector $x"; done
}

# ---- virtual nodes and their agent pods ---------------------------------------------
#
# A virtual node has the name of its agent pod, and the pod's IP as InternalIP. Agents run
# in StatefulSets, so a replaced pod keeps its name and rejoins as the same node. K3s only
# sets a node's labels and taints when it registers for the first time, and a running agent
# does not register again: never delete the node of a pod that still exists.
#
# The functions below take: $1 = cluster name, $2 = host pod selector of the agents,
# $3 = node label selector (may be empty), $4 = node name prefix (may be empty).
# The cluster's own agents: "cluster=<name>,type=agent" "" "k3k-<name>-agent-"
# A pool:                   "rank3k.io/pool=<pool>" "rank3k.io/pool=<pool>" ""

own_agents()  { echo "cluster=$1,type=agent"; }

# "creationTimestamp name InternalIP ReadyStatus" per node
node_list() {
  vk "$1" get nodes ${3:+-l "$3"} -o jsonpath='{range .items[*]}{.metadata.creationTimestamp}{" "}{.metadata.name}{" "}{.status.addresses[?(@.type=="InternalIP")].address}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null \
    | awk -v p="$4" '$2 ~ /^[a-z0-9][-a-z0-9.]*$/ && (p == """" || index($2, p) == 1)' || true
}

# " name=ip name=ip ... " of the agent pods; fails when the pods cannot be listed
agent_pods() {
  local pods
  pods="$(hk -n "$(vc_ns "$1")" get pods -l "$2" -o jsonpath='{range .items[*]}{.metadata.name}{"="}{.status.podIP}{" "}{end}')" || return 1
  echo " $pods "
}

# Number of Ready nodes of current agent pods. The IP must match too: right after a pod is
# replaced, its node can still show the Ready status and IP of the old pod.
count_current_ready() {
  local pods node ip ready n=0
  pods="$(agent_pods "$1" "$2")" || { echo 0; return 0; }
  while read -r _ node ip ready; do
    [[ "$ready" != True || "$pods" != *" $node=$ip "* ]] || n=$((n + 1))
  done <<<"$(node_list "$@")"
  echo "$n"
}

# Wait until $5 nodes of current agent pods are Ready; $6 = what, for messages
wait_current_ready() {
  local i
  echo "    waiting for $5 node(s) of $6 to be Ready..."
  for ((i = 0; i < 60; i++)); do
    (( $(count_current_ready "$1" "$2" "$3" "$4") >= $5 )) && return 0
    sleep 5
  done
  die "fewer than $5 node(s) of $6 Ready after 5 minutes; check: kubectl --context $HOST_CONTEXT -n $(vc_ns "$1") get pods -l $2"
}

# Delete nodes whose agent pod is gone (scaled down). Does nothing when the pods cannot be
# listed.
prune_nodes() {
  local pods node
  pods="$(agent_pods "$1" "$2")" || { warn "cannot list the agent pods; stale nodes not removed"; return 0; }
  while read -r _ node _; do
    [[ -n "$node" && "$pods" != *" $node="* ]] || continue
    vk "$1" delete node "$node" --wait=false >/dev/null && echo "    removed stale node $node"
  done <<<"$(node_list "$@")"
  return 0
}

# Wait until a scale-down has finished, so pruning sees the final set of pods.
# $1 = host namespace, $2 = pod label selector, $3 = expected number of pods
wait_pod_count() {
  local n i
  for ((i = 0; i < 60; i++)); do
    n="$(hk -n "$1" get pods -l "$2" --no-headers 2>/dev/null | awk 'END {print NR}' || true)"
    (( ${n:-0} <= $3 )) && return 0
    sleep 2
  done
  warn "pods for '$2' still shutting down; stale nodes are removed on the next run"
}

# Ready nodes (all, not only current ones); $1 = name, $2 = node label selector
count_ready_nodes() {
  node_list "$1" "" "$2" "" | awk '$4 == "True" {n++} END {print n + 0}'
}

# ---- pools ----------------------------------------------------------------------

# Create or update a pool StatefulSet without waiting for it; options as in
# parse_pool_opts. Needs load_cluster. Sets POOL_WAIT to the number of agents to wait
# for (empty when the pool's zone is down).
apply_pool() {
  local name="$1" pool="$2"; shift 2
  local ns base sts tpl base_json ops="" sel="" podspec="" json x i existing down="" oldopts="" replicas downann="" target_down="" reregister="" claims="" shared=""
  local -a zone_idx=()
  valid_pool_name "$pool" "$name"
  parse_pool_opts "$@"
  need_containerd
  ns="$(vc_ns "$name")"; base="k3k-$name-agent"; sts="$(pool_sts "$name" "$pool")"

  # Zone-down state: a down pool stays down and keeps its zone; a pool that is new in,
  # or moves into, a zone that is down starts down.
  existing="$(pool_table "$name")" || exit 1
  existing="$(awk -F'|' -v p="$pool" '$1 == p' <<<"$existing")"
  [[ -z "$existing" ]] || IFS='|' read -r x x down oldopts <<<"$existing"
  if has_shared_storage "$name"; then shared=1; fi
  if [[ -n "$shared" ]]; then
    [[ -z "$POOL_STORAGE" || "$POOL_STORAGE" == shared ]] || die "'$name' has shared storage; every pool in it uses that, so leave out --storage"
  else
    [[ "$POOL_STORAGE" != shared ]] || die "'$name' has no shared storage; only a new cluster can get it (create --storage shared)"
  fi
  # A StatefulSet cannot get other volumes later.
  if [[ -n "$existing" ]]; then
    if has_node_storage "$oldopts"; then
      [[ "$POOL_STORAGE" == node ]] || die "pool '$pool' has node storage: add --storage node to its options, or remove the pool first (its data is then lost)"
    else
      [[ "$POOL_STORAGE" != node ]] || die "pool '$pool' was made without --storage node; remove it first ($0 remove-pool $name $pool), or add a pool with another name"
    fi
  fi
  if [[ -n "$down" ]]; then
    [[ "$(opts_zone "$oldopts")" == "$POOL_ZONE" ]] \
      || die "pool '$pool' is down with zone '$(opts_zone "$oldopts")'; run zone-up $name $(opts_zone "$oldopts") first"
    target_down=1
  elif [[ -n "$POOL_ZONE" ]] && zone_is_down "$name" "$POOL_ZONE"; then
    target_down=1
  fi

  tpl="$(agent_template "$name")"
  [[ "$tpl" == "{"* ]] || die "k3k agents $base not found; pools are copied from them (create with --agents N or --zones N)"
  # --storage node: a volume per node. It stays when the pool is scaled down (zone-down and
  # stop do that too) and goes with the pool.
  [[ "$POOL_STORAGE" != node ]] || claims=",\"persistentVolumeClaimRetentionPolicy\":{\"whenScaled\":\"Retain\",\"whenDeleted\":\"Delete\"},\"volumeClaimTemplates\":[{\"metadata\":{\"name\":\"$STORAGE_NAME\"},\"spec\":{\"accessModes\":[\"ReadWriteOnce\"],\"resources\":{\"requests\":{\"storage\":\"$NODE_STORAGE_SIZE\"}}}}]"
  # Only the pod template is copied. Parallel, like k3k's agents: nodes need no fixed order.
  base_json="{\"apiVersion\":\"apps/v1\",\"kind\":\"StatefulSet\",\"metadata\":{\"name\":\"$sts\",\"namespace\":\"$ns\"},\"spec\":{\"podManagementPolicy\":\"Parallel\"$claims,\"template\":$tpl}}"

  # k3k's own agent args can carry a zone (k3kcli --agent-args); a pool must not
  # inherit it. Remove those args (highest index first), then add the pool's own.
  i=0
  while read -r x; do
    [[ "$x" != "--node-label=$ZONE_LABEL="* ]] || zone_idx=("$i" ${zone_idx[@]+"${zone_idx[@]}"})
    i=$((i + 1))
  done <<<"$(hk -n "$ns" get statefulset "$base" -o jsonpath='{range .spec.template.spec.containers[0].args[*]}{@}{"\n"}{end}')"
  for i in ${zone_idx[@]+"${zone_idx[@]}"}; do
    ops+="{\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/0/args/$i\"},"
  done
  # All values are validated by parse_pool_opts, so they are safe inside JSON strings.
  ops+="{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"--node-label=$POOL_LABEL=$pool\"}"
  [[ "$POOL_STORAGE" != node ]] \
    || ops+=",{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/volumeMounts/-\",\"value\":{\"name\":\"$STORAGE_NAME\",\"mountPath\":\"$LOCAL_PATH_DIR\"}}"
  if [[ -n "$shared" ]]; then
    ops+=",{\"op\":\"add\",\"path\":\"/spec/template/spec/volumes/-\",\"value\":{\"name\":\"$STORAGE_NAME\",\"persistentVolumeClaim\":{\"claimName\":\"$STORAGE_NAME\"}}}"
    ops+=",{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/volumeMounts/-\",\"value\":{\"name\":\"$STORAGE_NAME\",\"mountPath\":\"$STORAGE_DIR\"}}"
  fi
  [[ -z "$POOL_ZONE" ]] || POOL_LABELS+=("$ZONE_LABEL=$POOL_ZONE")
  for x in ${POOL_LABELS[@]+"${POOL_LABELS[@]}"}; do
    ops+=",{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"--node-label=$x\"}"
  done
  for x in ${POOL_TAINTS[@]+"${POOL_TAINTS[@]}"}; do
    ops+=",{\"op\":\"add\",\"path\":\"/spec/template/spec/containers/0/args/-\",\"value\":\"--node-taint=$x\"}"
  done
  for x in ${POOL_HOSTSEL[@]+"${POOL_HOSTSEL[@]}"}; do sel+="${sel:+,}\"${x%%=*}\":\"${x#*=}\""; done
  [[ -z "$sel" ]] || podspec=",\"spec\":{\"nodeSelector\":{$sel}}"

  replicas="$POOL_AGENTS"
  if [[ -n "$target_down" ]]; then
    replicas=0; downann=",\"$DOWN_ANNOTATION\":\"$POOL_AGENTS\""
  fi
  if dry; then log "Dry run: pool '$pool' for '$name' ($POOL_OPTS)"
  else log "Applying pool '$pool' to '$name' ($POOL_OPTS)"; fi
  # The agents' pod template in a new StatefulSet: own name and selector (so it never
  # overlaps with k3k's agents), and a non-controller owner reference so deleting the
  # cluster also deletes the pool while k3k does not treat it as its own.
  json="{\"metadata\":{\"name\":\"$sts\",
    \"annotations\":{\"$POOL_OPTIONS_ANNOTATION\":\"$POOL_OPTS\",\"$POOL_TEMPLATE_ANNOTATION\":\"$(template_sum "$tpl")\"$downann},
    \"labels\":{\"type\":\"agent-pool\",\"$POOL_LABEL\":\"$pool\"},
    \"ownerReferences\":[{\"apiVersion\":\"k3k.io/v1beta1\",\"kind\":\"Cluster\",\"name\":\"$name\",\"uid\":\"$CL_UID\",\"controller\":false,\"blockOwnerDeletion\":true}]},
    \"spec\":{\"replicas\":$replicas,
      \"selector\":{\"matchLabels\":{\"type\":\"agent-pool\",\"$POOL_LABEL\":\"$pool\"}},
      \"template\":{\"metadata\":{\"labels\":{\"type\":\"agent-pool\",\"$POOL_LABEL\":\"$pool\"}}$podspec}}}"
  # Existing nodes keep the labels and taints they registered with, also when their pod is
  # replaced; so when those change, the nodes have to register again.
  [[ -z "$existing" || "$(opts_node "$oldopts")" == "$(opts_node "$POOL_OPTS")" ]] || reregister=1
  if dry; then
    [[ -z "$reregister" ]] || would "stop pool '$pool' and delete its nodes first: their zone, labels or taints change"
    # Validated by the API server, nothing is stored.
    printf '%s' "$base_json" \
      | hk patch --local -f - --type merge -o json -p "$json" \
      | hk patch --local -f - --type json -o json -p "[$ops]" \
      | hk apply --dry-run=server -f - \
          -o jsonpath='{"    replicas: "}{.spec.replicas}{"\n    host nodeSelector: "}{.spec.template.spec.nodeSelector}{"\n    k3s agent args:\n"}{range .spec.template.spec.containers[0].args[*]}{"      "}{@}{"\n"}{end}'
    would "apply StatefulSet $sts in $ns (validated by the API server)"
    POOL_WAIT=""; return 0
  fi
  [[ -z "$reregister" ]] || remove_pool_nodes "$name" "$pool"
  printf '%s' "$base_json" \
    | hk patch --local -f - --type merge -o json -p "$json" \
    | hk patch --local -f - --type json -o json -p "[$ops]" \
    | hk apply -f -
  if [[ -n "$target_down" ]]; then
    ok "pool '$pool' updated; its zone '$POOL_ZONE' is down, so it starts with $POOL_AGENTS agent(s) at zone-up"
    POOL_WAIT=""
  else
    POOL_WAIT="$POOL_AGENTS"
  fi
}

# Stop a pool and delete its nodes, so that they register again when it starts.
# $1 = name, $2 = pool
remove_pool_nodes() {
  local ns
  ns="$(vc_ns "$1")"
  echo "    zone, labels or taints change: replacing the nodes of pool '$2'..."
  hk -n "$ns" scale statefulset "$(pool_sts "$1" "$2")" --replicas=0 >/dev/null
  wait_pod_count "$ns" "$POOL_LABEL=$2" 0
  [[ -z "$(hk -n "$ns" get pods -l "$POOL_LABEL=$2" -o name)" ]] \
    || die "the pods of pool '$2' do not stop; check: kubectl --context $HOST_CONTEXT -n $ns get pods -l $POOL_LABEL=$2, then run the same command again"
  vk "$1" delete nodes -l "$POOL_LABEL=$2" --wait=true --timeout=60s >/dev/null
}

# Wait for a pool after apply_pool or zone-up; $1 = name, $2 = pool, $3 = agents
wait_pool() {
  local ns
  ns="$(vc_ns "$1")"
  hk -n "$ns" rollout status "statefulset/$(pool_sts "$1" "$2")" --timeout=5m >/dev/null
  wait_pod_count "$ns" "$POOL_LABEL=$2" "$3"
  wait_current_ready "$1" "$POOL_LABEL=$2" "$POOL_LABEL=$2" "" "$3" "pool '$2'"
  prune_nodes "$1" "$POOL_LABEL=$2" "$POOL_LABEL=$2" ""
}

add_pool() {
  local name="$1" pool="$2"
  apply_pool "$@"
  [[ -n "$POOL_WAIT" ]] || return 0
  wait_pool "$name" "$pool" "$POOL_WAIT"
  vk "$name" get nodes -l "$POOL_LABEL=$pool" -L "$ZONE_LABEL" | clean | sed 's/^/    /'
  ok "pool '$pool' ready"
}

remove_pool() {
  local name="$1" pool="$2" ns nodes data=", the pods on them and the volumes stored on them"
  valid_pool_name "$pool" "$name"
  ns="$(vc_ns "$name")"
  hk -n "$ns" get statefulset "$(pool_sts "$name" "$pool")" >/dev/null 2>&1 || die "no pool '$pool' in '$name'"
  nodes="$(vk "$name" get nodes -l "$POOL_LABEL=$pool" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || true)"
  if dry; then
    would "delete StatefulSet $(pool_sts "$name" "$pool") in $ns and its nodes: ${nodes:-none}"
    return 0
  fi
  ! has_shared_storage "$name" || data=" and the pods on them"
  confirm "$pool" "pool '$pool' of '$name' (StatefulSet $(pool_sts "$name" "$pool"))" \
    "its nodes$data: ${nodes:-none}"
  log "Removing pool '$pool' from '$name'"
  hk -n "$ns" delete statefulset "$(pool_sts "$name" "$pool")" --wait=true --timeout=180s
  hk -n "$ns" wait --for=delete pod -l "$POOL_LABEL=$pool" --timeout=180s >/dev/null 2>&1 || true
  # Drain is not needed in a lab; pods on these nodes are rescheduled elsewhere.
  vk "$name" delete nodes -l "$POOL_LABEL=$pool" --wait=false >/dev/null || true
  ok "pool '$pool' removed"
}

# Needs load_cluster
list_pools() {
  local name="$1"
  log "Pools in '$name'"
  echo "    cluster's own agents: ${CL_AGENTS:-0}${CL_ZONE:+ in zone $CL_ZONE}${CL_DOWN:+ (DOWN, $CL_DOWN agent(s) at zone-up)}"
  hk -n "$(vc_ns "$name")" get statefulset -l "$POOL_LABEL" \
    -o custom-columns="POOL:.metadata.labels.rank3k\.io/pool,READY:.status.readyReplicas,AGENTS:.spec.replicas,DOWN-WAS:.metadata.annotations.rank3k\.io/zone-down,OPTIONS:.metadata.annotations.rank3k\.io/pool-options"
  log "Nodes in '$name'"
  vk "$name" get nodes -L "$POOL_LABEL,$ZONE_LABEL" | clean
}

# Update every pool to k3k's current agent pod template (after a k3k upgrade) and remove
# stale nodes. All pools are applied first, then waited for. Needs load_cluster.
refresh_pools() {
  local name="$1" pool replicas down opts w
  local -a optv waits=()
  local table; table="$(pool_table "$name")" || exit 1
  while IFS='|' read -r pool replicas down opts; do
    [[ -n "$pool" ]] || continue
    # Without its options a pool would be rebuilt with the defaults (1 agent, no zone).
    if [[ -z "$opts" ]]; then
      warn "skipped pool '$pool': it has no $POOL_OPTIONS_ANNOTATION annotation; run add-pool $name $pool with its options"
      continue
    fi
    read -r -a optv <<<"$opts"
    apply_pool "$name" "$pool" ${optv[@]+"${optv[@]}"}
    [[ -z "$POOL_WAIT" ]] || waits+=("$pool=$POOL_WAIT")
  done <<<"$table"
  if ((${#waits[@]} == 0)); then
    dry || ok "no pools to wait for in '$name'"
    return 0
  fi
  for w in "${waits[@]}"; do
    wait_pool "$name" "${w%%=*}" "${w#*=}"
    ok "pool '${w%%=*}' ready"
  done
}

# ---- scale and zone outages ---------------------------------------------------
#
# The cluster's own agents (k3k's StatefulSet k3k-<name>-agent) are sized by spec.agents on
# the k3k Cluster; k3k reverts changes made to the StatefulSet directly. zone-down stops
# every agent in a zone: pools with that --zone (scaled to 0) and the cluster's own agents
# when they carry that zone (spec.agents set to 0). The virtual nodes stay
# registered and go NotReady, like in a real outage. zone-up restores the old sizes, which
# zone-down stores in the rank3k.io/zone-down annotation, in the same patch.

# Set spec.agents (and optionally the zone-down annotation, as a JSON value or null) and
# wait until k3k's StatefulSet follows; $1 = name, $2 = count, $3 = annotation value
set_agents() {
  local name="$1" n="$2" ns meta="" sts="k3k-$1-agent"
  ns="$(vc_ns "$name")"
  hk -n "$ns" get statefulset "$sts" -o name >/dev/null 2>&1 || die "k3k agents $sts not found in $ns"
  [[ -z "${3:-}" ]] || meta="\"metadata\":{\"annotations\":{\"$DOWN_ANNOTATION\":$3}},"
  hk -n "$ns" patch clusters.k3k.io "$name" --type merge -p "{$meta\"spec\":{\"agents\":$n}}" >/dev/null
  hk -n "$ns" wait --for=jsonpath='{.spec.replicas}'="$n" "statefulset/$sts" --timeout=60s >/dev/null 2>&1 \
    || die "k3k did not scale the agents of '$name' to $n within a minute; check: kubectl --context $HOST_CONTEXT -n $ns get clusters.k3k.io $name"
  hk -n "$ns" rollout status "statefulset/$sts" --timeout=5m >/dev/null
}

# Wait for and clean up the cluster's own agents after a change; $1 = name, $2 = count
settle_agents() {
  wait_pod_count "$(vc_ns "$1")" "$(own_agents "$1")" "$2"
  ((${2} == 0)) || wait_current_ready "$1" "$(own_agents "$1")" "" "k3k-$1-agent-" "$2" "the cluster's own agents"
  prune_nodes "$1" "$(own_agents "$1")" "" "k3k-$1-agent-"
}

# Scale the cluster's own agents; $1 = name, $2 = count (0 or more). Needs load_cluster.
scale_agents() {
  local name="$1" n="$2"
  [[ "$n" =~ $NUM_RE ]] && ((n <= MAX_AGENTS)) || die "usage: $0 scale <name> <number of agents, 0 to $MAX_AGENTS>"
  [[ -z "$CL_DOWN" ]] || die "the cluster's own agents are down (zone $CL_ZONE); run zone-up first"
  if [[ "${CL_AGENTS:-0}" == "$n" ]]; then
    dry || prune_nodes "$name" "$(own_agents "$name")" "" "k3k-$name-agent-"
    ok "'$name' already has $n agent(s)"; return 0
  fi
  ((n == 0)) || ! has_shared_storage "$name" \
    || die "'$name' has shared storage, and k3k's own agents cannot use it; resize a pool instead: $0 add-pool $name <pool> --agents N (see '$0 pools $name')"
  if ((n > 0 && ${CL_AGENTS:-0} == 0)) && [[ -z "$CL_ZONE" && "$(pool_table "$name")" == *" --zone "* ]]; then
    warn "these agents get no zone; to resize a zone, run: $0 add-pool $name <pool> --agents N --zone <zone> (see '$0 pools $name')"
  fi
  if ((n > ${CL_AGENTS:-0})) && [[ "$(pool_table "$name")" == *" --storage node"* ]]; then
    warn "these agents lose their volumes when they are replaced; to add nodes that keep them, use a pool: $0 add-pool $name <pool> --agents N --storage node (see '$0 pools $name')"
  fi
  if dry; then would "scale the agents of '$name' from ${CL_AGENTS:-0} to $n"; return 0; fi
  log "Scaling the agents of '$name' from ${CL_AGENTS:-0} to $n"
  set_agents "$name" "$n"
  settle_agents "$name" "$n"
  vk "$name" get nodes -L "$POOL_LABEL,$ZONE_LABEL" | clean | sed 's/^/    /'
  ok "'$name' has $n agent(s)"
}

# NotReady nodes of <name>, one name per line
notready_nodes() { node_list "$1" "" "" "" | awk '$4 != "True" {print $2}'; }

# Do all servers of a cluster with more than one work together? Right after a restart they
# need time: two minutes for the API, and three more for the last server. When their etcd is
# broken, the API never answers. $1 = name, $2 = number of servers
servers_ready() {
  local i
  for ((i = 0; i < 24; i++)); do
    if vk "$1" --request-timeout=5s get --raw /readyz >/dev/null 2>&1; then
      hk -n "$(vc_ns "$1")" wait --for=jsonpath='{.status.readyReplicas}'="$2" "statefulset/k3k-$1-server" --timeout=180s >/dev/null 2>&1
      return
    fi
    sleep 5
  done
  return 1
}

# After a Rancher Desktop restart the agents rejoin under their old names, but it can take
# a while before every node, DNS and the Rancher agent are back. Wait for them, remove nodes
# whose agent is gone, and restart the Rancher agent when it is stuck. Zones that are down
# are left alone.
recover_cluster() {
  local name="$1" pool replicas down opts stale i want have rancher_ok=1
  load_cluster "$name"
  [[ -n "$CL_MODE" ]] || die "no k3k cluster '$name' in namespace $(vc_ns "$name")"
  [[ -f "$(vc_kubeconfig "$name")" ]] || die "kubeconfig not found: $(vc_kubeconfig "$name")"
  if is_stopped "$name"; then ok "'$name' is stopped: nothing to recover (start it with '$0 start $name')"; return 0; fi
  if ((${CL_SERVERS:-1} > 1)); then
    if ! servers_ready "$name" "$CL_SERVERS"; then
      if dry; then would "repair the $CL_SERVERS servers of '$name': they do not find each other"; return 0; fi
      repair_servers "$name"
      return 0
    fi
  fi
  if [[ "$CL_MODE" != virtual ]]; then ok "'$name' is in shared mode: nothing to recover"; return 0; fi
  log "Recovering '$name'"
  for ((i = 0; i < 60; i++)); do vk "$name" get --raw /readyz >/dev/null 2>&1 && break; sleep 5; done
  vk "$name" get --raw /readyz >/dev/null 2>&1 || die "the API of '$name' does not answer after 5 minutes"
  if dry; then
    stale="$(notready_nodes "$name")"
    if [[ -z "$stale" ]]; then echo "    no NotReady nodes in '$name'"
    else while read -r i; do would "remove stale node $i (if its agent is gone)"; done <<<"$stale"; fi
    return 0
  fi
  if [[ -n "$CL_DOWN" ]]; then
    echo "    skipped the cluster's own agents: zone $CL_ZONE is down (zone-up brings them back)"
  elif ((${CL_AGENTS:-0} > 0)); then
    settle_agents "$name" "$CL_AGENTS"
  fi
  local table; table="$(pool_table "$name")" || exit 1
  while IFS='|' read -r pool replicas down opts; do
    [[ -n "$pool" ]] || continue
    if [[ -n "$down" ]]; then echo "    skipped pool '$pool': its zone is down"; continue; fi
    [[ "$replicas" =~ $NUM_RE ]] && ((replicas > 0)) && wait_pool "$name" "$pool" "$replicas"
  done <<<"$table"
  echo "    waiting for CoreDNS..."
  wait_coredns "$name" \
    || warn "CoreDNS in '$name' is not ready yet; check: kubectl --kubeconfig $(vc_kubeconfig "$name") -n kube-system get pods"
  if vk "$name" -n cattle-system get deploy cattle-cluster-agent >/dev/null 2>&1; then
    want="$(vk "$name" -n cattle-system get deploy cattle-cluster-agent -o jsonpath='{.spec.replicas}')"
    have="$(vk "$name" -n cattle-system get deploy cattle-cluster-agent -o jsonpath='{.status.readyReplicas}')"
    # From the cluster itself, so check them: bash runs a command inside a "number".
    [[ "$have" =~ $NUM_RE ]] || have=0
    [[ "$want" =~ $NUM_RE ]] || want=1
    if ((have < want)); then
      # It backs off for minutes while DNS was missing; a restart reconnects at once.
      echo "    restarting the Rancher agent (it was waiting for DNS)..."
      vk "$name" -n cattle-system rollout restart deploy/cattle-cluster-agent >/dev/null
    fi
    if ! vk "$name" -n cattle-system rollout status deploy/cattle-cluster-agent --timeout=300s >/dev/null; then
      warn "Rancher agent not ready yet; check: kubectl --kubeconfig $(vc_kubeconfig "$name") -n cattle-system logs deploy/cattle-cluster-agent"
      rancher_ok=0
    else
      rancher_wait_ready "$name" || rancher_ok=0
    fi
  fi
  if ((rancher_ok)); then ok "'$name' recovered"
  else warn "'$name': nodes and DNS recovered, but it is not connected in Rancher yet; check later with '$0 status'"; fi
}

# A running agent pod does not mean Rancher sees the cluster: wait for the Ready condition
# that status shows. Restart the agent once when it is not Ready within 2 minutes (it can
# hang on an old connection), then wait up to 3 more. $1 = name; fails when not Ready.
rancher_wait_ready() {
  local name="$1" id
  id="$(mgmt_id "$name")"
  if [[ -z "$id" ]]; then
    ok "Rancher agent running (no Rancher cluster named '$name' to check)"; return 0
  fi
  echo "    waiting for '$name' to be Ready in Rancher..."
  if hk wait --for=condition=Ready "clusters.management.cattle.io/$id" --timeout=120s >/dev/null 2>&1; then
    ok "'$name' is connected and Ready in Rancher"; return 0
  fi
  echo "    not Ready in Rancher after 2 minutes; restarting the Rancher agent..."
  vk "$name" -n cattle-system rollout restart deploy/cattle-cluster-agent >/dev/null
  vk "$name" -n cattle-system rollout status deploy/cattle-cluster-agent --timeout=180s >/dev/null 2>&1 || true
  if hk wait --for=condition=Ready "clusters.management.cattle.io/$id" --timeout=180s >/dev/null 2>&1; then
    ok "'$name' is connected and Ready in Rancher"; return 0
  fi
  agent_log_check "$name" 5m
  warn "Rancher does not show '$name' as Ready; check Cluster Management and '$0 annotations $name'"
  return 1
}

# Run this script again for one cluster ($@ = command and name), so a cluster that fails
# (die exits) does not stop the others. A subshell would not do: bash ignores 'set -e'
# inside one that is tested with || or if.
run_for_cluster() {
  local -a flags=()
  ! dry || flags+=(--dry-run)
  [[ "$ASSUME_YES" != true ]] || flags+=(--yes)
  "$BASH" "$RANK3K_SCRIPT" ${flags[@]+"${flags[@]}"} "$@"
}

# Command $1 for every k3k cluster that rank3k has a kubeconfig for; fails at the end when
# one of them failed. $2 = what to say when there are none.
for_each_cluster() {
  local cmd="$1" none="$2" c n=0
  local -a failed=()
  while read -r c; do
    [[ -n "$c" ]] || continue
    if [[ ! -f "$(vc_kubeconfig "$c")" ]]; then warn "skipped '$c': no kubeconfig"; continue; fi
    n=$((n + 1))
    run_for_cluster "$cmd" "$c" || failed+=("$c")
  done <<<"$(k3k_clusters 2>/dev/null || true)"
  ((n)) || ok "$none"
  ((${#failed[@]} == 0)) || die "$cmd failed for: ${failed[*]} (see above)"
}

# All clusters that rank3k has a kubeconfig for
recover_all() { for_each_cluster recover "no k3k clusters to recover"; }

# Needs load_cluster
zone_down() {
  local name="$1" zone="$2" ns pool replicas down opts found=0 ready=0 i
  valid_zone "$zone"
  ns="$(vc_ns "$name")"
  if dry; then log "Dry run: zone '$zone' of '$name' down"; else log "Taking zone '$zone' of '$name' down"; fi

  local table; table="$(pool_table "$name")" || exit 1
  while IFS='|' read -r pool replicas down opts; do
    [[ -n "$pool" && "$(opts_zone "$opts")" == "$zone" ]] || continue
    found=1
    if [[ -n "$down" ]]; then
      # Make sure it is stopped, also after an interrupted earlier run.
      [[ "$replicas" == 0 ]] || dry || hk -n "$ns" scale statefulset "$(pool_sts "$name" "$pool")" --replicas=0 >/dev/null
      ok "pool '$pool' is already down"; continue
    fi
    if dry; then would "stop pool '$pool' ($replicas agent(s))"; continue; fi
    # Remember the size and stop the pool in one patch, so they cannot get out of step.
    hk -n "$ns" patch statefulset "$(pool_sts "$name" "$pool")" --type merge \
      -p "{\"metadata\":{\"annotations\":{\"$DOWN_ANNOTATION\":\"$replicas\"}},\"spec\":{\"replicas\":0}}" >/dev/null
    ok "pool '$pool' stopped ($replicas agent(s))"
  done <<<"$table"

  if [[ "$CL_ZONE" == "$zone" ]]; then
    found=1
    if [[ -n "$CL_DOWN" ]]; then
      [[ "${CL_AGENTS:-0}" == 0 ]] || dry || set_agents "$name" 0
      ok "the cluster's own agents are already down"
    elif dry; then
      would "stop the cluster's own agents (${CL_AGENTS:-0}) by setting agents to 0 on the k3k Cluster"
    else
      set_agents "$name" 0 "\"${CL_AGENTS:-0}\""
      ok "the cluster's own agents stopped (${CL_AGENTS:-0} agent(s))"
    fi
  fi
  ((found)) || die "no agents in zone '$zone' of '$name'; see: $0 pools $name"
  dry && return 0

  # The nodes stay registered; Kubernetes marks them NotReady once their heartbeats stop.
  echo "    waiting for the nodes in zone '$zone' to become NotReady (about a minute)..."
  for ((i = 0; i < 36; i++)); do
    ready="$(count_ready_nodes "$name" "$ZONE_LABEL=$zone")"
    ((ready == 0)) && break
    sleep 5
  done
  vk "$name" get nodes -l "$ZONE_LABEL=$zone" -L "$POOL_LABEL" | clean | sed 's/^/    /'
  if ((ready == 0)); then
    ok "zone '$zone' is down; pods on its nodes are evicted after their toleration (default 5 minutes)"
  else
    warn "zone '$zone' is stopped, but $ready node(s) in it are still Ready; check again in a minute"
  fi
  echo "    bring it back with: $0 zone-up $name $zone"
}

# Needs load_cluster
zone_up() {
  local name="$1" zone="$2" ns pool replicas down opts found=0 w
  local -a restored=()
  valid_zone "$zone"
  ns="$(vc_ns "$name")"
  if dry; then log "Dry run: zone '$zone' of '$name' up"; else log "Bringing zone '$zone' of '$name' back up"; fi

  local table; table="$(pool_table "$name")" || exit 1
  while IFS='|' read -r pool replicas down opts; do
    [[ -n "$pool" && "$(opts_zone "$opts")" == "$zone" ]] || continue
    [[ -n "$down" ]] || { ok "pool '$pool' is not down"; continue; }
    [[ "$down" =~ ^[0-9]+$ ]] || die "pool '$pool' has an invalid $DOWN_ANNOTATION annotation: '$down'"
    found=1
    if dry; then would "start pool '$pool' again ($down agent(s))"; continue; fi
    hk -n "$ns" patch statefulset "$(pool_sts "$name" "$pool")" --type merge \
      -p "{\"metadata\":{\"annotations\":{\"$DOWN_ANNOTATION\":null}},\"spec\":{\"replicas\":$down}}" >/dev/null
    restored+=("$pool=$down")
  done <<<"$table"

  if [[ "$CL_ZONE" == "$zone" && -n "$CL_DOWN" ]]; then
    [[ "$CL_DOWN" =~ ^[0-9]+$ ]] || die "the k3k Cluster has an invalid $DOWN_ANNOTATION annotation: '$CL_DOWN'"
    found=1
    if dry; then
      would "start the cluster's own agents again ($CL_DOWN agent(s))"
    else
      set_agents "$name" "$CL_DOWN" null
      settle_agents "$name" "$CL_DOWN"
    fi
  fi
  if ((found == 0)); then ok "zone '$zone' of '$name' is not down"; return 0; fi
  dry && return 0

  for w in ${restored[@]+"${restored[@]}"}; do
    wait_pool "$name" "${w%%=*}" "${w#*=}"
  done
  vk "$name" get nodes -l "$ZONE_LABEL=$zone" -L "$POOL_LABEL" | clean | sed 's/^/    /'
  ok "zone '$zone' is up"
}

# ---- stop and start -----------------------------------------------------------
#
# k3k cannot stop a cluster: it needs at least one server, and puts back every StatefulSet
# that is scaled down by hand. But it does not touch a cluster whose PriorityClass does not
# exist (it reports the cluster as Pending). So stop sets such a class, waits until k3k has
# seen it, and then scales everything to 0. start removes the class, and k3k itself puts its
# servers and agents back.
#
# The servers keep their data on a volume on the host, so the cluster comes back as it was.
# With more than one server that needs help, because their etcd knows them by the IP address
# of their pods: see rejoin_servers.

is_stopped() { [[ -n "$(cluster_field "$1" '{.metadata.labels.rank3k\.io/stopped}')" ]]; }

refuse_stopped() { ! is_stopped "$1" || die "'$1' is stopped; start it first: $0 start $1"; }

# Volumes of a virtual-mode cluster that are stored in its agents, and so are lost when
# their pods stop: "namespace/claim (on node)" per line. Those on a server, in a pool with
# --storage node or on shared storage are kept.
# Fails when the cluster cannot be asked. $1 = name
agent_volumes() {
  local pvs claim node path table pool opts kept=" "
  table="$(pool_table "$1")" || return 1
  while IFS='|' read -r pool _ _ opts; do
    ! has_node_storage "$opts" || kept+="$(pool_sts "$1" "$pool") "
  done <<<"$table"
  pvs="$(vk "$1" --request-timeout=20s get pv -o jsonpath='{range .items[*]}{.spec.claimRef.namespace}{"/"}{.spec.claimRef.name}{"|"}{.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}{"|"}{.spec.hostPath.path}{.spec.local.path}{"\n"}{end}' 2>/dev/null)" || return 1
  while IFS='|' read -r claim node path; do
    [[ "$path" == /var/lib/rancher/k3s/storage/* && "$node" != "k3k-$1-server-"* && "$kept" != *" ${node%-*} "* ]] || continue
    echo "$claim (on $node)"
  done <<<"$pvs"
}

# Wait until no pod matches; $1 = namespace, $2 = label selector, $3 = field selector
wait_no_pods() {
  local i
  for ((i = 0; i < 120; i++)); do
    [[ -n "$(hk -n "$1" get pods -l "$2" ${3:+--field-selector "$3"} -o name 2>/dev/null || true)" ]] || return 0
    sleep 2
  done
  die "pods do not stop; check: kubectl --context $HOST_CONTEXT -n $1 get pods -l $2, then run the same command again"
}

# Make k3k let go of a cluster, and mark it as stopped; $1 = name
hold_cluster() {
  local name="$1" ns class msg="" i
  ns="$(vc_ns "$name")"
  class="$(cluster_field "$name" '{.spec.priorityClass}')"
  if [[ "$class" != "$STOPPED_CLASS" ]]; then
    hk -n "$ns" patch clusters.k3k.io "$name" --type merge \
      -p "{\"metadata\":{\"labels\":{\"$STOPPED_LABEL\":\"true\"},\"annotations\":{\"$OLD_CLASS_ANNOTATION\":\"$class\"}},\"spec\":{\"priorityClass\":\"$STOPPED_CLASS\"}}" >/dev/null
  fi
  # Only go on when k3k has let go of the cluster; it would start the pods again.
  for ((i = 0; i < 30; i++)); do
    msg="$(cluster_field "$name" '{.status.phase}{" "}{.status.conditions[?(@.type=="Ready")].message}')"
    [[ "$msg" != Pending*"$STOPPED_CLASS"* ]] || break
    sleep 2
  done
  if [[ "$msg" != Pending*"$STOPPED_CLASS"* ]]; then
    release_cluster "$name"
    hk -n "$ns" label clusters.k3k.io "$name" "$STOPPED_LABEL-" >/dev/null
    die "k3k does not let go of '$name' (state: $msg); nothing was stopped"
  fi
}

# Before the servers of a stopped cluster start again: their pods get other IP addresses, and
# then the members of etcd do not find each other. So server 0, which has all data, starts as
# a new etcd with one member (k3k's start script does that when it finds the restore-flag),
# and the others join it again. Their old etcd data is moved aside; only the
# latest copy is kept.
# $1 = name, $2 = number of servers
rejoin_servers() {
  local name="$1" n="$2" ns pod image i t mounts="" volumes="" script claims
  ns="$(vc_ns "$name")"; pod="rank3k-rejoin"; t="$(date +%s)"
  image="$(hk -n "$ns" get statefulset "k3k-$name-server" -o jsonpath='{.spec.template.spec.containers[0].image}')" \
    || die "cannot read the servers of '$name'"
  # A cluster that was stopped right after create may not have had all its servers yet.
  claims="$(hk -n "$ns" get pvc -o name)" || die "cannot list the volumes of '$name'"
  script='set -e; touch /s0/server/db/restore-flag'
  for ((i = 0; i < n; i++)); do
    grep -qx "persistentvolumeclaim/varlibrancherk3s-k3k-$name-server-$i" <<<"$claims" || continue
    mounts+="${mounts:+, }{name: s$i, mountPath: /s$i}"
    volumes+="${volumes:+, }{name: s$i, persistentVolumeClaim: {claimName: varlibrancherk3s-k3k-$name-server-$i}}"
    ((i == 0)) || script+="; if [ -d /s$i/server/db ]; then rm -rf /s$i/server/db-old-*; mv /s$i/server/db /s$i/server/db-old-$t; fi"
  done
  hk -n "$ns" delete pod "$pod" --ignore-not-found >/dev/null
  hk -n "$ns" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata: {name: $pod, labels: {app.kubernetes.io/managed-by: rank3k}}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  containers:
  - name: rejoin
    image: "$image"
    command: [/bin/sh, -c, '$script']
    volumeMounts: [$mounts]
  volumes: [$volumes]
EOF
  hk -n "$ns" wait "pod/$pod" --for=jsonpath='{.status.phase}'=Succeeded --timeout=120s >/dev/null \
    || die "could not prepare the servers of '$name'; check: kubectl --context $HOST_CONTEXT -n $ns logs $pod, then run '$0 start $name'"
  hk -n "$ns" delete pod "$pod" >/dev/null
}

# Stop the servers of a cluster that k3k has let go of. k3k stops them one by one and takes
# each out of etcd first; it keeps their pods until that is done (a finalizer). When etcd does
# not work, that never happens, so remove the finalizer. $1 = name
stop_servers() {
  local name="$1" ns i p broken=""
  ns="$(vc_ns "$name")"
  vk "$name" --request-timeout=5s get --raw /readyz >/dev/null 2>&1 || broken=1
  hk -n "$ns" scale statefulset "k3k-$name-server" --replicas=0 >/dev/null
  for ((i = 0; i < 90; i++)); do
    [[ -n "$(hk -n "$ns" get pods -l "cluster=$name,role=server" -o name 2>/dev/null || true)" ]] || break
    if [[ -n "$broken" ]] || ((i > 45)); then
      p="$(hk -n "$ns" get pods -l "cluster=$name,role=server" -o go-template='{{range .items}}{{if and .metadata.deletionTimestamp .metadata.finalizers}}{{.metadata.name}}{{"\n"}}{{end}}{{end}}' 2>/dev/null || true)"
      while read -r p; do
        [[ -z "$p" ]] || hk -n "$ns" patch pod "$p" --type merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1 || true
      done <<<"$p"
    fi
    sleep 2
  done
  wait_no_pods "$ns" "cluster=$name,role=server"
}

# Wait until all servers run, after rejoin_servers. In virtual mode a server is also a node,
# and K3s does not start on it while the node still has the address of its previous pod.
# k3k corrects that only for a server that kept its etcd data. $1 = name, $2 = servers
wait_servers() {
  local name="$1" i nodes pods node ip have
  for ((i = 0; i < 200; i++)); do
    [[ "$(hk -n "$(vc_ns "$name")" get statefulset "k3k-$name-server" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" != "$2" ]] || return 0
    if [[ "$CL_MODE" == virtual ]]; then
      nodes="$(node_list "$name" "" "" "k3k-$name-server-")"
      pods="$(hk -n "$(vc_ns "$name")" get pods -l "cluster=$name,role=server" -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.podIP}{"\n"}{end}' 2>/dev/null || true)"
      while read -r node ip; do
        [[ "$ip" =~ ^[0-9a-f.:]+$ ]] || continue
        have="$(awk -v n="$node" '$2 == n {print $3}' <<<"$nodes")"
        [[ -z "$have" || "$have" == "$ip" ]] \
          || vk "$name" --request-timeout=5s patch node "$node" --subresource=status --type merge \
               -p "{\"status\":{\"addresses\":[{\"type\":\"InternalIP\",\"address\":\"$ip\"},{\"type\":\"Hostname\",\"address\":\"$node\"}]}}" >/dev/null 2>&1 || true
      done <<<"$pods"
    fi
    sleep 3
  done
  return 1
}

# The servers of a cluster with more than one do not find each other after a Rancher Desktop
# restart: stop only them, and start them with rejoin_servers. $1 = name
repair_servers() {
  local name="$1"
  log "Repairing the servers of '$name'"
  echo "    they lost each other when their IP addresses changed (a Rancher Desktop restart); this takes a few minutes"
  hold_cluster "$name"
  start_cluster "$name"
}

stop_cluster() {
  local name="$1" ns pool replicas down opts table volumes="" i
  local -a lost=()
  ns="$(vc_ns "$name")"
  load_cluster "$name"
  [[ -n "$CL_MODE" ]] || die "no k3k cluster '$name' in namespace $ns"
  if [[ "$CL_MODE" == virtual ]] && ! is_stopped "$name"; then
    if volumes="$(agent_volumes "$name")"; then
      while read -r i; do [[ -z "$i" ]] || lost+=("the data of volume $i"); done <<<"$volumes"
    else
      lost+=("the data of any local-path volume on its agents (could not check: the API of '$name' does not answer)")
    fi
  fi
  if dry; then
    for i in ${lost[@]+"${lost[@]}"}; do would "lose $i"; done
    would "stop all pods of '$name' ($CL_MODE mode)"
    return 0
  fi
  if ((${#lost[@]})); then
    echo "    Stopping '$name' replaces its agents, and data stored inside them is lost."
    confirm "$name" "${lost[@]}"
  fi

  log "Stopping '$name'"
  hold_cluster "$name"
  if [[ "$CL_MODE" == virtual ]]; then
    table="$(pool_table "$name")" || exit 1
    while IFS='|' read -r pool replicas down opts; do
      [[ -n "$pool" && "$replicas" =~ $NUM_RE ]] && ((replicas > 0)) || continue
      hk -n "$ns" patch statefulset "$(pool_sts "$name" "$pool")" --type merge \
        -p "{\"metadata\":{\"annotations\":{\"$STOPPED_LABEL\":\"$replicas\"}},\"spec\":{\"replicas\":0}}" >/dev/null
    done <<<"$table"
    hk -n "$ns" scale statefulset "k3k-$name-agent" --replicas=0 >/dev/null
  else
    # k3k's kubelet for the cluster is a DaemonSet: point it at nodes that do not exist.
    hk -n "$ns" patch daemonset "k3k-$name-kubelet" --type merge \
      -p "{\"spec\":{\"template\":{\"spec\":{\"nodeSelector\":{\"$STOPPED_LABEL\":\"true\"}}}}}" >/dev/null
    wait_no_pods "$ns" "$(own_agents "$name")"
  fi
  echo "    waiting for the pods to stop..."
  stop_servers "$name"
  if [[ "$CL_MODE" == virtual ]]; then
    wait_no_pods "$ns" 'type in (agent,agent-pool)'
  else
    # The cluster's own pods run on the host. Only now: while its API runs, k3k would delete
    # them inside the cluster too. Finished ones stay, so that jobs do not run again.
    hk -n "$ns" delete pods -l "k3k.io/clusterName=$name" --field-selector "$LIVE_PODS" --wait=false >/dev/null
    wait_no_pods "$ns" "k3k.io/clusterName=$name" "$LIVE_PODS"
  fi
  ok "'$name' is stopped; start it again with: $0 start $name"
}
LIVE_PODS='status.phase!=Succeeded,status.phase!=Failed'

# Give a stopped cluster back to k3k; $1 = name
release_cluster() {
  local class
  class="$(cluster_field "$1" '{.metadata.annotations.rank3k\.io/priority-class}')"
  if [[ -n "$class" ]]; then class="\"$class\""; else class=null; fi
  hk -n "$(vc_ns "$1")" patch clusters.k3k.io "$1" --type merge \
    -p "{\"metadata\":{\"annotations\":{\"$OLD_CLASS_ANNOTATION\":null}},\"spec\":{\"priorityClass\":$class}}" >/dev/null
}

# The label goes last, so that an interrupted start can be run again.
start_cluster() {
  local name="$1" ns pools pool size i
  ns="$(vc_ns "$name")"
  load_cluster "$name"
  [[ -n "$CL_MODE" ]] || die "no k3k cluster '$name' in namespace $ns"
  [[ -f "$(vc_kubeconfig "$name")" ]] || die "kubeconfig not found: $(vc_kubeconfig "$name")"
  if ! is_stopped "$name"; then ok "'$name' is not stopped"; return 0; fi
  if dry; then would "start '$name' again"; return 0; fi
  log "Starting '$name'"
  if [[ "$(cluster_field "$name" '{.spec.priorityClass}')" == "$STOPPED_CLASS" ]]; then
    if ((${CL_SERVERS:-1} > 1)); then
      stop_servers "$name"
      rejoin_servers "$name" "$CL_SERVERS"
    fi
    release_cluster "$name"
  fi
  echo "    waiting for the API (about a minute)..."
  for ((i = 0; i < 100; i++)); do vk "$name" --request-timeout=5s get --raw /readyz >/dev/null 2>&1 && break; sleep 3; done
  ((i < 100)) || die "the API of '$name' does not answer after 5 minutes; check: kubectl --context $HOST_CONTEXT -n $ns get pods, then run '$0 start $name'"
  if ((${CL_SERVERS:-1} > 1)); then
    echo "    waiting for the other servers to join..."
    wait_servers "$name" "$CL_SERVERS" \
      || die "not all $CL_SERVERS servers of '$name' are ready; check: kubectl --context $HOST_CONTEXT -n $ns get pods, then run '$0 start $name'"
  fi
  pools="$(hk -n "$ns" get statefulset -l "$POOL_LABEL" -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.annotations.rank3k\.io/stopped}{"\n"}{end}')" \
    || die "cannot list the pools of '$name'"
  while IFS='|' read -r pool size; do
    [[ -n "$size" ]] || continue
    [[ "$size" =~ $NUM_RE ]] || die "$pool has an invalid $STOPPED_LABEL annotation: '$size'"
    hk -n "$ns" patch statefulset "$pool" --type merge \
      -p "{\"metadata\":{\"annotations\":{\"$STOPPED_LABEL\":null}},\"spec\":{\"replicas\":$size}}" >/dev/null
  done <<<"$pools"
  # k3k starts the agents once the server runs; without them it would look recovered.
  if [[ "$CL_MODE" == virtual ]]; then
    hk -n "$ns" wait --for=jsonpath='{.spec.replicas}'="${CL_AGENTS:-0}" "statefulset/k3k-$name-agent" --timeout=5m >/dev/null \
      || die "k3k does not start the agents of '$name'; check: kubectl --context $HOST_CONTEXT -n $ns get clusters.k3k.io $name, then run the same command again"
  else
    for ((i = 0; i < 60; i++)); do
      [[ -z "$(hk -n "$ns" get daemonset "k3k-$name-kubelet" -o jsonpath='{.spec.template.spec.nodeSelector.rank3k\.io/stopped}')" ]] && break
      sleep 5
    done
    # It may be waiting minutes for its next try, after it could not reach the API.
    [[ "$(hk -n "$ns" get daemonset "k3k-$name-kubelet" -o jsonpath='{.status.numberReady}')" != 0 ]] \
      || hk -n "$ns" delete pods -l "$(own_agents "$name")" --wait=false >/dev/null
    hk -n "$ns" rollout status "daemonset/k3k-$name-kubelet" --timeout=5m >/dev/null \
      || die "k3k does not start the kubelet of '$name'; check: kubectl --context $HOST_CONTEXT -n $ns get pods, then run the same command again"
  fi
  hk -n "$ns" label clusters.k3k.io "$name" "$STOPPED_LABEL-" >/dev/null
  if [[ "$CL_MODE" == virtual ]]; then recover_cluster "$name"; fi
  ok "'$name' is started"
}

# ---- expose -------------------------------------------------------------------
#
# Makes the Ingresses of a virtual cluster reachable from this machine through Rancher
# Desktop's Traefik (a LoadBalancer on ports 80 and 443 for all clusters and Rancher), as
# http(s)://<app>.<name>.<EXPOSE_DOMAIN>.
#   virtual mode: the cluster runs its own Traefik on ports 80 and 443 of every agent pod
#     (pools included). Host Services on those pods and host Ingresses for *.<name>.<domain>
#     route to it; the cluster's Traefik then serves the cluster's own Ingresses.
#   shared mode: there is no Traefik inside. k3k copies the cluster's Ingresses to the host
#     (spec.sync.ingresses), where Rancher Desktop's Traefik serves them on both ports.
# What a cluster serves is its choice of http, https, both or redirect. Its certificate is for
# *.<name>.<domain>, signed by rank3k's own CA (see trust).

cluster_mode() {
  local mode
  mode="$(cluster_field "$1" '{.spec.mode}')"
  [[ -n "$mode" ]] || die "no k3k cluster '$1' in namespace $(vc_ns "$1")"
  echo "$mode"
}

valid_expose() { case "$1" in http|https|both|redirect) ;; *) die "expose must be http, https, both or redirect: '$1'" ;; esac; }

# The way to expose cluster $1: $2 when it names one, else as it was, else both.
expose_choice() {
  local c="${2:-}"
  case "$c" in http|https|both|redirect) echo "$c"; return 0 ;; esac
  c="$(cluster_field "$1" '{.metadata.annotations.rank3k\.io/expose}')"
  case "$c" in http|https|both|redirect) echo "$c" ;; *) echo both ;; esac
}

expose_hint() {
  local name="$1" choice="$2"
  echo "    Ingresses in '$name' with host <app>.$name.$EXPOSE_DOMAIN are now reachable at"
  [[ "$choice" == https || "$choice" == redirect ]] || echo "      http://<app>.$name.$EXPOSE_DOMAIN"
  [[ "$choice" == http ]] || echo "      https://<app>.$name.$EXPOSE_DOMAIN"
  [[ "$choice" != redirect ]] || echo "    http:// goes to https://."
  cat <<EOT
    Add each hostname to your hosts file (wildcards are not supported there), e.g.
      127.0.0.1 whoami.$name.$EXPOSE_DOMAIN
EOT
  [[ "$(platform)" != wsl ]] || echo "    On WSL: the Windows hosts file for the browser, /etc/hosts for curl."
  [[ "$choice" == http ]] || echo "    Browsers warn about the certificate until you run '$0 trust' once on this computer."
}

# ---- certificates ---------------------------------------------------------------
#
# rank3k has its own CA per domain. Its private key stays in CA_DIR on this computer and never
# goes to a cluster, where whoever is admin of a virtual-mode cluster could get at it. The CA
# carries a limit to server certificates for names in EXPOSE_DOMAIN. Not every program checks
# that on a CA you trust yourself, so the key must stay private all the same.

ca_cert() { echo "$CA_DIR/rank3k-ca-$EXPOSE_DOMAIN.crt"; }
ca_key()  { echo "$CA_DIR/rank3k-ca-$EXPOSE_DOMAIN.key"; }

# A trusted CA for a whole public domain ("dev" from RANCHER_HOST=rancher.dev, or "co.uk") could
# stand in for other people's sites. Only names that are never public may be one word; the
# list of shared domains holds the common ones, not all.
check_ca_domain() {
  local shared='^((ac|co|com|edu|go|gob|gov|ltd|me|mil|ne|net|nom|or|org|plc|sch)[.][a-z][a-z]|(github|gitlab)[.]io|(pages|workers|web|netlify|vercel|herokuapp)[.](dev|app|com)|herokuapp[.]com|duckdns[.]org|(nip|sslip)[.]io)$'
  [[ ! "$EXPOSE_DOMAIN" =~ $shared ]] \
    || die "https needs a certificate authority for your own domain, and '$EXPOSE_DOMAIN' is shared by many; set EXPOSE_DOMAIN (for example lab.$EXPOSE_DOMAIN), or use http only (--expose http)"
  case "$EXPOSE_DOMAIN" in
    *.*|local|localdomain|localhost|test|internal|lan|home|lab|corp|private|intranet) ;;
    *) die "https needs a certificate authority for your own domain, not for all of '.$EXPOSE_DOMAIN'; set EXPOSE_DOMAIN (for example lab.example.$EXPOSE_DOMAIN), or use http only (--expose http)" ;;
  esac
}

# A private directory for certificate files; removed by cleanup
tls_tmp() { [[ -n "$TMP_TLS" ]] || TMP_TLS="$(umask 077; mktemp -d "${TMPDIR:-/tmp}/rank3k-tls.XXXXXX")"; }

new_key() { (umask 077; openssl ecparam -name prime256v1 -genkey -noout -out "$1") 2>/dev/null; }

ensure_ca() {
  local crt key i
  crt="$(ca_cert)"; key="$(ca_key)"
  need openssl; check_ca_domain
  if [[ -f "$crt" && -f "$key" ]]; then
    # Never trust or use a CA that someone else put here, or one without the limit
    [[ -O "$crt" && -O "$key" ]] || die "rank3k's CA in $CA_DIR belongs to another user"
    chmod 600 "$key"
    [[ "$(openssl x509 -in "$crt" -noout -pubkey 2>/dev/null)" == "$(openssl ec -in "$key" -pubout 2>/dev/null)" ]] \
      || die "rank3k's CA certificate $crt and its .key do not belong together"
    openssl x509 -in "$crt" -noout -text 2>/dev/null | awk -v d="DNS:$EXPOSE_DOMAIN" '
        /X509v3/ {n = /Name Constraints: critical/; p = 0} /Permitted:/ {p = n} /Excluded:/ {p = 0}
        p && $1 == d {f = 1} END {exit !f}' \
      || die "$crt is not limited to names in $EXPOSE_DOMAIN, so rank3k does not use it; move it and its .key away"
    openssl x509 -in "$crt" -noout -checkend 2592000 >/dev/null 2>&1 \
      || die "rank3k's CA $crt has expired or is not valid; run '$0 untrust', move it and its .key away, and run the same command again"
    return 0
  fi
  [[ ! -e "$crt" && ! -e "$key" ]] || die "rank3k's CA is incomplete: $crt and $key belong together; restore the missing one, or move the other away"
  (umask 077; mkdir -p "$CA_DIR")
  tls_tmp
  cat >"$TMP_TLS/conf" <<EOF
[req]
prompt = no
distinguished_name = dn
x509_extensions = ca
[dn]
CN = rank3k CA for $EXPOSE_DOMAIN ($(uname -n | tr -cd 'A-Za-z0-9.-' | cut -c1-20))
[ca]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, keyCertSign, cRLSign
extendedKeyUsage = serverAuth
subjectKeyIdentifier = hash
nameConstraints = critical, permitted;DNS:$EXPOSE_DOMAIN, excluded;IP:0.0.0.0/0.0.0.0, excluded;IP:0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0
EOF
  new_key "$TMP_TLS/key" \
    && openssl req -x509 -new -sha256 -days 3650 -config "$TMP_TLS/conf" -key "$TMP_TLS/key" -out "$TMP_TLS/crt" 2>/dev/null \
    || die "openssl could not make rank3k's CA"
  # noclobber: when another rank3k makes the CA at the same moment, the first one counts
  if ! (umask 077; set -C; cat "$TMP_TLS/key" >"$key") 2>/dev/null; then
    for i in 1 2 3 4 5; do [[ ! -s "$crt" ]] || return 0; sleep 1; done
    die "cannot write $key"
  fi
  cat "$TMP_TLS/crt" >"$crt"; chmod 644 "$crt"
  ok "made rank3k's own certificate authority: $crt"
}

# The certificate of cluster $1 for *.<name>.<domain>, as Secret on the host. Kept while it is
# from the current CA and valid for another 30 days. 825 days is the most Apple accepts.
ensure_cert() {
  local name="$1" ns serial
  ns="$(vc_ns "$name")"
  ensure_ca; tls_tmp
  hk -n "$ns" get secret "$EXPOSE_NAME-tls" -o jsonpath='{.data.tls\.crt}' 2>/dev/null | base64 --decode >"$TMP_TLS/crt" 2>/dev/null || true
  if [[ -s "$TMP_TLS/crt" ]] && openssl verify -CAfile "$(ca_cert)" "$TMP_TLS/crt" >/dev/null 2>&1 \
     && openssl x509 -in "$TMP_TLS/crt" -noout -checkend 2592000 >/dev/null 2>&1; then
    return 0
  fi
  cat >"$TMP_TLS/conf" <<EOF
[req]
prompt = no
distinguished_name = dn
[dn]
CN = rank3k $name
[leaf]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:*.$name.$EXPOSE_DOMAIN
EOF
  serial="$(openssl rand -hex 16)" \
    && new_key "$TMP_TLS/key" \
    && openssl req -new -sha256 -config "$TMP_TLS/conf" -key "$TMP_TLS/key" -out "$TMP_TLS/csr" 2>/dev/null \
    && openssl x509 -req -sha256 -in "$TMP_TLS/csr" -CA "$(ca_cert)" -CAkey "$(ca_key)" -set_serial "0x$serial" \
         -days 825 -extfile "$TMP_TLS/conf" -extensions leaf -out "$TMP_TLS/crt" 2>/dev/null \
    && openssl verify -CAfile "$(ca_cert)" "$TMP_TLS/crt" >/dev/null 2>&1 \
    || die "openssl could not make the certificate of '$name'"
  # On stdin, so the key is never in ps
  hk apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata: {name: $EXPOSE_NAME-tls, namespace: $ns, labels: {app.kubernetes.io/managed-by: rank3k}}
type: kubernetes.io/tls
data:
  tls.crt: $(base64 <"$TMP_TLS/crt" | tr -d '\n')
  tls.key: $(base64 <"$TMP_TLS/key" | tr -d '\n')
EOF
  rm -f "$TMP_TLS/key"
  ok "certificate for *.$name.$EXPOSE_DOMAIN"
}

# ---- trust ------------------------------------------------------------------------
#
# Adds the CA to what this computer trusts: on WSL the Windows user and this Linux, on macOS
# the login keychain, on Linux the system store.

WIN_CERTUTIL=/mnt/c/Windows/System32/certutil.exe

# Where this Linux keeps extra CAs, and the command that reads them: "directory|command"
linux_ca_store() {
  local d
  for d in "/usr/local/share/ca-certificates|update-ca-certificates" \
           "/etc/pki/trust/anchors|update-ca-certificates" \
           "/etc/pki/ca-trust/source/anchors|update-ca-trust" \
           "/etc/ca-certificates/trust-source/anchors|update-ca-trust"; do
    if [[ -d "$LINUX_CA_ROOT${d%|*}" ]] && command -v "${d#*|}" >/dev/null; then echo "$LINUX_CA_ROOT$d"; return 0; fi
  done
  return 1
}
LINUX_CA_ROOT=""   # tests only

as_root() {
  if ((EUID == 0)); then "$@"; else need sudo; sudo "$@"; fi
}

trust_ca() {
  local os crt store partly=""
  os="$(platform)"; crt="$(ca_cert)"
  check_ca_domain
  if dry; then
    would "make this computer trust rank3k's CA for *.$EXPOSE_DOMAIN ($crt)"
    return 0
  fi
  ensure_ca
  log "Trusting rank3k's CA for names in $EXPOSE_DOMAIN on this computer"
  if [[ "$os" == wsl ]]; then
    echo "    Windows asks if you want to install the certificate: choose Yes."
    if (cd /mnt/c && "$WIN_CERTUTIL" -user -addstore Root "$(wslpath -w "$crt")") >/dev/null 2>&1; then ok "trusted by Windows (your user)"
    else warn "Windows did not accept the certificate"; partly=1; fi
  fi
  if [[ "$os" == macos ]]; then
    echo "    macOS asks for your password."
    if security add-trusted-cert -r trustRoot -p ssl -k "$HOME/Library/Keychains/login.keychain-db" "$crt"; then ok "trusted by macOS (your user)"
    else warn "macOS did not accept the certificate"; partly=1; fi
  elif store="$(linux_ca_store)"; then
    echo "    Adding it to the CAs of this Linux needs root (sudo)."
    if as_root install -m 0644 "$crt" "${store%|*}/" && as_root "${store#*|}" >/dev/null 2>&1; then ok "trusted by this Linux (curl and others)"
    else warn "could not add the certificate to ${store%|*}"; partly=1; fi
  else
    warn "do not know where this Linux keeps its CAs; add $crt by hand"; partly=1
  fi
  echo "    Restart your browser. On Linux, Firefox and Chrome have their own list: import $crt there."
  [[ -z "$partly" ]] || die "not everything on this computer trusts the certificate yet (see above); run '$0 trust' again, or import $crt by hand"
}

untrust_ca() {
  local os crt store sha partly="" f
  os="$(platform)"; crt="$(ca_cert)"
  if [[ ! -f "$crt" ]]; then
    f=""
    if [[ "$os" != macos ]] && store="$(linux_ca_store)"; then f="${store%|*}/$(basename "$crt")"; fi
    if [[ -n "$f" && -e "$f" ]]; then crt="$f"   # deleted here, but still trusted
    else
      [[ "$os" == linux ]] || warn "without $crt rank3k cannot see if this computer still trusts it; look for 'rank3k CA for $EXPOSE_DOMAIN' in $([[ "$os" == macos ]] && echo "Keychain Access" || echo "certmgr.msc, Trusted Root Certification Authorities") and delete it there"
      ok "no CA of rank3k for $EXPOSE_DOMAIN found"; return 0
    fi
  fi
  if dry; then would "stop trusting rank3k's CA for *.$EXPOSE_DOMAIN ($crt)"; return 0; fi
  need openssl
  sha="$(openssl x509 -in "$crt" -noout -fingerprint -sha1 | sed -e 's/.*=//' -e 's/://g')"
  [[ "$sha" =~ ^[0-9A-Fa-f]{40}$ ]] || die "cannot read $crt"
  log "Removing rank3k's CA for names in $EXPOSE_DOMAIN from what this computer trusts"
  if [[ "$os" == wsl ]]; then
    echo "    Windows asks if you want to delete the certificate: choose Yes."
    if (cd /mnt/c && "$WIN_CERTUTIL" -user -delstore Root "$sha") >/dev/null 2>&1; then ok "removed from Windows"
    else warn "not removed from Windows (or it was not there)"; partly=1; fi
  fi
  if [[ "$os" == macos ]]; then
    if security delete-certificate -Z "$sha" -t "$HOME/Library/Keychains/login.keychain-db"; then ok "removed from macOS"
    else warn "not removed from macOS (or it was not there)"; partly=1; fi
  elif store="$(linux_ca_store)"; then
    f="${store%|*}/$(basename "$crt")"
    if [[ ! -e "$f" ]]; then ok "this Linux did not trust it"
    elif as_root rm -f "$f" && as_root "${store#*|}" >/dev/null 2>&1; then ok "removed from this Linux"
    else warn "could not remove $f"; partly=1; fi
  fi
  echo "    The CA itself stays in $CA_DIR, so existing certificates keep working."
  [[ -z "$partly" ]] || die "not removed everywhere (see above)"
}

# ---- expose, continued --------------------------------------------------------------

# Hosts of the Ingress rules in cluster $1, one per line; "-" for a rule without a host
# and for a default backend, which match every host name.
ingress_hosts() {
  vk "$1" get ingress -A -o go-template='{{range .items}}{{range .spec.rules}}{{if .host}}{{.host}}{{else}}-{{end}}{{"\n"}}{{end}}{{if .spec.defaultBackend}}-{{"\n"}}{{end}}{{end}}' 2>/dev/null || true
}

# With RANCHER_HOST=rancher.lab.example and EXPOSE_DOMAIN=example, a cluster "lab" would get
# *.lab.example, Rancher included. $1 = name
refuse_rancher_name() {
  [[ "$RANCHER_HOST" != *".$1.$EXPOSE_DOMAIN" ]] \
    || die "the apps of '$1' would be at *.$1.$EXPOSE_DOMAIN, which includes $RANCHER_HOST; use another cluster name or EXPOSE_DOMAIN, or --no-expose"
}

# Warn about Ingresses of a shared-mode cluster whose host is outside *.<name>.<domain>:
# once copied to the host they could take over Rancher's or another cluster's host name.
# $1 = name, $2 = hosts (one per line, "-" for none; see ingress_hosts)
check_ingress_hosts() {
  local h
  while read -r h; do
    [[ -n "$h" && "$h" != *".$1.$EXPOSE_DOMAIN" ]] || continue
    if [[ "$h" == - ]]; then
      warn "an Ingress in '$1' has a rule without a host (or a default backend); it matches every host name on Rancher Desktop, Rancher's included"
    elif [[ "$h" == "$RANCHER_HOST" ]]; then
      warn "an Ingress in '$1' uses the Rancher host name $h; it can take over Rancher traffic"
    else
      warn "an Ingress in '$1' uses host $h, outside *.$1.$EXPOSE_DOMAIN; it can take over that host name on Rancher Desktop"
    fi
  done <<<"$2"
}

# The host's side of a virtual-mode cluster; $1 = name, $2 = http|https|both|redirect
expose_virtual() {
  local name="$1" choice="$2" ns webann tlsann labels='{app.kubernetes.io/managed-by: rank3k}'
  local mw="traefik.ingress.kubernetes.io/router.middlewares" ep="traefik.ingress.kubernetes.io/router.entrypoints"
  ns="$(vc_ns "$name")"
  webann="$ep: web"; tlsann="$ep: websecure"
  # A node pod that was just replaced (a restart, zone-up, or a deleted pod) is in the
  # Service as soon as its container runs, but only serves its ports once K3s and the
  # cluster's Traefik run on it, about 15 seconds later. Until then it refuses
  # connections, and Rancher Desktop's Traefik would answer 502. The retry makes
  # Traefik try another node pod instead.
  if [[ -n "$HOST_CRDS" ]]; then
    hk apply -f - >/dev/null <<EOT
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: ${EXPOSE_NAME}-retry
  namespace: ${ns}
  labels: ${labels}
spec:
  retry: {attempts: 3, initialInterval: 50ms}
EOT
    webann+=", $mw: ${ns}-${EXPOSE_NAME}-retry@kubernetescrd"
    tlsann+=", $mw: ${ns}-${EXPOSE_NAME}-retry@kubernetescrd"
  else
    warn "no Traefik Middleware CRD on the host: requests to a node pod that is still starting get a 502"
  fi
  [[ "$choice" != redirect ]] || webann="$ep: web, $mw: ${ns}-${EXPOSE_NAME}-redirect@kubernetescrd"
  # https goes to the cluster's Traefik as https too, so apps see the right scheme. Its own
  # certificate is not checked: the connection stays inside Rancher Desktop.
  if [[ "$choice" != http ]]; then
    hk apply -f - >/dev/null <<EOT
apiVersion: traefik.io/v1alpha1
kind: ServersTransport
metadata: {name: ${EXPOSE_NAME}-tls, namespace: ${ns}, labels: ${labels}}
spec: {insecureSkipVerify: true}
---
apiVersion: v1
kind: Service
metadata:
  name: ${EXPOSE_NAME}-tls
  namespace: ${ns}
  labels: ${labels}
  annotations: {traefik.ingress.kubernetes.io/service.serversscheme: https, traefik.ingress.kubernetes.io/service.serverstransport: ${ns}-${EXPOSE_NAME}-tls@kubernetescrd}
spec:
  selector: {cluster: "${name}", mode: virtual}
  ports:
  - {name: https, port: 443, targetPort: 443}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ${EXPOSE_NAME}-tls
  namespace: ${ns}
  labels: ${labels}
  annotations: {${tlsann}}
spec:
  tls:
  - secretName: ${EXPOSE_NAME}-tls
  rules:
  - host: "*.${name}.${EXPOSE_DOMAIN}"
    http:
      paths:
      - {path: /, pathType: Prefix, backend: {service: {name: ${EXPOSE_NAME}-tls, port: {number: 443}}}}
EOT
  else
    hk -n "$ns" delete ingress,service "$EXPOSE_NAME-tls" --ignore-not-found >/dev/null
  fi
  if [[ "$choice" == https ]]; then
    hk -n "$ns" delete ingress,service "$EXPOSE_NAME" --ignore-not-found >/dev/null
    return 0
  fi
  hk apply -f - >/dev/null <<EOT
apiVersion: v1
kind: Service
metadata:
  name: ${EXPOSE_NAME}
  namespace: ${ns}
  labels: ${labels}
spec:
  # The agent pods of the cluster and of its pools; the cluster's Traefik listens on
  # port 80 of each of them.
  selector: {cluster: "${name}", mode: virtual}
  ports:
  - {name: http, port: 80, targetPort: 80}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ${EXPOSE_NAME}
  namespace: ${ns}
  labels: ${labels}
  annotations: {${webann}}
spec:
  rules:
  - host: "*.${name}.${EXPOSE_DOMAIN}"
    http:
      paths:
      - {path: /, pathType: Prefix, backend: {service: {name: ${EXPOSE_NAME}, port: {number: 80}}}}
EOT
}

# The host's side of a shared-mode cluster: Rancher Desktop's Traefik serves the copied
# Ingresses on both ports, and picks the certificate by host name. So one route only loads the
# certificate, and one with a high priority closes or redirects the other port. An Ingress can
# ask for a higher one, so this does not stop a cluster's own admin. Neither has a
# backend (noop@internal). $1 = name, $2 = http|https|both|redirect
expose_shared() {
  local name="$1" choice="$2" ns hosts port=web extra="" mw=""
  ns="$(vc_ns "$name")"
  hosts="^.+[.]${name}[.]$(awk '{gsub(/[.]/, "[.]"); print}' <<<"$EXPOSE_DOMAIN")[.]?\$"   # Traefik also accepts a name with a dot at the end
  if [[ "$choice" != http ]]; then
    hk apply -f - >/dev/null <<EOT
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata: {name: ${EXPOSE_NAME}-tls, namespace: ${ns}, labels: {app.kubernetes.io/managed-by: rank3k}}
spec:
  entryPoints: [websecure]
  routes:
  - {kind: Rule, match: 'Host(\`rank3k-certificate.${name}.${EXPOSE_DOMAIN}\`)', services: [{kind: TraefikService, name: noop@internal}]}
  tls: {secretName: ${EXPOSE_NAME}-tls}
EOT
  elif [[ -n "$HOST_CRDS" ]]; then
    hk -n "$ns" delete ingressroutes.traefik.io "$EXPOSE_NAME-tls" --ignore-not-found >/dev/null
  fi
  case "$choice" in
    redirect) mw=$'\n'"    middlewares: [{name: $EXPOSE_NAME-redirect}]" ;;
    both)
      [[ -z "$HOST_CRDS" ]] || hk -n "$ns" delete ingressroutes.traefik.io "$EXPOSE_NAME-port" --ignore-not-found >/dev/null
      return 0 ;;
    http)     port=websecure; extra=$'\n''  tls: {}' ;;
  esac
  hk apply -f - >/dev/null <<EOT
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata: {name: ${EXPOSE_NAME}-port, namespace: ${ns}, labels: {app.kubernetes.io/managed-by: rank3k}}
spec:
  entryPoints: [${port}]
  routes:
  - kind: Rule
    match: 'HostRegexp(\`${hosts}\`)'
    priority: 1000000
    services: [{kind: TraefikService, name: noop@internal}]${mw}${extra}
EOT
}

# $2 = mode (optional; read from the cluster when empty), $3 = http|https|both|redirect
# (optional; see expose_choice)
expose_cluster() {
  local name="$1" ns mode="${2:-}" choice hosts
  refuse_rancher_name "$name"
  ns="$(vc_ns "$name")"
  [[ -n "$mode" ]] || mode="$(cluster_mode "$name")"
  choice="$(expose_choice "$name" "${3:-}")"
  if dry; then
    if [[ "$mode" == virtual ]]; then
      would "add routes $EXPOSE_NAME in $ns for *.$name.$EXPOSE_DOMAIN ($choice)"
    else
      would "turn on Ingress sync to the host for '$name' ($choice)"
    fi
    [[ "$choice" == http ]] || would "make a certificate for *.$name.$EXPOSE_DOMAIN, unless there is a valid one"
    return 0
  fi
  log "Exposing the Ingresses of '$name' as *.$name.$EXPOSE_DOMAIN ($choice)"
  HOST_CRDS=""
  ! hk get crd middlewares.traefik.io serverstransports.traefik.io ingressroutes.traefik.io >/dev/null 2>&1 || HOST_CRDS=1
  if [[ -z "$HOST_CRDS" && ( "$choice" != http || "$mode" != virtual ) ]]; then
    die "Traefik's CRDs are not on the host; '$choice' needs them. Turn on Traefik in Rancher Desktop"
  fi
  [[ "$choice" == http ]] || ensure_cert "$name"
  if [[ "$choice" == redirect ]]; then
    # Not permanent: browsers would remember it after a change to http
    hk apply -f - >/dev/null <<EOT
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata: {name: ${EXPOSE_NAME}-redirect, namespace: ${ns}, labels: {app.kubernetes.io/managed-by: rank3k}}
spec:
  redirectScheme: {scheme: https, permanent: false}
EOT
  fi
  if [[ "$mode" == virtual ]]; then
    expose_virtual "$name" "$choice"
  else
    # First the routes, so that a port that must be closed never serves the Ingresses
    expose_shared "$name" "$choice"
    hk -n "$ns" patch clusters.k3k.io "$name" --type merge \
      -p '{"spec":{"sync":{"ingresses":{"enabled":true}}}}' >/dev/null
    hosts="$(ingress_hosts "$name")"
    if [[ -n "$hosts" ]]; then
      # k3k copies an Ingress when it changes; touch the existing ones so they are copied
      # too, once k3k has seen the new sync setting.
      sleep 3
      vk "$name" annotate ingress --all -A "rank3k.io/exposed-at=$(date +%s)" --overwrite >/dev/null 2>&1 || true
      check_ingress_hosts "$name" "$hosts"
    fi
  fi
  # Without https nothing renews the certificate, and doctor would keep reporting it
  [[ "$choice" != http ]] || hk -n "$ns" delete secret "$EXPOSE_NAME-tls" --ignore-not-found >/dev/null
  hk -n "$ns" annotate clusters.k3k.io "$name" "$EXPOSE_ANNOTATION=$choice" --overwrite >/dev/null
  ok "'$name' exposed"
  expose_hint "$name" "$choice"
}
HOST_CRDS=""   # set when Traefik's CRDs are on the host

# Turning sync off leaves the copies on the host in place, and k3k may put one back that is
# deleted before it noticed the change. So delete them until they stay away. The route that
# closes a port must still be there, so call this before removing it.
remove_ingress_copies() {
  local name="$1" ns i out quiet=0
  ns="$(vc_ns "$name")"
  for ((i = 0; i < 20; i++)); do
    out="$(hk -n "$ns" get ingress -l "k3k.io/clusterName=$name" -o name)" || die "cannot read the Ingresses in $ns"
    if [[ -n "$out" ]]; then
      quiet=0
      hk -n "$ns" delete ingress -l "k3k.io/clusterName=$name" --ignore-not-found >/dev/null
    else
      quiet=$((quiet + 1))
      ((quiet < 3)) || return 0
    fi
    sleep 2
  done
  die "k3k keeps copying the Ingresses of '$name' to the host, so its apps are still reachable; run '$0 unexpose $name' again"
}

unexpose_cluster() {
  local name="$1" ns mode x
  ns="$(vc_ns "$name")"; mode="$(cluster_mode "$name")"
  if dry; then would "remove the exposure of '$name'"; return 0; fi
  log "Removing the exposure of '$name'"
  if [[ "$mode" == virtual ]]; then
    hk -n "$ns" delete ingress,service "$EXPOSE_NAME" "$EXPOSE_NAME-tls" --ignore-not-found >/dev/null
  else
    hk -n "$ns" patch clusters.k3k.io "$name" --type merge \
      -p '{"spec":{"sync":{"ingresses":{"enabled":false}}}}' >/dev/null
    remove_ingress_copies "$name"
  fi
  for x in "ingressroutes.traefik.io $EXPOSE_NAME-tls" "ingressroutes.traefik.io $EXPOSE_NAME-port" \
           "serverstransports.traefik.io $EXPOSE_NAME-tls" "middlewares.traefik.io $EXPOSE_NAME-retry" \
           "middlewares.traefik.io $EXPOSE_NAME-redirect"; do
    hk -n "$ns" delete "${x% *}" "${x#* }" --ignore-not-found >/dev/null 2>&1 || true
  done
  hk -n "$ns" delete secret "$EXPOSE_NAME-tls" --ignore-not-found >/dev/null
  hk -n "$ns" annotate clusters.k3k.io "$name" "$EXPOSE_ANNOTATION-" >/dev/null 2>&1 || true
  ok "'$name' no longer exposed"
}

# ---- delete -------------------------------------------------------------------

delete_cluster() {
  local name="$1" ns k3k=0 left=0 rancher x others problems=0 later=""
  ns="$(vc_ns "$name")"
  # Only NotFound means "not there"; after any other error, nothing is deleted.
  if x="$(hk -n "$ns" get clusters.k3k.io "$name" -o name 2>&1)"; then k3k=1
  elif [[ "$x" != *NotFound* && "$x" != *"doesn't have a resource type"* ]]; then
    die "cannot check whether k3k cluster '$name' exists; nothing was deleted: $x"
  fi
  # A namespace without a k3k cluster is not ours (e.g. k3k-system for 'system'), unless
  # an interrupted create left it.
  if ((k3k == 0)); then
    if x="$(hk get ns "$ns" -o name 2>&1)"; then
      refuse_terminating "$name"
      if only_registries "$name"; then left=1; else
        die "namespace $ns has no k3k cluster '$name'; rank3k leaves it alone"
      fi
    elif [[ "$x" != *NotFound* ]]; then die "cannot check namespace $ns; nothing was deleted: $x"; fi
  fi
  # The namespace is deleted as a whole: refuse when another k3k cluster lives in it.
  if ((k3k)); then
    others="$(hk -n "$ns" get clusters.k3k.io -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')" \
      || die "cannot list the k3k clusters in $ns; nothing was deleted"
    others="$(grep -vxF "$name" <<<"$others" || true)"
    [[ -z "$others" ]] || die "namespace $ns also holds k3k cluster(s) $(tr '\n' ' ' <<<"$others"); delete those first"
  fi
  rancher="$(rancher_cluster_state "$name")"
  [[ "$rancher" != error ]] || die "cannot read the Rancher cluster '$name' in $FLEET_NS; check that Rancher is running"
  local -a plan=()
  case "$rancher" in ours) plan+=("the Rancher cluster '$name' ($FLEET_NS)") ;; esac
  ((k3k == 0)) || plan+=("the k3k cluster '$name', its pools and everything running in it"
                        "namespace $ns on the host")
  ((left == 0)) || plan+=("namespace $ns on the host, left by an interrupted create")
  [[ ! -f "$(vc_kubeconfig "$name")" ]] || plan+=("$(vc_kubeconfig "$name")")
  ! is_merged "$name" || plan+=("context $(merged_name "$name") in ~/.kube/config")
  [[ "$rancher" != foreign ]] || warn "Rancher has a cluster '$name' that rank3k did not create; it is left alone"
  if ((${#plan[@]} == 0)); then ok "nothing to delete for '$name'"; return 0; fi
  if dry; then
    for x in "${plan[@]}"; do would "delete $x"; done
    return 0
  fi
  confirm "$name" "${plan[@]}"
  case "$rancher" in
    ours)
      log "Removing '$name' from Rancher"
      # Rancher first cleans up inside the cluster. When it cannot reach it, it gives up after
      # a few minutes; there is nothing to wait for.
      if is_stopped "$name" || ! rancher_connected "$name"; then
        hk -n "$FLEET_NS" delete clusters.provisioning.cattle.io "$name" --wait=false; later=1
      else
        hk -n "$FLEET_NS" delete clusters.provisioning.cattle.io "$name" --wait=true --timeout=180s \
          || { warn "Rancher cluster '$name' not fully removed yet"; problems=1; }
      fi ;;
    deleting) echo "    Rancher is already removing its cluster '$name'" ;;
  esac
  if ((k3k)); then
    log "Deleting k3k cluster '$name'"
    kk cluster delete "$name" || warn "k3kcli delete failed or cluster already gone"
    if hk get ns "$ns" >/dev/null 2>&1; then
      echo "    namespace $ns still present; deleting it"
      hk delete ns "$ns" --wait=true --timeout=180s || { warn "namespace $ns not fully removed yet"; problems=1; }
    fi
  elif ((left)); then
    hk delete ns "$ns" --wait=true --timeout=180s || { warn "namespace $ns not fully removed yet"; problems=1; }
  else
    echo "    no k3k cluster '$name'"
  fi
  rm -f "$(vc_kubeconfig "$name")"
  ! is_merged "$name" || unmerge_cluster "$name"
  if ((problems)); then
    warn "'$name' is partly removed; run '$0 delete $name' again in a few minutes"
  else
    x="$(printf '%s; ' "${plan[@]}")"
    ok "removed: ${x%; }"
    [[ -z "$later" ]] || echo "    note: Rancher cannot reach '$name', so its entry there disappears by itself in about 5 minutes; until then the name cannot be imported again"
  fi
}

# ---- merge into ~/.kube/config ----------------------------------------------------
#
# k3kcli names the cluster, user and context in every kubeconfig "default", so the files
# cannot simply be listed in KUBECONFIG. merge copies a cluster into ~/.kube/config as
# k3k-<name> (context, cluster and user), so tools that only read ~/.kube/config see it and
# 'kubectl config use-context k3k-<name>' works. The current context is left alone.

kcfg()        { kubectl --kubeconfig "$MAIN_KUBECONFIG" config "$@"; }
merged_name() { echo "k3k-$1"; }

# Names in ~/.kube/config; $1 = clusters, users or contexts
kcfg_names() {
  kcfg view -o jsonpath="{range .$1[*]}{.name}{\"\\n\"}{end}" 2>/dev/null || true
}

# rank3k merged it: a context k3k-<name> with cluster and user k3k-<name>
is_merged() {
  local m
  m="$(merged_name "$1")"
  [[ "$(kcfg view -o jsonpath="{.contexts[?(@.name==\"$m\")].context.cluster}/{.contexts[?(@.name==\"$m\")].context.user}" 2>/dev/null)" == "$m/$m" ]]
}

# Server of the merged cluster, empty when not merged
merged_server() {
  kcfg view -o jsonpath="{.clusters[?(@.name==\"$(merged_name "$1")\")].cluster.server}" 2>/dev/null || true
}

KCFG_BACKUP=""
# One copy per run, before the first change; follows a symlinked ~/.kube/config. It holds
# credentials, so it only lives while the run does (see drop_kubeconfig_backup). A backup
# that an earlier failed run kept is never overwritten: this run then uses another name.
backup_main_kubeconfig() {
  [[ -z "$KCFG_BACKUP" && -f "$MAIN_KUBECONFIG" ]] || return 0
  KCFG_BACKUP="$MAIN_KUBECONFIG.rank3k.bak"
  [[ ! -e "$KCFG_BACKUP" ]] || KCFG_BACKUP="$MAIN_KUBECONFIG.rank3k.$(date +%Y%m%d-%H%M%S).$$.bak"
  ( umask 077; cp "$MAIN_KUBECONFIG" "$KCFG_BACKUP" ) || die "cannot back up $MAIN_KUBECONFIG"
}

# At exit: remove the backup when the run succeeded and ~/.kube/config still reads fine;
# otherwise keep it and say where it is. $1 = exit status
drop_kubeconfig_backup() {
  [[ -n "$KCFG_BACKUP" && -f "$KCFG_BACKUP" ]] || return 0
  if (($1 == 0)) && kcfg view >/dev/null 2>&1; then
    rm -f "$KCFG_BACKUP"
  else
    printf '\033[1;33m    %s\033[0m\n' "kept $KCFG_BACKUP, the kubeconfig from before this run; it holds credentials, remove it once $MAIN_KUBECONFIG is fine" >&2
  fi
}

# On WSL, Rancher Desktop links ~/.kube/config to the Windows profile; say so before
# admin credentials are written there.
kubeconfig_location_note() {
  local target
  target="$(readlink "$MAIN_KUBECONFIG" 2>/dev/null || true)"
  [[ "$target" == /mnt/* ]] || return 0
  echo "    note: ~/.kube/config links to $target, so these admin credentials are readable by Windows programs running as you"
}

merge_cluster() {
  local name="$1" f m t server ca cert key
  f="$(vc_kubeconfig "$name")"
  m="$(merged_name "$name")"
  [[ -f "$f" ]] || die "kubeconfig not found: $f"
  # An entry with this name that rank3k did not write is never overwritten. (A cluster or
  # user without the context can also be left over from an interrupted merge, which writes
  # the context last; the message says how to remove it.)
  if ! is_merged "$name"; then
    for t in clusters users contexts; do
      ! grep -qxF "$m" <<<"$(kcfg_names "$t")" \
        || die "a ${t%s} '$m' that rank3k did not add is already in ~/.kube/config; rename or remove it first (left over from an interrupted merge: kubectl config delete-${t%s} $m)"
    done
  fi
  if dry; then would "add context $m to ~/.kube/config (server $(kubectl --kubeconfig "$f" config view --minify -o jsonpath='{.clusters[0].cluster.server}'))"; return 0; fi
  # Read the current context of the k3k kubeconfig, whatever its names are.
  t='{.clusters[0].cluster.server}|{.clusters[0].cluster.certificate-authority-data}|{.users[0].user.client-certificate-data}|{.users[0].user.client-key-data}'
  # Process substitution, not a here-string: bash before 5.1 writes those to a temp file.
  IFS='|' read -r server ca cert key < <(kubectl --kubeconfig "$f" config view --raw --minify -o jsonpath="$t"; echo)
  [[ -n "$server" && -n "$ca" && -n "$cert" && -n "$key" ]] \
    || die "$f has no server, CA or client certificate; regenerate it: k3kcli kubeconfig generate -n $(vc_ns "$name") --out '$f' $name"
  backup_main_kubeconfig
  kubeconfig_location_note
  # Certificates go through process substitution: no temporary files, nothing in ps.
  kcfg set-cluster "$m" --server="$server" --embed-certs \
    --certificate-authority=<(printf '%s' "$ca" | base64 --decode) >/dev/null
  kcfg set-credentials "$m" --embed-certs \
    --client-certificate=<(printf '%s' "$cert" | base64 --decode) \
    --client-key=<(printf '%s' "$key" | base64 --decode) >/dev/null
  kcfg set-context "$m" --cluster="$m" --user="$m" >/dev/null
  ok "context $m in ~/.kube/config: kubectl config use-context $m"
}

unmerge_cluster() {
  local m
  m="$(merged_name "$1")"
  if ! is_merged "$1"; then echo "    no context $m from rank3k in ~/.kube/config"; return 0; fi
  if dry; then would "remove context, cluster and user $m from ~/.kube/config"; return 0; fi
  backup_main_kubeconfig
  # Do not leave the current context pointing at nothing.
  if [[ "$(kcfg current-context 2>/dev/null || true)" == "$m" ]]; then
    if kcfg use-context "$HOST_CONTEXT" >/dev/null 2>&1; then
      echo "    $m was the current context; switched to $HOST_CONTEXT"
    else
      kcfg unset current-context >/dev/null
      echo "    $m was the current context; no current context is set now"
    fi
  fi
  # The context goes last: is_merged looks at it, so a run that fails halfway can be rerun.
  ! grep -qxF "$m" <<<"$(kcfg_names users)"    || kcfg delete-user "$m" >/dev/null
  ! grep -qxF "$m" <<<"$(kcfg_names clusters)" || kcfg delete-cluster "$m" >/dev/null
  kcfg delete-context "$m" >/dev/null
  ok "removed context $m from ~/.kube/config"
}

# Every k3k cluster that rank3k has a kubeconfig for
merge_all() { for_each_cluster merge "no k3k clusters to merge"; }

# Every context rank3k merged, also those whose cluster is gone (e.g. after a reset)
unmerge_all() {
  local m n=0
  while read -r m; do
    [[ "$m" == k3k-* ]] && is_merged "${m#k3k-}" || continue
    unmerge_cluster "${m#k3k-}"; n=$((n + 1))
  done <<<"$(kcfg_names contexts)"
  ((n)) || ok "no merged k3k contexts in ~/.kube/config"
}

# ---- status -------------------------------------------------------------------
#
# A read-only overview of every k3k cluster: its k3k phase, whether its API answers, its
# nodes and zones, and whether it is imported into Rancher, exposed and merged. The host is
# read with a few list calls in total; each cluster's own API with one call that gives up
# after STATUS_TIMEOUT seconds, so a cluster that does not answer cannot stall the list.

# Fields status reads from each k3k Cluster, after its name (see k3k_clusters)
ST_CLUSTERS=""; ST_POOLS=""; ST_TEMPLATES=""; ST_STOPPED=""; ST_EXPOSED=""; ST_RANCHER=""; ST_MGMT=""; ST_CONTEXTS=""; ST_HAS_RANCHER=0
ST_ROW=""; ST_API=""; ST_RANCHER_ID=""; ST_RANCHER_STATE=""; ST_EXPOSED_ROW=""; ST_MERGED_ROW=""
ST_HINTS=()
ST_DETAIL=0   # 1 in 'status <name>', which shows the details itself
ST_FIELDS='{.spec.mode}{"|"}{.metadata.annotations.rank3k\.io/zone-down}{"|"}{.status.phase}{"|"}{.spec.sync.ingresses.enabled}{"|"}{.spec.agents}{"|"}{.spec.servers}{"|"}{.spec.agentArgs}'

# Read the host once: clusters, pools, expose Ingresses, Rancher clusters, merged contexts
status_load() {
  local ns tpl
  ST_CLUSTERS="$(k3k_clusters "$ST_FIELDS" 2>/dev/null)" \
    || die "cannot list the k3k clusters; is the k3k controller installed? (run '$0 doctor')"
  ST_STOPPED="$(hk get clusters.k3k.io -l "$STOPPED_LABEL" -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}' 2>/dev/null || true)"
  # "namespace|pool|replicas|agents before zone-down|options|checksum of the agents'
  # template|agents before stop"
  ST_POOLS="$(hk get statefulset -A -l "$POOL_LABEL" -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.labels.rank3k\.io/pool}{"|"}{.spec.replicas}{"|"}{.metadata.annotations.rank3k\.io/zone-down}{"|"}{.metadata.annotations.rank3k\.io/pool-options}{"|"}{.metadata.annotations.rank3k\.io/agent-template}{"|"}{.metadata.annotations.rank3k\.io/stopped}{"\n"}{end}' 2>/dev/null || true)"
  # "namespace|checksum" of each cluster's current agent template
  ST_TEMPLATES="$(hk get statefulset -A -l type=agent,mode=virtual -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.spec.template}{"\n"}{end}' 2>/dev/null \
    | while IFS='|' read -r ns tpl; do echo "$ns|$(template_sum "$tpl")"; done || true)"
  # Namespaces that hold an expose Ingress of a virtual-mode cluster
  ST_EXPOSED="$(hk get ingress -A -l app.kubernetes.io/managed-by=rank3k -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}' 2>/dev/null || true)"
  ST_HAS_RANCHER=0; ST_RANCHER=""; ST_MGMT=""
  if rancher_installed; then
    ST_HAS_RANCHER=1
    # "name|rank3k label|management id" and "management id|Ready status"
    ST_RANCHER="$(hk -n "$FLEET_NS" get clusters.provisioning.cattle.io -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.labels.rank3k\.io/k3k-cluster}{"|"}{.status.clusterName}{"\n"}{end}' 2>/dev/null || true)"
    ST_MGMT="$(hk get clusters.management.cattle.io -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null || true)"
  fi
  # "context|cluster|user" in ~/.kube/config (see is_merged)
  ST_CONTEXTS="$(kcfg view -o jsonpath='{range .contexts[*]}{.name}{"|"}{.context.cluster}{"|"}{.context.user}{"\n"}{end}' 2>/dev/null || true)"
}

# "zone|agents|down" lines (down: anything when the zone is down) to
# "zone-a(2),zone-b(1,DOWN)" in the order the zones first appear, or "-" without zones
zone_summary() {
  awk -F'|' '
    $1 != "" { if (!($1 in n)) { order[++k] = $1; n[$1] = 0 } n[$1] += $2; if ($3 != "") d[$1] = 1 }
    END {
      s = ""
      for (i = 1; i <= k; i++) { z = order[i]; s = s (i > 1 ? "," : "") z "(" n[z] ((z in d) ? ",DOWN" : "") ")" }
      print (s == "" ? "-" : s)
    }'
}

# Tab-separated rows (the first is the header) as aligned columns
status_table() {
  awk -F'\t' '
    { for (i = 1; i <= NF; i++) { cell[NR, i] = $i; if (length($i) > w[i]) w[i] = length($i) } if (NF > nf) nf = NF }
    END {
      for (r = 1; r <= NR; r++) {
        line = "    "
        for (i = 1; i <= nf; i++) line = line sprintf(i < nf ? "%-" w[i] "s  " : "%s", cell[r, i])
        print line
      }
    }'
}

# Work out one cluster's columns from the tables of status_load, and the hints for what
# needs attention. $1 = a line of ST_CLUSTERS. Sets ST_ROW (tab separated), ST_API,
# ST_RANCHER_ID and ST_RANCHER_STATE, and appends to ST_HINTS.
status_cluster_row() {
  local c mode down phase sync agents servers args zone ns out nodes notready=0 any_down=""
  local pool replicas pdown opts rn label id exposed=no merged=no zones see sum want outdated="" size stopped=""
  IFS='|' read -r c mode down phase sync agents servers args <<<"$1"
  ns="$(vc_ns "$c")"; zone="$(zone_from_args "$args")"
  ! grep -qxF "$ns" <<<"$ST_STOPPED" || { stopped=1; phase=Stopped; }
  # Zones: the cluster's own agents, then its pools; a down zone counts the agents it had.
  zones="$(
    [[ "$mode" != virtual ]] || echo "$zone|${down:-${agents:-0}}|$down"
    while IFS='|' read -r rn pool replicas pdown opts _ size; do
      [[ "$rn" == "$ns" ]] || continue
      echo "$(opts_zone "$opts")|${pdown:-${size:-${replicas:-0}}}|$pdown"
    done <<<"$ST_POOLS"
  )"
  # Clusters with a zone down have NotReady nodes on purpose.
  [[ -z "$down" ]] && ! awk -F'|' -v ns="$ns" '$1 == ns && $4 != "" {f = 1} END {exit !f}' <<<"$ST_POOLS" || any_down=1
  zones="$(zone_summary <<<"$zones")"
  want="$(awk -F'|' -v ns="$ns" '$1 == ns {print $2; exit}' <<<"$ST_TEMPLATES")"
  while IFS='|' read -r rn pool _ _ _ sum _; do
    [[ "$rn" != "$ns" || -z "$sum" || -z "$want" || "$sum" == "$want" ]] || outdated+="${outdated:+, }$pool"
  done <<<"$ST_POOLS"
  [[ -z "$outdated" ]] \
    || ST_HINTS+=("k3k changed the agents of '$c' (an upgrade?), but not its pools: $outdated; run '$0 refresh-pools $c' (it replaces their pods; local-path data on them is lost, except with --storage node or shared)")
  # API and nodes in one call
  if [[ -n "$stopped" ]]; then
    ST_API=-; nodes=-
    ST_HINTS+=("'$c' is stopped; start it with '$0 start $c'")
  elif [[ ! -f "$(vc_kubeconfig "$c")" ]]; then
    ST_API=no-kubeconfig; nodes="?"
    # k3kcli writes the kubeconfig as soon as the cluster is ready.
    if [[ "$phase" == Pending || "$phase" == Provisioning ]]; then ST_HINTS+=("'$c' is still being created (k3k phase $phase)")
    else ST_HINTS+=("'$c' has no kubeconfig at $(vc_kubeconfig "$c"); write a new one: k3kcli kubeconfig generate -n $ns --out '$(vc_kubeconfig "$c")' $c"); fi
  elif out="$(vk "$c" --request-timeout="${STATUS_TIMEOUT}s" get nodes -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' 2>/dev/null)"; then
    ST_API=up
    nodes="$(awk 'NF {t++} $1 == "True" {r++} END {print r + 0 "/" t + 0}' <<<"$out")"
    notready=$(( ${nodes#*/} - ${nodes%/*} ))
    if ((notready)) && [[ -z "$any_down" ]]; then
      if [[ "$mode" == virtual ]]; then
        see=""; ((ST_DETAIL)) || see="; see which nodes with '$0 status $c'"
        ST_HINTS+=("'$c' has $notready NotReady node(s), usually still coming back after a Rancher Desktop restart; if that does not change, run '$0 recover $c'$see")
      else
        ST_HINTS+=("'$c' has $notready NotReady node(s); check: kubectl --context $HOST_CONTEXT -n $ns get pods")
      fi
    fi
  else
    ST_API=down; nodes="?"
    if [[ "$servers" =~ $NUM_RE ]] && ((servers > 1)); then
      ST_HINTS+=("the API of '$c' does not answer; with $servers servers it does not come back by itself after a Rancher Desktop restart: run '$0 recover $c'")
    elif [[ "$mode" == virtual ]]; then
      ST_HINTS+=("the API of '$c' does not answer; after a Rancher Desktop restart run '$0 recover $c', otherwise check: kubectl --context $HOST_CONTEXT -n $ns get pods")
    else
      ST_HINTS+=("the API of '$c' does not answer; after a Rancher Desktop restart that takes a few minutes, otherwise check: kubectl --context $HOST_CONTEXT -n $ns get pods")
    fi
  fi
  [[ "$phase" != Failed ]] || ST_HINTS+=("k3k reports '$c' as Failed; see: kubectl --context $HOST_CONTEXT -n $ns describe clusters.k3k.io $c")
  # Rancher
  ST_RANCHER_ID=""
  if ((ST_HAS_RANCHER == 0)); then
    ST_RANCHER_STATE=-
  elif ! IFS='|' read -r rn label id < <(awk -F'|' -v c="$c" '$1 == c' <<<"$ST_RANCHER"); then
    ST_RANCHER_STATE=no
  elif [[ "$label" != "$c" ]]; then
    ST_RANCHER_STATE=foreign
    ST_HINTS+=("Rancher has a cluster '$c' that rank3k did not create; $(adopt_hint "$c")")
  elif [[ -z "$id" ]]; then
    ST_RANCHER_STATE=pending
    ST_HINTS+=("the import of '$c' into Rancher has not finished; if it stays like this, run '$0 import $c'")
  else
    ST_RANCHER_ID="$id"
    if [[ -n "$stopped" ]]; then
      # Rancher itself only notices after a few minutes.
      ST_RANCHER_STATE=offline
    elif [[ "$(awk -F'|' -v i="$id" '$1 == i {print $2}' <<<"$ST_MGMT")" == True ]]; then
      ST_RANCHER_STATE=ready
    else
      ST_RANCHER_STATE=not-ready
      if [[ "$ST_API" == up ]]; then
        see="after a Rancher Desktop restart that can take 10 minutes"
        [[ "$mode" != virtual ]] || see+="; if it stays like this, run '$0 recover $c'"
        ST_HINTS+=("Rancher's agent in '$c' is not connected; $see, or test the path with '$0 networktest $c'")
      fi
    fi
  fi
  # Exposed: virtual mode has rank3k's Ingress in the namespace, shared mode syncs Ingresses.
  if [[ "$mode" == virtual ]]; then
    ! grep -qxF "$ns" <<<"$ST_EXPOSED" || exposed=yes
  else
    [[ "$sync" != true ]] || exposed=yes
  fi
  ! grep -qxF "k3k-$c|k3k-$c|k3k-$c" <<<"$ST_CONTEXTS" || merged=yes
  ST_ROW="$(printf '%s\t' "$c" "${mode:--}" "${phase:--}" "$ST_API" "$nodes" "$zones" "$ST_RANCHER_STATE" "$exposed")$merged"
  ST_EXPOSED_ROW="$exposed"; ST_MERGED_ROW="$merged"
}

status_header() {
  local node ver
  log "Overview (host context $HOST_CONTEXT)"
  node="$(hk get nodes --no-headers 2>/dev/null | awk '{print $1 " " $2 " " $5; exit}' || true)"
  echo "    host:     ${node:-?}"
  ver="$(controller_version)"
  if [[ -n "$ver" ]] || controller_installed; then echo "    k3k:      ${ver:-installed}"
  else echo "    k3k:      not installed (run '$0 install-k3k')"; fi
  if ((ST_HAS_RANCHER)); then
    ver="$(hk -n cattle-system get deploy rancher -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)"
    ver="${ver##*:}"
    echo "    Rancher:  ${ver:-installed} at https://$RANCHER_HOST"
  else
    echo "    Rancher:  not installed (optional)"
  fi
}

# Print the table for the given ST_CLUSTERS lines, then the hints
status_print() {
  local line rows h
  ST_HINTS=()
  rows="$(printf 'CLUSTER\tMODE\tSTATE\tAPI\tNODES\tZONES\tRANCHER\tEXPOSED\tMERGED')"
  while read -r line; do
    [[ -n "$line" ]] || continue
    status_cluster_row "$line"
    rows+=$'\n'"$ST_ROW"
  done <<<"$1"
  echo
  status_table <<<"$rows"
  if ((${#ST_HINTS[@]})); then
    echo
    for h in "${ST_HINTS[@]}"; do warn "$h"; done
  fi
  return 0
}

status_all() {
  status_load
  status_header
  if [[ -z "$ST_CLUSTERS" ]]; then
    echo; echo "    no k3k clusters yet; create one with: $0 create <name>"
    return 0
  fi
  status_print "$ST_CLUSTERS"
}

# The overview row of one cluster, then where to find it, and its pools and nodes
status_cluster() {
  local name="$1" line k3s
  status_load
  line="$(awk -F'|' -v c="$name" '$1 == c' <<<"$ST_CLUSTERS")"
  [[ -n "$line" ]] || die "no k3k cluster '$name' in namespace $(vc_ns "$name")"
  ST_DETAIL=1
  status_header
  status_print "$line"
  log "Where to find '$name'"
  k3s="$(cluster_k3s_tag "$name")"
  echo "    K3s:        ${k3s:-?}"
  ! has_shared_storage "$name" || echo "    storage:    shared (one volume for all agents)"
  if [[ -f "$(vc_kubeconfig "$name")" ]]; then echo "    kubeconfig: $(vc_kubeconfig "$name")"
  else echo "    kubeconfig: missing ($(vc_kubeconfig "$name"))"; fi
  if [[ "$ST_MERGED_ROW" == yes ]]; then echo "    context:    $(merged_name "$name") in ~/.kube/config"
  else echo "    context:    not merged (run '$0 merge $name')"; fi
  case "$ST_RANCHER_STATE" in
    -)  ;;
    no) echo "    Rancher:    not imported (run '$0 import $name')" ;;
    *)  echo "    Rancher:    ${ST_RANCHER_ID:+https://$RANCHER_HOST/dashboard/c/$ST_RANCHER_ID/explorer }($ST_RANCHER_STATE)" ;;
  esac
  if [[ "$ST_EXPOSED_ROW" == yes ]]; then
    case "$(cluster_field "$name" '{.metadata.annotations.rank3k\.io/expose}')" in
      https)    echo "    apps:       https://<app>.$name.$EXPOSE_DOMAIN" ;;
      both)     echo "    apps:       http://<app>.$name.$EXPOSE_DOMAIN and https://" ;;
      redirect) echo "    apps:       https://<app>.$name.$EXPOSE_DOMAIN (http:// goes there)" ;;
      http)     echo "    apps:       http://<app>.$name.$EXPOSE_DOMAIN" ;;
      *)        echo "    apps:       http://<app>.$name.$EXPOSE_DOMAIN (run '$0 expose $name' for https)" ;;
    esac
  else echo "    apps:       not exposed (run '$0 expose $name')"; fi
  if [[ "$ST_API" != up ]]; then
    if [[ "$ST_API" == - ]]; then echo "    pools and nodes: not available while the cluster is stopped"
    else echo "    pools and nodes: not available while the API is $ST_API"; fi
    return 0
  fi
  load_cluster "$name"
  if [[ "$CL_MODE" == virtual ]]; then
    list_pools "$name"
  else
    log "Nodes in '$name'"
    vk "$name" --request-timeout="${STATUS_TIMEOUT}s" get nodes | clean
  fi
}

# ---- Helm installs (shared) -----------------------------------------------------
#
# Rerunning install-rancher or install-k3k is safe:
#   no version             keep what is installed (and say when a newer one exists)
#   "latest" or vX.Y.Z     upgrade when newer, nothing when equal, refuse a downgrade
#   installed by other means (no Helm release from this script)  reuse, never touch

helm_release_exists() { helm --kube-context "$HOST_CONTEXT" -n "$2" status "$1" >/dev/null 2>&1; }

# Upgrades keep earlier values. Newer Helm also picks up new chart defaults.
REUSE_FLAG=""
reuse_values_flag() {
  local help
  if [[ -z "$REUSE_FLAG" ]]; then
    help="$(helm upgrade --help 2>/dev/null || true)"
    if grep -q -- '--reset-then-reuse-values' <<<"$help"; then REUSE_FLAG=--reset-then-reuse-values
    else REUSE_FLAG=--reuse-values; fi
  fi
  echo "$REUSE_FLAG"
}

# Latest chart version in a Helm repo, without adding the repo. Empty when offline.
# $3 = the requested version: no lookup (about a second) when a version is pinned.
chart_latest() {
  [[ -z "${3:-}" || "${3:-}" == latest ]] || return 0
  helm show chart "$2" --repo "$1" 2>/dev/null | awk '/^version:/ {print $2; exit}' || true
}

# Compare two versions ("v" optional). Prints -1, 0 or 1.
# A pre-release (1.2.0-rc1) sorts before its release (1.2.0).
ver_cmp() {
  local a="${1#v}" b="${2#v}" ap="" bp="" i x y
  local -a xa xb
  [[ "$a" != *-* ]] || ap="${a#*-}"
  [[ "$b" != *-* ]] || bp="${b#*-}"
  IFS=. read -r -a xa <<<"${a%%-*}"
  IFS=. read -r -a xb <<<"${b%%-*}"
  for i in 0 1 2; do
    x="${xa[i]:-0}"; x="${x//[^0-9]/}"; x="${x:-0}"
    y="${xb[i]:-0}"; y="${y//[^0-9]/}"; y="${y:-0}"
    if ((10#$x > 10#$y)); then echo 1; return 0; fi
    if ((10#$x < 10#$y)); then echo -1; return 0; fi
  done
  if [[ "$ap" == "$bp" ]]; then echo 0
  elif [[ -z "$ap" ]]; then echo 1
  elif [[ -z "$bp" ]]; then echo -1
  else
    # rc9 < rc10: same text part, compare the number after it numerically
    x="${ap%%[0-9]*}"; y="${bp%%[0-9]*}"
    if [[ "$x" == "$y" && "${ap#"$x"}" =~ ^[0-9]+$ && "${bp#"$y"}" =~ ^[0-9]+$ ]]; then
      if ((10#${ap#"$x"} > 10#${bp#"$y"})); then echo 1; else echo -1; fi
    elif [[ "$ap" > "$bp" ]]; then echo 1
    else echo -1
    fi
  fi
}

# Decide what to do with a component; sets PLAN (install, upgrade or keep) and
# PLAN_VERSION (empty means: let Helm pick the latest).
# $1 = name, $2 = installed version (empty if none), $3 = requested version
# (empty, "latest" or vX.Y.Z), $4 = latest available version (may be empty).
plan_version() {
  local name="$1" installed="$2" want="$3" latest="$4"
  PLAN=""; PLAN_VERSION=""
  [[ "$want" != latest ]] || want="${latest:-latest}"
  if [[ -z "$installed" ]]; then
    PLAN=install
    PLAN_VERSION="${want:-$latest}"
    [[ "$PLAN_VERSION" != latest ]] || PLAN_VERSION=""
    return 0
  fi
  if [[ -z "$want" ]]; then
    PLAN=keep
    if [[ -n "$latest" && "$(ver_cmp "$latest" "$installed")" == 1 ]]; then
      warn "$name $latest is available; rerun with 'latest' or a version to upgrade"
    fi
    return 0
  fi
  [[ "$want" != latest ]] || die "could not look up the latest $name version (offline?); pass a version"
  case "$(ver_cmp "$want" "$installed")" in
    1)  PLAN=upgrade; PLAN_VERSION="$want" ;;
    0)  PLAN=keep ;;
    *)  die "$name $installed is installed, which is newer than $want; downgrades are not supported" ;;
  esac
}

# ---- install-rancher ------------------------------------------------------------

# Prints "<namespace> <version>" of a running cert-manager controller, if any.
# Matched by image, so it also finds installs not made with Helm or this script.
find_cert_manager() {
  hk get deploy -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.spec.template.spec.containers[0].image}{"\n"}{end}' 2>/dev/null \
    | awk '$2 ~ /(^|\/)cert-manager-controller:/ {sub(/.*:/, "", $2); print $1, $2; exit}' || true
}

cert_manager_ready() {
  hk -n "$1" wait --for=condition=Available deploy --all --timeout=180s >/dev/null \
    || die "cert-manager in $1 is not ready; check: kubectl --context $HOST_CONTEXT -n $1 get pods"
}

# Reuse an existing cert-manager; only install or upgrade our own Helm release.
install_cert_manager() {
  local found ns="cert-manager" installed=""
  local -a args=()
  found="$(find_cert_manager)"
  [[ -z "$found" ]] || read -r ns installed <<<"$found"
  if [[ -z "$found" ]] && hk get crd certificates.cert-manager.io >/dev/null 2>&1; then
    die "cert-manager CRDs exist but no cert-manager controller runs; remove the leftovers or reinstall cert-manager first"
  fi
  if [[ -n "$found" ]] && ! helm_release_exists cert-manager cert-manager; then
    log "Using existing cert-manager $installed in namespace $ns (not installed by $0, left as is)"
    [[ -z "$CERT_MANAGER_VERSION" ]] || warn "CERT_MANAGER_VERSION ignored"
    dry && return 0
    cert_manager_ready "$ns"
    ok "cert-manager $installed ready"
    return 0
  fi
  plan_version cert-manager "$installed" "$CERT_MANAGER_VERSION" \
    "$(chart_latest https://charts.jetstack.io cert-manager "$CERT_MANAGER_VERSION")"
  case "$PLAN" in
    keep)
      log "cert-manager $installed already installed"
      dry && return 0
      cert_manager_ready "$ns"
      ok "cert-manager $installed ready"
      return 0 ;;
    install) log "Installing cert-manager ${PLAN_VERSION:-latest} in cert-manager" ;;
    upgrade) log "Upgrading cert-manager $installed -> $PLAN_VERSION"
             args+=("$(reuse_values_flag)") ;;
  esac
  # cert-manager chart versions carry the "v" (v1.21.2).
  [[ -z "$PLAN_VERSION" ]] || args+=(--version "v${PLAN_VERSION#v}")
  if dry; then would "$PLAN cert-manager ${PLAN_VERSION:-latest} with Helm"; return 0; fi
  helm --kube-context "$HOST_CONTEXT" upgrade --install cert-manager cert-manager \
    --repo https://charts.jetstack.io ${args[@]+"${args[@]}"} \
    --namespace cert-manager --create-namespace --set crds.enabled=true --wait --timeout 5m
  ok "cert-manager $(find_cert_manager | awk '{print $2}') running"
}

rancher_version() {
  hk -n cattle-system get deploy rancher -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null \
    | sed 's/.*://' || true
}

# Install or upgrade cert-manager and Rancher with Helm, then add the host DNS entry.
# $1 = optional version: vX.Y.Z, X.Y.Z or "latest"; falls back to RANCHER_VERSION.
install_rancher() {
  valid_version "${1:-}" version
  local want="${1:-$RANCHER_VERSION}" repo password installed host plan rver i
  local -a args=()
  need kubectl; need helm; need curl
  need_host
  repo="https://releases.rancher.com/server-charts/$RANCHER_CHANNEL"
  # Validate before installing anything.
  if [[ -n "$RANCHER_PASSWORD" ]] && ((${#RANCHER_PASSWORD} < 12)); then
    die "RANCHER_PASSWORD must be at least 12 characters"
  fi

  installed="$(rancher_version)"
  if [[ -n "$installed" ]] && ! helm_release_exists rancher cattle-system; then
    log "Using existing Rancher $installed (not installed by $0, left as is)"
    [[ -z "$want" ]] || warn "version '$want' ignored"
    plan=keep
  else
    if [[ -n "$installed" ]]; then
      host="$(helm --kube-context "$HOST_CONTEXT" -n cattle-system get values rancher 2>/dev/null \
               | awk '/^hostname:/ {print $2; exit}' || true)"
      [[ -z "$host" || "$host" == "$RANCHER_HOST" ]] \
        || die "Rancher is installed for hostname '$host', not '$RANCHER_HOST'; rerun with RANCHER_HOST=$host"
    fi
    plan_version Rancher "$installed" "$want" "$(chart_latest "$repo" rancher "$want")"
    # Copy the result: install_cert_manager calls plan_version again.
    plan="$PLAN"; rver="$PLAN_VERSION"
    install_cert_manager
  fi

  case "$plan" in
    keep)
      [[ -z "$RANCHER_PASSWORD" ]] || warn "RANCHER_PASSWORD ignored: Rancher is already installed"
      ok "Rancher $installed already installed" ;;
    install)
      log "Installing Rancher ${rver:-latest} ($RANCHER_CHANNEL) for https://$RANCHER_HOST"
      # One replica is enough on a single-node lab; TLS comes from cert-manager (self-signed).
      args+=(--set "hostname=$RANCHER_HOST" --set replicas=1)
      # Without a password Rancher generates one and stores it in cattle-system/bootstrap-secret.
      # A given password is read from stdin: --set would split it on ',' and drop '\',
      # and it would show in ps.
      [[ -z "$RANCHER_PASSWORD" ]] || args+=(--set-file "bootstrapPassword=/dev/stdin") ;;
    upgrade)
      log "Upgrading Rancher $installed -> $rver ($RANCHER_CHANNEL)"
      args+=("$(reuse_values_flag)")
      # The chart keeps an existing bootstrap-secret, so a new password has no effect.
      [[ -z "$RANCHER_PASSWORD" ]] || warn "RANCHER_PASSWORD ignored on upgrade" ;;
  esac
  if dry; then
    [[ "$plan" == keep ]] || would "$plan Rancher ${rver:-latest} ($RANCHER_CHANNEL) with Helm for https://$RANCHER_HOST"
    host_setup
    set_server_url
    return 0
  fi
  if [[ "$plan" != keep ]]; then
    [[ -z "$rver" ]] || args+=(--version "${rver#v}")
    helm --kube-context "$HOST_CONTEXT" upgrade --install rancher rancher \
      --repo "$repo" "${args[@]}" \
      --namespace cattle-system --create-namespace --wait --timeout 10m \
      < <(printf '%s' "$RANCHER_PASSWORD")
  fi
  hk -n cattle-system rollout status deploy/rancher --timeout=10m
  ok "Rancher $(rancher_version) running"

  # The ingress and certificate can lag behind the deployment.
  if ! workstation_reaches_rancher; then
    echo "    waiting for https://$RANCHER_HOST/ping (up to 5 min)..."
    for ((i = 0; i < 60; i++)); do workstation_reaches_rancher && break; sleep 5; done
  fi

  # Virtual clusters reach Rancher through this entry; also reports the ping result.
  host_setup
  set_server_url

  # Rancher creates bootstrap-secret shortly after start when it generates the password.
  for ((i = 0; i < 30; i++)); do
    password="$(hk -n cattle-system get secret bootstrap-secret \
                 -o jsonpath='{.data.bootstrapPassword}' 2>/dev/null | base64 --decode 2>/dev/null || true)"
    [[ -n "$password" || "$plan" == keep || -n "$RANCHER_PASSWORD" ]] && break; sleep 2
  done
  if [[ -n "$RANCHER_PASSWORD" ]]; then
    # Never echo a password the user chose; they may use it elsewhere too.
    printf '\nRancher: https://%s\nBootstrap password: the one in RANCHER_PASSWORD\n' "$RANCHER_HOST"
    echo "Log in once in the browser to set the admin password."
    return 0
  fi
  cat <<EOT

Rancher: https://$RANCHER_HOST
Bootstrap password: ${password:-(not found; already changed at first login?)}
${password:+First login:        https://$RANCHER_HOST/dashboard/?setup=$password
}Log in once in the browser to set the admin password.
EOT
}

# ---- install-k3k ----------------------------------------------------------------

# Prints "<namespace> <version>" of a running k3k controller in any namespace.
find_k3k() {
  hk get deploy -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.spec.template.spec.containers[*].image}{"\n"}{end}' 2>/dev/null \
    | awk '{for (i=2;i<=NF;i++) if ($i ~ /(^|\/)k3k:/) {sub(/.*:/, "", $i); print $1, $i; exit}}' || true
}

# Install or upgrade the k3k controller with Helm, then the matching k3kcli.
# $1 = optional version: vX.Y.Z, X.Y.Z or "latest"; falls back to K3K_VERSION.
install_k3k() {
  valid_version "${1:-}" version
  local want="${1:-$K3K_VERSION}" installed found current cliver
  local -a args=()
  [[ "$want" == latest ]] || ! k3k_too_old "$want" || die "k3k $want is not supported; rank3k needs $K3K_MIN or newer"
  need kubectl; need helm; need curl
  need_host

  installed="$(controller_version)"
  [[ -n "$want" ]] || ! k3k_too_old "$installed" \
    || warn "k3k $installed is not supported, rank3k needs $K3K_MIN or newer; upgrade with '$0 install-k3k latest'"
  if [[ -z "$installed" ]]; then
    found="$(find_k3k)"
    [[ -z "$found" ]] \
      || die "k3k controller runs in namespace ${found%% *}; rerun with K3K_NAMESPACE=${found%% *}"
    ! hk get crd clusters.k3k.io >/dev/null 2>&1 \
      || die "k3k CRDs exist but no k3k controller runs; remove the leftovers or reinstall k3k first"
  fi

  if [[ -n "$installed" ]] && ! helm_release_exists k3k "$K3K_NAMESPACE"; then
    log "Using existing k3k controller $installed (not installed by $0, left as is)"
    [[ -z "$want" ]] || warn "version '$want' ignored"
    dry && { would "install the k3kcli that matches the controller (if it does not match yet)"; return 0; }
  else
    plan_version k3k "$installed" "$want" "$(chart_latest "$K3K_HELM_REPO" k3k "$want")"
    case "$PLAN" in
      keep)    ok "k3k controller $installed already installed" ;;
      install) log "Installing k3k controller ${PLAN_VERSION:-latest} in $K3K_NAMESPACE" ;;
      upgrade) log "Upgrading k3k controller $installed -> $PLAN_VERSION in $K3K_NAMESPACE"
               args+=("$(reuse_values_flag)") ;;
    esac
    if dry; then
      [[ "$PLAN" == keep ]] || would "$PLAN k3k controller ${PLAN_VERSION:-latest} with Helm in $K3K_NAMESPACE"
      would "install the k3kcli that matches the controller (if it does not match yet)"
      return 0
    fi
    if [[ "$PLAN" != keep ]]; then
      # The chart version is the app version without the leading "v".
      [[ -z "$PLAN_VERSION" ]] || args+=(--version "${PLAN_VERSION#v}")
      # --repo avoids adding a repository to the user's Helm configuration.
      helm --kube-context "$HOST_CONTEXT" upgrade --install k3k k3k \
        --repo "$K3K_HELM_REPO" ${args[@]+"${args[@]}"} \
        --namespace "$K3K_NAMESPACE" --create-namespace --wait --timeout 5m
    fi
  fi
  hk -n "$K3K_NAMESPACE" wait --for=condition=Available deploy --all --timeout=180s >/dev/null
  current="$(controller_version)"
  [[ -n "$current" ]] || die "k3k controller installed, but its version could not be read"
  ok "k3k controller $current running"
  [[ "${PLAN:-}" != upgrade ]] \
    || echo "    k3k does not update node pools: once '$0 status' shows every API as up, run refresh-pools for the clusters it names"

  # Match the CLI to the controller that is actually running.
  cliver="$(k3kcli --version 2>/dev/null | grep -Eo 'v[0-9]+\.[0-9]+\.[0-9]+[^ ]*' | head -1 || true)"
  if [[ "$cliver" == "v${current#v}" ]]; then
    ok "k3kcli $cliver already matches the controller"
  else
    K3K_VERSION="$current" install_cli
  fi
}

# ---- install-cli ----------------------------------------------------------------

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

install_cli() {
  local ver os arch asset url tmp sums want got
  need kubectl; need curl
  ver="$K3K_VERSION"
  [[ "$ver" != latest ]] || ver=""
  [[ -n "$ver" ]] || { need_host; ver="$(controller_version)"; }
  [[ -n "$ver" ]] || die "cannot read k3k controller version; run '$0 install-k3k' or set K3K_VERSION=vX.Y.Z"
  [[ "$ver" == v* ]] || ver="v$ver"
  valid_version "$ver" "k3k version"
  os="$(cli_os)"; arch="$(cli_arch)"
  asset="k3kcli-${os}-${arch}"
  url="https://github.com/rancher/k3k/releases/download/${ver}/${asset}"
  if dry; then would "download $url to $INSTALL_DIR/k3kcli"; return 0; fi
  log "Installing $asset $ver to $INSTALL_DIR"
  tmp="$(mktemp "${TMPDIR:-/tmp}/k3kcli.XXXXXX")"
  if ! curl -q -sSfL --proto '=https' --proto-redir '=https' -o "$tmp" "$url"; then
    rm -f "$tmp"
    die "download failed: $url (check the asset name on https://github.com/rancher/k3k/releases/tag/${ver})"
  fi
  # Check the SHA-256 against the checksums file of the same release before running it.
  sums="$(curl -q -sSfL --proto '=https' --proto-redir '=https' "https://github.com/rancher/k3k/releases/download/${ver}/k3k_${ver#v}_checksums.txt" 2>/dev/null || true)"
  want="$(awk -v a="$asset" '$2==a {print $1}' <<<"$sums")"
  if [[ -z "$want" && "$K3KCLI_UNVERIFIED" == true ]]; then
    warn "no published checksum for $asset $ver; installing it unverified (K3KCLI_UNVERIFIED=true)"
  elif [[ -z "$want" ]]; then
    rm -f "$tmp"
    die "no published checksum for $asset $ver (or it could not be downloaded), so the download cannot be verified; set K3KCLI_UNVERIFIED=true to install it anyway"
  else
    got="$(sha256_of "$tmp")"
    [[ "$got" == "$want" ]] || { rm -f "$tmp"; die "checksum mismatch for $asset $ver (got $got, expected $want)"; }
    ok "checksum verified"
  fi
  chmod +x "$tmp"
  grep -qi k3kcli <<<"$("$tmp" --version 2>/dev/null)" || { rm -f "$tmp"; die "downloaded file is not the k3k CLI"; }
  mkdir -p "$INSTALL_DIR"
  mv "$tmp" "$INSTALL_DIR/k3kcli"
  ok "$("$INSTALL_DIR/k3kcli" --version | head -1)"
  case ":$PATH:" in
    *":$INSTALL_DIR:"*) ;;
    *) warn "$INSTALL_DIR is not in PATH; add: export PATH=\"$INSTALL_DIR:\$PATH\"" ;;
  esac
  # Another k3kcli earlier in PATH would still be the one that runs.
  hash -r 2>/dev/null || true
  local first
  first="$(type -P k3kcli 2>/dev/null || true)"
  if [[ -n "$first" && "$first" != "$INSTALL_DIR/k3kcli" ]]; then
    warn "'k3kcli' runs $first ($("$first" --version 2>/dev/null | head -1 || true)), which comes before $INSTALL_DIR in PATH"
  fi
}

# ---- doctor -------------------------------------------------------------------

# doctor: certificates of exposed clusters that expire within 30 days, or are not from this
# computer's CA
check_certs() {
  local ns crt ca out bad=""
  ca="$(ca_cert)"
  out="$(hk get secret -A --field-selector "metadata.name=$EXPOSE_NAME-tls" -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.data.tls\.crt}{"\n"}{end}' 2>/dev/null || true)"
  [[ -n "$out" ]] && command -v openssl >/dev/null 2>&1 || return 0
  while read -r ns crt; do
    [[ -n "$crt" ]] || continue
    crt="$(base64 --decode <<<"$crt" 2>/dev/null || true)"
    if ! openssl x509 -noout -checkend 2592000 <<<"$crt" >/dev/null 2>&1; then
      note "the https certificate of '${ns#k3k-}' expires within 30 days; run '$0 expose ${ns#k3k-}'"; bad=1
    elif [[ ! -f "$ca" ]] || ! openssl verify -CAfile "$ca" <<<"$crt" >/dev/null 2>&1; then
      note "the https certificate of '${ns#k3k-}' is not from the CA on this computer; run '$0 expose ${ns#k3k-}'"; bad=1
    fi
  done <<<"$out"
  [[ -n "$bad" ]] || pass "https certificates are valid"
}

doctor() {
  local fails=0 warns=0 t ip cm ver cliver rt has_rancher=0 host_up=0
  pass() { ok "$*"; }
  fail() { printf '\033[1;31m    FAIL: %s\033[0m\n' "$(plain "$*")"; fails=$((fails + 1)); }
  note() { warn "$*"; warns=$((warns + 1)); }

  log "Workstation"
  pass "rank3k $RANK3K_VERSION"
  pass "platform: $(platform) ($(uname -s) $(uname -m)), bash ${BASH_VERSION}"
  for t in kubectl curl openssl awk sed grep tr sort base64 mktemp; do
    command -v "$t" >/dev/null 2>&1 && pass "$t found" || fail "$t not found"
  done
  if command -v k3kcli >/dev/null 2>&1; then
    t="$(k3kcli --version 2>/dev/null || true)"
    if grep -qi k3kcli <<<"$t"; then
      cliver="$(grep -Eo 'v[0-9]+\.[0-9]+\.[0-9]+[^ ]*' <<<"$t" | head -1 || true)"
      pass "k3kcli found ${cliver:-} ($(type -P k3kcli 2>/dev/null || echo "?"))"
    else
      fail "k3kcli is not the k3k CLI (controller binary?); run '$0 install-cli'"
    fi
  else
    fail "k3kcli not found; run '$0 install-k3k' (controller + CLI) or '$0 install-cli'"
  fi
  command -v helm >/dev/null 2>&1 && pass "helm found (needed for install-k3k and install-rancher)" \
    || note "helm not found; only needed for '$0 install-k3k' and '$0 install-rancher'"

  log "Host cluster (context $HOST_CONTEXT)"
  [[ "$HOST_CONTEXT" == rancher-desktop ]] \
    || note "only Rancher Desktop (context rancher-desktop) is supported; '$HOST_CONTEXT' is untested"
  if ! t="$(hk get nodes --no-headers 2>/dev/null)"; then
    fail "cannot reach host cluster with context '$HOST_CONTEXT': $(host_hint "$(host_cause)")$(kubeconfig_hint)"
  else
    host_up=1
    pass "host cluster reachable: $(awk '{print $1" "$5; exit}' <<<"$t")"
    rt="$(host_runtime)"
    if [[ "$rt" == docker://* ]]; then
      note "container runtime $rt: virtual mode (--agents, --zones, pools) does not work under dockerd, the default of Rancher Desktop; switch it to containerd: $(rdctl_name) set --container-engine.name=containerd"
    else
      pass "container runtime ${rt:-unknown}"
    fi
    grep -q true <<<"$(hk get storageclass -o jsonpath='{range .items[*]}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"\n"}{end}')" \
      && pass "default StorageClass present" || fail "no default StorageClass"
    ip="$(hk -n kube-system get svc traefik -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
    [[ -n "$ip" ]] && pass "Traefik service ClusterIP $ip" || fail "Traefik service not found in kube-system"
    grep -q . <<<"$(hk -n kube-system get pods -l app.kubernetes.io/name=traefik -o name 2>/dev/null)" \
      && pass "Traefik pod label app.kubernetes.io/name=traefik" || fail "no Traefik pod with label app.kubernetes.io/name=traefik"
    ver="$(controller_version)"
    if [[ -n "$ver" ]] || controller_installed; then
      if k3k_too_old "$ver"; then fail "k3k controller $ver is not supported, rank3k needs $K3K_MIN or newer; run '$0 install-k3k latest'"
      else pass "k3k controller ${ver:-installed}"; fi
      if [[ -n "${cliver:-}" && -n "$ver" && "$cliver" != "$ver" ]]; then
        note "k3kcli $cliver differs from controller $ver; '$0 install-cli' installs the matching one"
      fi
    else
      fail "k3k controller not found in namespace $K3K_NAMESPACE; run '$0 install-k3k'"
    fi
    local cmfound rstate
    cmfound="$(find_cert_manager)"
    # doctor goes on when the check fails, unlike the commands that need Rancher.
    rstate="$(rancher_install_state)"
    if [[ -n "$cmfound" ]]; then
      pass "cert-manager ${cmfound#* } (namespace ${cmfound%% *})"
    elif [[ "$rstate" == installed ]]; then
      note "cert-manager not found; '$0 install-rancher' installs it"
    fi
    case "$rstate" in
      installed) has_rancher=1; pass "Rancher installed (cattle-system/rancher)" ;;
      absent) note "Rancher not installed (optional: only needed to import clusters; '$0 install-rancher')" ;;
      *) fail "cannot check whether Rancher is installed: ${rstate#error }" ;;
    esac
    # Shared-mode Ingresses copied to the host must stay within their cluster's domain.
    # "-" stands for a rule without a host or a default backend: those match every host.
    t="$(hk get ingress -A -l k3k.io/clusterName -o go-template='{{range .items}}{{index .metadata.labels "k3k.io/clusterName"}}{{range .spec.rules}} {{if .host}}{{.host}}{{else}}-{{end}}{{end}}{{if .spec.defaultBackend}} -{{end}}{{"\n"}}{{end}}' 2>/dev/null || true)"
    local c h bad=0
    local -a hs
    while read -r c h; do
      [[ -n "$c" ]] || continue
      read -r -a hs <<<"$h"   # no globbing: a host can be *.x.y
      for h in ${hs[@]+"${hs[@]}"}; do
        if [[ "$h" == - ]]; then
          note "an exposed Ingress of '$c' has a rule without a host (or a default backend); it matches every host name, Rancher's included"; bad=1
        elif [[ "$h" != *".$c.$EXPOSE_DOMAIN" ]]; then
          note "exposed Ingress of '$c' uses host $h, outside *.$c.$EXPOSE_DOMAIN"; bad=1
        fi
      done
    done <<<"$t"
    ((bad)) || [[ -z "$t" ]] || pass "exposed Ingresses stay within their cluster's host names"
    check_certs
    # Kubeconfigs of clusters that no longer exist, e.g. after a Rancher Desktop reset.
    local f
    for f in "$KUBECONFIG_DIR"/k3k-*-kubeconfig.yaml; do
      [[ -f "$f" ]] || continue
      # k3k-<name>-<name>-kubeconfig.yaml
      c="$(basename "$f" -kubeconfig.yaml)"; c="${c#k3k-}"; c="${c:0:$(( (${#c} - 1) / 2 ))}"
      [[ -n "$c" && "$(vc_kubeconfig "$c")" == "$f" ]] || continue
      hk -n "$(vc_ns "$c")" get clusters.k3k.io "$c" >/dev/null 2>&1 \
        || note "kubeconfig $f belongs to no k3k cluster (left over from a reset?); you can remove it"
    done
    for x in "$MAIN_KUBECONFIG".rank3k*.bak; do
      [[ ! -f "$x" ]] || note "$x is left over from an earlier run and holds credentials; remove it once ~/.kube/config is fine"
    done
    # Contexts merged into ~/.kube/config whose cluster is gone or was created again.
    while read -r f; do
      [[ "$f" == k3k-* ]] && c="${f#k3k-}" && is_merged "$c" || continue
      if ! hk -n "$(vc_ns "$c")" get clusters.k3k.io "$c" >/dev/null 2>&1; then
        note "context $f in ~/.kube/config belongs to no k3k cluster; run '$0 unmerge $c'"
      elif [[ -f "$(vc_kubeconfig "$c")" && "$(merged_server "$c")" != "$(kubectl --kubeconfig "$(vc_kubeconfig "$c")" config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)" ]]; then
        note "context $f in ~/.kube/config is out of date (cluster created again?); run '$0 merge $c'"
      fi
    done <<<"$(kcfg_names contexts)"
    # NotReady nodes in a virtual cluster are usually still coming back after a Rancher
    # Desktop restart. Clusters with a zone down have them on purpose.
    local n
    while read -r c; do
      [[ -n "$c" && -f "$(vc_kubeconfig "$c")" ]] && ! is_stopped "$c" || continue
      load_cluster "$c"
      if [[ "$CL_MODE" == shared ]]; then
        vk "$c" get --raw /readyz >/dev/null 2>&1 || note "cluster '$c' does not answer (yet); after a Rancher Desktop restart, run '$0 recover $c'"
        continue
      fi
      [[ "$CL_MODE" == virtual && -z "$CL_DOWN" ]] || continue
      pool_table "$c" 2>/dev/null | awk -F'|' '$3 != "" {f = 1} END {exit !f}' && continue
      if ! vk "$c" get --raw /readyz >/dev/null 2>&1; then note "cluster '$c' does not answer (yet)"; continue; fi
      n="$(notready_nodes "$c" | awk 'END {print NR}')"
      if ((n)); then
        note "'$c' has $n NotReady node(s), usually still coming back after a Rancher Desktop restart; if that does not change, run '$0 recover $c'"
      else
        pass "'$c': all nodes Ready"
      fi
    done <<<"$(k3k_clusters 2>/dev/null || true)"
    cm="$(hk -n kube-system get configmap coredns-custom -o jsonpath='{.data.rancher\.server}' 2>/dev/null || true)"
    if ((has_rancher == 0)); then
      :
    elif [[ -n "$ip" ]] && grep -q "$ip $RANCHER_HOST" <<<"$cm"; then
      pass "host DNS entry $RANCHER_HOST -> $ip"
    elif [[ -n "$cm" ]]; then
      fail "host DNS entry exists but does not map $RANCHER_HOST to $ip; run '$0 host-setup'"
    else
      fail "no host DNS entry for $RANCHER_HOST; run '$0 host-setup'"
    fi
  fi

  log "Rancher from this machine"
  local addr
  if ((host_up == 0)); then
    echo "    skipped: host cluster not reachable"
  elif ((has_rancher == 0)); then
    echo "    skipped: Rancher is not installed"
  else
    addr="$(local_resolve || true)"
    if [[ "$addr" == 127.0.0.1 ]]; then
      pass "$RANCHER_HOST resolves to 127.0.0.1 on this machine"
    elif [[ -n "$addr" ]]; then
      note "$RANCHER_HOST resolves to $addr, expected 127.0.0.1"
    else
      fail "$RANCHER_HOST does not resolve on this machine; $(hosts_hint)"
    fi
    if [[ "$(platform)" == wsl && -r /mnt/c/Windows/System32/drivers/etc/hosts ]]; then
      grep -Eq "^[[:space:]]*127\.0\.0\.1[[:space:]].*\b$RANCHER_HOST\b" /mnt/c/Windows/System32/drivers/etc/hosts \
        && pass "Windows hosts file has $RANCHER_HOST" \
        || note "Windows hosts file has no 127.0.0.1 $RANCHER_HOST entry (needed for the browser)"
    fi
    if workstation_reaches_rancher; then
      pass "https://$RANCHER_HOST/ping returns pong"
    else
      fail "https://$RANCHER_HOST/ping not reachable: $(reach_hint)"
    fi
  fi

  if [[ "$DOCTOR_PERF" == true ]]; then
    log "Performance (doctor --perf)"
    if ((host_up)); then doctor_perf; else echo "    skipped: host cluster not reachable"; fi
  fi

  echo
  if ((fails)); then die "$fails check(s) failed, $warns warning(s)"; fi
  ok "all checks passed ($warns warning(s))"
}

# ---- doctor --perf ------------------------------------------------------------
#
# Optional, because it starts a pod: about 15 seconds on a healthy host, at most about
# PERF_SECONDS + 75 seconds on a very slow one. etcd, in every virtual cluster's server,
# writes with fsync; at more than about 10 ms per synced write the servers miss their
# deadlines, lose leader election and restart. Disk latency is therefore the first thing
# to run out on a laptop, before CPU or memory.

PERF_POD="rank3k-perf"
PERF_HINTS=()
PERF_ERR=""

# Verdict for the average synced-write latency in microseconds: ok, slow or bad.
perf_disk_verdict() {
  if (($1 < 10000)); then echo ok; elif (($1 < 100000)); then echo slow; else echo bad; fi
}

# Format microseconds for people: 850 us, 2.4 ms, 1.3 s.
perf_us() {
  if (($1 < 1000)); then echo "$1 us"
  elif (($1 < 1000000)); then echo "$(($1 / 1000)).$(($1 % 1000 / 100)) ms"
  else echo "$(($1 / 1000000)).$(($1 % 1000000 / 100000)) s"; fi
}

perf_hint() { PERF_HINTS+=("$*"); }

perf_disk_hint() {
  case "$(platform)" in
    wsl)   perf_hint "slow disk: move Rancher Desktop's disks to a faster or less busy drive (see $DOCS_URL/storage-and-disk.md#disk-performance), exclude its ext4.vhdx files from antivirus scanning, or run fewer clusters" ;;
    macos) perf_hint "slow disk: free space on the Mac's disk, close disk-heavy programs, or run fewer clusters" ;;
    *)     perf_hint "slow disk: check what else uses the disk (iostat -x 2), move /var/lib to a faster disk, or run fewer clusters" ;;
  esac
}

# Measure from a pod on the host: I/O wait and load (host-wide, /proc is not
# namespaced for these) and the latency of 4 KB synced writes to an emptyDir, which lives
# on the same disk as etcd's data. Prints "<writes> <centiseconds> <iowait%> <load1> <cpus>".
perf_probe() {
  local script
  # shellcheck disable=SC2016  # expanded by the pod's shell
  script='cpu() { awk "/^cpu /{print \$2+\$3+\$4+\$5+\$6+\$7+\$8, \$6}" /proc/stat; }
up() { awk "{printf \"%d\", \$1*100}" /proc/uptime; }
set -- $(cpu); t1=$1; w1=$2; sleep 2; set -- $(cpu); t2=$1; w2=$2
io=0; [ "$t2" -gt "$t1" ] && io=$(( (w2 - w1) * 100 / (t2 - t1) ))
cd /data; n=0; s=$(up); end=$((s + LIMIT * 100))
while [ "$n" -lt 1000 ]; do
  dd if=/dev/zero of=f bs=4k count=1 conv=fsync 2>/dev/null || break
  n=$((n + 1)); [ "$(up)" -lt "$end" ] || break
done
echo "$n $(( $(up) - s )) $io $(cut -d" " -f1 /proc/loadavg) $(nproc)"'
  hk delete pod "$PERF_POD" --ignore-not-found --wait=true >/dev/null 2>&1 || true
  hk apply -f - >/dev/null <<EOF || return 1
apiVersion: v1
kind: Pod
metadata:
  name: $PERF_POD
  labels: {app.kubernetes.io/managed-by: rank3k}
spec:
  restartPolicy: Never
  terminationGracePeriodSeconds: 0
  containers:
  - name: probe
    image: $TEST_IMAGE
    command: [sh, -c, 'echo "\$SCRIPT" | base64 -d | sh']
    env:
    - {name: LIMIT, value: "$PERF_SECONDS"}
    - {name: SCRIPT, value: "$(printf '%s\n' "$script" | base64 | tr -d '\n')"}
    securityContext: {allowPrivilegeEscalation: false, runAsNonRoot: true, runAsUser: 65534}
    volumeMounts: [{name: data, mountPath: /data}]
  volumes: [{name: data, emptyDir: {}}]
EOF
  # Poll instead of kubectl wait, so a pod that fails or cannot start ends the wait early.
  local deadline=$((SECONDS + PERF_SECONDS + 75)) state="" finished=""
  PERF_ERR=""
  while ((SECONDS < deadline)); do
    state="$(hk get pod "$PERF_POD" -o jsonpath='{.status.phase} {.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null || true)"
    finished=1
    case "$state" in
      Succeeded*) hk logs "$PERF_POD" 2>/dev/null | tail -1; break ;;
      Failed*)    PERF_ERR="test pod failed: $(hk logs "$PERF_POD" 2>/dev/null | tail -1)"; break ;;
      *Err*|*BackOff*|*Invalid*) PERF_ERR="test pod cannot start: ${state#* }"; break ;;
    esac
    finished=""
    sleep 2
  done
  [[ -n "$finished" ]] || PERF_ERR="test pod $PERF_POD did not finish within $((PERF_SECONDS + 75))s (state: ${state:-unknown}); a host this slow to start a pod is itself a bottleneck"
  hk delete pod "$PERF_POD" --ignore-not-found --wait=false >/dev/null 2>&1 || true
}

doctor_perf() {
  local n cs io load cpus us t c ns pod restarts slow PERF_OUT
  PERF_HINTS=()
  PERF_OUT="$(mktemp "${TMPDIR:-/tmp}/rank3k-perf.XXXXXX")"
  if dry; then
    would "start test pod $PERF_POD on the host to measure the disk for up to ${PERF_SECONDS}s"
  else
    echo "    measuring the disk for up to ${PERF_SECONDS}s from a test pod on the host..."
    # Not in a subshell: perf_probe sets PERF_ERR
    perf_probe >"$PERF_OUT" || PERF_ERR="${PERF_ERR:-could not create test pod $PERF_POD}"
    read -r n cs io load cpus <"$PERF_OUT" || true
  fi
  if dry; then
    :
  elif [[ -n "$PERF_ERR" ]]; then
    note "$PERF_ERR"
    [[ "$PERF_ERR" != *"did not finish"* ]] || perf_disk_hint
  elif [[ ! "${n:-}" =~ ^[0-9]+$ || ! "${cs:-}" =~ ^[0-9]+$ ]]; then
    note "unexpected output from the test pod: ${n:-} ${cs:-}"
  elif ((n == 0)); then
    note "could not write to the test pod's disk; synced-write latency not measured"
  else
    # cs is in centiseconds, so at least 10 ms of resolution over the whole run
    us=$((cs * 10000 / n))
    case "$(perf_disk_verdict "$us")" in
      ok)   pass "synced 4 KB writes: $(perf_us "$us") on average ($n writes); etcd needs under 10 ms" ;;
      slow) note "synced 4 KB writes: $(perf_us "$us") on average ($n writes); etcd needs under 10 ms, clusters will be slow to start"
            perf_disk_hint ;;
      bad)  fail "synced 4 KB writes: $(perf_us "$us") on average ($n writes); etcd needs under 10 ms, virtual cluster servers will lose leader election and restart"
            perf_disk_hint ;;
    esac
    if [[ "$io" =~ ^[0-9]+$ ]]; then
      if ((io >= 20)); then
        note "CPU waits on I/O ${io}% of the time (before the test)"
        perf_disk_hint
      else
        pass "I/O wait ${io}% (before the test)"
      fi
    fi
    if [[ "$load" =~ ^[0-9]+([.][0-9]+)?$ && "$cpus" =~ ^[0-9]+$ ]] && ((${load%%.*} >= 2 * cpus)); then
      note "load average $load on $cpus CPUs; with low CPU use this means processes wait on the disk"
    fi
  fi
  # CPU and memory of the Rancher Desktop node (needs metrics-server, on by default)
  if t="$(hk top node --no-headers 2>/dev/null | head -1)" && [[ -n "$t" ]]; then
    read -r _ _ c _ ns <<<"$t"
    c="${c%\%}"; ns="${ns%\%}"
    if [[ "$c" =~ ^[0-9]+$ ]] && ((c >= 80)); then
      note "CPU in use: ${c}%"
      perf_hint "busy CPU: give Rancher Desktop more CPUs (Preferences > Virtual Machine) or run fewer clusters"
    elif [[ "$c" =~ ^[0-9]+$ ]]; then
      pass "CPU in use: ${c}%"
    fi
    if [[ "$ns" =~ ^[0-9]+$ ]] && ((ns >= 80)); then
      note "memory in use: ${ns}%"
      perf_hint "memory: give Rancher Desktop more memory (Preferences > Virtual Machine) or run fewer clusters; each virtual cluster uses about 1-1.5 GB"
    elif [[ "$ns" =~ ^[0-9]+$ ]]; then
      pass "memory in use: ${ns}%"
    fi
  else
    echo "    CPU and memory: skipped (kubectl top node gives no metrics)"
  fi
  # What the virtual clusters' servers say about the disk in the last 10 minutes
  while read -r ns pod restarts; do
    [[ -n "$pod" ]] || continue
    [[ "$restarts" =~ $NUM_RE ]] || restarts=0
    slow="$(hk -n "$ns" logs "$pod" --since=10m 2>/dev/null | grep -cE 'slow fdatasync|apply request took too long|leaderelection lost' || true)"
    if ((${slow:-0} > 0 || ${restarts:-0} > 3)); then
      note "$pod: $slow slow-disk or leader-election message(s) in the last 10 minutes, $restarts restart(s)"
      perf_disk_hint
    else
      pass "$pod: no slow-disk messages in the last 10 minutes"
    fi
  done <<<"$(hk get pods -A -l role=server -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{" "}{.status.containerStatuses[0].restartCount}{"\n"}{end}' 2>/dev/null | awk '$1 ~ /^k3k-/')"
  if ((${#PERF_HINTS[@]})); then
    echo
    echo "    Possible bottlenecks and fixes:"
    printf '%s\n' "${PERF_HINTS[@]}" | awk '!seen[$0]++ {print "      - " $0}'
  fi
  rm -f "$PERF_OUT"
}

# ---- argument parsing ---------------------------------------------------------

# Cluster names become the namespace k3k-<name> and part of the names of its StatefulSets
# and pods. Together with a pool name they must stay within Kubernetes' limit of 63
# characters (see valid_pool_name), so names are at most 36 characters.
validate_name() {
  [[ "$1" =~ ^$DNS_LABEL_RE$ ]] || die "name must be lowercase letters, digits and '-'"
  ((${#1} <= 36)) || die "name must be at most 36 characters"
  [[ "k3k-$1" != "$K3K_NAMESPACE" ]] || die "name '$1' clashes with the k3k controller namespace $K3K_NAMESPACE"
}

# Options of create; sets MODE, AGENTS, SERVERS, ZONES, IMPORT, EXPOSE, MERGE and REST (labels).
parse_create_opts() {
  REST=()
  while (($#)); do
    case "$1" in
      --mode|--agents|--servers|--zones|--registries|--k3s-version)
        (($# >= 2)) || die "$1 needs a value"
        case "$1" in
          --zones)   ZONES="$2" ;;
          --registries) REGISTRIES="$2" ;;
          --mode)    MODE="$2";   MODE_SET=1 ;;
          --agents)  AGENTS="$2"; AGENTS_SET=1 ;;
          --servers) SERVERS="$2" ;;
          --k3s-version) K3S_VERSION="$2"; [[ -n "$2" ]] || die "--k3s-version needs a value" ;;
        esac
        shift 2 ;;
      --zone)      die "create has no --zone; use --zones N, or add-pool --zone for a zone with another name" ;;
      --import)    IMPORT=true;  shift ;;
      --expose)
        EXPOSE=true; shift
        case "${1:-}" in ""|-*|*=*) ;; *) valid_expose "$1"; EXPOSE="$1"; shift ;; esac ;;
      --no-expose) EXPOSE=false; shift ;;
      --no-import) IMPORT=false; shift ;;
      --merge)     MERGE=true;   shift ;;
      --storage)   (($# >= 2)) || die "--storage needs a value: emptydir, node or shared"; STORAGE="$2"; STORAGE_SET=1; shift 2 ;;
      --*)         die "unknown option: $1" ;;
      *)           REST+=("$1"); shift ;;
    esac
  done
  [[ "$MODE" == shared || "$MODE" == virtual ]] || die "--mode must be shared or virtual"
  valid_storage "$STORAGE"
  [[ "$AGENTS" =~ ^[1-9][0-9]*$ ]] && ((AGENTS <= MAX_AGENTS)) || die "--agents must be a number from 1 to $MAX_AGENTS"
  [[ "$SERVERS" =~ ^[1-9][0-9]*$ ]] || die "--servers must be a positive number"
  if [[ -n "$ZONES" ]]; then
    [[ "$ZONES" =~ ^[1-9][0-9]?$ ]] && ((ZONES <= MAX_AGENTS)) || die "--zones must be a number from 1 to $MAX_AGENTS"
    ((ZONES * AGENTS <= MAX_AGENTS)) || die "$ZONES zones with $AGENTS agents each is $((ZONES * AGENTS)) agents; the maximum is $MAX_AGENTS"
  fi
  [[ -z "$K3S_VERSION" || "$K3S_VERSION" =~ $K3S_VERSION_RE ]] \
    || die "--k3s-version must be a K3s version like v1.34 or v1.34.3+k3s1: '$K3S_VERSION'"
  [[ -z "$REGISTRIES" ]] || valid_registries_file "$REGISTRIES"
  # Agents only exist in virtual mode; servers work in both (shared mode can run HA servers).
  # Registries too: shared-mode pods run on the host and use the host's images.
  if [[ ( -n "$AGENTS_SET" || -n "$ZONES" || -n "$REGISTRIES" || "$STORAGE" != emptydir ) && "$MODE" == shared ]]; then
    [[ -z "$MODE_SET" ]] || die "--agents, --zones, --storage node/shared and --registries need virtual mode; drop --mode shared or use --mode virtual"
    MODE=virtual
    echo "    note: --agents, --zones, --storage or --registries given, using virtual mode"
  fi
  [[ "$IMPORT" == true || "$IMPORT" == false || "$IMPORT" == auto ]] || die "IMPORT must be true, false or auto"
  [[ "$EXPOSE" == true || "$EXPOSE" == false ]] || valid_expose "$EXPOSE"
  [[ "$MERGE" == true || "$MERGE" == false ]] || die "MERGE must be true or false"
}

# ---- main -------------------------------------------------------------------

main() {
  local cmd name ip mode url arg NO_RANCHER=""
  local -a args=()
  set -euo pipefail
  # Always talk to the host through an explicit context, never through $KUBECONFIG.
  ORIG_KUBECONFIG="${KUBECONFIG:-}"
  unset KUBECONFIG
  trap cleanup EXIT

  # --dry-run and --yes may appear anywhere
  for arg in "$@"; do
    case "$arg" in
      --dry-run) DRY_RUN=true ;;
      --yes|-y)  ASSUME_YES=true ;;
      *)         args+=("$arg") ;;
    esac
  done
  set -- ${args[@]+"${args[@]}"}
  [[ "$DRY_RUN" == true || "$DRY_RUN" == false ]] || die "DRY_RUN must be true or false"
  [[ "$ASSUME_YES" == true || "$ASSUME_YES" == false ]] || die "ASSUME_YES must be true or false"

  cmd="${1:-}"
  RANK3K_CMD="$cmd"
  case "$cmd" in
    -h|--help|help) usage 0 ;;
    --version|version) echo "rank3k $RANK3K_VERSION"; return 0 ;;
    "") usage ;;
  esac
  validate_settings
  if dry; then
    case "$cmd" in
      import|register|disable-ops|networktest) die "--dry-run is not supported for '$cmd'" ;;
    esac
    log "Dry run: checks only, nothing is changed"
  fi

  # Commands without a name: at most one argument
  case "$cmd" in
    doctor|status|list|install-rancher|install-k3k|recover|merge|unmerge)
      (($# <= 2)) || die "too many arguments for '$cmd': ${*:3}" ;;
    host-setup|install-cli|trust|untrust)
      (($# <= 1)) || die "'$cmd' takes no arguments: ${*:2}" ;;
  esac

  case "$cmd" in
    doctor)
      case "${2:-}" in
        "") ;;
        --perf) DOCTOR_PERF=true ;;
        *) die "unknown doctor option: $2 (only --perf)" ;;
      esac
      doctor; return 0 ;;
    status|list)
      need kubectl; need_host
      if [[ -n "${2:-}" ]]; then validate_name "$2"; status_cluster "$2"; else status_all; fi
      return 0 ;;
    host-setup)      host_setup; return 0 ;;
    install-rancher) install_rancher "${2:-}"; return 0 ;;
    install-k3k)     install_k3k "${2:-}"; return 0 ;;
    install-cli)     install_cli; return 0 ;;
    trust)           trust_ca; return 0 ;;
    untrust)         untrust_ca; return 0 ;;
    recover)         [[ -n "${2:-}" ]] || { need kubectl; need_host; recover_all; return 0; } ;;
    merge)           [[ -n "${2:-}" ]] || { need kubectl; need_host; merge_all; return 0; } ;;
    # unmerge only edits ~/.kube/config, so it also works when the cluster or host is gone
    unmerge)
      need kubectl
      if [[ -n "${2:-}" ]]; then validate_name "$2"; unmerge_cluster "$2"; else unmerge_all; fi
      return 0 ;;
  esac

  # Check the command before the name, so a typo in it gets the usage, not a name error.
  case "$cmd" in
    create|import|add-pool|remove-pool|pools|expose|unexpose|scale|zone-down|zone-up|stop|start) ;;
    refresh-pools|disable-ops|annotations|register|networktest|delete|recover|merge) ;;
    *) usage ;;
  esac
  name="${2:-}"
  [[ -n "$name" ]] || usage
  [[ "$name" != -* ]] || die "put the cluster name first: $0 $cmd <name> [options]"
  validate_name "$name"
  shift 2
  # Arguments after the name: how many each command takes
  case "$cmd" in
    pools|unexpose|refresh-pools|recover|merge|disable-ops|annotations|networktest|delete|stop|start)
      (($# == 0)) || die "'$cmd' takes only a cluster name; unexpected: $*" ;;
    scale|zone-down|zone-up|remove-pool)
      (($# <= 1)) || die "too many arguments for '$cmd': $*" ;;
    expose)
      (($# <= 1)) || die "too many arguments for '$cmd': $*"
      [[ -z "${1:-}" ]] || valid_expose "$1" ;;
    register)
      (($# <= 1)) || die "usage: $0 register <name> [-]" ;;
  esac

  # create options; everything else is passed on (labels, URL, pool options)
  if [[ "$cmd" == create ]]; then
    parse_create_opts "$@"
    # Checked also when the import is skipped: they are printed in the import hint.
    [[ -z "$ZONES" ]] || valid_pool_name a "$name"
    [[ -n "$ZONES" || "$STORAGE" == emptydir ]] || valid_pool_name "$STORAGE_POOL" "$name"
    for arg in ${REST[@]+"${REST[@]}"}; do valid_rancher_label "$arg"; done
  elif (($#)); then
    REST=("$@")
  fi

  # Every command below reads the host cluster. Check it first: when Rancher Desktop is
  # stopped, a missing cluster or kubeconfig would otherwise read as "nothing there".
  case "$cmd" in
    create|import|add-pool|remove-pool|pools|expose|unexpose|scale|zone-down|zone-up|stop|start) ;;
    refresh-pools|disable-ops|annotations|register|networktest|delete|recover|merge) ;;
    *) usage ;;
  esac
  need kubectl
  need_host
  case "$cmd" in import|register|networktest) refuse_stopped "$name" ;; esac

  case "$cmd" in
    create)
      preflight
      [[ "$EXPOSE" == false ]] || refuse_rancher_name "$name"
      [[ "$EXPOSE" == false || "$(expose_choice "$name" "$EXPOSE")" == http ]] || { need openssl; check_ca_domain; }
      if [[ "$IMPORT" == auto ]]; then
        if rancher_installed; then IMPORT=true; else IMPORT=false; NO_RANCHER=1; fi
      fi
      [[ "$IMPORT" == false ]] || import_preflight "$name" "; or create with --no-import"
      ip="$(traefik_ip)" || exit 1
      if dry; then
        create_checks "$name"
        [[ -n "$RESUME" ]] || resolve_k3s_version
        create_args
        [[ -n "$RESUME" || "$MODE" != virtual ]] || need_containerd
        if [[ -n "$RESUME" ]]; then would "use the existing k3k cluster '$name' ($MODE mode)${REGISTRIES:+ and mount $REGISTRIES as $REGISTRIES_PATH}"
        elif [[ -n "$REGISTRIES" ]]; then would "create the k3k Cluster '$name' (what k3kcli would: ${CREATE_ARGS[*]}) with $REGISTRIES mounted as $REGISTRIES_PATH in every node"
        else would "run: k3kcli cluster create ${CREATE_ARGS[*]} --out $(vc_kubeconfig "$name") $name"; fi
        [[ -z "$ZONES" ]] || would "add a pool with $AGENTS agent(s) for each zone it does not have yet: zone-a to zone-${ZONE_LETTERS:ZONES-1:1}, and run at least $((ZONES < MAX_DNS_PODS ? ZONES : MAX_DNS_PODS)) CoreDNS pod(s)"
        [[ "$STORAGE" == emptydir || -n "$ZONES" ]] || would "put the agents in pool '$STORAGE_POOL' ($AGENTS agent(s))"
        [[ "$STORAGE" != node ]] || would "give each agent a volume on the host for its local-path data"
        [[ "$STORAGE" != shared ]] || would "give all agents one shared volume on the host for the cluster's volumes"
        [[ "$EXPOSE" == false ]] || would "expose the Ingresses of '$name' as *.$name.$EXPOSE_DOMAIN ($(expose_choice "$name" "$EXPOSE"))"
        [[ "$MERGE" == false ]] || would "add context $(merged_name "$name") to ~/.kube/config"
        if [[ "$IMPORT" == true ]]; then
          would "add NetworkPolicy allow-egress-to-traefik in $(vc_ns "$name")"
          would "add DNS entry $RANCHER_HOST -> $ip inside '$name'"
          would "test DNS and https://$RANCHER_HOST/ping from inside '$name'"
          would "import '$name' into Rancher${REST[*]+ with labels ${REST[*]}}"
        elif [[ -n "$NO_RANCHER" ]]; then
          echo "    Rancher is not installed: '$name' would not be imported"
        fi
        return 0
      fi
      FAIL_HINT="fix the cause and run the same create command again: it continues with what exists (or: $0 delete $name)"
      create_cluster "$name"
      FAIL_HINT="'$name' exists, but a later step failed; fix the cause and run the same create command again to continue (or: $0 delete $name)"
      [[ "$MERGE" == false ]] || merge_cluster "$name"
      [[ "$EXPOSE" == false ]] || expose_cluster "$name" "$MODE" "$EXPOSE"
      if [[ "$IMPORT" == true ]]; then
        rancher_path "$name" "$ip" "$MODE"
        FAIL_HINT="cluster '$name' was created, but the import into Rancher failed; fix the cause and run: $0 import $name${REST[*]+ ${REST[*]}}"
        import_cluster "$name" ${REST[@]+"${REST[@]}"}
      else
        print_import_steps "$name" "${REST[*]+${REST[*]}}" "$NO_RANCHER"
      fi
      FAIL_HINT=""
      ;;
    import)
      need kubectl; need curl
      [[ -f "$(vc_kubeconfig "$name")" ]] || die "kubeconfig not found: $(vc_kubeconfig "$name")"
      hk -n "$(vc_ns "$name")" get clusters.k3k.io "$name" >/dev/null 2>&1 || die "no k3k cluster '$name'"
      import_preflight "$name"
      # Assignments, so a failure stops here (as an argument it would pass on "").
      ip="$(traefik_ip)" || exit 1; mode="$(cluster_mode "$name")" || exit 1
      rancher_path "$name" "$ip" "$mode"
      import_cluster "$name" ${REST[@]+"${REST[@]}"}
      ;;
    add-pool)
      [[ -n "${REST[0]:-}" ]] || die "usage: $0 add-pool <name> <pool> [pool options]"
      pool_preflight "$name"
      add_pool "$name" "${REST[@]}"
      ;;
    remove-pool)
      [[ -n "${REST[0]:-}" ]] || die "usage: $0 remove-pool <name> <pool>"
      pool_preflight "$name"
      remove_pool "$name" "${REST[0]}"
      ;;
    pools)         pool_preflight "$name"; list_pools "$name" ;;
    expose)        need kubectl; expose_cluster "$name" "" "${REST[0]:-}" ;;
    unexpose)      need kubectl; unexpose_cluster "$name" ;;
    scale)
      [[ -n "${REST[0]:-}" ]] || die "usage: $0 scale <name> <number of agents>"
      pool_preflight "$name"
      scale_agents "$name" "${REST[0]}"
      ;;
    zone-down|zone-up)
      [[ -n "${REST[0]:-}" ]] || die "usage: $0 $cmd <name> <zone>"
      pool_preflight "$name"
      if [[ "$cmd" == zone-down ]]; then zone_down "$name" "${REST[0]}"; else zone_up "$name" "${REST[0]}"; fi
      ;;
    refresh-pools) pool_preflight "$name"; refresh_pools "$name" ;;
    stop)          stop_cluster "$name" ;;
    start)         start_cluster "$name" ;;
    recover)       recover_cluster "$name" ;;
    merge)
      hk -n "$(vc_ns "$name")" get clusters.k3k.io "$name" >/dev/null 2>&1 || die "no k3k cluster '$name'"
      merge_cluster "$name"
      ;;
    disable-ops)   need kubectl; disable_ops "$name" ;;
    annotations)   need kubectl; show_annotations "$name" ;;
    register)
      need kubectl; need curl
      # The URL holds the registration token: read it, so it stays out of ps and history.
      url="${REST[0]:-}"
      if [[ -z "$url" || "$url" == - ]]; then
        if [[ -t 0 ]]; then
          read -r -s -p "    Registration URL (from Rancher, not shown): " url; echo
        else
          read -r url || true
        fi
      fi
      [[ -n "$url" ]] || die "usage: $0 register <name> [-]; give the registration URL on the terminal or stdin"
      valid_registration_url "$url"
      ip="$(traefik_ip)" || exit 1; mode="$(cluster_mode "$name")" || exit 1
      rancher_path "$name" "$ip" "$mode"
      register_cluster "$name" "$url"
      ;;
    networktest)
      need kubectl
      rancher_installed || die "Rancher is not installed; networktest checks the path from '$name' to Rancher"
      ip="$(traefik_ip)" || exit 1; mode="$(cluster_mode "$name")" || exit 1
      test_path "$name" "$ip" "$mode"
      ;;
    delete)
      need kubectl; need k3kcli
      host_kubeconfig
      delete_cluster "$name"
      ;;
    *) usage ;;
  esac
}

# Run only when executed, not when sourced (tests). Bash reads this whole block before
# running it, so editing the file while a command runs cannot break that run.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
  exit $?
fi
