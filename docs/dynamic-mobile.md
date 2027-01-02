# Dynamic mobile connections

## First connection

1. Read the directory. A fresh device can see gateway candidates before it has a profile. A saved row is only a hint.
2. Quick Connect ranks current candidates. A country tap stays in that country. A specific server must still have the same ID, address and location. A short gap can trigger one additional directory read after 1.5 seconds. A cancelled tap cannot continue through that retry.
3. Check the user's existing access, show the free offer when needed and obtain system permission. Verify the selected address's signed certificate group before requesting the lease. An invalid signature, expired group or mismatched address stops the request.
4. Sign the one-use device challenge. The account service checks the requested region, capacity and entitlement. Only an explicit eligible start can begin free time. An active window keeps its original expiry.
5. Install the device-bound credential and start the native tunnel. Native admission and exit verification determine connection status. Listing a server never confers access.

The signed group may contain one or two addresses. When both are present, the service's confirmations set preference and only signed members can be used. Never combine unrelated records into a single trust group.

## Switching regions while connected

Example flow for a user in India who taps Singapore.

```text
India owns the VPN interface
  → refresh directory and confirm Singapore
  → validate Singapore's signed group
  → sign device challenge and bind existing access to Singapore
  → give candidate credential to native tunnel in memory
  → authenticate destination and verify exit
  → promote candidate and commit credential
  → retire previous transport
```

Android keeps the same TUN. The control worker tests the new socket on a private adapter. It parks the old worker before handing off packet ownership. A failed promotion closes the new channel before attempting to resume the original owner. iOS uses the packet provider's serial queue. Provider messages carry the candidate privately, without embedding a JWT in system VPN preferences. The provider commits the candidate only after handoff confirmation.

Both platforms check the original device, slot and free window. A replaced credential invalidates a pending commit. For a free window, take the shorter of the remaining original deadline and the new response. Never extend free access by repeating a switch. If the user backgrounds the app before submission, discard the intent. Once native promotion starts, native state owns the outcome.

## Failure cases

| Event | Expected behaviour |
|---|---|
| Expired directory heartbeat | Remove readiness. An opted-in client can retain a saved hint and recheck a pending ID. |
| Wrong pin, lost permission or no available capacity | Stop before authorizing a new route. |
| Unreachable destination | Keep forwarding through the existing healthy tunnel. A failed attempt can still count toward bind rate limits. |
| Old and new routes both fail | Keep the VPN route blocking during native recovery. Never fall back to plaintext. |
| Only one approved exit | Retry that exit. A different country requires an explicit selection while access is working. |
| Signed standby available | Native policy can promote a verified peer within the approved group without obtaining another free period. |
| Planned free expiry | Normal planned disconnect applies, subject to Android system blocking settings. |
| Session interrupted after successful handover | Restore the committed profile. On Apple, preferences may still name the prior region. Use only a gateway in the committed group. |

Automatic cross-country routing is intentionally excluded. It changes the user's visible jurisdiction and requires separate server authorization. For actual regional redundancy provision a second approved exit, publish a shared signed group, coordinate admission for both members, then test loss of either primary while the standby is ready and while it is rebuilding.

## Qualification

Run Flutter analysis, the standard suite, tool/test-direct-windows.sh, Android testDebugUnitTest, tool/test-ios-isolated.sh, tool/test-ios-wire.sh and tool/test-native.sh. Use the mobile release build settings and the approved public CA. Run tool/test-gateway-trust.py and the scheduled fleet check tool/check-london-expiry.py. Despite its historical filename the alarm enumerates currently ready addresses and verifies their certificates and signed groups. An empty roster fails the check. This is complementary to monitoring gateways missing from discovery.

To repeat the end-to-end test, use a dedicated device, compare each exit to an independent internet service, and record the VPN interface identity and free expiry before and after each switch. Block only the destination tunnel on the test device, confirm the previous path still works, restore access, then test an outage of the active exit. Remove every temporary rule and disconnect at the end. Keep device IDs, tokens, keys and original IP addresses out of reports.

A simulator can test the UI, Swift state machine and simulated failures. The iPhone packet route, permission sheet, real background behaviour and live exit changes need a physical device.
