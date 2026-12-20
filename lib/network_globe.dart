import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'Service/vpn_service.dart';
import 'palette.dart';

class GlobeHeader extends StatelessWidget {
  const GlobeHeader({super.key});

  static final _destination = Uri.https('blockchain.fortisnet.io', '/');

  Future<void> _open(BuildContext context) async {
    try {
      if (await launchUrl(_destination, mode: LaunchMode.externalApplication)) {
        return;
      }
    } on PlatformException {
      // Offer the address if the OS cannot open a browser.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open blockchain.fortisnet.io in your browser.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(
        child: Text(
          'FortisNet VPN Nodes',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
      const SizedBox(width: 8),
      Semantics(
        link: true,
        child: IconButton.outlined(
          tooltip: 'Open blockchain.fortisnet.io',
          onPressed: () => _open(context),
          style: IconButton.styleFrom(
            foregroundColor: Palette.accent,
            side: const BorderSide(color: Palette.line),
            shape: const CircleBorder(),
            fixedSize: const Size.square(36),
            minimumSize: const Size.square(36),
            padding: EdgeInsets.zero,
          ),
          icon: const Icon(Icons.link, size: 20),
        ),
      ),
    ],
  );
}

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
  static const _zoomLevels = [.5, .75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];
  static const _defaultZoom = 2;
  int _zoomIndex = _defaultZoom;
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
    final cities = <(String, String), List<VpnNode>>{};
    for (final node in widget.nodes) {
      (cities[(node.countryCode, node.city.trim().toLowerCase())] ??= []).add(
        node,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _zoomLevels[_zoomIndex]),
      duration: const Duration(milliseconds: 180),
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
              (marker) => (marker.position - position).distance < 23,
            )) {
              final angle = step * math.pi / 3;
              final distance = 24.0 * (1 + step ~/ 6);
              position =
                  projected.position + Offset.fromDirection(angle, distance);
              step++;
            }
            markers.add(_Marker(city, projected.position, position));
          }

          return ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (details) => _rotate(
                        -details.delta.dx * .42 / zoom,
                        details.delta.dy * .32 / zoom,
                      ),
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
                              _zoomIndex = _defaultZoom;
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
                                _zoomIndex == _zoomLevels.length - 1
                                    ? null
                                    : () => setState(() => _zoomIndex++),
                              ),
                              const SizedBox(height: 5),
                              _control(
                                'Zoom out',
                                Icons.remove,
                                _zoomIndex == 0
                                    ? null
                                    : () => setState(() => _zoomIndex--),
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
          );
        },
      ),
    );
  }

  Widget _control(String label, IconData icon, VoidCallback? callback) =>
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
              dimension: 22,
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
