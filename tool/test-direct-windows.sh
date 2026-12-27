#!/bin/sh
# Parallel progress text can omit a test name. Verify completion events
# instead, so skipping all direct cases cannot produce a green result.
set -eu
cd "$(dirname "$0")/.."
log=$(mktemp)
trap 'unlink "$log"' EXIT
flutter test --no-pub --dart-define=FORTIS_GATEWAY_CA=fixture -r expanded --file-reporter="json:$log"
python3 - "$log" <<'PY'
import json, sys
required = {"free Connect, permission and request count " + result
            for result in ("denied", "busy", "success", "resumed", "timeout", "changed", "cancelled")}
names = {}
with open(sys.argv[1]) as events:
    for raw in events:
        event = json.loads(raw)
        if event["type"] == "testStart":
            test = event["test"]
            names[test["id"]] = test["name"]
        if (event["type"] == "testDone" and event["result"] == "success"
                and not event.get("skipped") and not event.get("hidden")):
            required.discard(names.get(event["testID"]))
if required:
    sys.exit("Missing direct tests: " + ", ".join(sorted(required)))
print("Direct Connect permission, capacity and success checks passed")
PY
