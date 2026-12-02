#!/usr/bin/env bash
# Packs module/ into an installable zip and stamps its version.
#
# Usage: build/package.sh <channel> [owner/repository]
#   local     a build of your own; the manager is not told where updates come from
#   stable    built from a ZeroTier release; follows update.json of the repository
#   nightly   built from ZeroTier's development branch; follows update-nightly.json
#
# The version code is the build time (UTC) as YYYYMMDDHH, so every later build counts as newer.
# Prints the path of the zip on the last line.
set -euo pipefail

channel=${1:?usage: build/package.sh local|stable|nightly [owner/repository]}
repo=${2:-}
root=$(cd "$(dirname "$0")/.." && pwd)
base=$(tr -d ' \n' < "$root/VERSION")
info="$root/module/bin/BUILD-INFO.txt"
[ -x "$root/module/bin/zerotier-one" ] && [ -f "$info" ] || { echo "no daemon in module/bin; run build/build.sh first" >&2; exit 1; }
zt_ref=$(sed -n '1s/^zerotier-one \([^ ]*\) (.*/\1/p' "$info")
zt_commit=$(sed -n '1s/^zerotier-one [^ ]* (\(.......\).*/\1/p' "$info")
code=$(date -u +%Y%m%d%H)

case "$channel" in
    local)   version="v$base-local.$(date -u +%Y%m%d%H%M) (ZeroTier $zt_ref)"; json="" ;;
    stable)  version="v$base (ZeroTier $zt_ref)"; json=update.json ;;
    nightly) version="v$base-nightly.$(date -u +%Y%m%d) (ZeroTier $zt_ref $zt_commit)"; json=update-nightly.json ;;
    *) echo "unknown channel: $channel" >&2; exit 1 ;;
esac
if [ -n "$json" ] && [ -z "$repo" ]; then echo "channel $channel needs owner/repository" >&2; exit 1; fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -a "$root/module/." "$stage/"
{
    grep -v -E '^(version|versionCode|updateJson)=' "$root/module/module.prop"
    echo "version=$version"
    echo "versionCode=$code"
    if [ -n "$json" ]; then echo "updateJson=https://raw.githubusercontent.com/$repo/main/$json"; fi
} > "$stage/module.prop"

mkdir -p "$root/dist"
name="zerotier_root-v$base-$channel-$code.zip"
rm -f "$root/dist/$name"
(cd "$stage" && zip -q -r -X "$root/dist/$name" .)
echo "version=$version"
echo "versionCode=$code"
echo "$root/dist/$name"
