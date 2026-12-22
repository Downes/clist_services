# CList services

Run your own [CList](https://github.com/Downes/CList) with its own account server
([kvstore](https://github.com/Downes/kvstore)) on a VPS, using Docker and Caddy
(automatic HTTPS).

- `https://clist.<your-domain>`: the CList app (static files)
- `https://kvstore.<your-domain>`: accounts and encrypted credential storage

**Start with the guide: [docs/guide.md](docs/guide.md).** It covers securing the
VPS (SSH keys, firewall, updates), installing Docker, running `setup.sh`,
first login, upgrades and backups.

## What's here

| File | Purpose |
|------|---------|
| `setup.sh` | Asks for your domain, admin username(s) and email; writes the per-server files; starts everything. Safe to re-run. |
| `update-clist.sh` | Downloads the pinned CList version into `clist/`. |
| `versions.env` | The pinned CList and kvstore commits. |
| `compose.yml` | Caddy + kvstore. Only Caddy publishes ports (80/443). |
| `Caddyfile.template` | Web server configuration, filled in by `setup.sh`. |

`setup.sh` writes `site.conf`, `compose.override.yml` and `Caddyfile`; all three
are specific to one server and are not committed. There are no secrets to set:
kvstore creates its own secret key on first start.

Optional add-on services (collaborative editing, annotations, surveys, and more)
are planned as later additions.
