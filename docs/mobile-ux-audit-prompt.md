# Independent review of Fortis VPN mobile navigation

Review the latest VPN checkout on iOS and Android. Start from the code and a running app. A previous TestFlight build displayed an offer and then failed locally before registration. Verify that the new navigation works even when registration, account refresh or network access fails. Distinguish observed behavior from predictions.

Use disposable fixtures and test identities. Keep the original checkout, production accounts and live gateways unchanged. Do not upload a build, approve purchases, release a real device or spend real free time. Redact IPs, names, pairing codes, credentials and identifiers in screenshots and logs.

## Walk through these journeys

1. **First launch** — Compare a clean install, a returning guest, an expired session and a linked account. Are protection, usable free time and sign-in status distinguishable? Can users connect without finding manual enrollment? Try the main button, a country and an individual gateway. Record every dialog, unexpected drawer, network request and permission prompt.
2. **Footer** — Verify signed-out users and device-only guests see Not signed in. Decline the popup and verify no pairing, registration or connection starts. Accept it and verify a guest's existing access survives until link review. Test pending approval, double taps, offline refresh, sign-out and switching accounts. Signed in should open My Account directly. Check that a stale session cannot reveal another user's data.
3. **Statistics** — The mobile home screen should have no globe or statistics tabs. Open Statistics from the cog and check The Globe, The network and My Client. Verify the verified gateway, network data and account identity update correctly. Select a marker, then try Back, a swipe, rotation and background/resume. Confirm the dashboard retains its search and scroll position on ordinary Back. A marker should never connect by itself. Check desktop tabs and tablet layouts too.
4. **My Account → Devices → Manual device setup → Open setup** — Use the profile icon. Distinguish manual enrollment from automatic registration. Test active tunnel, disconnected, invalid invitation, delayed response, success, cancellation and failed credential removal. Verify controls refresh without reopening the page, and no second tunnel owner, duplicate requests or sensitive data remain visible after leaving or locking.
5. **Release integrity** — Check production hostnames, gateway trust, tester flags and purchase settings independently. Production should show no test warning. A tester warning belongs in the cog menu only. Check the finished iOS archive and exported IPA with `sh tool/check-ios-binding.sh PATH`. Compare a fresh installation with an upgrade retaining the device identity. Inspect Logs for clear local failures and safe request/response summaries without private values.
6. **Accessibility and resilience** — Try a 320-point screen, landscape, a tablet, large text, VoiceOver or TalkBack and both supported languages. Test slow, missing and malformed responses and rapid navigation. Look for clipping, tiny touch targets, confusing copy, background work after disposal and false Protected states.

## Evidence to deliver

Run `flutter test --no-pub -r expanded` and `sh tool/test-direct-windows.sh`. On a configured Mac run `sh tool/test-ios-isolated.sh`. Inspect the mobile navigation, consumer journey, account, device and statistics tests for missing assertions. Record which tests were skipped or used fake services. Separate widget, simulator, emulator and physical-phone evidence.

Return a release recommendation, a severity-ranked findings table with source locations, expected and actual behavior, reproducible steps, and the smallest fix and regression test for each finding. Include a short storyboard of first use, account linking and returning from Statistics. Call out any claim you could not verify and what would settle it.
