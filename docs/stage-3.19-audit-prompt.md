# Independent audit of Stage 3.19 — Autonomous Certificate Management

Act as an independent senior reliability engineer reviewing FortisNet's VPN certificate renewal system. Answer one question first. **If the operator Mac stays off through 28 April 2027, can the issuer renew both London gateways safely, keep customers connected through the healthy peer, and recover if any step fails?**

Audit the implementation and operational evidence. Treat previous success claims as hypotheses. Give a separate verdict on leaving the scheduler enabled today and relying on it for the first unattended rotation. This is a review only.

## Find the actual changes

Start in the parent directory of the FortisNet repositories. The deployment was reported live before the changes were committed. Compare each checkout with its recorded base, then inspect tracked and untracked changes with `git status --short --branch --untracked-files=all`. These were the base revisions when the prompt was prepared.

| Repository | Base | Main areas |
|---|---|---|
| vpn | bc25e5f | tool/renewal/ including service and timer, tool/renew-london.py, tool/check-gateway-trust.py, removed Mac installer, docs/london-renewal.md, workflows |
| node-os | a7b894e | branch stage-319-certificates, tools/fortiswire/discovery/certificate-guard.cpp, test_certificate_guard.py, image/kernel/fortis-init.cpp and gateway-health workflow |
| account-page | c9fad02 | src/certificate-status.ts, src/free-admin.ts, operator/, tests and docs/free-admin.md |

If changes have since been committed, compare against those bases and identify newer work separately. Follow dependencies into the publisher, gateway, VPN website and mobile clients as needed. Record actual revisions, test environments and any missing sources. Check whether the deployed services, permissions, binaries and configuration can be reproduced from the repositories.

## Safety and evidence

Use disposable copies, test keys, temporary databases, mocked transports and isolated Linux containers. Run tests and add independent fault-injection cases in those copies. Do not edit the working repositories, publish changes, obtain production credentials, mint admin tickets, issue live certificates, drain or restart live gateways, change services or send alerts. Public read-only checks are fine. Use private operational evidence only where already authorized for this audit. Never print keys, tokens, customer data or raw environment dumps. Mark unavailable evidence as unverified.

Reported live checks covered issuer execution after disabling the Mac job, certificate comparison, sequential idle drain and resume on both gateways, fresh authenticated health probes and the admin page. Both gateways had 64 provisioned channels and a limit of 32. **No production certificate replacement, forced gateway restart or real-phone rollover was performed.** The replacement and rollback tests used temporary credentials and simulated dependencies. Determine exactly which production paths the tests bypass.

## Trace the complete flow

1. Follow boot, missed timers, six-hour scheduling, credentials, locking, inspection, due calculation, staging, approval, draining, replacement, publication, verification, resumption, issuer commit and admin reporting. Draw a short sequence diagram showing each machine and each durable write.
2. Independently calculate the first due check from the earliest lease or certificate deadline. Check the 45-day leaf and 240-day CA thresholds, 120-day issuance, monitor lease offset, clock skew, exact boundaries, overdue runs and the distinction between maintenance and release-build expiry checks. Verify the separate product CA warning and identify what remains manual.
3. Trace Node OS's actual supervisor, enable marker, worker processes, TCP accelerator, forwarding, firewall, slot 32, admission and monitor timers. Confirm a manual drain stays intact, a busy node is deferred, and no capacity limit changes. Check what happens when the standby fails immediately before or during replacement.
4. Follow signed directory updates through the mixed A-new/B-old stage, final stage and rollback. Verify the default and both per-node URLs, Caddy publication, future website redeployments, stored revision floors and recovery after a lost reply. Check whether an app with cached exact pins can still connect, renew or fail over during and after both changes. Cover fresh installs, suspended apps, Android, iOS, paid and free sessions. Explain any need for a new bind, user interaction or app release.
5. Review service-account privileges, fixed SSH commands, sudo/doas scope, approval and CA key custody, host-bound encryption, remaining Mac dependencies and disaster recovery. Verify the admin receives only the intended sanitized report through existing authentication. Check failure, stale, partial and missing reports, history, retry limits, independent alerts and who actually receives them if the issuer is offline.

## Prove recovery

In an isolated lab, advance time across the due threshold and exercise the real controller, receiver, signing code and compiled guard together wherever possible. Stop and restart the controller after each durable change. At minimum test the following cases.

- Concurrent timer and manual run, reboot, wrong clock, inaccessible credentials or unavailable publisher.
- A busy peer, operator drain, late connection, stale health, failed DNS or loss of the standby.
- Interruption after disabling the worker, after replacing only one file, while the monitor is stopped, after changing publisher policy, and when the disk is full or read-only.
- Public update accepted but acknowledgement lost, A successful and B failed, failed rollback, stale website snapshot, failed final commit or lost local state.
- Invalid or older signed records, wrong enrolled identity, simultaneous CA and leaf renewal, and cached clients attempting both gateways.
- Timer dead for more than eight hours, a failed report containing previous healthy dates and an unavailable admin database.

For each case record the surviving peer, admission state, monitor state, installed certificates, published revision, journal phase and next timer behavior. Distinguish automatic recovery from a safe stop requiring an operator. Check that the recovery instructions actually restore service without lowering a revision or losing a manual drain.

## Starting tests

Run from the corresponding disposable checkout. Inspect prerequisites before execution and report skips and failures honestly.

- vpn — `python3 -B tool/test-renew-london.py`, `python3 -B tool/renewal/test_controller.py`, `python3 -B tool/test-gateway-trust.py`, `flutter test --no-pub test/gateway_trust_test.dart`. The public read-only check is `python3 -I tool/check-london-expiry.py`.
- node-os on Linux — `python3 -B tools/fortiswire/discovery/test_certificate_guard.py`. Inspect which operations the fixture excludes. Exercise the production binary only inside an isolated disposable guest.
- account-page — `npm run build` and `FORTIS_ADMIN_BROWSER=1 npm test` with an isolated PostgreSQL cluster. Test populated, stale and unavailable certificate reports in the browser. A previous parallel run had three checkout failures that passed on rerun. Separate unrelated flakes from regressions.

## Deliver the report

Lead with the verdict and the three most consequential findings. For each finding give severity, file and line, triggering sequence, observed versus inferred behavior, customer impact, smallest safe fix and a regression test. Include a compact failure matrix, test results, uncovered paths and an operator checklist for the first unattended renewal. State which changes are essential before March and which can wait. If you find no blocker, explain what evidence supports that conclusion and what remains unproven. Do not implement fixes.
