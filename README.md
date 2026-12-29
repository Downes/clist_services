# CList services

Run your own [CList](https://github.com/Downes/CList) with its own account server
([kvstore](https://github.com/Downes/kvstore)) and add-on services on a VPS,
using Docker and Caddy (automatic HTTPS).

- `https://clist.<your-domain>`: the CList app (static files)
- `https://kvstore.<your-domain>`: accounts and encrypted credential storage
- `annotations.`, `collab.`, `discord.`, `discussions.`, `texcompile.`,
  `localrss.`, `pastebin.`, `proxyp.`, `survey.` `<your-domain>`: the add-on
  services (annotations, collaborative editing, Discord bridge, chat, LaTeX to
  PDF, RSS reading, pastebin, web proxy, surveys)

**Start with the guide: [docs/guide.md](docs/guide.md).** It covers securing the
VPS (SSH keys, firewall, updates), installing Docker, running `setup.sh`,
first login, upgrades and backups.

## Where it installs

The same layout as the original CList services server, one folder per part:

| Folder | Contents |
|--------|----------|
| `/srv/proxy` | Caddy (compose file, Caddyfile, certificates in `data/`) |
| `/srv/apps/kvstore` | kvstore (compose files; accounts and keys in `data/`) |
| `/srv/apps/<service>` | Each add-on service (compose files; its data in `data/`) |
| `/srv/www/clist.<your-domain>` | CList's web files |
| `/srv/shared/clist_services` | This installer |

## What's here

| File | Purpose |
|------|---------|
| `setup.sh` | Asks for your domain, admin username(s) and email; writes the files under `/srv`; starts everything. Safe to re-run; re-running is also how you upgrade. |
| `update-clist.sh` | Downloads the pinned CList version into a folder (run by `setup.sh`). |
| `versions.env` | The pinned commit of CList and of each service. |
| `proxy/` | Caddy's compose file and Caddyfile template, copied to `/srv/proxy`. Only Caddy publishes ports (80/443). |
| `apps/<service>/` | Each service's compose file, copied to `/srv/apps/<service>`. |

`setup.sh` keeps your answers in `site.conf` (not committed). The files it writes
under `/srv` start with a "Managed by clist_services setup.sh" line, and it
refuses to overwrite any file without that line. There are no secrets to set:
the services create their own keys on first start. (The Discord bridge stays
idle until an admin, logged in to CList, gives it a Discord bot token; that
first bot claims it. See the guide, part 5.)

Not installed: PWS and Server Status, which CList hides on a server that
doesn't offer them.
