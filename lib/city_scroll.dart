import 'package:material_ui/material_ui.dart';

/// Reveal a city after the country expands and any search filter clears.
class CityScroll {
  final _target = GlobalKey();
  String? _id;
  int _request = 0;

  Key? keyFor(String id) => id == _id ? _target : null;

  void reveal(String id, [ScrollController? list]) {
    _id = id;
    final request = ++_request;

    // Lazy lists may not have built this row yet. Walk overlapping viewports
    // only when necessary. Phone layouts already build all rows in a column.
    void locate(Duration _, {bool start = false}) {
      if (request != _request) return;
      final row = _target.currentContext;
      if (row != null) {
        Scrollable.ensureVisible(
          row,
          alignment: .2,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
        return;
      }
      if (list == null || !list.hasClients) return;
      final position = list.position;
      if (position.viewportDimension <= 0 || position.isScrollingNotifier.value) {
        return;
      }
      final next = start && position.pixels > 0
          ? 0.0
          : (position.pixels + position.viewportDimension * .9).clamp(
              0.0,
              position.maxScrollExtent,
            );
      if (next == position.pixels) return;
      list.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback(locate);
    }

    WidgetsBinding.instance.addPostFrameCallback(
      (time) => locate(time, start: true),
    );
  }
}
