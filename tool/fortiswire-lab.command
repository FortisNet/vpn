#!/bin/sh
# Launch the private Flutter test dashboard with disposable Linux peers.
set -eu
cd "$(dirname "$0")/.."
command -v flutter >/dev/null
docker info >/dev/null
if ! test -f .dart_tool/package_config.json; then flutter pub get --offline; fi
cd ../fortiswire
export FW_FLUTTER_TEST=run
exec sh vpn/point/linux-test.sh
