#!/usr/bin/env bash
# Configure and start a CList services server: Caddy, CList, kvstore and the
# add-on services (annotations, collab, discord bridge, discussions, LaTeX
# compiler, LocalRSS, pastebin, proxyp, survey).
#
# Lays the server out the same way as the original CList services server:
#   /srv/proxy                 Caddy (compose.yml, Caddyfile, certificates in data/)
#   /srv/apps/<service>        one folder per service (compose.yml,
#                              compose.override.yml, data/)
#   /srv/www/clist.<domain>    CList's web files
#   /srv/shared/clist_services this installer (site.conf keeps your answers)
#
# Safe to re-run, and re-running is also how you upgrade: it offers your
# previous answers as defaults, rewrites the files it manages, updates CList,
# rebuilds any service whose pinned version changed, and reloads Caddy. It
# never touches the data/ folders.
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
for v in KVSTORE_COMMIT CLIST_COMMIT ANNOTATIONS_COMMIT COLLAB_COMMIT \
         DISCORD_BRIDGE_COMMIT DISCUSSIONS_COMMIT LATEX_COMPILE_COMMIT \
         LOCALRSS_COMMIT PASTEBIN_COMMIT PROXYP_COMMIT SURVEY_COMMIT; do
    [[ ${!v:-} =~ ^[0-9a-f]{40}$ ]] || die "versions.env: $v is missing or not a full commit id."
done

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
ask DOMAIN "Base domain (CList will be at clist.<domain>, kvstore at kvstore.<domain>, and so on)" \
    '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$' \
    "Use a lowercase domain name such as example.org."
ask ADMIN_USERNAMES "Admin username(s), comma-separated (register these in CList after setup)" \
    '^[a-z0-9][a-z0-9._-]{2,31}(,[a-z0-9][a-z0-9._-]{2,31})*$' \
    "Usernames are 3-32 characters: lowercase letters, digits, . _ - (no spaces)."
ask ACME_EMAIL "Email for Let's Encrypt certificate notices" \
    '^[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}$' \
    "Enter a valid email address."

# --- DNS check --------------------------------------------------------------
# Every web address this server answers, <name>.<domain>. A wildcard DNS
# record (*.<domain>) covers them all; see docs/guide.md, part 1.
HOSTS="clist kvstore annotations collab discord discussions texcompile localrss pastebin proxyp survey"

# Compare what the names resolve to with this machine's own addresses (no
# outside lookup service). A mismatch is only a warning: a server behind NAT
# or a proxy can be correct and still differ.
local_ips=$(ip -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 || true)
dns_ok=1
for name in $HOSTS; do
    host=$name.$DOMAIN
    resolved=$(getent ahosts "$host" | awk '{print $1}' | sort -u || true)
    if [ -z "$resolved" ]; then
        warn "$host does not resolve yet."; dns_ok=0; continue
    fi
    match=0
    for ip in $resolved; do grep -qxF "$ip" <<<"$local_ips" && match=1; done
    [ "$match" = 1 ] || { warn "$host resolves to $(echo $resolved) — not an address of this server."; dns_ok=0; }
done
if [ "$dns_ok" = 0 ]; then
    echo "Caddy cannot get certificates until every name points at this server."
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
# DOMAIN_RE: the domain with its dots escaped, for the Caddyfile's regular
# expressions (the extra backslashes survive sed's own unescaping)
sed -e "s/__DOMAIN_RE__/${DOMAIN//./\\\\.}/g" -e "s/__DOMAIN__/$DOMAIN/g" \
    -e "s/__ACME_EMAIL__/$ACME_EMAIL/g" \
    proxy/Caddyfile.template | install_managed "$SRV/proxy/Caddyfile"

# kvstore
# Several hosts, not one, so no host becomes central (draft
# host-agreements.md 5.3.6); never this server's own kvstore
SUGGESTED_HOSTS=""
for h in https://kvstore.mooc.ca https://kvstore.downes.ca \
         https://kvstore.fallacies.ca; do
    [ "$h" = "https://kvstore.$DOMAIN" ] ||
        SUGGESTED_HOSTS="${SUGGESTED_HOSTS:+$SUGGESTED_HOSTS,}$h"
done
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
      # Hosts Admin -> Host agreements suggests asking for an agreement.
      # Suggestions only: nothing is sent until an admin asks. Change them
      # under Admin -> KVStore ("Suggested hosts").
      SUGGESTED_HOSTS: $SUGGESTED_HOSTS
      # The add-on services CList offers, all installed by setup.sh on this
      # server. A blank address means this server doesn't offer that service,
      # and CList leaves it out. An admin can change an address under
      # Admin -> KVStore; the saved value then wins over the one here.
      DEFAULT_ANNOTATIONS: https://annotations.$DOMAIN
      DEFAULT_COLLAB: https://collab.$DOMAIN
      DEFAULT_DISCORD_BRIDGE: https://discord.$DOMAIN
      DEFAULT_DISCUSSIONS: https://discussions.$DOMAIN
      DEFAULT_LATEX_COMPILE: https://texcompile.$DOMAIN
      DEFAULT_LOCALRSS: https://localrss.$DOMAIN
      DEFAULT_PASTEBIN: https://pastebin.$DOMAIN
      DEFAULT_PROXYP: https://proxyp.$DOMAIN
      DEFAULT_SURVEY: https://survey.$DOMAIN
      # Not installed by setup.sh
      DEFAULT_PWS: ""
      DEFAULT_SERVER_STATUS: ""
EOF

# The add-on services: the fixed compose.yml from apps/<folder>/, plus a
# compose.override.yml with this server's values and the pinned commit.
write_service() {  # <folder> <repo> <commit> <compose service>...; environment lines on stdin
    local folder=$1 repo=$2 commit=$3 env s
    shift 3
    env=$(cat)
    install_managed "$SRV/apps/$folder/compose.yml" < "apps/$folder/compose.yml"
    {
        echo "# $MARK on $now. Re-run setup.sh rather than editing by hand."
        echo "# Everything here is public: addresses, usernames and a public GitHub commit."
        echo "services:"
        for s in "$@"; do
            echo "  $s:"
            echo "    build: https://github.com/Downes/$repo.git#$commit"
            if [ -n "$env" ]; then
                echo "    environment:"
                sed 's/^/      /' <<<"$env"
            fi
        done
    } | install_managed "$SRV/apps/$folder/compose.override.yml"
    # Create the data folder as you, so Docker doesn't create it as root
    mkdir -p "$SRV/apps/$folder/data"
}
KV=https://kvstore.$DOMAIN

write_service annotations Annotations "$ANNOTATIONS_COMMIT" annotations <<EOF
KVSTORE_URL: $KV
BASE_URL: https://annotations.$DOMAIN
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
write_service collab collab "$COLLAB_COMMIT" collab <<EOF
KVSTORE_URL: $KV
# The live-editing connection address CList is told to use
SERVER_WS_URL: wss://collab.$DOMAIN
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
# The bridge's admin is whoever holds the Discord bot token; only these
# usernames may connect the first bot, which claims the bridge
write_service discord_bridge discord_bridge "$DISCORD_BRIDGE_COMMIT" discord_bridge discord_bridge_bot <<EOF
KVSTORE_URL: $KV
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
write_service discussions Discussions "$DISCUSSIONS_COMMIT" discussions <<EOF
KVSTORE_URL: $KV
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
write_service latex_compile latex_compile "$LATEX_COMPILE_COMMIT" latex_compile <<EOF
KVSTORE_URL: $KV
EOF
write_service localrss_reader localrss_reader "$LOCALRSS_COMMIT" localrss <<EOF
# kvstore servers trusted to vouch for the admins named below; also the
# login page's account-server list (first = default)
RSS_ALLOWED_KVSTORE_URLS: $KV
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
write_service pastebin pastebin "$PASTEBIN_COMMIT" pastebin <<EOF
KVSTORE_URL: $KV
BASE_URL: https://pastebin.$DOMAIN
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
# Proxyp reaches kvstore over the internal network (set in its compose.yml)
write_service proxyp proxyp "$PROXYP_COMMIT" proxyp <<EOF
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
write_service survey survey "$SURVEY_COMMIT" survey <<EOF
KVSTORE_URL: $KV
ALLOWED_KVSTORE_URLS: $KV
BASE_URL: https://survey.$DOMAIN
CLIST_URL: https://clist.$DOMAIN
ADMIN_USERNAMES: $ADMIN_USERNAMES
EOF
SERVICES="annotations collab discord_bridge discussions latex_compile localrss_reader pastebin proxyp survey"

# --- Fetch CList and start --------------------------------------------------
# Create the data folders as you, so Docker doesn't create them as root
mkdir -p "$SRV/proxy/data" "$SRV/proxy/config" "$SRV/apps/kvstore/data"
./update-clist.sh "$CLIST_DIR"

# The shared network every app joins so Caddy can reach it by name
docker network inspect web >/dev/null 2>&1 || docker network create web >/dev/null

(cd "$SRV/apps/kvstore" && docker compose up -d --build)
# Each service is built from GitHub; the first run takes a while (several minutes
# for collab, proxyp and latex_compile). One failing doesn't stop the others.
FAILED=""
for folder in $SERVICES; do
    echo "Building and starting $folder..."
    (cd "$SRV/apps/$folder" && docker compose up -d --build) || {
        warn "$folder did not start. Check: cd $SRV/apps/$folder && docker compose logs"
        FAILED="$FAILED $folder"
    }
done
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
        echo "Installed: CList, kvstore and $SERVICES"
        [ -n "$FAILED" ] && warn "These did not start:$FAILED (see the warnings above)"
        echo "Where things are:"
        echo "  $SRV/proxy                Caddy: compose.yml, Caddyfile, certificates in data/"
        echo "  $SRV/apps/kvstore         kvstore: compose files; data/ holds accounts, settings"
        echo "                            and keys - back it up (read with sudo)"
        echo "  $SRV/apps/<service>       each other service: compose files and its data/ folder"
        echo "  $CLIST_DIR  CList's web files"
        echo "  $PWD  this installer; re-run ./setup.sh here to upgrade"
        echo "Status: docker ps    Logs: cd $SRV/apps/<service> && docker compose logs"
        [ -z "$FAILED" ] || exit 1
        exit 0
    fi
    sleep 5
done
warn "kvstore did not answer over HTTPS yet. Check: cd $SRV/proxy && docker compose logs caddy"
warn "and: cd $SRV/apps/kvstore && docker compose logs"
exit 1
