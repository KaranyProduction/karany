import 'package:flutter/foundation.dart';

/// Where the app is published. GPLv3 (through NewPipeExtractor) asks that
/// users can get the source, which [sourceUrl] points to.
const websiteUrl = 'https://karanyproduction.github.io/karany/';
const sourceUrl = 'https://github.com/KaranyProduction/karany';

/// Donation page; the button stays hidden while this is empty.
const donateUrl = '';

/// Licences of what the app bundles or downloads that Flutter's licence
/// page does not list on its own: native libraries and models.
void registerLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (package, text) in _notices) {
      yield LicenseEntryWithLineBreaks([package], text);
    }
  });
}

const _notices = [
  (
    'Zipformer-vi 30M (nhận lời tiếng Việt)',
    'Zipformer-30M-RNNT-6000h by Thien Hy Nguyen (hynt), '
        'https://huggingface.co/hynt/Zipformer-30M-RNNT-6000h, converted to '
        'ONNX by the sherpa-onnx project. Licensed under Creative Commons '
        'Attribution-NonCommercial-NoDerivatives 4.0 '
        '(https://creativecommons.org/licenses/by-nc-nd/4.0/). Downloaded on '
        'first use from its original host, unmodified.',
  ),
  (
    'Zipformer-en (nhận lời tiếng Anh)',
    'sherpa-onnx-zipformer-en-2023-06-26 by the k2-fsa / icefall project. '
        'Licensed under the Apache License 2.0. Downloaded on first use.',
  ),
  (
    'Spleeter 2-stems (tách giọng)',
    'Spleeter pretrained models by Deezer Research, MIT License, converted '
        'to ONNX (fp16) by the sherpa-onnx project. Downloaded on first use.',
  ),
  (
    'sherpa-onnx',
    'Next-gen Kaldi sherpa-onnx, https://github.com/k2-fsa/sherpa-onnx. '
        'Licensed under the Apache License 2.0.',
  ),
  (
    'FFmpeg / FFmpegKit',
    'This app uses FFmpeg (https://ffmpeg.org) through FFmpegKit '
        '(ffmpeg-kit-audio), licensed under the GNU Lesser General Public '
        'License 3.0. It is linked dynamically as separate shared libraries. '
        'Source: https://github.com/antonkarpenko/ffmpeg-kit and '
        'https://ffmpeg.org/download.html.',
  ),
  (
    'NewPipeExtractor',
    'https://github.com/TeamNewPipe/NewPipeExtractor, licensed under the '
        'GNU General Public License 3.0. Karany is therefore also licensed '
        'under GPLv3; its source is at $sourceUrl.',
  ),
  (
    'LRCLIB',
    'Lyrics are looked up on https://lrclib.net when a song is opened. '
        'Only the song title is sent.',
  ),
];
