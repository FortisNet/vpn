/// One explicit Connect tap. A route may abandon a lookup, but once bind
/// is sent the server may already have started a non-refundable free window.
/// No widget, callback or session token is persisted across process restarts.
class ConnectionIntent {
  void Function()? _action;
  Stopwatch? _age;
  String? _session;
  String? _owner;
  bool _installed = false;
  bool _scheduled = false;

  void Function()? get action => _action;
  bool get submitted => _session != null;
  bool get pending =>
      _action != null && _age!.elapsed < const Duration(minutes: 10);
  bool get ready => submitted && _installed && pending;

  void replace(void Function()? action) {
    _action = action;
    _age = action == null ? null : (Stopwatch()..start());
    _session = _owner = null;
    _installed = _scheduled = false;
  }

  void submit(String session, String? owner) {
    if (!pending || submitted) return;
    _session = session;
    _owner = owner;
  }

  bool matches(String? session, String? owner) =>
      pending &&
      submitted &&
      _session == session &&
      (_owner == null || _owner == owner);

  void installed(String? session, String? owner) {
    if (matches(session, owner)) _installed = true;
  }

  /// Only one frame can own dispatch. If the app pauses during that
  /// frame, the next foreground transition can schedule it again.
  Future<void> dispatch({
    required Future<void> Function() frame,
    required bool Function() foreground,
    required bool Function() valid,
  }) async {
    if (!ready || _scheduled || !foreground()) return;
    _scheduled = true;
    final ticket = _age;
    await frame();
    if (ticket != _age) return;
    _scheduled = false;
    if (!foreground()) return;
    final resume = ready && valid() ? _action : null;
    replace(null);
    resume?.call();
  }
}
