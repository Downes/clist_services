#!/usr/bin/env bash
# Configure and start a CList services server (Caddy + kvstore + CList).
#
# Lays the server out the same way as the original CList services server:
#   /srv/proxy                 Caddy (compose.yml, Caddyfile, certificates in data/)
#   /srv/apps/kvstore          kvstore (compose.yml, compose.override.yml, data/)
#   /srv/www/clist.<domain>    CList's web files
#   /srv/shared/clist_services this installer (site.conf keeps your answers)
#
# Safe to re-run, and re-running is also how you upgrade: it offers your
# previous answers as defaults, rewrites the files it manages, updates CList,
# rebuilds kvstore if its pinned version changed, and reloads Caddy. It never
# touches the data/ folders.
set -euo pipefail
cd "$(dirname "$0")"
SRV=/srv

die()  { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }

# --- Prerequisites --------------------------------------------------------
for cmd in docker curl tar rsync git; do
    command -v "$cmd" >/dev/null || die "'$cmd' is not installed. See docs/guide.md, Prerequisites."
done
docker compose version >/dev/null 2>&1 || die "The Docker Compose plugin is missing. See docs/guide.md, Prerequisites."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker. If you just ran 'sudo usermod -aG docker \$USER', log out and back in (or run 'newgrp docker'), then run ./setup.sh again. See docs/guide.md, part 3."
[ -w "$SRV" ] || die "You can't write to $SRV. Run: sudo chown \"\$USER\": $SRV   (see docs/guide.md, part 4)"

# shellcheck source=versions.env
. ./versions.env
case "$KVSTORE_COMMIT $CLIST_COMMIT" in
    *TODO*) die "versions.env still has placeholder commits." ;;
esac

# --- Questions --------------------------------------------------------------
# Previous answers, if this is a re-run
DOMAIN=""; ADMIN_USERNAMES=""; ACME_EMAIL=""
# shellcheck disable=SC1091
[ -f site.conf ] && . ./site.conf

# Ask until the answer matches the pattern; the patterns also guarantee the
# values are safe to write into YAML and the Caddyfile unquoted.
ask() {
    local var=$1 prompt=$2 pattern=$3 hint=$4 current=${!1} answer
    while true; do
        read -r -p "$prompt${current:+ [$current]}: " answer
        answer=${answer:-$current}
        if [[ $answer =~ $pattern ]]; then printf -v "$var" '%s' "$answer"; return; fi
        echo "  $hint"
    done
}

echo "CList services setup. Press Enter to keep a value shown in [brackets]."
ask DOMAIN "Base domain (CList will be at clist.<domain>, kvstore at kvstore.<domain>)" \
    '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$' \
    "Use a lowercase domain name such as example.org."
ask ADMIN_USERNAMES "Admin username(s), comma-separated (register these in CList after setup)" \
    '^[a-z0-9][a-z0-9._-]{2,31}(,[a-z0-9][a-z0-9._-]{2,31})*$' \
    "Usernames are 3-32 characters: lowercase letters, digits, . _ - (no spaces)."
ask ACME_EMAIL "Email for Let's Encrypt certificate notices" \
    '^[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}$' \
    "Enter a valid email address."

# --- DNS check --------------------------------------------------------------
# Compare what the names resolve to with this machine's own addresses (no
# outside lookup service). A mismatch is only a warning: a server behind NAT
# or a proxy can be correct and still differ.
local_ips=$(ip -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 || true)
dns_ok=1
for host in "clist.$DOMAIN" "kvstore.$DOMAIN"; do
    resolved=$(getent ahosts "$host" | awk '{print $1}' | sort -u || true)
    if [ -z "$resolved" ]; then
        warn "$host does not resolve yet."; dns_ok=0; continue
    fi
    match=0
    for ip in $resolved; do grep -qxF "$ip" <<<"$local_ips" && match=1; done
    [ "$match" = 1 ] || { warn "$host resolves to $(echo $resolved) — not an address of this server."; dns_ok=0; }
done
if [ "$dns_ok" = 0 ]; then
    echo "Caddy cannot get certificates until both names point at this server."
    read -r -p "Continue anyway? [y/N]: " go
    [[ $go =~ ^[Yy]$ ]] || exit 1
fi

# --- Write the per-server files -------------------------------------------
now=$(date -u +%Y-%m-%dT%H:%MZ)
MARK="Managed by clist_services setup.sh"
CLIST_DIR=$SRV/www/clist.$DOMAIN

# Write a file setup.sh manages, but never overwrite one someone else made
# (e.g. a /srv/proxy that already serves other sites on this machine).
install_managed() {  # <target>; content on stdin
    local target=$1
    if [ -f "$target" ] && ! grep -qF "$MARK" "$target"; then
        die "$target exists and was not written by this installer. Move it aside (or merge it by hand), then re-run."
    fi
    mkdir -p "$(dirname "$target")"
    cat > "$target"
}

cat > site.conf <<EOF
# Answers given to setup.sh on $now (public values, no secrets).
DOMAIN=$DOMAIN
ADMIN_USERNAMES=$ADMIN_USERNAMES
ACME_EMAIL=$ACME_EMAIL
EOF

# Caddy
install_managed "$SRV/proxy/compose.yml" < proxy/compose.yml
sed -e "s/__DOMAIN__/$DOMAIN/g" -e "s/__ACME_EMAIL__/$ACME_EMAIL/g" \
    proxy/Caddyfile.template | install_managed "$SRV/proxy/Caddyfile"

# kvstore
install_managed "$SRV/apps/kvstore/compose.yml" < apps/kvstore/compose.yml
install_managed "$SRV/apps/kvstore/compose.override.yml" <<EOF
# $MARK on $now. Re-run setup.sh rather than editing by hand.
# Everything here is public: a domain, usernames and a public GitHub commit.
# kvstore creates its own secret key in ./data on first start.
services:
  kvstore:
    build: https://github.com/Downes/kvstore.git#$KVSTORE_COMMIT
    volumes:
      # Read-write, so kvstore can regenerate defaults.js (whole folder,
      # because the atomic rename needs the temp file beside the target)
      - $CLIST_DIR:/clist_static
    environment:
      ISSUER_URL: https://kvstore.$DOMAIN
      CORS_ORIGIN: https://clist.$DOMAIN
      ADMIN_USERNAMES: $ADMIN_USERNAMES
      ALLOWED_KVSTORE_URLS: https://kvstore.$DOMAIN
      # Add-on services CList uses. Blank means this server doesn't offer it, so
      # CList leaves it out. Admins can fill these in later under Admin -> KVStore
      # (the saved value then wins over these).
      DEFAULT_PASTEBIN: ""
      DEFAULT_SURVEY: ""
      DEFAULT_ANNOTATIONS: ""
      DEFAULT_COLLAB: ""
      DEFAULT_DISCUSSIONS: ""
      DEFAULT_PROXYP: ""
      DEFAULT_PWS: ""
      DEFAULT_SERVER_STATUS: ""
      # Public RSS collections (e.g. the CList changelog) shown to every visitor.
      # This one is open to any CList by design; set it to "" to turn it off.
      DEFAULT_LOCALRSS: https://localrss.downes.ca
EOF

# --- Fetch CList and start --------------------------------------------------
# Create the data folders as you, so Docker doesn't create them as root
mkdir -p "$SRV/proxy/data" "$SRV/proxy/config" "$SRV/apps/kvstore/data"
./update-clist.sh "$CLIST_DIR"

# The shared network every app joins so Caddy can reach it by name
docker network inspect web >/dev/null 2>&1 || docker network create web >/dev/null

(cd "$SRV/apps/kvstore" && docker compose up -d --build)
(cd "$SRV/proxy" && docker compose up -d)
# Caddy doesn't notice a changed Caddyfile by itself. Pipe it in rather than
# pointing at the mounted file, which can be a stale copy after a rewrite.
(cd "$SRV/proxy" && docker compose exec -T caddy \
    caddy reload --config /dev/stdin --adapter caddyfile < Caddyfile) \
    || die "Caddy rejected the Caddyfile. Check: cd $SRV/proxy && docker compose logs caddy"

# --- Confirm it answers ---------------------------------------------------
echo "Waiting for https://kvstore.$DOMAIN (certificates can take a minute)..."
for _ in $(seq 1 30); do
    if curl -fsS -o /dev/null "https://kvstore.$DOMAIN/.well-known/jwks.json"; then
        echo
        echo "Done. Open https://clist.$DOMAIN and register the admin account(s): $ADMIN_USERNAMES"
        echo "Choose 'kvstore.$DOMAIN' as the account server when you register."
        echo
        echo "Installed: CList and kvstore only (other services are not part of this installer yet)."
        echo "Where things are:"
        echo "  $SRV/proxy                Caddy: compose.yml, Caddyfile, certificates in data/"
        echo "  $SRV/apps/kvstore         kvstore: compose files; data/ holds accounts, settings"
        echo "                            and keys - back it up (read with sudo)"
        echo "  $CLIST_DIR  CList's web files"
        echo "  $PWD  this installer; re-run ./setup.sh here to upgrade"
        echo "Status: docker ps    Logs: cd $SRV/apps/kvstore && docker compose logs"
        exit 0
    fi
    sleep 5
done
warn "kvstore did not answer over HTTPS yet. Check: cd $SRV/proxy && docker compose logs caddy"
warn "and: cd $SRV/apps/kvstore && docker compose logs"
exit 1
