import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;

import 'src/rust/frb_generated.dart';

export 'src/rust/api.dart';
export 'src/rust/frb_generated.dart' show RustLib;

/// Desktop packages always load their own native library, independent of the
/// launcher's working directory. Mobile platforms use the system loader.
Future<void> initializeBundledCore({Directory? executableDirectory}) {
  final root = executableDirectory ?? File(Platform.resolvedExecutable).parent;
  final library = switch (Platform.operatingSystem) {
    'windows' => 'xl_core.dll',
    'linux' => 'lib/libxl_core.so',
    'macos' => '../Frameworks/xl_core.framework/xl_core',
    _ => null,
  };
  return RustLib.init(
    externalLibrary: library == null
        ? null
        : ExternalLibrary.open(root.uri.resolve(library).toFilePath()),
  );
}
