import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/playback.dart';

/// Exercises the real playback queue without opening an audio device.
/// Tests stop at the mock account's stream authorization boundary.
final class OfflineCloudOutput extends Fake implements PlaybackOutput {
  @override
  Stream<({int source, Duration time})> get clock => const Stream.empty();

  @override
  Stream<({int source, bool failed})> get endings => const Stream.empty();

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}
