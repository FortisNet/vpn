# Physical Android battery test

Measure **whole-phone screen-off idle drain** with FortisWire connected.
Use a dedicated Android 9 or newer handset. The probe runs in its own
debug APK, samples the battery counters twice and stores one private JSON
file. It acquires no wake lock and generates no test traffic. The shipping
VPN app has no dependency on it.

## Prepare a comparable pair

1. Use the same phone, OS, battery range, location, signal, temperature,
   power settings, apps and notification settings for both builds. Disable
   wireless debugging for the measurement. Avoid charging simulations.
2. Connect the build under test to the same gateway with the same standby.
   Verify its exit and standby readiness before each run. The probe can
   detect a VPN transport but cannot identify its provider or gateway.
3. Choose Wi-Fi or cellular and disable the other transport on the test
   handset. Keep the phone stationary. Let temperatures settle.
4. From the VPN repository, select the dedicated device explicitly.

```sh
(cd android && ./gradlew :probe:testDebugUnitTest :probe:assembleDebug)
adb devices
export ANDROID_SERIAL='REPLACE_WITH_TEST_DEVICE'
adb install -r build/probe/outputs/apk/debug/probe-debug.apk
```

## Collect one 30-minute sample

Connect over USB. Clear the old result first so a failed launch cannot
be confused with a successful run. Replace `wifi` with `cellular` for
the mobile data series. Duration must be 600 to 7,200 seconds.

```sh
adb shell run-as io.fortisnet.probe rm -f files/energy.json &&
adb shell am instrument -e link wifi -e seconds 1800 io.fortisnet.probe/.EnergyRun
```

Unplug and turn off the screen within 90 seconds. Start an external
timer when the screen goes dark. Leave the phone alone. Wake the screen
after 31 minutes to allow a sleeping probe to finish. Wait a few seconds
before reconnecting USB and reading the report.

```sh
adb shell run-as io.fortisnet.probe cat files/energy.json
```

Keep only `status=ok`. Save the result with a build label and trial number
before starting another run. Keep a separate count of rejected trials.
A missing or incomplete report can indicate process termination. Repeat
that trial. A valid run requires a positive decreasing charge counter,
a discharging battery, a matching default VPN transport and elapsed time
within 100–110% of the request. The probe rejects observed power connections,
early screen wakes, route changes and known emulator identifiers. Android
can defer callbacks during sleep. Discard any known interruptions even if
the report says OK. Use external instrumentation if transport reporting
or battery counters are unavailable.

## Compare builds

Alternate A/B then B/A for at least three pairs per transport. Record
both endpoint temperatures in tenths of a degree Celsius. Compare the
median paired difference in `device_mAh_per_hour` and show individual
runs. Charge drain equals the change in microampere-hours divided by
1,000 and by elapsed hours. Mean power in `device_mean_mW` uses the
change in nanowatt-hours divided by 1,000,000 and by elapsed hours.
It is null when the energy counter is missing or fails to decrease.

The readings include the OS, radios and other apps. Compare against a
matched disconnected control with an external meter for VPN attribution.
Test sustained traffic and repeated handoffs separately with delivered
bytes, verified recovery times and an external meter. Never infer battery
savings from emulator CPU, simulated decisions or probe counts.
