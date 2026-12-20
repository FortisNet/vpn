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

class _NetworkGlobeState extends State<NetworkGlobe> {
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
      _latitude = node.latitude * 0.72;
      _longitude = node.longitude;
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final center = Offset(size.width * 0.5, size.height * 0.49);
        final radius = math.min(size.width * 0.41, size.height * 0.455);
        final projection = _Projection(center, radius, _latitude, _longitude);
        final markers = <_Marker>[];
        for (final node in widget.nodes) {
          final projected = projection.project(
            _Point.fromDegrees(node.latitude, node.longitude),
          );
          if (projected.depth < 0.07) continue;
          var position = projected.position;
          // Give nearby cities independent click targets while the painter
          // keeps a leader line to the actual location.
          var step = 0;
          while (markers.any(
            (marker) => (marker.position - position).distance < 23,
          )) {
            final angle = step * math.pi / 3;
            final distance = 24.0 * (1 + step ~/ 6);
            position =
                projected.position + Offset.fromDirection(angle, distance);
            step++;
          }
          markers.add(_Marker(node, projected.position, position));
        }

        return Stack(
          children: [
            Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (details) =>
                      _rotate(-details.delta.dx * .42, details.delta.dy * .32),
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
            ),
            for (final marker in markers)
              Positioned(
                left: marker.position.dx - 11,
                top: marker.position.dy - 11,
                child: _NodeMarker(
                  node: marker.node,
                  selected: marker.node.id == widget.selected?.id,
                  onSelect: () => widget.onSelect(marker.node),
                ),
              ),
            if (widget.showControls)
              Positioned(
                right: 0,
                bottom: 6,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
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
                        _latitude = _homeLatitude;
                        _longitude = _homeLongitude;
                      }),
                    ),
                    _control(
                      'Rotate east',
                      Icons.chevron_right,
                      () => _rotate(35, 0),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _control(String label, IconData icon, VoidCallback callback) =>
      Padding(
        padding: const EdgeInsets.only(left: 5),
        child: IconButton.outlined(
          tooltip: label,
          onPressed: callback,
          style: IconButton.styleFrom(
            foregroundColor: Palette.secondary,
            side: const BorderSide(color: Palette.line),
            backgroundColor: Palette.map,
            fixedSize: const Size.square(36),
            minimumSize: const Size.square(36),
            padding: EdgeInsets.zero,
          ),
          icon: Icon(icon, size: 17),
        ),
      );
}

class _NodeMarker extends StatelessWidget {
  const _NodeMarker({
    required this.node,
    required this.selected,
    required this.onSelect,
  });

  final VpnNode node;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${node.city} · ${node.id}',
      child: Tooltip(
        excludeFromSemantics: true,
        message: '${node.city} · ${node.id}',
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            key: ValueKey('globe-node-${node.id}'),
            customBorder: const CircleBorder(),
            onTap: onSelect,
            mouseCursor: SystemMouseCursors.click,
            child: SizedBox.square(
              dimension: 22,
              child: Center(
                child: Container(
                  width: selected ? 19 : 13,
                  height: selected ? 19 : 13,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Palette.accent.withValues(
                        alpha: selected ? .95 : .42,
                      ),
                    ),
                    color: const Color(0xff123e45),
                  ),
                  child: Container(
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
  const _Marker(this.node, this.anchor, this.position);
  final VpnNode node;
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
