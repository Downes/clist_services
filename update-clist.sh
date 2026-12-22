#!/usr/bin/env bash
# Download the CList version pinned in versions.env into ./clist.
#
# CList is fetched as a plain archive of one commit, not a git clone: kvstore
# rewrites clist/defaults.js, which would leave a clone permanently "modified"
# and make every upgrade conflict. Run by setup.sh; run it yourself after
# changing CLIST_COMMIT (see "Upgrading" in docs/guide.md).
set -euo pipefail
cd "$(dirname "$0")"

die() { echo "ERROR: $*" >&2; exit 1; }

# shellcheck source=versions.env
. ./versions.env
[[ $CLIST_COMMIT =~ ^[0-9a-f]{40}$ ]] || die "CLIST_COMMIT in versions.env must be a full 40-character commit id."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading CList $CLIST_COMMIT..."
curl -fsSL "https://github.com/Downes/CList/archive/$CLIST_COMMIT.tar.gz" -o "$tmp/clist.tar.gz"
mkdir "$tmp/files"
tar -xzf "$tmp/clist.tar.gz" -C "$tmp/files" --strip-components=1 --no-same-owner
[ -f "$tmp/files/index.html" ] || die "The download does not look like CList (no index.html)."

mkdir -p clist
# Update the existing directory in place rather than swapping in a new one:
# the running containers are attached to this directory itself, and would
# keep seeing the old one until restarted. defaults.js is left alone because
# kvstore owns it (it is regenerated on every kvstore start and admin save).
rsync -a --delete --exclude /defaults.js "$tmp/files/" clist/
# First install only: start from the stock file until kvstore writes its own
[ -f clist/defaults.js ] || cp "$tmp/files/defaults.js" clist/

# Record what is installed (a dotfile, so Caddy does not serve it)
echo "$CLIST_COMMIT" > clist/.clist-commit
echo "CList files are up to date."
