#!/usr/bin/env bash
# install-docker-compose.sh
# Creates a Debian LXC on the Proxmox host, then installs Docker Engine + the
# Compose plugin inside it. Run as root on the Proxmox host.
#
# Usage (direct):
#   ./install-docker-compose.sh [-c CTID] [OPTIONS]
#
# Usage (curl):
#   bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/install-docker-compose.sh)
#
# To pass flags via curl:
#   bash <(curl -fsSL <url>) -c 105 -H docker-apps --memory 4096 --cores 4
#
# To install Docker into a container that already exists:
#   ./install-docker-compose.sh -c 101 --existing

set -euo pipefail

### Defaults
CT_HOSTNAME=""
TEMPLATE=""
STORAGE=""
DISK=""
MEMORY=2048
CORES=2
SWAP=512
BRIDGE="vmbr0"
IP_CIDR=""
GATEWAY="192.168.0.1"
DNS_SERVERS=""
VLAN=""
DHCP=false
ROOT_PASSWORD=""
SSH_KEY=""
ONBOOT=1
UNPRIV=1
EXISTING=false
DRY_RUN=false
ASSUME_YES=false

### Colors
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; BOLD='\033[1m'; NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
step()  { echo -e "\n${BOLD}${BLUE}[STEP]${NC}${BOLD} $*${NC}"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

run() {
    if $DRY_RUN; then
        echo -e "${YELLOW}[DRY]${NC}   $*"
    else
        "$@"
    fi
}

# have_tty: true when there is a terminal to prompt on. Prompts read from
# /dev/tty so they still work when stdin is a pipe.
have_tty() {
    { true >/dev/tty; } 2>/dev/null
}

# confirm: print a y/N prompt and return 0 only if the user answers yes.
# In dry-run mode, always proceeds (prints [DRY] instead).
# Reads from /dev/tty so the prompt works when stdin is not a terminal.
confirm() {
    local msg="$1"
    if $DRY_RUN; then
        echo -e "${YELLOW}[DRY]${NC}   (would confirm: ${msg})"
        return 0
    fi
    if $ASSUME_YES; then
        info "Assuming yes: ${msg}"
        return 0
    fi
    have_tty || error "No terminal available to confirm '${msg}' — rerun interactively or pass --yes"
    local response
    echo -e -n "  ${YELLOW}?${NC} ${msg} [y/N]: " >/dev/tty
    read -r response </dev/tty
    [[ "${response,,}" =~ ^y(es)?$ ]]
}

# prompt_required: prompt for a value, loop until non-empty
prompt_required() {
    local msg="$1"
    have_tty || error "No terminal available to prompt for '${msg}' — pass the matching flag"
    local val=""
    while [[ -z "$val" ]]; do
        echo -n "  ${msg}: " >/dev/tty
        read -r val </dev/tty
    done
    echo "$val"
}

# prompt_default: prompt for a value, fall back to default on empty input
# (and straight to the default when there is no terminal).
prompt_default() {
    local msg="$1" default="$2"
    local val
    if ! have_tty; then
        echo "$default"
        return 0
    fi
    echo -n "  ${msg} [${default}]: " >/dev/tty
    read -r val </dev/tty
    echo "${val:-$default}"
}

# prompt_password: read a password twice (hidden). Never echoed, never passed
# on a command line.
prompt_password() {
    have_tty || error "No terminal available to prompt for the root password — pass --root-password"
    local p1 p2
    while true; do
        echo -n "  Root password for the container: " >/dev/tty
        IFS= read -rs p1 </dev/tty
        echo "" >/dev/tty
        if [[ -z "$p1" ]]; then
            echo -e "  ${YELLOW}A root password is required.${NC}" >/dev/tty
            continue
        fi
        echo -n "  Confirm password: " >/dev/tty
        IFS= read -rs p2 </dev/tty
        echo "" >/dev/tty
        if [[ "$p1" == "$p2" ]]; then
            printf '%s' "$p1"
            return
        fi
        echo -e "  ${YELLOW}Passwords do not match — try again.${NC}" >/dev/tty
    done
}

usage() {
    cat <<EOF
Usage: $(basename "$0") [-c CTID] [OPTIONS]

Creates a Debian LXC container on the Proxmox host and installs Docker Engine
plus the Compose plugin inside it. Must be run as root on the Proxmox host.
If the container ID is omitted, the next free ID is used.

Container:
  -c, --ctid CTID        LXC container ID (default: next free ID; required with
                         --existing)
  -H, --hostname NAME    Container hostname (default: docker-CTID)
  -t, --template TPL     Template, e.g. local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst
                         (default: newest downloaded Debian 12-or-older template;
                         otherwise downloads the newest such template)
  -s, --storage NAME     Storage for the root filesystem (default: auto-detect)
      --disk GB          Root filesystem size in GB (default: 8, prompted)
      --memory MB        RAM in MB (default: ${MEMORY})
      --cores N          CPU cores (default: ${CORES})
      --swap MB          Swap in MB (default: ${SWAP})
      --bridge BRIDGE    Network bridge (default: ${BRIDGE})
      --ip CIDR          Static address with prefix, e.g. 192.168.0.50/24
                         (default: auto-assign the next free address)
      --gw ADDRESS       Gateway (default: ${GATEWAY})
      --dhcp             Use DHCP instead of a static address
      --vlan TAG         VLAN tag on the bridge
      --privileged       Create a privileged container (default: unprivileged)
      --no-onboot        Do not start the container at boot

Access:
      --root-password PW Root password, for non-interactive runs
                         (default: prompt, hidden)
      --ssh-key PATH     Install this public key for root in the container

Behaviour:
      --existing         Skip creation; just install Docker in an existing CTID
  -y, --yes              Do not ask for confirmation (for unattended runs)
      --dry-run          Print actions without executing them
  -h, --help             Show this help and exit

Examples:
  # create a container with the next free ID and install Docker
  $(basename "$0")

  # pick the ID yourself, static IP, bigger disk, install an SSH key
  $(basename "$0") -c 106 -H docker-media --ip 192.168.0.60/24 --gw 192.168.0.1 \\
      --disk 32 --memory 4096 --ssh-key ~/.ssh/id_ed25519.pub

  # Docker only, into a container that already exists
  $(basename "$0") -c 101 --existing

Curl usage:
  bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/install-docker-compose.sh)
EOF
    exit "${1:-0}"
}

### Argument parsing
while [[ $# -gt 0 ]]; do
    case "$1" in
        -c|--ctid)           CTID="$2";            shift 2 ;;
        -H|--hostname)       CT_HOSTNAME="$2";     shift 2 ;;
        -t|--template)       TEMPLATE="$2";        shift 2 ;;
        -s|--storage)        STORAGE="$2";         shift 2 ;;
        --disk)              DISK="$2";             shift 2 ;;
        --memory)            MEMORY="$2";           shift 2 ;;
        --cores)             CORES="$2";            shift 2 ;;
        --swap)              SWAP="$2";             shift 2 ;;
        --bridge)            BRIDGE="$2";           shift 2 ;;
        --ip)                IP_CIDR="$2";          shift 2 ;;
        --gw)                GATEWAY="$2";          shift 2 ;;
        --vlan)              VLAN="$2";             shift 2 ;;
        --dhcp)              DHCP=true;             shift ;;
        --privileged)        UNPRIV=0;              shift ;;
        --no-onboot)         ONBOOT=0;              shift ;;
        --root-password)     ROOT_PASSWORD="$2";    shift 2 ;;
        --ssh-key)           SSH_KEY="$2";          shift 2 ;;
        --existing)          EXISTING=true;          shift ;;
        -y|--yes)            ASSUME_YES=true;        shift ;;
        --dry-run)           DRY_RUN=true;          shift ;;
        -h|--help)           usage 0 ;;
        *)                   error "Unknown option: $1" ;;
    esac
done

### Root check before prompting
[[ $EUID -ne 0 ]] && error "This script must be run as root on the Proxmox host"

command -v pct &>/dev/null || error "pct not found — is this a Proxmox host?"

### Helpers for host introspection
# next_ctid: the next free guest ID. VMs and containers share one ID space, so
# both config directories are considered. IDs start at 100.
next_ctid() {
    local f id max=99
    for f in /etc/pve/lxc/*.conf /etc/pve/qemu-server/*.conf; do
        [[ -e "$f" ]] || continue
        id=$(basename "$f" .conf)
        [[ "$id" =~ ^[0-9]+$ ]] || continue
        (( id > max )) && max=$id
    done
    echo $(( max + 1 ))
}

### Helpers for host introspection
# ip_to_int / int_to_ip: dotted-quad <-> integer, for subnet math.
ip_to_int() {
    local IFS=. a b c d
    read -r a b c d <<< "$1"
    echo $(( (a << 24) + (b << 16) + (c << 8) + d ))
}

int_to_ip() {
    local n="$1"
    echo "$(( (n >> 24) & 255 )).$(( (n >> 16) & 255 )).$(( (n >> 8) & 255 )).$(( n & 255 ))"
}

# bridge_cidr: the bridge's own IPv4 address with prefix (e.g. 192.168.0.4/24),
# used to work out which subnet new containers belong in.
bridge_cidr() {
    ip -4 -o addr show dev "$BRIDGE" 2>/dev/null | awk '{print $4; exit}'
}

# ip_in_subnet: true when IP falls inside the network described by CIDR.
ip_in_subnet() {
    local ip="$1" cidr="$2" prefix size base addr
    prefix=${cidr#*/}
    size=$(( 1 << (32 - prefix) ))
    base=$(( $(ip_to_int "${cidr%/*}") & ~(size - 1) ))
    addr=$(ip_to_int "$ip")
    (( addr >= base && addr < base + size ))
}

# auto_ip_cidr: first free address in the bridge's subnet, starting at offset 50
# (below most DHCP pools and dynamic ranges). An address counts as taken when it
# answers ping or has an ARP entry. Echoes "ADDR/PREFIX".
auto_ip_cidr() {
    local cidr prefix host_int size base offset i cand ip
    cidr=$(bridge_cidr)
    [[ -z "$cidr" ]] && return 1
    prefix=${cidr#*/}
    host_int=$(ip_to_int "${cidr%/*}")
    size=$(( 1 << (32 - prefix) ))
    base=$(( host_int & ~(size - 1) ))
    offset=50
    (( size <= offset + 2 )) && offset=1
    for (( i = offset; i < size - 1; i++ )); do
        cand=$(( base + i ))
        [[ $cand -eq $host_int ]] && continue
        ip=$(int_to_ip "$cand")
        [[ "$ip" == "$GATEWAY" ]] && continue
        ping -c1 -W1 "$ip" &>/dev/null && continue
        ip neigh show "$ip" 2>/dev/null | grep -q lladdr && continue
        echo "${ip}/${prefix}"
        return 0
    done
    return 1
}

# detect_dns: the host's upstream resolvers (systemd-resolved stub excluded),
# falling back to the gateway.
detect_dns() {
    local dns
    dns=$(awk '/^nameserver/ {print $2}' /etc/resolv.conf 2>/dev/null \
        | grep -vE '^(127\.|::1)' | head -2 | paste -sd' ' - || true)
    echo "${dns:-$GATEWAY}"
}

detect_rootfs_storage() {
    local s
    if pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "local-lvm"; then
        echo "local-lvm"
        return
    fi
    s=$(pvesm status --content rootdir 2>/dev/null | awk 'NR>1 {print $1; exit}' || true)
    [[ -n "$s" ]] && { echo "$s"; return; }
    pvesm status 2>/dev/null | awk 'NR>1 {print $1; exit}'
}

# pick_debian_template: prefer the newest Debian 12-or-older template, since
# some PVE releases cannot run newer distros in an LXC. Falls back to the
# newest Debian template when nothing older is available.
pick_debian_template() {
    local list="$1" best
    best=$(printf '%s\n' "$list" \
        | grep -oE '[^ 	]*debian-(1[0-2]|9)-standard_[^ 	]+\.tar\.(zst|xz)' \
        | sort -V | tail -1 || true)
    if [[ -z "$best" ]]; then
        best=$(printf '%s\n' "$list" \
            | grep -oE '[^ 	]*debian-[0-9.]+-standard_[^ 	]+\.tar\.(zst|xz)' \
            | sort -V | tail -1 || true)
    fi
    printf '%s' "$best"
}

# newest_debian_template: newest supported debian-*-standard template already
# downloaded to a vztmpl-capable storage. Empty if none.
newest_debian_template() {
    local storages=() s t best=""
    mapfile -t storages < <(pvesm status --content vztmpl 2>/dev/null | awk 'NR>1 {print $1}')
    for s in "${storages[@]}"; do
        t=$(pick_debian_template "$(pveam list "$s" 2>/dev/null || true)")
        [[ -n "$t" ]] && best="$t"
    done
    echo "$best"
}

vztmpl_storage() {
    pvesm status --content vztmpl 2>/dev/null | awk 'NR>1 {print $1; exit}'
}

template_ostype() {
    case "$(basename "${1##*:}")" in
        debian*) echo "debian" ;;
        ubuntu*) echo "ubuntu" ;;
        alpine*) echo "alpine" ;;
        centos*) echo "centos" ;;
        fedora*) echo "fedora" ;;
        rocky*)  echo "rocky" ;;
        *)       echo "debian" ;;
    esac
}

### Interactive prompts for missing values
echo ""
echo -e "${BOLD}Docker Host LXC Setup${NC}"
echo "────────────────────────────────────────"

if [[ -z "${CTID:-}" ]]; then
    if $EXISTING; then
        CTID=$(prompt_required "LXC container ID")
    else
        # No ID given: take the next free one and show it in the plan.
        CTID=$(next_ctid)
    fi
fi
[[ ! "$CTID" =~ ^[0-9]+$ ]] && error "CTID must be a number"

CONF="/etc/pve/lxc/${CTID}.conf"

if $EXISTING; then
    [[ ! -f "$CONF" ]] && error "LXC config not found: ${CONF} — does container ${CTID} exist?"
else
    [[ -f "$CONF" ]] && error "Container ${CTID} already exists (${CONF}). Use --existing to install Docker into it."
fi

if ! $EXISTING; then
    if [[ -z "$CT_HOSTNAME" ]]; then
        CT_HOSTNAME=$(prompt_default "Container hostname" "docker-${CTID}")
    fi
    [[ ! "$CT_HOSTNAME" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] \
        && error "Hostname must be a valid DNS label (letters, digits, hyphens)"

    [[ -z "$STORAGE" ]] && STORAGE=$(detect_rootfs_storage)
    [[ -z "$STORAGE" ]] && error "Could not detect a storage for the root filesystem — pass --storage"

    if [[ -z "$DISK" ]]; then
        DISK=$(prompt_default "Root disk size (GB)" "8")
    fi
    [[ "$DISK" =~ ^[0-9]+$ ]] || error "--disk must be a number of GB"
    [[ "$MEMORY" =~ ^[0-9]+$ ]] || error "--memory must be a number of MB"
    [[ "$CORES" =~ ^[0-9]+$ ]] || error "--cores must be a number"

    if $DHCP && [[ -n "$IP_CIDR" ]]; then
        error "Use either --ip or --dhcp, not both"
    fi

    if ! $DHCP; then
        if [[ -z "$IP_CIDR" ]]; then
            # No --ip: take the first free address in the bridge's subnet.
            IP_CIDR=$(auto_ip_cidr) \
                || error "Could not auto-assign an address on ${BRIDGE} — pass --ip CIDR or --dhcp"
            info "Picked free address ${IP_CIDR} on ${BRIDGE}"
        fi
        [[ "$IP_CIDR" == */* ]] || error "--ip must include a prefix length, e.g. 192.168.0.50/24"
        ip_in_subnet "$GATEWAY" "$IP_CIDR" \
            || error "Gateway ${GATEWAY} is not in the subnet of ${IP_CIDR} — pass the right --gw"
        DNS_SERVERS=$(detect_dns)
    fi

    if [[ -z "$TEMPLATE" ]]; then
        TEMPLATE=$(newest_debian_template)
        if [[ -z "$TEMPLATE" ]]; then
            warn "No Debian LXC template found locally"
        fi
    fi
fi

if [[ -z "$ROOT_PASSWORD" ]]; then
    ROOT_PASSWORD=$(prompt_password)
fi
[[ -z "$ROOT_PASSWORD" ]] && error "A root password is required"

if [[ -n "$SSH_KEY" ]]; then
    [[ -r "$SSH_KEY" ]] || error "SSH key not readable: ${SSH_KEY}"
fi

### Derived values
OSTYPE_ID=$([[ -n "$TEMPLATE" ]] && template_ostype "$TEMPLATE" || echo "debian")
FEATURES="nesting=1,keyctl=1"
if $DHCP; then
    NET0="name=eth0,bridge=${BRIDGE},ip=dhcp"
else
    NET0="name=eth0,bridge=${BRIDGE},ip=${IP_CIDR},gw=${GATEWAY}"
fi
[[ -n "$VLAN" ]] && NET0+=",tag=${VLAN}"

### Summary
echo ""
echo "────────────────────────────────────────"
echo -e "${BOLD}Plan${NC}"
echo "────────────────────────────────────────"
if $EXISTING; then
    echo "  Mode:        install Docker into existing CT ${CTID} (${CONF})"
else
    echo "  Container:   ${CTID}  (${CT_HOSTNAME})"
    echo "  Template:    ${TEMPLATE:-<will download a Debian template>}"
    echo "  Root disk:   ${STORAGE} (${DISK} GB)"
    echo "  Resources:   ${CORES} cores, ${MEMORY} MB RAM, ${SWAP} MB swap"
    echo "  Network:     ${NET0}"
    if ! $DHCP; then
        echo "  DNS:         ${DNS_SERVERS}"
    fi
    echo "  Privileged:  $([[ $UNPRIV -eq 1 ]] && echo no || echo yes)  (features: ${FEATURES})"
    echo "  Start at boot: ${ONBOOT}"
fi
echo "  Root access: password set after start${SSH_KEY:+ + SSH key ${SSH_KEY}}"
echo "  Docker:      docker-ce, docker-ce-cli, containerd.io, buildx, compose plugin"
$DRY_RUN && echo -e "  ${YELLOW}Mode: DRY RUN — no changes will be made${NC}"
echo "────────────────────────────────────────"
echo ""

confirm "Proceed with setup?" || { echo "Aborted."; exit 0; }

# Step numbers differ when --existing skips template resolution and creation.
if $EXISTING; then
    TOTAL_STEPS=5
    N_START=2; N_ACCESS=3; N_INSTALL=4; N_TEST=5
else
    TOTAL_STEPS=6
    N_TEMPLATE=1; N_CREATE=2; N_START=3; N_ACCESS=4; N_INSTALL=5; N_TEST=6
fi

# ────────────────────────────────────────────────────────────
# Container-side installer. Runs inside the LXC via `pct exec ... bash -s`,
# so it must be fully self-contained. Quoted heredoc: no host expansion.
docker_install_script() {
    cat <<'EOS'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if ! . /etc/os-release 2>/dev/null; then
    echo "Cannot read /etc/os-release" >&2
    exit 1
fi

# 1. Base prerequisites
apt-get update
apt-get install -y ca-certificates curl

# 2. Add Docker's GPG key
install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

# 3. Add Docker's apt repository (deb822 format)
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/${ID}
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

# 4. Install Docker + compose plugin
apt-get update
apt-get install -y \
  docker-ce \
  docker-ce-cli \
  containerd.io \
  docker-buildx-plugin \
  docker-compose-plugin

# 5. Enable the service
systemctl enable --now docker
EOS
}

wait_for_container() {
    local i
    info "Waiting for container to become ready..."
    for i in {1..20}; do
        if pct exec "${CTID}" -- true 2>/dev/null; then
            info "Container is up"
            return 0
        fi
        sleep 3
    done
    error "Container ${CTID} did not become ready after 60s"
}

wait_for_network() {
    local i
    info "Waiting for network/DNS inside the container..."
    for i in {1..20}; do
        if pct exec "${CTID}" -- getent hosts deb.debian.org &>/dev/null; then
            info "DNS resolution works"
            return 0
        fi
        sleep 3
    done
    error "No DNS/network inside CT ${CTID} after 60s — check the address/gateway on ${BRIDGE}, or retry with --dhcp"
}

# ────────────────────────────────────────────────────────────
if $EXISTING; then
    step "1/${TOTAL_STEPS}  Verify existing container ${CTID}"
    info "Using ${CONF}"
else
    step "${N_TEMPLATE}/${TOTAL_STEPS}  Resolve LXC template"
    if [[ -z "$TEMPLATE" ]]; then
        TPL_STORAGE=$(vztmpl_storage)
        [[ -z "$TPL_STORAGE" ]] && error "No storage with 'vztmpl' content — cannot download a template"
        info "Refreshing Proxmox appliance list (pveam update)"
        run pveam update
        TEMPLATE=$(pick_debian_template "$(pveam available --section system 2>/dev/null || true)")
        if [[ -z "$TEMPLATE" ]]; then
            if $DRY_RUN; then
                TEMPLATE="debian-12-standard_latest_amd64.tar.zst"
                warn "Dry run: no local template index — using placeholder name ${TEMPLATE}"
            else
                error "Could not find a Debian template in the appliance index"
            fi
        fi
        confirm "Download ${TEMPLATE} to ${TPL_STORAGE}?" || error "Aborted at step ${N_TEMPLATE}"
        run pveam download "$TPL_STORAGE" "$TEMPLATE"
        TEMPLATE="${TPL_STORAGE}:vztmpl/${TEMPLATE}"
    fi
    info "Template: ${TEMPLATE}"

    step "${N_CREATE}/${TOTAL_STEPS}  Create LXC ${CTID}"
    PCT_CREATE=(pct create "${CTID}" "${TEMPLATE}"
        --hostname "${CT_HOSTNAME}"
        --ostype "${OSTYPE_ID}"
        --arch amd64
        --cores "${CORES}"
        --memory "${MEMORY}"
        --swap "${SWAP}"
        --rootfs "${STORAGE}:${DISK}"
        --net0 "${NET0}"
        --features "${FEATURES}"
        --onboot "${ONBOOT}"
        --description "Docker host — created by install-docker-compose.sh")
    # Pass the host's resolvers explicitly for static addressing.
    [[ -n "$DNS_SERVERS" ]] && PCT_CREATE+=(--nameserver "$DNS_SERVERS")
    # --unprivileged takes a value; omit it entirely for a privileged container.
    [[ $UNPRIV -eq 1 ]] && PCT_CREATE+=(--unprivileged 1)
    run "${PCT_CREATE[@]}"
    info "Created container ${CTID}"
fi

# ────────────────────────────────────────────────────────────
step "${N_START}/${TOTAL_STEPS}  Start container and wait for it"
if pct status "${CTID}" 2>/dev/null | grep -q "running"; then
    info "Container is already running"
else
    run pct start "${CTID}"
fi
if ! $DRY_RUN; then
    wait_for_container
    wait_for_network
fi

# ────────────────────────────────────────────────────────────
step "${N_ACCESS}/${TOTAL_STEPS}  Configure root access"
# Password is fed through stdin so it never shows up in `ps` or the shell history.
if $DRY_RUN; then
    echo -e "${YELLOW}[DRY]${NC}   (set root password inside CT ${CTID})"
else
    info "Setting root password"
    printf 'root:%s\n' "${ROOT_PASSWORD}" | pct exec "${CTID}" -- chpasswd
    unset ROOT_PASSWORD
fi

if [[ -n "$SSH_KEY" ]]; then
    info "Installing SSH key for root"
    if $DRY_RUN; then
        echo -e "${YELLOW}[DRY]${NC}   pct push ${CTID} ${SSH_KEY} /root/.ssh/authorized_keys"
    else
        pct exec "${CTID}" -- mkdir -p /root/.ssh
        pct exec "${CTID}" -- chmod 700 /root/.ssh
        pct push "${CTID}" "$SSH_KEY" /root/.ssh/authorized_keys --perms 600
        pct exec "${CTID}" -- chown -R root:root /root/.ssh
    fi
fi

# ────────────────────────────────────────────────────────────
step "${N_INSTALL}/${TOTAL_STEPS}  Install Docker Engine + Compose plugin"
if $DRY_RUN; then
    echo -e "${YELLOW}[DRY]${NC}   pct exec ${CTID} -- bash -s <<'EOS'"
    docker_install_script | sed 's/^/    /'
else
    docker_install_script | pct exec "${CTID}" -- bash -s
    info "Docker installed"
fi

# ────────────────────────────────────────────────────────────
step "${N_TEST}/${TOTAL_STEPS}  Smoke test"
if $DRY_RUN; then
    echo -e "${YELLOW}[DRY]${NC}   pct exec ${CTID} -- docker run --rm hello-world"
else
    pct exec "${CTID}" -- docker run --rm hello-world
fi

# ────────────────────────────────────────────────────────────
echo ""
echo "────────────────────────────────────────"
echo -e "${GREEN}${BOLD}Done!${NC}"
echo "────────────────────────────────────────"
echo "  Container:   ${CTID}${CT_HOSTNAME:+  (${CT_HOSTNAME})}"
if ! $DRY_RUN; then
    CT_IP=$(pct exec "${CTID}" -- sh -c "ip -4 -o addr show eth0 2>/dev/null | awk '{print \$4}' | cut -d/ -f1" 2>/dev/null || true)
    [[ -n "$CT_IP" ]] && echo "  Address:     ${CT_IP}"
    DOCKER_VER=$(pct exec "${CTID}" -- docker --version 2>/dev/null | sed 's/^Docker version //;s/,.*//' || true)
    COMPOSE_VER=$(pct exec "${CTID}" -- docker compose version --short 2>/dev/null || true)
    [[ -n "$DOCKER_VER" ]]  && echo "  Docker:      ${DOCKER_VER}"
    [[ -n "$COMPOSE_VER" ]] && echo "  Compose:     ${COMPOSE_VER}"
fi
echo ""
echo "Next steps:"
echo "  pct enter ${CTID}"
echo "  docker run --rm hello-world"
echo "  mkdir -p /opt/app && cd /opt/app && docker compose up -d"
if [[ -z "$SSH_KEY" ]]; then
    echo ""
    echo "  No SSH key was installed. Add one so you can reach the container over SSH:"
    echo "    pct exec ${CTID} -- mkdir -p /root/.ssh"
    echo "    pct push ${CTID} ~/.ssh/id_ed25519.pub /root/.ssh/authorized_keys --perms 600"
fi
