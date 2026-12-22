# Mythos 5.2 independent audit five — Fortis VPN

Review for the product owner and developers. Would a new customer understand when the VPN works, when the trial runs, what buying costs and how to recover? Issue independent verdicts for invited testing, store review and general availability. The previous verdicts were not yet, no and no. This review grants no operational approval.

## Read first

Read the complete round-four report, evidence-round-4/comparison.csv and evidence-round-4/reproduction-log.md in this directory. Read the previous briefs, reports and evidence as needed to trace F1–F14, B1–B21 and N1–N39. Compare each against the new source. Read ../customer-journey-qualification.md, ../subscription-journey.md, ../../RELEASE.md, account-page/docs/vpn-trials.md and fortiswire/docs/trial-receipts.md. Keep dated historical claims separate from fresh results.

## Immutable local candidates

| Repository | Candidate | Direct parent |
|---|---|---|
| vpn | 6d7cf5116a633744b2bee48647d13d51186c628f | 79ff61d764f0c00f3e5245b0a96fae08f073c174 |
| account-page | 1df9b82f0547e56b1d05d0f7bc448ed0bfe64a8a | 8e6254157952a7ea2fdc9c4dea6b6f4f53695ba7 |
| fortiswire | a6690be057e7f16171c17a78476eff319b363334 | aded8c3d4aec9bf91cbfaf3f4305132cbf117052 |

Verify each pair with `git -C <repo> log -1 --format='%H %P' <candidate>`. Read the complete parent-to-candidate diff and inspect surrounding code. VPN parent 79ff61d adds the fourth brief to the prior audited c47707e91e15ef7be2fb9621e357d731e45289ef. The fifth brief is in a subsequent documentation commit. The historical evidence is local and untracked. Use the pinned candidates for source citations and disposable test copies. Record any drift. Do not fetch missing objects. For relevant boundaries record the actual local revisions and scope inspected in vpn-page, fortisauth, node-os, node and landing-page. No Node OS repin is part of this candidate.

## Restrictions

Read each repository's rules. Remain local and read-only except for the new report and its evidence. Test copies only, with external network and DNS blocked, disposable keys, mock providers, cleared environment and loopback or Unix sockets only. No remote Git, hosted service, account login, production, store calls, package downloads, provisioning, publication, system changes, personal credentials, native macOS app or touching existing device data. Even a raw build uses customer origins. Check local images before planning Docker, use no pulls and no external networking. Skip anything whose isolation cannot be demonstrated. Clean up disposable services. Do not change any previous audit or evidence.

## Reproduce and challenge in this order

1. N31. In vpn/lib/account.dart and test/subscription_journey_test.dart distinguish a signed-in cold start with the plan read unavailable from a known restricted session. Check exit mismatch, stale plan, logout and session changes. The widget tests invoke the verified-exit gate. Independently trace each platform's actual Protected label.
2. N37. Inspect lib/account_view.dart and account-page/src/access-summary.ts. Give the disabled client a pending checkout and advertised capabilities. Check voucher, web billing and payment status controls, restore and recovery. Test the tester API summary separately from whether the route is mounted. Compare an enabled client.
3. N32. In account-page/src/vpn.ts and src/store.ts test monthly to yearly, another session, simultaneous stores, browser checkout, expiry, invalid receipt and verified Apple and Play delivery. Run test/mobile_stores.test.ts. Check replay and late events, and the difference between store-sheet cancellation and settlement. Competing channels still wait for expiry on abandonment.
4. N33. Trace tool/build-consumer.sh, lib/trial_receipt.dart, shared_gateway.hpp, trial_receipt.hpp, gateway_association.hpp and exit_route.hpp. Check both configured HTTPS addresses, isolated exclusion values, absent or malformed configuration, nonpublic routes, exact DNS questions and the unchanged resolver. Inspect the gateway probe before and after activation and the impact of stale app configuration. The documentation IP used for CI packaging cannot pass the public exit filter. Use no real endpoints. Separate source checks, socket tests, encrypted synthetic packet tests and field evidence.
5. N39. Confirmation still starts the clock. Simulate a lost activation acknowledgement, delayed or unavailable publisher, session change, foreground transition, disconnect and standby switch. Verify the warning, retry, fresh exit check, single confirmation, and no unsupported Protected claim. Inspect stale callback and cached proof handling. Test a small screen.
6. N38. Check RELEASE.md against actual Dart defaults, signing requirements and build scripts. The helper refuses production. Verify the guide and the limitations of tool/test_release_guide.py without building a production app.
7. F2/B12, F1/B21 and N16. Close the drawer during browser approval, check selected city exactly once and explicit cancellation separately. Check the iPhone revocation ID before and after Advanced and on background. Compare summary, card checkout and actual request metadata for long and short voucher time, including the 49-hour boundary. Never contact Stripe.

For reproducibility use the isolated commands in the qualification guide. For gateway checks use make check-admission and sh tests/check-hybrid.sh with local cached prerequisites. Build the trial_receipt fixture and supply its path to the account suite with FORTIS_FLUTTER_LOCAL=1 and the local FortisAuth verifier. Run flutter test --no-pub, analysis, tool/test-native.sh and python3 -B tool/test_release_guide.py. Report exact independent pass, skip and fail counts including unavailable prerequisites. Reproduce failure on the direct parent with just each regression test when feasible. Record compile-only differences separately from reproduced behavior.

## Boundaries and output

The team could not qualify physical Android or iOS, process death, lockdown, actual protection timing, private DNS, alternate resolver, IPv6-only or captive portals. No emulator, simulator, signed release, hosted tier, real provider, release kernel, full Linux routing lab or customer backup was exercised this round. Linux supervisor evidence is syntax only. Three Flutter skips ran with native libraries and two Linux integration skips remain. An offline widget, synthetic payment and separate encrypted packet cannot establish one customer journey.

Write mythos-5.2-vpn-journey-round-5-report.md and evidence-round-5/{comparison.csv,reproduction-log.md}. Include status, severity, evidence class, confidence, exact file and line, impact and smallest remedy per finding. Assign new issues from N40. Label Observed, Code, Test, Doc, Hypothesis and Untested separately. Include unexpected failures and test blind spots. Preserve the owner choices in the qualification guide as open questions with costs. End with release blockers and the shortest safe next step for each audience. No code edits or operational action.
