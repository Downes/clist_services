# CList services

Run your own [CList](https://github.com/Downes/CList) with its own account server
([kvstore](https://github.com/Downes/kvstore)) on a VPS, using Docker and Caddy
(automatic HTTPS).

- `https://clist.<your-domain>`: the CList app (static files)
- `https://kvstore.<your-domain>`: accounts and encrypted credential storage

**Start with the guide: [docs/guide.md](docs/guide.md).** It covers securing the
VPS (SSH keys, firewall, updates), installing Docker, running `setup.sh`,
first login, upgrades and backups.

## Where it installs

The same layout as the original CList services server, one folder per part:

| Folder | Contents |
|--------|----------|
| `/srv/proxy` | Caddy (compose file, Caddyfile, certificates in `data/`) |
| `/srv/apps/kvstore` | kvstore (compose files; accounts and keys in `data/`) |
| `/srv/www/clist.<your-domain>` | CList's web files |
| `/srv/shared/clist_services` | This installer |

## What's here

| File | Purpose |
|------|---------|
| `setup.sh` | Asks for your domain, admin username(s) and email; writes the files under `/srv`; starts everything. Safe to re-run; re-running is also how you upgrade. |
| `update-clist.sh` | Downloads the pinned CList version into a folder (run by `setup.sh`). |
| `versions.env` | The pinned CList and kvstore commits. |
| `proxy/` | Caddy's compose file and Caddyfile template, copied to `/srv/proxy`. Only Caddy publishes ports (80/443). |
| `apps/kvstore/` | kvstore's compose file, copied to `/srv/apps/kvstore`. |

`setup.sh` keeps your answers in `site.conf` (not committed). The files it writes
under `/srv` start with a "Managed by clist_services setup.sh" line, and it
refuses to overwrite any file without that line. There are no secrets to set:
kvstore creates its own secret key on first start.

This installs CList and kvstore only. CList's add-on services (collaborative
editing, chat, annotations, surveys, and more) are planned as later additions,
each in its own `/srv/apps/<name>` folder; until then a new server leaves those
features switched off.
