#!/bin/sh
# The lab property may only change the debug manifest. Merges manifests only.
# Rebuild the APK afterwards: the last merge leaves the debug default in place.
set -eu
cd "$(dirname "$0")/../android"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
value() {
  grep -A1 'android.net.VpnService.SUPPORTS_ALWAYS_ON' \
    "../build/app/intermediates/merged_manifest/$1/process${2}MainManifest/AndroidManifest.xml" |
    sed -n 's/.*android:value="\([a-z]*\)".*/\1/p'
}
merge() { ./gradlew -q :app:processDebugMainManifest :app:processReleaseMainManifest "$@" >/dev/null; }
expect() {
  test "$(value debug Debug)" = "$1" && test "$(value release Release)" = true ||
    { echo "always-on switch: $2 gave debug=$(value debug Debug) release=$(value release Release)" >&2; exit 1; }
}
merge -Pfortis-always-on=true
expect true 'the property'
merge -Pfortis-always-on=yes
expect false 'any other value'
merge
expect false 'the default'
echo 'Debug declares always-on support only with -Pfortis-always-on=true. Release is unchanged.'
