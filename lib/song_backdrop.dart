import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart';

const _audio = MethodChannel('karaoke_anything/audio');

/// Width the backdrop decodes the cover at. Stretched over the screen, so
/// few pixels read as a soft blur without a blur filter repainting every
/// frame.
const _backdropWidth = 32;

/// The song's cover in its cache folder: WebP, 640 px wide, tens of KB.
const coverFile = 'artwork.webp';

/// The 320 px cover earlier versions stored; replaced by [coverFile].
const _oldCoverFile = 'cover.webp';

/// A song's cover: the YouTube thumbnail, or the picture embedded in the
/// audio file. Null while loading or when there is none.
///
/// Once the song is processed ([attach]), the cover is stored with it, so it
/// also shows offline.
class SongCover extends ValueNotifier<ImageProvider?> {
  SongCover(this.source) : super(null) {
    _loadFromSource();
  }

  final String source;
  String? _attached;
  bool _disposed = false;

  /// Where the shown cover is, for the media notification: the thumbnail
  /// URL or the stored file. Null for a cover only held in memory.
  Uri? artUri;

  /// True once the source has been looked at: a null [value] then means
  /// the song has no cover, rather than one still loading.
  bool settled = false;

  /// YouTube thumbnails are 16:9; embedded covers are usually square.
  bool get wide => isYoutubeLink(source);

  void _show(ImageProvider cover) {
    if (!_disposed) value = cover;
  }

  /// YouTube thumbnails to try, largest first. The largest is missing for
  /// some videos; the next is 4:3 with black bars, cropped when stored.
  Future<List<String>> _thumbnails() async {
    if (!wide) return const [];
    final id = await youtubeId(source);
    return [
      for (final name in ['maxresdefault', 'hqdefault'])
        'https://i.ytimg.com/vi/$id/$name.jpg',
    ];
  }

  /// Shows the cover straight from the source while the song is processed.
  Future<void> _loadFromSource() async {
    try {
      final urls = await _thumbnails();
      ImageProvider? cover;
      if (urls.isNotEmpty) {
        // Always there; shown cropped, which hides its black bars.
        cover = NetworkImage(urls.last);
      } else {
        final bytes = await _audio.invokeMethod<Uint8List>('artwork', {
          'uri': source,
        });
        if (bytes != null && bytes.isNotEmpty) cover = MemoryImage(bytes);
      }
      // The stored copy, if it came first, wins.
      if (cover != null && value == null) {
        if (urls.isNotEmpty) artUri = Uri.parse(urls.last);
        _show(cover);
      }
    } on Object {
      // No cover.
    } finally {
      settled = true;
      if (!_disposed) notifyListeners();
    }
  }

  /// Stores the cover in the processed song's folder, once, and shows that
  /// copy from then on.
  Future<void> attach(Directory song) async {
    if (_attached == song.path) return;
    _attached = song.path;
    final file = File('${song.path}/$coverFile');
    try {
      if (!await file.exists()) {
        final urls = await _thumbnails();
        final saved = await _audio.invokeMethod<bool>('saveCover', {
          'urls': urls,
          'uri': urls.isEmpty ? source : null,
          'path': file.path,
        });
        if (saved != true) return;
        final old = File('${song.path}/$_oldCoverFile');
        if (await old.exists()) await old.delete();
      }
      artUri = file.uri;
      _show(FileImage(file));
    } on Object {
      // Offline or no cover: whatever already shows stays.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// An image that fades in once, and keeps showing while its provider is
/// swapped for another copy of the same picture.
class _CoverImage extends StatefulWidget {
  const _CoverImage(this.image);

  final ImageProvider image;

  @override
  State<_CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<_CoverImage> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) => Image(
    image: widget.image,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
    frameBuilder: (context, child, frame, synchronous) {
      if (frame != null) _shown = true;
      return AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 400),
        child: child,
      );
    },
  );
}

/// The screen background for a song: its cover, blurred and darkened, over
/// the app background; without a cover, the app background alone.
class SongBackdrop extends StatelessWidget {
  const SongBackdrop({super.key, required this.cover});

  final SongCover cover;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<ImageProvider?>(
        valueListenable: cover,
        builder: (context, image, _) => Stack(
          fit: StackFit.expand,
          children: [
            const GlassBackground(),
            if (image != null) ...[
              _CoverImage(ResizeImage(image, width: _backdropWidth)),
              // Keeps white lyrics readable over any cover.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppColors.background.withValues(alpha: 0.72),
                      AppColors.background.withValues(alpha: 0.8),
                      AppColors.background.withValues(alpha: 0.9),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The app logo on its orange gradient, for songs without a cover.
class LogoArt extends StatelessWidget {
  const LogoArt({super.key});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      // The colours of tools/branding/background.jpg.
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFFFFA030), Color(0xFFFF7A1A), Color(0xFFFF5A00)],
        ),
      ),
      child: FractionallySizedBox(
        heightFactor: 0.62,
        child: Image.asset(
          'assets/images/logo_glyph.png',
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}

/// The cover, sharp, [height] tall: 16:9 for YouTube, square otherwise.
/// Songs without a cover show the app logo instead.
class CoverThumbnail extends StatelessWidget {
  const CoverThumbnail({super.key, required this.cover, required this.height});

  final SongCover cover;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ImageProvider?>(
      valueListenable: cover,
      builder: (context, image, _) {
        final width = cover.wide ? height * 16 / 9 : height;
        // Still loading: keep the space, so nothing moves when it arrives.
        if (image == null && !cover.settled) {
          return SizedBox(width: width, height: height);
        }
        if (image == null) {
          // The logo is a square tile, rounded like the app's OrangeTile.
          return _Framed(
            size: Size.square(height),
            radius: height * 0.3,
            child: const LogoArt(),
          );
        }
        final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
        return _Framed(
          size: Size(width, height),
          // Square covers round like the app's tiles, wide ones like its
          // cards.
          radius: cover.wide ? 24 : height * 0.3,
          child: _CoverImage(ResizeImage(image, width: pixels)),
        );
      },
    );
  }
}

/// Art with the app's thin edge and a soft shadow.
class _Framed extends StatelessWidget {
  const _Framed({
    required this.size,
    required this.radius,
    required this.child,
  });

  final Size size;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: size.width,
    height: size.height,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: AppColors.edge),
      boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24)],
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}
