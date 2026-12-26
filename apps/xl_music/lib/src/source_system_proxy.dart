import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

bool containsOnlySourceFakeIps(List<InternetAddress> addresses) =>
    addresses.isNotEmpty &&
    addresses.every((address) {
      final bytes = address.rawAddress;
      return bytes.length == 4 &&
          bytes[0] == 198 &&
          (bytes[1] == 18 || bytes[1] == 19);
    });

/// The effective static HTTPS proxy for this URL, if it is exactly 127.0.0.1.
int? systemConnectPort(Uri uri) {
  if (uri.scheme != 'https') return null;
  try {
    if (Platform.isWindows) return _WinProxySettings.portFor(uri);
    return Platform.isMacOS ? _MacProxySettings.portFor(uri) : null;
  } on ArgumentError {
    // An unavailable or incomplete framework is equivalent to no proxy.
    return null;
  }
}

/// Only parse fixed loopback settings. PAC files and automatic discovery
/// must never run in the player or override an explicit bypass.
int? windowsConnectPort(Uri uri, String proxy, String bypass) {
  if (uri.scheme != 'https' ||
      proxy.isEmpty ||
      proxy.length > 4096 ||
      bypass.length > 32768 ||
      uri.host.isEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (host == 'localhost' || host == '::1' || host.startsWith('127.')) {
    return null;
  }
  for (final entry in bypass.toLowerCase().split(';')) {
    var item = entry.trim();
    if (item.isEmpty) continue;
    if (item == '<local>') {
      if (!host.contains('.')) return null;
      continue;
    }
    if (item.startsWith('https://')) item = item.substring(8);
    if (!RegExp(r'^[a-z0-9.*_:\[\]-]+$').hasMatch(item)) return null;
    // Use literal segments instead of converting arbitrary wildcard input
    // into a potentially expensive regular expression.
    bool matches(String address) {
      final pieces = item.split('*');
      if (pieces.length == 1) return item == address;
      if (!address.startsWith(pieces.first) || !address.endsWith(pieces.last)) {
        return false;
      }
      var at = pieces.first.length;
      for (var i = 1; i < pieces.length - 1; i++) {
        final index = address.indexOf(pieces[i], at);
        if (index < 0) return false;
        at = index + pieces[i].length;
      }
      return at + pieces.last.length <= address.length;
    }

    if (matches(host) || matches('$host:${uri.port}')) return null;
  }
  final entries = proxy
      .toLowerCase()
      .split(';')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty);
  String? target;
  for (final entry in entries) {
    if (!entry.contains('=')) {
      if (entries.length != 1) return null;
      target = entry;
    } else if (entry.startsWith('https=')) {
      if (target != null) return null;
      target = entry.substring(6).trim();
    }
  }
  final match = RegExp(r'^(?:http://)?127\.0\.0\.1:([0-9]{1,5})$')
      .firstMatch(target ?? '');
  final port = int.tryParse(match?[1] ?? '') ?? 0;
  return port > 0 && port <= 65535 ? port : null;
}

final class _UserProxyConfig extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Utf16> autoConfigUrl;
  external Pointer<Utf16> proxy;
  external Pointer<Utf16> bypass;
}

abstract final class _WinProxySettings {
  static final _read = DynamicLibrary.open('winhttp.dll')
      .lookupFunction<
        Int32 Function(Pointer<_UserProxyConfig>),
        int Function(Pointer<_UserProxyConfig>)
      >('WinHttpGetIEProxyConfigForCurrentUser');
  static final _free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Utf16> Function(Pointer<Utf16>),
        Pointer<Utf16> Function(Pointer<Utf16>)
      >('GlobalFree');
  static int? portFor(Uri uri) {
    final config = calloc<_UserProxyConfig>();
    try {
      if (_read(config) == 0 ||
          config.ref.proxy == nullptr ||
          config.ref.autoConfigUrl != nullptr) {
        return null;
      }
      return windowsConnectPort(
        uri,
        config.ref.proxy.toDartString(),
        config.ref.bypass == nullptr ? '' : config.ref.bypass.toDartString(),
      );
    } finally {
      for (final value in [
        config.ref.autoConfigUrl,
        config.ref.proxy,
        config.ref.bypass,
      ]) {
        if (value != nullptr) _free(value);
      }
      calloc.free(config);
    }
  }
}

abstract final class _MacProxySettings {
  static final _network = DynamicLibrary.open(
    '/System/Library/Frameworks/CFNetwork.framework/CFNetwork',
  );
  static final _foundation = DynamicLibrary.open(
    '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
  );
  static final _copySettings = _network
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'CFNetworkCopySystemProxySettings',
      );
  static final _copyProxies = _network
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>)
      >('CFNetworkCopyProxiesForURL');
  static final _createString = _foundation
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int)
      >('CFStringCreateWithCString');
  static final _createUrl = _foundation
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
      >('CFURLCreateWithString');
  static final _count = _foundation
      .lookupFunction<
        IntPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CFArrayGetCount');
  static final _at = _foundation
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, IntPtr),
        Pointer<Void> Function(Pointer<Void>, int)
      >('CFArrayGetValueAtIndex');
  static final _value = _foundation
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>)
      >('CFDictionaryGetValue');
  static final _equal = _foundation
      .lookupFunction<
        Uint8 Function(Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Void>)
      >('CFEqual');
  static final _typeId = _foundation
      .lookupFunction<
        UintPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('CFGetTypeID');
  static final _numberTypeId = _foundation
      .lookupFunction<UintPtr Function(), int Function()>('CFNumberGetTypeID');
  static final _readNumber = _foundation
      .lookupFunction<
        Uint8 Function(Pointer<Void>, IntPtr, Pointer<Int64>),
        int Function(Pointer<Void>, int, Pointer<Int64>)
      >('CFNumberGetValue');
  static final _release = _foundation
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CFRelease');

  static Pointer<Void> _constant(String name) =>
      _network.lookup<Pointer<Void>>(name).value;

  static int? portFor(Uri uri) => using((arena) {
    Pointer<Void> owned(Pointer<Void> ref) =>
        ref == nullptr ? ref : arena.using(ref, _release);

    Pointer<Void> string(String value) => owned(
      _createString(
        nullptr,
        value.toNativeUtf8(allocator: arena),
        0x08000100, // kCFStringEncodingUTF8
      ),
    );

    final settings = owned(_copySettings());
    if (settings == nullptr) return null;
    final urlString = string(uri.toString());
    if (urlString == nullptr) return null;
    final url = owned(_createUrl(nullptr, urlString, nullptr));
    if (url == nullptr) return null;
    final proxies = owned(_copyProxies(url, settings));
    if (proxies == nullptr || _count(proxies) == 0) return null;

    // Use only the first effective route. CFNetwork also returns descriptors
    // for proxy bypass and PAC, which have different types.
    final proxy = _at(proxies, 0);
    final type = _value(proxy, _constant('kCFProxyTypeKey'));
    if (type == nullptr || _equal(type, _constant('kCFProxyTypeHTTPS')) == 0) {
      return null;
    }
    final host = _value(proxy, _constant('kCFProxyHostNameKey'));
    final loopback = string('127.0.0.1');
    if (host == nullptr || loopback == nullptr || _equal(host, loopback) == 0) {
      return null;
    }
    final port = _value(proxy, _constant('kCFProxyPortNumberKey'));
    if (port == nullptr || _typeId(port) != _numberTypeId()) return null;
    final number = arena<Int64>();
    if (_readNumber(port, 4 /* kCFNumberSInt64Type */, number) == 0) {
      return null;
    }
    return number.value >= 1 && number.value <= 65535 ? number.value : null;
  });
}
