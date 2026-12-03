#!/usr/bin/env bash
# What the GitHub workflow runs: decide whether there is something new for a channel, and if
# so build the daemon, pack the module, publish a release with its notes and point the
# channel's update file at it.
#
# Usage: build/ci.sh stable|nightly [true]     "true" builds even when nothing changed
#   stable    ZeroTier's latest release tag
#   nightly   ZeroTier's development branch
# Needs GITHUB_REPOSITORY, GITHUB_SHA and a GH_TOKEN that may write contents.
set -euo pipefail

channel=${1:?usage: build/ci.sh stable|nightly [true]}
force=${2:-false}
repo=${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}
root=$(cd "$(dirname "$0")/.." && pwd)
upstream=https://github.com/zerotier/ZeroTierOne
cd "$root"

case "$channel" in
    stable)
        ref=$(git ls-remote --tags --refs "$upstream" | awk -F/ '{ print $3 }' \
            | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1)
        # An annotated tag has a second entry, ^{}, that names the commit itself.
        commit=$(git ls-remote "$upstream" "refs/tags/$ref^{}" | cut -f1)
        [ -n "$commit" ] || commit=$(git ls-remote "$upstream" "refs/tags/$ref" | cut -f1)
        json=update.json
        ;;
    nightly)
        ref=dev
        commit=$(git ls-remote "$upstream" refs/heads/dev | cut -f1)
        json=update-nightly.json
        ;;
    *)
        echo "unknown channel: $channel" >&2
        exit 1
        ;;
esac
[ -n "$ref" ] && [ -n "$commit" ] || { echo "could not read $upstream" >&2; exit 1; }

# Reads one text value from the channel's update file.
recorded() {
    sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p" "$json" 2>/dev/null || true
}

# What a zip is made of: ZeroTier's source, the module, its version, and the two scripts that
# decide how it is built and packed. The same key as last time means there is nothing new.
key=$(printf '%s\n' "$channel" "$commit" "$(git rev-parse HEAD:module)" "$(cat VERSION)" \
    "$(git rev-parse HEAD:build/build.sh)" "$(git rev-parse HEAD:build/package.sh)" | sha256sum | cut -c1-20)
if [ "$key" = "$(recorded built)" ] && [ "$force" != true ]; then
    echo "$channel: nothing new since the last build (ZeroTier $ref at ${commit:0:7})"
    exit 0
fi

# A stable version without a changelog section fails here, before anything is built.
if [ "$channel" = stable ]; then build/notes.sh check; fi

build/build.sh "$ref"
packed=$(build/package.sh "$channel" "$repo")
version=$(sed -n 's/^version=//p' <<< "$packed")
code=$(sed -n 's/^versionCode=//p' <<< "$packed")
zip=$(tail -n 1 <<< "$packed")
base=$(tr -d ' \n' < VERSION)

mkdir -p release-notes
notes="release-notes/$channel.md"
build/notes.sh "$channel" "$(recorded module)" "$(recorded zerotier)" > "$notes"

if [ "$channel" = nightly ]; then
    tag="nightly-$code"
    gh release create "$tag" "$zip" --repo "$repo" --target "$GITHUB_SHA" --prerelease \
        --title "$version" --notes-file "$notes"
else
    tag="v$base-zt$ref-$code"
    gh release create "$tag" "$zip" --repo "$repo" --target "$GITHUB_SHA" --latest \
        --title "$version" --notes-file "$notes"
fi

# The file the manager reads to find an update; "changelog" is what it shows before installing.
# "built", "module" and "zerotier" are this script's own bookkeeping.
cat > "$json" <<EOF
{
  "version": "$version",
  "versionCode": $code,
  "zipUrl": "https://github.com/$repo/releases/download/$tag/$(basename "$zip")",
  "changelog": "https://raw.githubusercontent.com/$repo/main/$notes",
  "built": "$key",
  "module": "$GITHUB_SHA",
  "zerotier": "$commit"
}
EOF
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add "$json" "$notes"
git commit --quiet -m "$channel: $version"
git push --quiet origin HEAD:main

# Keep the seven newest nightly builds.
if [ "$channel" = nightly ]; then
    gh release list --repo "$repo" --limit 100 --json tagName,isPrerelease \
        --jq '[.[] | select(.isPrerelease and (.tagName | startswith("nightly-"))) | .tagName] | sort | reverse | .[7:] | .[]' \
        | while read -r old; do
            gh release delete "$old" --repo "$repo" --yes --cleanup-tag
        done
fi
echo "$channel: published $version as $tag"
