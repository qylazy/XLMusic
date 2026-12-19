import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    await const FlutterRustBridgeNativeAssetsBuilder(
      cratePath: '../../crates/core',
      extraCargoBuildArgs: ['--locked'],
    ).run(input: input, output: output);
  });
}
