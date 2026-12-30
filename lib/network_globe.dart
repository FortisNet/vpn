import 'journey_strings.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'Service/vpn_service.dart';
import 'palette.dart';

class NetworkGlobe extends StatefulWidget {
  const NetworkGlobe({
    required this.nodes,
    required this.selected,
    required this.onSelect,
    this.showControls = true,
    super.key,
  });

  final bool showControls;
  final List<VpnNode> nodes;
  final VpnNode? selected;
  final ValueChanged<VpnNode> onSelect;

  @override
  State<NetworkGlobe> createState() => _NetworkGlobeState();
}

const _homeLatitude = 30.0;
const _homeLongitude = -31.0;
const _radians = math.pi / 180;

class _NetworkGlobeState extends State<NetworkGlobe>
    with SingleTickerProviderStateMixin {
  late final _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  )..addListener(_advance);
  Offset _travel = Offset.zero;
  double _progress = 0;
  bool _pinched = false;

  void _advance() {
    final next = Curves.easeOutCubic.transform(_glide.value);
    final step = _travel * (next - _progress);
    _progress = next;
    _rotate(step.dx, step.dy);
  }

  void _release(ScaleEndDetails end, double zoom) {
    if (_pinched ||
        end.pointerCount != 0 ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    final v = end.velocity.pixelsPerSecond;
    if (v.distance < 70) return;
    // Keep even a fast flick short enough to follow the nearest pin.
    _travel = Offset(-v.dx * .42, v.dy * .32) * (.10 / zoom);
    if (_travel.distance > 34) _travel *= 34 / _travel.distance;
    _progress = 0;
    _glide.forward(from: 0);
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  static const _zoomLevels = [.5, .75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];
  double _zoom = 1;
  double _startZoom = 1;
  bool _animateZoom = false;

  void _setZoom(double value, {bool animate = true}) {
    final next = value.clamp(_zoomLevels.first, _zoomLevels.last);
    if (next == _zoom && animate == _animateZoom) return;
    setState(() {
      _zoom = next;
      _animateZoom = animate;
    });
  }

  void _updateView(ScaleUpdateDetails details, double zoom) {
    // Scale is relative to the start of the gesture. Ignore finger drift
    // during a pinch so spreading the fingers cannot also rotate the globe.
    if (details.pointerCount >= 2) {
      _pinched = true;
      _setZoom(_startZoom * details.scale, animate: false);
    } else {
      final delta = details.focalPointDelta;
      _rotate(-delta.dx * .42 / zoom, delta.dy * .32 / zoom);
    }
  }

  double _latitude = _homeLatitude;
  double _longitude = _homeLongitude;
  late final Future<List<_Point>> _land = _loadLand();

  static Future<List<_Point>> _loadLand() async {
    final asset = await rootBundle.loadString('assets/land_points.csv');
    return asset
        .trim()
        .split('\n')
        .map((line) {
          final [latitude, longitude] = line.split(',');
          return _Point.fromDegrees(
            double.parse(latitude),
            double.parse(longitude),
          );
        })
        .toList(growable: false);
  }

  @override
  void didUpdateWidget(covariant NetworkGlobe oldWidget) {
    super.didUpdateWidget(oldWidget);
    final node = widget.selected;
    if (node == null || node.id == oldWidget.selected?.id) return;
    final projection = _Projection(Offset.zero, 1, _latitude, _longitude);
    if (projection
            .project(_Point.fromDegrees(node.latitude, node.longitude))
            .depth <
        0.28) {
      _glide.stop();
      _latitude = node.latitude * 0.72;
      _longitude = node.longitude;
    }
  }

  // Give the most central captions priority. A caption never steals a
  // gesture or obscures a neighbouring pin, even after collision offsets.
  Iterable<Widget> _captions(
    List<_Marker> markers,
    Size size,
    Offset center,
    double radius,
  ) sync* {
    double distance(_Marker m) => (m.position - center).distance;
    final ordered = [...markers]
      ..sort((a, b) => distance(a).compareTo(distance(b)));
    final occupied = [
      for (final m in markers) Rect.fromCircle(center: m.position, radius: 13),
    ];
    final extent = math.min(radius, size.shortestSide * .55);
    if (extent <= 0) return;
    for (final marker in ordered) {
      final fraction = distance(marker) / extent;
      if (fraction >= 1) break;
      final width = math.min(132.0, size.width);
      final box = Rect.fromLTWH(
        marker.position.dx - width / 2,
        marker.position.dy - 36,
        width,
        21,
      );
      if (box.top < 0 || occupied.any(box.overlaps)) continue;
      occupied.add(box);
      final node = marker.city.first;
      yield Positioned.fromRect(
        rect: box,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Opacity(
              key: ValueKey('country-caption-${node.id}'),
              opacity: 1 - Curves.easeIn.transform(fraction),
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Palette.map.withValues(alpha: .90),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: RichText(
                        text: TextSpan(
                          text: node.country,
                          style: const TextStyle(
                            color: Palette.text,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
  }

  void _rotate(double horizontal, double vertical) {
    setState(() {
      _longitude = (_longitude + horizontal + 180) % 360 - 180;
      _latitude = (_latitude + vertical).clamp(-75, 75);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cities = <(String, String), List<VpnNode>>{};
    for (final node in widget.nodes) {
      (cities[(node.countryCode, node.city.trim().toLowerCase())] ??= []).add(
        node,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _zoom),
      duration: _animateZoom
          ? const Duration(milliseconds: 180)
          : Duration.zero,
      curve: Curves.easeOut,
      builder: (context, zoom, _) => LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final center = Offset(size.width * 0.5, size.height * 0.49);
          final radius =
              math.min(size.width * 0.41, size.height * 0.455) * zoom;
          final projection = _Projection(center, radius, _latitude, _longitude);
          final markers = <_Marker>[];
          for (final city in cities.values) {
            final node = city.first;
            final projected = projection.project(
              _Point.fromDegrees(node.latitude, node.longitude),
            );
            if (projected.depth < 0.07) continue;
            var position = projected.position;
            // Give nearby cities independent click targets while the painter
            // keeps a leader line to the actual location.
            var step = 0;
            while (markers.any(
              (marker) => (marker.position - position).distance < 48,
            )) {
              final angle = step * math.pi / 3;
              final distance = 49.0 * (1 + step ~/ 6);
              position =
                  projected.position + Offset.fromDirection(angle, distance);
              step++;
            }
            markers.add(_Marker(city, projected.position, position));
          }

          return Listener(
            onPointerDown: (_) => _glide.stop(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (details) {
                _startZoom = zoom;
                _pinched = details.pointerCount > 1;
              },
              onScaleEnd: (end) => _release(end, zoom),
              onScaleUpdate: (details) => _updateView(details, zoom),
              child: ClipRect(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: FutureBuilder(
                          future: _land,
                          builder: (context, snapshot) => RepaintBoundary(
                            child: CustomPaint(
                              painter: _GlobePainter(
                                projection,
                                snapshot.data ?? const [],
                                markers,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ..._captions(markers, size, center, radius),
                    for (final marker in markers)
                      Positioned(
                        left: marker.position.dx - 24,
                        top: marker.position.dy - 24,
                        child: _NodeMarker(
                          node: marker.city.first,
                          count: marker.city.length,
                          selected: marker.city.any(
                            (n) => n.id == widget.selected?.id,
                          ),
                          onSelect: () => widget.onSelect(marker.city.first),
                        ),
                      ),
                    if (widget.showControls)
                      Positioned.fill(
                        bottom: 6,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.bottomRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              _control(
                                'Rotate west',
                                Icons.chevron_left,
                                () => _rotate(-35, 0),
                              ),
                              _control(
                                'Reset globe view',
                                Icons.my_location,
                                () => setState(() {
                                  _zoom = 1;
                                  _animateZoom = true;
                                  _latitude = _homeLatitude;
                                  _longitude = _homeLongitude;
                                }),
                              ),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _control(
                                    'Zoom in',
                                    Icons.add,
                                    _zoom >= _zoomLevels.last
                                        ? null
                                        : () => _setZoom(
                                            _zoomLevels.firstWhere(
                                              (level) => level > _zoom,
                                            ),
                                          ),
                                  ),
                                  const SizedBox(height: 5),
                                  _control(
                                    'Zoom out',
                                    Icons.remove,
                                    _zoom <= _zoomLevels.first
                                        ? null
                                        : () => _setZoom(
                                            _zoomLevels.lastWhere(
                                              (level) => level < _zoom,
                                            ),
                                          ),
                                  ),
                                  const SizedBox(height: 5),
                                  _control(
                                    'Rotate east',
                                    Icons.chevron_right,
                                    () => _rotate(35, 0),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _control(String label, IconData icon, VoidCallback? callback) =>
      Padding(
        padding: const EdgeInsets.only(left: 5),
        child: IconButton.outlined(
          tooltip: JourneyStrings.of(context).localize(label),
          onPressed: callback,
          style: IconButton.styleFrom(
            foregroundColor: Palette.secondary,
            side: const BorderSide(color: Palette.line),
            backgroundColor: Palette.map,
            fixedSize: const Size.square(48),
            minimumSize: const Size.square(48),
            padding: EdgeInsets.zero,
          ),
          icon: Icon(icon, size: 17),
        ),
      );
}

class _NodeMarker extends StatelessWidget {
  const _NodeMarker({
    required this.node,
    required this.count,
    required this.selected,
    required this.onSelect,
  });

  final VpnNode node;
  final int count;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final label = count > 1
        ? '${node.city} · $count servers'
        : '${node.city} · ${node.id}';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        excludeFromSemantics: true,
        message: label,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            key: ValueKey('globe-node-${node.id}'),
            customBorder: const CircleBorder(),
            onTap: onSelect,
            mouseCursor: SystemMouseCursors.click,
            child: SizedBox.square(
              dimension: 48,
              child: Center(
                child: Container(
                  width: count > 1
                      ? 22
                      : selected
                      ? 19
                      : 13,
                  height: count > 1
                      ? 22
                      : selected
                      ? 19
                      : 13,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Palette.accent.withValues(
                        alpha: selected || count > 1 ? .95 : .42,
                      ),
                    ),
                    color: count > 1 && selected
                        ? Palette.accent
                        : const Color(0xff123e45),
                  ),
                  child: count > 1
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$count',
                              style: TextStyle(
                                fontSize: 12,
                                height: 1,
                                fontWeight: FontWeight.bold,
                                color: selected
                                    ? Palette.darkInk
                                    : Palette.accent,
                              ),
                            ),
                          ),
                        )
                      : Container(
                          width: selected ? 7 : 5,
                          height: selected ? 7 : 5,
                          decoration: const BoxDecoration(
                            color: Palette.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Marker {
  const _Marker(this.city, this.anchor, this.position);
  final List<VpnNode> city;
  final Offset anchor;
  final Offset position;
}

class _Point {
  _Point.fromDegrees(double latitude, double longitude)
    : sinLat = math.sin(latitude * _radians),
      cosLat = math.cos(latitude * _radians),
      sinLon = math.sin(longitude * _radians),
      cosLon = math.cos(longitude * _radians);

  final double sinLat, cosLat, sinLon, cosLon;
}

class _Projection {
  _Projection(this.center, this.radius, double latitude, double longitude)
    : sinLat = math.sin(latitude * _radians),
      cosLat = math.cos(latitude * _radians),
      sinLon = math.sin(longitude * _radians),
      cosLon = math.cos(longitude * _radians);

  final Offset center;
  final double radius;
  final double sinLat, cosLat, sinLon, cosLon;

  ({Offset position, double depth}) project(_Point point) {
    final cosDelta = point.cosLon * cosLon + point.sinLon * sinLon;
    final sinDelta = point.sinLon * cosLon - point.cosLon * sinLon;
    final x = point.cosLat * sinDelta;
    final y = cosLat * point.sinLat - sinLat * point.cosLat * cosDelta;
    return (
      position: center + Offset(x, -y) * radius,
      depth: sinLat * point.sinLat + cosLat * point.cosLat * cosDelta,
    );
  }
}

class _GlobePainter extends CustomPainter {
  const _GlobePainter(this.projection, this.land, this.markers);

  final _Projection projection;
  final List<_Point> land;
  final List<_Marker> markers;

  static final _graticule = [
    for (var lat = -60; lat <= 60; lat += 30)
      [
        for (var lon = -180; lon <= 180; lon += 3)
          _Point.fromDegrees(lat.toDouble(), lon.toDouble()),
      ],
    for (var lon = -180; lon < 180; lon += 30)
      [
        for (var lat = -90; lat <= 90; lat += 3)
          _Point.fromDegrees(lat.toDouble(), lon.toDouble()),
      ],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = projection.center;
    final radius = projection.radius;
    final bounds = Rect.fromCircle(center: center, radius: radius);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xff234251);
    for (final buffer in [11.0, 22.0]) {
      outline.color = const Color(0xff234251)
          .withValues(alpha: buffer == 11 ? .55 : .25);
      canvas.drawCircle(center, radius + buffer, outline);
    }
    final sphere = const RadialGradient(
      center: Alignment(-.22, -.28),
      radius: .72,
      colors: [Color(0xff193b48), Color(0xff132c3a), Color(0xff09151f)],
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()..shader = sphere.createShader(bounds),
    );

    final grid = Paint()
      ..color = const Color(0xff365865).withValues(alpha: .37)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    for (final curve in _graticule) {
      final path = Path();
      var visible = false;
      for (final point in curve) {
        final projected = projection.project(point);
        if (projected.depth < 0) {
          visible = false;
          continue;
        }
        final Offset(:dx, :dy) = projected.position;
        if (visible) {
          path.lineTo(dx, dy);
        } else {
          path.moveTo(dx, dy);
          visible = true;
        }
      }
      canvas.drawPath(path, grid);
    }

    final dot = Paint();
    for (final point in land) {
      final projected = projection.project(point);
      if (projected.depth <= 0) continue;
      dot.color = const Color(0xff82b5bd)
          .withValues(alpha: .2 + projected.depth * .48);
      canvas.drawCircle(
        projected.position,
        (0.52 + projected.depth * .6) * (radius / 188).clamp(.70, 1.45),
        dot,
      );
    }

    outline.color = const Color(0xff436578);
    canvas.drawCircle(center, radius, outline);
    for (final marker in markers) {
      if (marker.anchor == marker.position) continue;
      canvas.drawLine(
        marker.anchor,
        marker.position,
        Paint()..color = Palette.accent.withValues(alpha: .36),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlobePainter old) {
    final previous = old.projection;
    if (land != old.land ||
        projection.center != previous.center ||
        projection.radius != previous.radius ||
        projection.sinLat != previous.sinLat ||
        projection.cosLat != previous.cosLat ||
        projection.sinLon != previous.sinLon ||
        projection.cosLon != previous.cosLon ||
        markers.length != old.markers.length) {
      return true;
    }
    // Interactive pins are separate widgets. Only their leader lines
    // are painted on the globe.
    for (var i = 0; i < markers.length; i++) {
      if (markers[i].anchor != old.markers[i].anchor ||
          markers[i].position != old.markers[i].position) {
        return true;
      }
    }
    return false;
  }
}
