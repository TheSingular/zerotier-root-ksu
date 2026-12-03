#!/usr/bin/env bash
# Prints the notes of a release, as Markdown, on standard output. The same text goes into the
# GitHub release and into the file the manager shows before it installs an update.
#
# Usage: build/notes.sh stable|nightly [previous module commit] [previous ZeroTier commit]
#        build/notes.sh check      only tests that the version in VERSION has a changelog section
#
#   stable    the section of CHANGELOG.md that belongs to the version in VERSION. It is an
#             error if there is none: a release has to say what changed.
#   nightly   the "Unreleased" section, then the commits since the previous nightly build: the
#             module's own, and ZeroTier's (read from GitHub; needs GH_TOKEN there).
#
# For rewriting the notes of an older release, NOTES_VERSION and NOTES_BUILD_INFO replace the
# version and the build note that are otherwise read from VERSION and module/bin.
set -euo pipefail

channel=${1:?usage: build/notes.sh stable|nightly [previous module commit] [previous ZeroTier commit]}
prev_module=${2:-}
prev_zt=${3:-}
root=$(cd "$(dirname "$0")/.." && pwd)
version=${NOTES_VERSION:-$(tr -d ' \n' < "$root/VERSION")}
info=${NOTES_BUILD_INFO:-$root/module/bin/BUILD-INFO.txt}
upstream=zerotier/ZeroTierOne
cd "$root"

# The body of one section of CHANGELOG.md, without blank lines at its start and end.
section() {
    awk -v want="## [$1]" '
        index($0, want) == 1 { found = 1; next }
        found && /^## \[/ { exit }
        found { print }
    ' CHANGELOG.md | sed '/./,$!d'
}

if [ "$channel" = check ]; then
    if [ -z "$(section "$version")" ]; then
        echo "CHANGELOG.md has no section \"## [$version]\". Write down what changed first." >&2
        exit 1
    fi
    exit 0
fi

zt_ref=$(sed -n '1s/^zerotier-one \([^ ]*\) (.*/\1/p' "$info")
zt_commit=$(sed -n '1s/^zerotier-one [^ ]* (\([0-9a-f]*\)).*/\1/p' "$info")

# A release page on GitHub shows every line break as one, so paragraphs and list items that
# are wrapped in CHANGELOG.md are joined into single lines here.
unwrap() {
    awk '
        function flush() { if (buf != "") print buf; buf = "" }
        /^$/ { flush(); print ""; next }
        /^#/ { flush(); print; next }
        /^ *- / { flush(); buf = $0; next }
        { line = $0; sub(/^ +/, "", line); buf = (buf == "") ? line : buf " " line }
        END { flush() }
    '
}

emit() {
    if [ "$channel" = stable ]; then
        body=$(section "$version")
        if [ -z "$body" ]; then
            echo "CHANGELOG.md has no section \"## [$version]\". Write down what changed first." >&2
            exit 1
        fi
        printf '%s\n' "$body"
    else
        echo "A nightly build. Its daemon comes from ZeroTier's development branch, which has not been"
        echo "released by ZeroTier. Expect breakage; the stable builds are the ones to rely on."
        echo
        unreleased=$(section Unreleased)
        echo "### Not yet in a stable release"
        echo
        if [ -z "$unreleased" ] || [ "$unreleased" = "Nothing yet." ]; then
            echo "The module is the same as in the latest stable release, $version."
        else
            printf '%s\n' "$unreleased"
        fi
        echo
        echo "### Since the previous nightly build"
        echo
        if [ -z "$prev_module" ]; then
            echo "- Module: no earlier nightly build to compare with."
        else
            commits=$(git log --no-merges --format='  - %s (`%h`)' "$prev_module..HEAD" -- module build/build.sh build/package.sh VERSION 2>/dev/null || true)
            if [ -z "$commits" ]; then
                echo "- Module: no change."
            else
                echo "- Module:"
                printf '%s\n' "$commits"
            fi
        fi
        if [ -z "$prev_zt" ]; then
            echo "- ZeroTier: no earlier nightly build to compare with."
        elif [ "$prev_zt" = "$zt_commit" ]; then
            echo "- ZeroTier: no change."
        else
            commits=$(gh api "repos/$upstream/compare/$prev_zt...$zt_commit" \
                --jq '.commits | reverse | .[:25][] | "  - " + (.commit.message | split("\n")[0]) + " (`" + .sha[0:7] + "`)"' 2>/dev/null || true)
            if [ -z "$commits" ]; then
                echo "- ZeroTier: changed; see https://github.com/$upstream/compare/$prev_zt...$zt_commit"
            else
                echo "- ZeroTier, newest first ([all of them](https://github.com/$upstream/compare/$prev_zt...$zt_commit)):"
                printf '%s\n' "$commits"
            fi
        fi
    fi

    echo
    echo "### Build"
    echo
    echo "- ZeroTier \`$zt_ref\` at commit [\`${zt_commit:0:12}\`](https://github.com/$upstream/commit/$zt_commit), unmodified, without its non-free parts."
    echo "- $(sed -n 's/^built \(.*\) with \(.*\)$/Built \1 with \2./p' "$info")"
    echo "- \`bin/zerotier-one\` in the zip: sha256 \`$(sed -n 's/^sha256 //p' "$info")\`."
}

emit | unwrap
