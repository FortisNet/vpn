# Mythos 5.2 independent audit four — Fortis VPN

Review the actual candidate for the product owner and developers. Can someone install it, connect privately without creating an account, understand the timer, keep access while linking, buy once, recover and leave? Give separate decisions for invited testers, store review and general availability. Challenge the team's claims. A passing component test is evidence only for its own boundary.

## Establish the source

Read the original brief and report, both subsequent briefs and reports, evidence-round-2 and evidence-round-3, then ../customer-journey-qualification.md, ../subscription-journey.md and ../../RELEASE.md. Compare the same journeys across rounds. Round three reviewed working files. Check for differences between those files and the subsequently committed baselines. Round four is pinned to the following local commits. Use the candidate column for all tests and line references. The VPN audit brief is a later documentation-only commit. Earlier reports and evidence are local files outside the candidate trees. Read those separately.

| Repository | Pre-change baseline | Round-four candidate |
|---|---|---|
| vpn | `d66db846d26ab8cb019a0f2ac45143894b4c5a59` | `c47707e91e15ef7be2fb9621e357d731e45289ef` |
| account-page | `379d30794b135d6223a061eee7a47cc4ef992bca` | `8e6254157952a7ea2fdc9c4dea6b6f4f53695ba7` |
| fortiswire | `b849d0f79797d0756ebb01ac00016f629b84d3e0` | `aded8c3d4aec9bf91cbfaf3f4305132cbf117052` |

Verify each candidate locally with `git -C <repo> rev-parse <candidate>^{commit}` and check that its parent matches the baseline. Review `git -C <repo> diff <baseline> <candidate>` and run tests on disposable copies of the pinned trees. Record any local drift separately. If an object is missing, flag the gap without fetching or substituting the branch tip.

Check contracts against vpn-page ebe9254f8ddb, fortisauth b480184284ed, node b24fe312d2cd, node-os 637bcc590443 and landing-page 9eb835c03286. Record which files you independently rechecked. Inspect Node OS pins before drawing conclusions about deployed behavior.

## Limits

Read repository rules. Use disposable copies with outbound traffic and external DNS blocked, synthetic data and disposable keys. Only local loopback or isolated internal test networks are permitted. No production, hosted services, provider requests, package pulls, remote Git, system service installation, personal credentials, host routing changes or native macOS app. Ordinary builds contain production origins. Do not sign in or trust a hostname merely because it says tester. Check docker images before the private lab. Skip any run whose isolation cannot be demonstrated. Never weaken the sandbox. Leave nothing running. Write only the report and redacted evidence in this audit directory.

## Nine review tracks

1. **Environment separation.** Trace vpn/tool/build-consumer.sh, consumer-sources.py, check-android-release.py, continuity.yml and account-page/src/config.ts and app.ts. Check generated Dart, Kotlin, Swift, trust, persistent identifiers, startup and restore calls. Can a tester create, post or restore a purchase through any entry point? Check shared app IDs, prior credentials, absent flags, wrong CA, review sandbox separation and accidental raw builds.
2. **Migration and rollback.** Review schema.sql, src/startup.ts, main.ts, publish.ts and test/restore-upgrade.sh. Repeat the synthetic restore and grants test. Assess missing privileges, repeat migration, mixed versions and rollback with pending payments. Distinguish checks actually run from proposed checks.
3. **Trial ownership.** Trace src/trial.ts, device-first.ts, product.ts, vpn.ts and Flutter account.dart. Compare unused, active and expired accounts, fresh guest linking, a second guest, duplicate confirmation, registration failure, failed issuance and a gateway failure after issuance. Verify that the preview matches the outcome and describe what starts the 72 hours.
4. **Restricted setup.** Read fortiswire/docs/FortisWire-agent-guide.md, vpn/include/{device_admission,gateway_association,trial_receipt,shared_gateway}.hpp and vpn/tests/admission.cpp in fortiswire. Compare the publisher, receipt and Flutter lib/trial_receipt.dart wire formats. Verify the distinction between setup and ordinary entitlement, DNS and IPv4 address scope, IPv6 behavior, activation deadlines, acknowledgement loss, retry, standby and failover. Check whether any UI declares protection before forwarding. Address shared IP limitations and what happens if activation is delayed after the clock starts.
5. **Recovery.** Review lib/guest_recovery.dart, account_view.dart, src/auth.ts and the portal. Check ten-minute expiration, uncertain activation, cancel, replacement, paid approval lifetime and single use, device revocation, old tunnel state, lost passkeys and no enrolled device. Does a user know which code works?
6. **Purchase ownership.** Trace src/shop.ts, billing.ts and mobile_stores.test.ts. Compare competing stores and web checkout, duplicate starts, the five-minute reservation, a late real payment, guest and passkey requirements. Separate prevention of duplicate checkout from settlement of existing payments.
7. **Reconciliation.** Check src/reconcile.ts, deploy/billing-worker.sql, fortis-reconcile units, access-summary.ts and portal.js. Exercise abandoned Bitcoin, late settlement, no provider call, pending renewal, grace, delayed card invoice, backlog priority and missed notification under restricted privileges. An uninstalled timer is not live recovery evidence.
8. **Android continuity.** Inspect FortisService.kt and MainActivity.kt. Separate process death, explicit stop, reboot, revoked access, always-on and system lockdown. Check the gap between interruption and user notification. Compare Apple behavior. Report physical tests as missing unless actually observed.
9. **Experience and measurement.** Review phone and tablet journeys, Polish strings, account warnings, error mapping, repeated notices, accessibility and lib/diagnostics.dart. Trace the free-start stopwatch through refusal, backgrounding, timeout and success. Cold launch is not verified protection. Record missing samples. Check draft legal text and all payment disclosures.

## Deliverables

Write mythos-5.2-vpn-journey-round-4-report.md, evidence-round-4/comparison.csv and evidence-round-4/reproduction-log.md. Map F1–F14, B1–B21 and N1–N30 individually to previous and current status with file and line, evidence class, confidence, impact and smallest remedy. Assign fresh IDs from N31. Label Observed, Code, Test, Doc, Hypothesis and Untested precisely. Include positive and negative cases, skipped checks, versions, sanitized commands, and independent counts beside the team's results. Show the shortest remaining path to a tester build and which decisions require the owner. Do not change code, commit or deploy.
