# homelab dashboard

A Camouflage-themed [Glance](https://github.com/glanceapp/glance) dashboard for
`home.samuelp.ing`. It replaces the old Homepage setup with a service directory
that separates public apps from LAN-only tools, keeps every address for a
service together, and pulls live Proxmox VE metrics.

![Home preview](docs/preview-home.png)

> The previews use sample PVE/PBS/Pi-hole data and sample LAN health
> responses. Public uptime checks point at the real public domains.

## What is in here

- **Public / LAN split** — two clearly separated sections with their own
  accent colour and address chips.
- **Multiple addresses per service** — each service can have a public URL, a
  local DNS name, and a raw IP. They stay on one card and are labelled
  `PUBLIC`, `LAN`, or `IP`.
- **Proxmox VE at a glance** — node CPU, RAM, root disk, uptime, and core count.
- **Top LXC consumers** — running containers sorted by CPU, with CPU/RAM bars
  and a `HOT` badge at 80% or above.
- **Storage and backups** — PVE storage pools and PBS datastore usage.
- **Public uptime and LAN health** — native Glance monitors.
- **Pi-hole stats** — queries, blocked percentage, 24-hour graph, and top
  blocked domains on the Infrastructure page.
- **Infrastructure page** — the full LXC table, PVE node summary, storage,
  backups, LAN health, and Pi-hole details.
- **Mobile support** — Glance's bottom navigation switches between the main
  column and the metrics column.

![Infrastructure preview](docs/preview-infrastructure.png)

## Files

```
homelab-dashboard/
├── docker-compose.yml
├── .env.example
├── config/
│   ├── glance.yml
│   └── assets/
│       ├── custom.css
│       ├── favicon.svg
│       └── services.json
└── docs/
    ├── preview-home.png
    └── preview-infrastructure.png
```

## Quick start

1. From the repo root, enter the dashboard directory and copy the environment
   file:

   ```sh
   cd homelab-dashboard
   cp .env.example .env
   $EDITOR .env
   ```

2. Start Glance:

   ```sh
   docker compose up -d
   ```

3. Open `http://<docker-host>:8080`.

4. Point `home.samuelp.ing` at it in Nginx Proxy Manager:

   - Forward hostname: the Docker host's LAN IP
   - Forward port: `8080` (or whatever you set `GLANCE_PORT` to)
   - Enable Websockets
   - Request a Let's Encrypt certificate
   - Optionally enable Access List / authentication

   `server.proxied: true` is already set in `config/glance.yml`, so Glance
   handles the `X-Forwarded-*` headers correctly.

## Proxmox VE API token

Glance needs a read-only token to call the PVE API.

1. In the PVE web UI, go to **Datacenter → Permissions → Users** and create a
   user such as `glance@pve` (or reuse an existing user).
2. Go to **Datacenter → Permissions → API Tokens → Add**:
   - User: `glance@pve`
   - Token ID: `dashboard`
   - Privilege separation: **on**
3. Copy the token secret. It is only shown once.
4. Go to **Datacenter → Permissions → Add → API Token Permission**:
   - Path: `/`
   - API token: `glance@pve!dashboard`
   - Role: `PVEAuditor`
5. Put the values in `.env`:

   ```dotenv
   PVE_URL=https://192.168.0.4:8006
   PVE_DISPLAY=192.168.0.4:8006
   PVE_TOKEN=glance@pve!dashboard=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
   ```

PVE uses an **equals sign** between the token ID and the secret. The API
endpoint uses a self-signed certificate by default, so the widgets set
`allow-insecure: true`.

## Proxmox Backup Server

The optional `Backups` widget reads
`/api2/json/status/datastore-usage`.

1. Create a PBS user/token with the `Audit` role on `/datastore`.
2. Put the values in `.env`:

   ```dotenv
   PBS_URL=https://192.168.0.33:8007
   PBS_TOKEN=backup@pbs!dashboard:xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
   ```

PBS uses a **colon** between the token ID and the secret. This is different
from PVE.

If you do not use PBS, remove the `Backups` widgets from `config/glance.yml`
(or leave them and accept an error card).

## Pi-hole

The dashboard assumes **Pi-hole v6** (password login):

```dotenv
PIHOLE_URL=http://pi.hole
PIHOLE_PASSWORD=your-pi-hole-admin-password
```

The Pi-hole hostname must resolve from inside the Glance container. If it does
not, use the Pi-hole IP instead:

```dotenv
PIHOLE_URL=http://192.168.0.2
```

For **Pi-hole v5**, change both `dns-stats` widgets in `config/glance.yml`:

```yaml
- type: dns-stats
  title: Pi-hole
  service: pihole
  url: ${PIHOLE_URL}
  token: ${PIHOLE_TOKEN}
```

Then add `PIHOLE_TOKEN=...` to `.env`. The v5 token is the API token from
**Settings → API / Web interface**.

If you do not use Pi-hole, remove the `dns-stats` widgets and the Pi-hole
entry from the `LAN health` monitor.

## Editing services

Everything in the service directory lives in
`config/assets/services.json`. Glance fetches it through
`http://localhost:${GLANCE_PORT}/assets/services.json` and caches it for one
minute.

Each section has an `id`, an `index`, a `title`, a `subtitle`, and a `services`
array. Each service looks like this:

```json
{
  "name": "Photos",
  "app": "Immich · photo & video library",
  "icon": "https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/immich.svg",
  "primary": "https://photos.samuelp.ing",
  "addresses": [
    {
      "kind": "public",
      "url": "https://photos.samuelp.ing",
      "display": "photos.samuelp.ing"
    }
  ]
}
```

Optional fields:

- `featured: true` — gives the card a stronger accent border, a lighter
  widget background, and a slim left accent.
- `badge: "HOST"` — adds a small label to the card (`HOST`, `BACKUP`, `DNS`,
  etc.).

### Multiple addresses

Add more objects to `addresses`. The `kind` controls the chip colour:

- `public` — pale sage, for a public domain
- `lan` — darker sage, for local DNS such as `pi.hole`
- `ip` — blue-gray, for a raw IP and port

Example with a public URL and a LAN alias:

```json
{
  "name": "Photos",
  "app": "Immich · photo & video library",
  "icon": "https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/immich.svg",
  "primary": "https://photos.samuelp.ing",
  "addresses": [
    {
      "kind": "public",
      "url": "https://photos.samuelp.ing",
      "display": "photos.samuelp.ing"
    },
    {
      "kind": "lan",
      "url": "http://photos.lan",
      "display": "photos.lan"
    }
  ]
}
```

The card's main link is `primary`; every address is a separate link. All
links open in a new tab.

### Adding a service

1. Add the object to the `services` array in the right section.
2. Pick an icon URL. The dashboard uses
   [Simple Icons](https://simpleicons.org/) and
   [Material Design Icons](https://pictogrammers.com/library/mdi/).
3. Reload the page. The widget cache is one minute; restarting Glance is not
   required.

Icons are rendered with CSS masks, so any SVG is tinted to the section colour.
If an icon URL 404s, the card shows an empty icon square but the link still
works.

## Theme

The theme is defined in two places:

- `config/glance.yml` — Glance's HSL theme values and branding.
- `config/assets/custom.css` — the full visual layer (hero, cards, bars,
  spacing, responsive rules).

The palette is the documented Glance **Camouflage** theme:

```yaml
theme:
  background-color: 186 21 20
  primary-color: 97 13 80
  contrast-multiplier: 1.2
```

The native widgets use those values directly. The custom cards use matching
derived shades, exposed as CSS variables at the top of `custom.css`:

```css
--hb-bg: #283c3e;             /* Camouflage background */
--hb-surface: #2a3f41;        /* derived widget background */
--hb-surface-hover: #30474a;  /* hover and PVE shortcut */
--hb-text: #e0eaeb;           /* primary text */
--hb-muted: #a1bfc2;          /* secondary text */
--hb-accent: #cad3c5;         /* Camouflage primary — public */
--hb-accent-2: #a3b19a;       /* darker primary — LAN */
--hb-teal: #8fb0b3;           /* blue-gray — IP and storage bars */
--hb-warn: #e87d7d;           /* negative red — hot values */
--hb-danger: #e87d7d;         /* negative red — errors */
```

The palette is deliberately flat: no colour gradients or textures, only solid
surfaces, blue-gray borders, translucent primary-tinted tags, and red `HOT`
badges.

The `HOT` threshold for LXC metrics is 80%. It appears in the `ge ... 80`
checks throughout `glance.yml` (LXC bars, the LXC table, PVE node metrics,
storage, and backups). Change them together if you want a different threshold.

## Optional: authentication

Glance can protect the dashboard with a password. Generate the values on the
Docker host:

```sh
docker run --rm glanceapp/glance:v0.8.8 secret:make
docker run --rm glanceapp/glance:v0.8.8 password:hash 'your-password'
```

Then uncomment the `auth` block in `config/glance.yml` and replace the
placeholders with the generated values:

```yaml
auth:
  secret-key: <generated-secret>
  users:
    sam:
      password-hash: <generated-password-hash>
```

Do not put `${...}` placeholders in commented YAML lines. Glance expands
environment variables before parsing, so an unset variable in a comment still
causes a startup error.

## Optional: Change Detection

There is a commented `change-detection` widget at the bottom of the
Infrastructure page. To enable it, add the URL and API token to `.env`:

```dotenv
CHANGE_DETECTION_URL=http://change.detection
CHANGE_DETECTION_TOKEN=your-api-token
```

Then uncomment the widget and replace the placeholders in `glance.yml`.

## Troubleshooting

### `Config has errors: parsing variable: environment variable ... not found`

Glance expands every `${VAR}` in the config, including commented lines. Make
sure every referenced variable exists in `.env`, or replace the placeholder
with a literal value.

### PVE widget says `PVE API: 401 Unauthorized`

- The token format must be `PVEAPIToken=user@realm!tokenid=secret` (equals
  sign).
- The token needs the `PVEAuditor` role on `/`.
- If the token was created with privilege separation, the API token permission
  must be added separately from the user permission.

### PVE widget says `PVE API: 500` or a TLS error

- Use `https://` and keep `allow-insecure: true` for the self-signed
  certificate.
- Check that the Glance container can reach the PVE host on port 8006.

### PBS widget says `PBS API: 401 Unauthorized`

- The PBS token format is `PBSAPIToken=user@realm!tokenid:secret` (**colon**).
- The token needs the `Audit` role on the datastore path.

### Pi-hole widget says `fetching session ID`

- Check `PIHOLE_URL` and `PIHOLE_PASSWORD`.
- Pi-hole v6 uses `/api/auth`; Pi-hole v5 uses the older API and needs
  `service: pihole` plus `token`.
- If `pi.hole` does not resolve inside the container, use the Pi-hole IP.

### LAN health shows errors for `book.stack`, `ngin.x`, etc.

Those names come from local DNS. The Glance container must use Pi-hole (or
another local resolver) as its DNS server. Add a `dns:` entry to the Glance
service in `docker-compose.yml`:

```yaml
services:
  glance:
    dns:
      - 192.168.0.2
```

### The service directory does not update

The `custom-api` widget caches `services.json` for one minute. Wait a minute or
restart Glance. If you changed the JSON syntax, validate it:

```sh
python3 -m json.tool config/assets/services.json > /dev/null
```

### The clock is in UTC

Set `TZ` in `.env` (for example `America/New_York` or `Europe/London`) and
restart the container. The clock and Pi-hole graph labels use it.

## Security notes

- The PVE and PBS tokens are read-only (`PVEAuditor` / `Audit`). Do not use a
  root token.
- `.env` is ignored by git. Do not commit it.
- If you expose the dashboard publicly, enable Glance authentication or put it
  behind an Nginx Proxy Manager access list. The service links themselves are
  not secrets, but the PVE/PBS/Pi-hole widgets are.
- Glance's `allow-insecure: true` is only for the self-signed PVE/PBS
  certificates on the LAN.

## Updating

The compose file pins `glanceapp/glance:v0.8.8`. To update:

```sh
docker compose pull
docker compose up -d
```

Check the Glance release notes for config changes before jumping versions.
