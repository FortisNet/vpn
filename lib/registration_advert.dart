import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// An advert has no authority over the VPN. Its only possible destination is
/// this app's own account drawer. Never interpret content as HTML or a URL.
class RegistrationAdvert {
  RegistrationAdvert._(
    this.title,
    this.subtitle,
    this.tag,
    this.height,
    this.image,
    this.opensAccount,
    this.lifetime,
  );
  final String title, subtitle, tag;
  final double height;
  final Uint8List? image;
  final bool opensAccount;
  final Duration lifetime;

  static RegistrationAdvert? parse(Object? value) {
    if (value case {
      'title': final String title,
      'subtitle': final String subtitle,
      'tag': final String tag,
      'height': final int height,
      'action': final String action,
      'seconds': final int seconds,
      'image': final image,
    }) {
      if (![120, 140, 160].contains(height) ||
          !['none', 'account'].contains(action) ||
          seconds < 1 ||
          seconds > 600 ||
          title.trim().isEmpty ||
          title.length > 48 ||
          subtitle.trim().isEmpty ||
          subtitle.length > 96 ||
          tag.trim().isEmpty ||
          tag.length > 20) {
        return null;
      }
      Uint8List? bytes;
      if (image != null) {
        if (image is! String || image.length > 131072) return null;
        try {
          bytes = base64Decode(image);
        } on FormatException {
          return null;
        }
      }
      return RegistrationAdvert._(
        title,
        subtitle,
        tag,
        height.toDouble(),
        bytes,
        action == 'account',
        Duration(seconds: seconds),
      );
    }
    return null;
  }
}

class RegistrationCard extends StatelessWidget {
  const RegistrationCard({
    super.key,
    required this.advert,
    required this.dismiss,
    required this.openAccount,
  });
  final RegistrationAdvert advert;
  final VoidCallback dismiss, openAccount;
  @override
  Widget build(BuildContext context) {
    final action = advert.opensAccount;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SizedBox(
          height: advert.height,
          child: Material(
            color: const Color(0xff163443),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: action
                        ? () {
                            dismiss();
                            openAccount();
                          }
                        : null,
                    child: Semantics(
                      label: [
                        advert.tag,
                        advert.title,
                        advert.subtitle,
                        if (action) 'Open My VPN',
                      ].join('. '),
                      excludeSemantics: true,
                      button: action,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          left: 12,
                          top: 8,
                          bottom: 8,
                        ),
                        child: Row(
                          children: [
                            if (advert.image case final bytes?) ...[
                              Flexible(
                                flex: 1,
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(
                                      bytes,
                                      fit: BoxFit.cover,
                                      cacheWidth: 200,
                                      errorBuilder: (_, _, _) =>
                                          const SizedBox.shrink(),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              flex: 3,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    child: Text(
                                      advert.tag,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: const TextStyle(
                                        color: Color(0xff73e0b2),
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  Flexible(
                                    flex: 2,
                                    child: Text(
                                      advert.title,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  Flexible(
                                    flex: 3,
                                    child: Text(
                                      advert.subtitle,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: advert.height == 120 ? 2 : 3,
                                      style: const TextStyle(
                                        color: Color(0xffd4e3ed),
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: 'Dismiss advert',
                      onPressed: dismiss,
                      icon: const Icon(Icons.close, size: 18),
                    ),
                    if (action)
                      IconButton(
                        tooltip: 'Open My VPN',
                        onPressed: () {
                          dismiss();
                          openAccount();
                        },
                        icon: const Icon(Icons.arrow_forward, size: 18),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
