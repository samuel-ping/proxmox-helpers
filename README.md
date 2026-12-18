# proxmox-scripts

Utility scripts for menial Proxmox tasks that I do frequently.

---

## install-docker-compose.sh

Creates a new LXC container on the Proxmox host and installs Docker Engine + the Compose plugin inside it. Run on the Proxmox host as root.

**What it does:**
1. Picks the newest Debian 12-or-older LXC template already downloaded, or downloads one with `pveam` (Debian 13 is only used if nothing older exists, since older PVE releases can't run it)
2. Creates an unprivileged LXC with the next free container ID and `nesting=1,keyctl=1` (required for Docker), and starts it at boot
3. Assigns a static IP: the first free address in the bridge's subnet (ping and ARP checked, starting at `.50`), with gateway `192.168.0.1` and the host's DNS resolvers
4. Boots the container and waits for `pct exec` and DNS to work
5. Sets the root password and optionally installs an SSH public key
6. Adds Docker's apt repository and installs `docker-ce`, `docker-ce-cli`, `containerd.io`, `buildx`, and the Compose plugin
7. Runs `docker run --rm hello-world` as a smoke test

### Usage

**Interactive (curl):** run the script and answer the prompts:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/install-docker-compose.sh)
```

**Non-interactive:** pass flags directly:

```bash
# next free ID, auto-assigned static IP, 8 GB disk
bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/install-docker-compose.sh)

# pick the ID and address yourself, bigger disk, SSH key installed
./install-docker-compose.sh -c 106 -H docker-media --ip 192.168.0.60/24 \
  --disk 32 --memory 4096 --ssh-key ~/.ssh/id_ed25519.pub

# Docker only, into a container that already exists
./install-docker-compose.sh -c 101 --existing
```

> **Note:** Use `bash <(curl ...)` (process substitution), not `bash -c "$(curl ...)"`. The latter disconnects stdin, causing interactive prompts to hang.

The script prints a plan and asks for confirmation before changing anything. Missing values are prompted for.

| Flag | Description | Default |
|------|-------------|---------|
| `-c, --ctid` | LXC container ID | next free ID (required with `--existing`) |
| `-H, --hostname` | Container hostname | `docker-<ctid>` |
| `-t, --template` | Template, e.g. `local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst` | newest downloaded Debian 12-or-older template, else download one |
| `-s, --storage` | Storage for the root filesystem | auto-detected |
| `--disk` | Root filesystem size in GB | prompted, default `8` |
| `--memory` | RAM in MB | `2048` |
| `--cores` | CPU cores | `2` |
| `--swap` | Swap in MB | `512` |
| `--bridge` | Network bridge | `vmbr0` |
| `--ip` | Static address with prefix (e.g. `192.168.0.50/24`) | first free address in the bridge subnet |
| `--gw` | Gateway | `192.168.0.1` |
| `--dhcp` | Use DHCP instead of a static address | static |
| `--vlan` | VLAN tag on the bridge | |
| `--privileged` | Create a privileged container (not recommended) | unprivileged |
| `--no-onboot` | Do not start the container at boot | starts at boot |
| `--root-password` | Root password for non-interactive runs | prompted (hidden) |
| `--ssh-key` | Public key to install for root in the container | |
| `--existing` | Skip creation; install Docker into an existing CTID | |
| `-y, --yes` | Do not ask for confirmation (unattended runs) | |
| `--dry-run` | Print all actions without executing them | |

The script creates **no** non-root users. Use `setup-lxc-dataset.sh --docker` if you want an app user added to the `docker` group after the fact.

### Notes

- The root password is fed to `chpasswd` on stdin, so it never appears in `ps` or shell history. `--root-password` exists for automation; prefer the hidden prompt.
- Docker in an unprivileged LXC needs `nesting=1,keyctl=1`, which the script sets. Do not remove them.
- The IP is picked by scanning the bridge's subnet from `.50` and skipping anything that answers ping or has an ARP entry. Nothing is reserved in DHCP, so add a DHCP reservation (or ensure the address is outside the pool) if you want it to stay stable.
- If the container gets no address, the script stops after 60s. Fix the config with `pct set <ctid> --net0 name=eth0,bridge=vmbr0,ip=192.168.0.50/24,gw=192.168.0.1`, then rerun with `--existing`.
- DNS is passed to the container from the host's `/etc/resolv.conf` (systemd-resolved's `127.0.0.53` stub is skipped), falling back to the gateway if the host has no usable resolver.

---

## setup-lxc-dataset.sh

Automates the setup required to mount a ZFS dataset into an unprivileged LXC container with correct ownership. Run on the Proxmox host as root.

**What it does:**
1. Creates a ZFS dataset under your pool (nested paths supported, e.g. `sping/docs`)
2. Creates any requested subdirectories on the host under the dataset
3. Adds mountpoint entries to the LXC config — one bind mount per subdir (or a single mount of the whole dataset if no subdirs are given)
4. Adds `lxc.idmap` lines to pass a UID/GID through to the host (so the LXC user can own the dataset)
5. Updates `/etc/subuid` and `/etc/subgid`
6. Sets ownership of the dataset (recursively) on the host
7. Starts the LXC and creates the user/group inside it
8. Optionally adds the user to the docker group

### Usage

**Interactive (curl):** run the script and answer the prompts:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/setup-lxc-dataset.sh)
```

**Non-interactive (curl):** pass flags directly:

```bash
# mounts /mnt/paperless/{conf,data,media,database} in the LXC
bash <(curl -fsSL https://raw.githubusercontent.com/samuel-ping/proxmox-scripts/main/setup-lxc-dataset.sh) \
  -c 101 -n paperless -a paperless -m /mnt/paperless --dirs conf,data,media,database --docker
```

**Direct:**

```bash
./setup-lxc-dataset.sh -c 101 -n paperless -a paperless -m /mnt/paperless \
  --dirs conf,data,media,database --docker
```

> **Note:** Use `bash <(curl ...)` (process substitution), not `bash -c "$(curl ...)"`. The latter disconnects stdin, causing interactive prompts to hang.

If any required flag is omitted, the script prompts for it. Each step also asks for confirmation before executing.

| Flag | Description | Default |
|------|-------------|---------|
| `-c, --ctid` | LXC container ID | prompted |
| `-n, --dataset` | Dataset name under the pool/parent (e.g. `docs` → `motherpool/sping/docs`; can nest further like `media/docs`) | prompted |
| `-a, --app` | App name — creates `APP-user` / `APP-users` in the LXC | prompted |
| `-p, --pool` | ZFS pool, or pool/parent dataset | `motherpool/sping` |
| `-m, --mountpoint` | Mount point inside LXC. With `--dirs`, the base each subdir mounts under; without, the full mount path | `/mnt` with `--dirs`, else `/mnt/<dataset>` |
| `--uid` | UID for the new LXC user | `1000` |
| `--gid` | GID for the new LXC group | `1000` |
| `--dirs` | Comma-separated subdirs; each becomes its own bind mount at `<mountpoint>/<subdir>` (e.g. `audiobooks,podcasts` → `/mnt/audiobooks`, `/mnt/podcasts`) | |
| `--docker` | Add user to docker group in LXC | |
| `--no-backup` | Disable backup for this mount point | |
| `--dry-run` | Print all actions without executing them | |

### Notes

- If `lxc.idmap` lines are already present in the container config, idmap setup is skipped. This is fine if you're adding a second dataset to the same LXC using the same UID — the existing mapping already covers it.
- If you need a different UID for a second dataset on the same LXC, you'll need to add an additional idmap hole manually.
- Use `--dry-run` to preview all changes before committing.
