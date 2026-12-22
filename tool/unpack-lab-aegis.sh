#!/bin/sh
# Extract only a verified cached source into an empty disposable build directory.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
archive="$root/../fortiswire/.deps/libaegis-fb173f3ea32e16c1c93c43035804ba6daf3adc59.tar.gz"
test -s "$archive" || { echo 'Pinned libaegis archive missing from FortisWire cache' >&2; exit 1; }
archive=$(sh "$root/../fortiswire/scripts/fetch-aegis.sh")
mkdir src
tar xzf "$archive" -C src --strip-components=1
