# FortisWire tasks

For Flutter app work, start with the [dashboard and navigation guide](docs/app-navigation.md).
If present, read the optional local `SKILL.md` in this folder for checkout-specific guidance.
The shared guide works without it.

For tunnel work, start with the [managed connection flow](docs/connection-flow.md) and its
[change-to-test map](docs/connection-flow.md#how-to-verify-a-change).
Check the current branch and working tree before editing. Treat dated
measurements as evidence for their recorded builds. Recheck current timers
in the platform code before changing them.

- Keep directory ranking separate from profile authorization. A cache hit cannot grant access.
- Preserve one packet owner across manual switching, renewal and automatic failover.
- Test a second failure during standby admission as well as a failure with a ready spare.
- Report detector time, verified internet recovery and standby rebuild time separately.
  Record failed trials and keep emulator, simulation and physical-device results distinct.
- For staging work, verify cleanup of disposable credentials, reservations and temporary faults. Keep secrets out of logs and commits.

For protocol and VPN work, read the sibling guide at `../fortiswire/docs/FortisWire-agent-guide.md` (FortisWire repository, `main` branch) and the [Flutter lab instructions](DEVELOPMENT.md).

The desktop debug preview accepts sample keys for simulation only. The Android debug exit uses real pinned DTLS through the sibling FortisWire C++ worker. Rebuild JNI after changing its headers. Distinguish tunnel readiness from verified HTTPS and independent exit-IP checks. Use the disposable FortisLab emulator for full routing tests and preserve the host's routes and DNS.
