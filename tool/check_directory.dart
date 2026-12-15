// Explicit integration check. No registration or VPN state changes.
import 'dart:io';

import 'package:fortis_vpn/Service/directory.dart';

Future<void> main(List<String> args) async {
  final listing = await fetchDirectory();
  final node = listing.nodes.singleWhere((entry) => entry.ip == args.single);
  if (node.ip == listing.clientIp) throw StateError('Expected a distinct exit');
  stdout.writeln(
    '${node.id} ${node.ip} age=${node.age}s ready=${node.vpnReady}',
  );
}
