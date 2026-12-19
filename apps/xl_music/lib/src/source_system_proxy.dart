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
int? macSystemConnectPort(Uri uri) {
  if (!Platform.isMacOS || uri.scheme != 'https') return null;
  try {
    return _MacProxySettings.portFor(uri);
  } on ArgumentError {
    // An unavailable or incomplete framework is equivalent to no proxy.
    return null;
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
