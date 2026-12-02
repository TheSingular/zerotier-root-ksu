#!/usr/bin/env bash
# Builds a static aarch64 zerotier-one from ZeroTier's official source and puts it into
# module/bin together with a note of what exactly was built.
#
# Needs git, make and an aarch64 cross compiler:
#   Arch:           pacman -S aarch64-linux-gnu-gcc
#   Debian/Ubuntu:  apt install g++-aarch64-linux-gnu
# Rust is not needed: SSO is switched off, and ZeroTier's non-free network controller is not
# part of this build (ZT_NONFREE stays unset), so the result is MPL-2.0 code only.
#
# Usage: build/build.sh <ref>     a release tag such as 1.16.2, or a branch such as dev
set -euo pipefail

ref=${1:?usage: build/build.sh <tag or branch>}
here=$(cd "$(dirname "$0")" && pwd)
src="$here/src/ZeroTierOne"
out="$here/../module/bin"
upstream=https://github.com/zerotier/ZeroTierOne

# A release is a tag, anything else is a branch. ZeroTier's repository has a branch and a tag
# of the same name for some releases, so the kind is spelled out.
if [[ $ref =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    full="refs/tags/$ref"
else
    full="refs/heads/$ref"
fi
mkdir -p "$here/src"
if [ ! -d "$src/.git" ]; then
    git init --quiet "$src"
    git -C "$src" remote add origin "$upstream"
fi
cd "$src"
git fetch --quiet --depth 1 origin "$full"
git checkout --quiet --detach FETCH_HEAD
commit=$(git rev-parse HEAD)
when=$(git log -1 --format=%cI)

# The stock makefile looks at the build machine's /usr/include to decide whether to link the
# system miniupnpc and libnatpmp. Those belong to the build machine, not to the target, so point
# both checks at a path that does not exist; the copies bundled under ext/ are then compiled in.
sed -e 's#/usr/include/miniupnpc/miniupnpc.h#/nonexistent/miniupnpc.h#g' \
    -e 's#/usr/include/natpmp.h#/nonexistent/natpmp.h#g' \
    make-linux.mk > make-phone.mk
if cmp -s make-linux.mk make-phone.mk; then
    echo "the makefile no longer contains the lines this script adjusts; check it by hand" >&2
    exit 1
fi

make -f make-phone.mk clean > /dev/null
make -f make-phone.mk -j"$(nproc)" \
    ZT_SSO_SUPPORTED=0 ZT_STATIC=1 ZT_DEBUG=0 \
    CC=aarch64-linux-gnu-gcc CXX=aarch64-linux-gnu-g++ LDFLAGS=-s \
    zerotier-one

mkdir -p "$out"
cp zerotier-one "$out/zerotier-one"
{
    echo "zerotier-one $ref ($commit)"
    echo "source: $upstream, committed $when"
    echo "built $(date -u +%Y-%m-%dT%H:%MZ) with $(aarch64-linux-gnu-gcc --version | head -n 1)"
    echo "flags: ZT_SSO_SUPPORTED=0 ZT_STATIC=1 ZT_DEBUG=0 LDFLAGS=-s, bundled miniupnpc and libnatpmp, no non-free parts"
    echo "sha256 $(sha256sum "$out/zerotier-one" | cut -d' ' -f1)"
} > "$out/BUILD-INFO.txt"
cat "$out/BUILD-INFO.txt"
file "$out/zerotier-one"
