#!/usr/bin/env bash
# Configure and start a CList services server (Caddy + kvstore + CList).
#
# Safe to re-run: it offers your previous answers as defaults, regenerates the
# per-server files (site.conf, compose.override.yml, Caddyfile) and restarts
# the stack. It never touches the data volumes.
set -euo pipefail
cd "$(dirname "$0")"

die()  { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }

# --- Prerequisites --------------------------------------------------------
for cmd in docker curl tar rsync git; do
    command -v "$cmd" >/dev/null || die "'$cmd' is not installed. See docs/guide.md, Prerequisites."
done
docker compose version >/dev/null 2>&1 || die "The Docker Compose plugin is missing. See docs/guide.md, Prerequisites."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker. Add your user to the 'docker' group (then log out and in), or run with sudo."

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

cat > site.conf <<EOF
# Answers given to setup.sh on $now (public values, no secrets).
DOMAIN=$DOMAIN
ADMIN_USERNAMES=$ADMIN_USERNAMES
ACME_EMAIL=$ACME_EMAIL
EOF

cat > compose.override.yml <<EOF
# Written by setup.sh on $now. Re-run setup.sh rather than editing by hand.
# Everything here is public: a domain, usernames and a public GitHub commit.
# kvstore creates its own secret key in its data volume on first start.
services:
  kvstore:
    build: https://github.com/Downes/kvstore.git#$KVSTORE_COMMIT
    environment:
      ISSUER_URL: https://kvstore.$DOMAIN
      CORS_ORIGIN: https://clist.$DOMAIN
      ADMIN_USERNAMES: $ADMIN_USERNAMES
      ALLOWED_KVSTORE_URLS: https://kvstore.$DOMAIN
EOF

sed -e "s/__DOMAIN__/$DOMAIN/g" -e "s/__ACME_EMAIL__/$ACME_EMAIL/g" \
    Caddyfile.template > Caddyfile

# --- Fetch CList and start --------------------------------------------------
./update-clist.sh
docker compose up -d --build

# --- Confirm it answers ---------------------------------------------------
echo "Waiting for https://kvstore.$DOMAIN (certificates can take a minute)..."
for _ in $(seq 1 30); do
    if curl -fsS -o /dev/null "https://kvstore.$DOMAIN/.well-known/jwks.json"; then
        echo
        echo "Done. Open https://clist.$DOMAIN and register the admin account(s): $ADMIN_USERNAMES"
        echo "Choose 'kvstore.$DOMAIN' as the account server when you register."
        exit 0
    fi
    sleep 5
done
warn "kvstore did not answer over HTTPS yet. Check: docker compose logs caddy kvstore"
exit 1
