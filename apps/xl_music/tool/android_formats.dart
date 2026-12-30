// Host fixture generator for scripts/check-android.sh. Reuse the Mac corpus.
import 'dart:io';

import 'check_decoder.dart' as decoder;

void main(List<String> arguments) {
  final target = Directory(arguments.single)..createSync(recursive: true);
  decoder.generateFormats(target);
  // The decoder corpus is silent. Give its MP3 fixture an audible spectrum
  // for the local recommendation analysis as well. The probe mutes playback.
  decoder.ffmpeg([
    '-y',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:sample_rate=48000:duration=4',
    '-c:a',
    'libmp3lame',
    '-b:a',
    '128k',
    '${target.path}/mpeg-layer3.mp3',
  ]);
}
