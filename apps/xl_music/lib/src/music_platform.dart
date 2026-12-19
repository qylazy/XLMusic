import 'dart:convert';
import 'dart:typed_data';

part 'account_plugins.dart';

/// A display/collection identity. Only [AccountPlatform] can be passed to
/// native account APIs. An installed plugin never impersonates an account.
sealed class MusicPlatform {
  String get name;
  String get id;
  String get displayName;
  String get badge;
  String get color;
  List<String> get permissions;
  bool allows(String permission);
}

extension MusicPlatformV2 on MusicPlatform {
  int get apiVersion => 2;
  bool get hostManaged => this is AccountPlatform;
}

enum AccountPlatform implements MusicPlatform {
  apple,
  spotify,
  netease,
  qq,
  kugou,
  soda;

  @override
  String get name => EnumName(this).name;
  AccountPluginManifest get manifest => AccountPluginManifest.builtins[this]!;
  String get iconAsset => 'assets/platforms/$name-music.png';
  @override
  String get id => 'org.xlmusic.account.$name';
  @override
  String get displayName => manifest.name;
  @override
  String get badge => manifest.badge;
  @override
  String get color => manifest.color;
  @override
  List<String> get permissions => manifest.permissions;
  @override
  bool allows(String permission) => permissions.contains(permission);
}

typedef PluginArtworkLoader = Future<Uint8List?> Function(
  Uri target,
  int maxBytes,
  Future<void> cancelled,
);

final class PluginTrackAction {
  const PluginTrackAction(this.id, this.title);
  final String id;
  final String title;
}

/// An activation is its own identity. Old rows cannot address a newly enabled
/// package, even when the two packages have exactly the same manifest ID.
final class PluginPlatform implements MusicPlatform {
  PluginPlatform({
    required this.id,
    required this.displayName,
    required this.badge,
    required this.color,
    required this.iconPng,
    required this.actions,
    required this.permissions,
    this.loadArtwork,
  });

  @override
  final String id, displayName, badge, color;
  final String? iconPng;
  final List<PluginTrackAction> actions;
  @override
  final List<String> permissions;
  final PluginArtworkLoader? loadArtwork;
  @override
  String get name => 'plugin.$id';
  @override
  bool allows(String permission) => permissions.contains(permission);
  late final Uint8List? iconBytes = _iconBytes(iconPng);

  PluginPlatform activate(PluginArtworkLoader? loader) => PluginPlatform(
    id: id,
    displayName: displayName,
    badge: badge,
    color: color,
    iconPng: iconPng,
    actions: actions,
    permissions: permissions,
    loadArtwork: loader,
  );

  static Uint8List? _iconBytes(String? encoded) {
    if (encoded == null || encoded.length > 16384) return null;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length < 45 || bytes.length > 12288) return null;
      final data = ByteData.sublistView(bytes);
      if (data.getUint32(0) != 0x89504e47 ||
          data.getUint32(4) != 0x0d0a1a0a ||
          data.getUint32(8) != 13 ||
          data.getUint32(12) != 0x49484452 ||
          data.getUint32(16) != data.getUint32(20) ||
          data.getUint32(16) < 16 ||
          data.getUint32(16) > 256) {
        return null;
      }
      var hasImage = false;
      var offset = 33;
      while (offset + 12 <= bytes.length) {
        final length = data.getUint32(offset);
        final kind = data.getUint32(offset + 4);
        offset += 12 + length;
        if (offset > bytes.length) return null;
        switch (kind) {
          case 0x49484452: // IHDR twice
          case 0x6163544c: // acTL
          case 0x6663544c: // fcTL
          case 0x66644154: // fdAT
            return null;
          case 0x49444154: // IDAT
            hasImage = true;
          case 0x49454e44: // IEND
            return hasImage && length == 0 && offset == bytes.length
                ? bytes.asUnmodifiableView()
                : null;
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
