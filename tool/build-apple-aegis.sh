#!/bin/sh
# Link the pinned record implementation only into the packet tunnel.
set -eu
dst=$1
sdk=$2
triple=$3
archive=$(sh ../fortiswire/scripts/fetch-aegis.sh)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar xzf "$archive" -C "$work" --strip-components=1
(
  cd "$work"
  xcrun -sdk "$sdk" clang -target "$triple" -isysroot "$(xcrun -sdk "$sdk" --show-sdk-path)" \
    -O3 -fvisibility=hidden -Isrc/include -c src/aegis*/*.c src/common/*.c
  xcrun ar rcs libaegis.a ./*.o
)
cp -R "$work/src/include/." "$dst/include/"
cp "$work/libaegis.a" "$dst/"
cp "$work/LICENSE" "$dst/libaegis-LICENSE"
