#!/usr/bin/env bash
# Download the CList version pinned in versions.env into a folder, normally
# /srv/www/clist.<your-domain>. Usage: ./update-clist.sh <folder>
#
# setup.sh runs this for you; you only need it directly to refresh CList
# without re-running setup.sh.
#
# CList is fetched as a plain archive of one commit, not a git clone: kvstore
# rewrites defaults.js, which would leave a clone permanently "modified" and
# make every upgrade conflict.
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -eq 1 ] || die "Usage: $0 <folder>   (e.g. /srv/www/clist.example.org)"
dest=$1

# shellcheck source=versions.env
. "$(dirname "$0")/versions.env"
[[ $CLIST_COMMIT =~ ^[0-9a-f]{40}$ ]] || die "CLIST_COMMIT in versions.env must be a full 40-character commit id."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading CList $CLIST_COMMIT..."
curl -fsSL "https://github.com/Downes/CList/archive/$CLIST_COMMIT.tar.gz" -o "$tmp/clist.tar.gz"
mkdir "$tmp/files"
tar -xzf "$tmp/clist.tar.gz" -C "$tmp/files" --strip-components=1 --no-same-owner
[ -f "$tmp/files/index.html" ] || die "The download does not look like CList (no index.html)."

mkdir -p "$dest"
# Update the existing folder in place rather than swapping in a new one:
# kvstore is attached to this folder itself, and would keep seeing the old
# one until restarted. defaults.js is left alone because kvstore owns it (it
# is regenerated on every kvstore start and admin save).
rsync -a --delete --exclude /defaults.js "$tmp/files/" "$dest/"
# First install only: start from the stock file until kvstore writes its own
[ -f "$dest/defaults.js" ] || cp "$tmp/files/defaults.js" "$dest/"

# Record what is installed (a dotfile, so Caddy does not serve it)
echo "$CLIST_COMMIT" > "$dest/.clist-commit"
echo "CList files in $dest are up to date."
