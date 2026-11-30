import 'package:file_picker/file_picker.dart';

import 'about_screen.dart';
import 'app_info.dart';
import 'karaoke_screen.dart';
import 'queue_screen.dart';
import 'song_queue.dart';
import 'storage_screen.dart';
import 'youtube.dart';
import 'youtube_screen.dart';
import 'youtube_search_screen.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

const _audio = MethodChannel('karaoke_anything/audio');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerLicenses();
  SongQueue.instance.load();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Karany',
      theme: appTheme(),
      home: const MusicLibrary(),
    );
  }
}

class AudioTrack {
  AudioTrack(Map<Object?, Object?> data)
    : uri = data['uri'] as String,
      title = data['title'] as String,
      artist = data['artist'] as String,
      duration = Duration(milliseconds: data['duration'] as int);

  final String uri;
  final String title;
  final String artist;
  final Duration duration;

  String get displayTitle => title.isEmpty ? 'Bài hát chưa đặt tên' : title;

  /// The artist, when the file names one.
  String get knownArtist => artist == '<unknown>' ? '' : artist;

  QueueItem get queued =>
      QueueItem(source: uri, title: displayTitle, artist: knownArtist);

  String get subtitle {
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    final time = '${duration.inMinutes}:$seconds';
    return artist.isEmpty || artist == '<unknown>' ? time : '$artist · $time';
  }
}

class MusicLibrary extends StatefulWidget {
  const MusicLibrary({super.key});

  @override
  State<MusicLibrary> createState() => _MusicLibraryState();
}

class _MusicLibraryState extends State<MusicLibrary> {
  List<AudioTrack> _tracks = [];
  String _query = '';
  String? _error;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _scan();
    // Links shared from YouTube while the app runs, then one that launched it.
    _audio.setMethodCallHandler((call) async {
      if (call.method == 'sharedText') _openShared(call.arguments as String);
    });
    _audio
        .invokeMethod<String>('takeSharedText')
        .then((text) {
          if (text != null) _openShared(text);
        })
        .catchError((Object _) {});
  }

  void _openShared(String text) {
    if (!mounted) return;
    final link = findYoutubeLink(text);
    if (link == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không tìm thấy link YouTube để mở.')),
      );
      return;
    }
    _openYoutube(link);
  }

  void _openYoutube(String link) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => YoutubeScreen(url: link)));
  }

  Future<void> _openYoutubeSearch() async {
    // Offer a YouTube link the user just copied.
    String? copied;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      copied = findYoutubeLink(data?.text ?? '');
    } on PlatformException {
      copied = null;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => YoutubeSearchScreen(copiedLink: copied),
      ),
    );
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final rows = await _audio.invokeListMethod<Map<Object?, Object?>>('scan');
      if (!mounted) return;
      setState(() => _tracks = (rows ?? []).map(AudioTrack.new).toList());
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _tracks = [];
        _error = error.code == 'permission_denied'
            ? 'Hãy cho phép truy cập nhạc trong cài đặt ứng dụng rồi quét lại.'
            : 'Không đọc được thư viện nhạc. Bạn có thể thử quét lại.';
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() => _error = 'Thư viện nhạc hiện hỗ trợ Android.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _pickFile() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.audio);
      if (files.isEmpty || !mounted) return;
      final file = files.single;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              KaraokeScreen(source: file.uri.toString(), title: file.name),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không mở được file: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final matches = _tracks.where((track) {
      return track.displayTitle.toLowerCase().contains(query) ||
          track.artist.toLowerCase().contains(query);
    }).toList();
    final text = Theme.of(context).textTheme;

    return GlassScaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Karany',
                        style: text.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _tracks.isEmpty
                            ? 'Nhạc trên máy'
                            : 'Nhạc trên máy · ${_tracks.length} bài',
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _scanning ? null : _scan,
                  tooltip: 'Quét lại',
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AboutScreen(),
                    ),
                  ),
                  tooltip: 'Giới thiệu',
                  icon: const Icon(Icons.info_outline_rounded),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _Action(
                  label: 'YouTube',
                  hint: 'Tìm hoặc dán link YouTube',
                  icon: Icons.smart_display_rounded,
                  onTap: _openYoutubeSearch,
                ),
                const SizedBox(width: 10),
                _Action(
                  label: 'Chọn file',
                  hint: 'Chọn file audio',
                  icon: Icons.folder_open_rounded,
                  onTap: _pickFile,
                ),
                const SizedBox(width: 10),
                _Action(
                  label: 'Bộ nhớ',
                  hint: 'Bộ nhớ',
                  icon: Icons.storage_rounded,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const StorageScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Tìm bài hát hoặc nghệ sĩ',
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_scanning)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: LinearProgressIndicator(),
            )
          else if (_error != null || matches.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: GlassCard(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.library_music_rounded,
                          size: 40,
                          color: AppColors.orange,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _error ??
                              (_tracks.isEmpty
                                  ? 'Chưa tìm thấy nhạc trên máy.'
                                  : 'Không tìm thấy bài hát phù hợp.'),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: matches.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final track = matches[index];
                  return GlassCard(
                    radius: 20,
                    padding: const EdgeInsets.all(12),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (context) => TrackScreen(track: track),
                      ),
                    ),
                    child: Row(
                      children: [
                        const OrangeTile(icon: Icons.music_note_rounded),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                track.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Thêm vào hàng đợi',
                          icon: const Icon(
                            Icons.playlist_add_rounded,
                            color: AppColors.muted,
                          ),
                          onPressed: () => addToQueue(context, track.queued),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const QueueBar(),
        ],
      ),
    );
  }
}

/// A quick action on the library screen.
class _Action extends StatelessWidget {
  const _Action({
    required this.label,
    required this.hint,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String hint;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        label: hint,
        button: true,
        excludeSemantics: true,
        child: GlassCard(
          radius: 20,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          onTap: onTap,
          child: Column(
            children: [
              Icon(icon, color: AppColors.orange, size: 26),
              const SizedBox(height: 6),
              // Shrinks to fit rather than cutting the label off when the
              // phone uses large system text.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TrackScreen extends StatefulWidget {
  const TrackScreen({super.key, required this.track});

  final AudioTrack track;

  @override
  State<TrackScreen> createState() => _TrackScreenState();
}

class _TrackScreenState extends State<TrackScreen> {
  bool _previewing = false;

  Future<void> _preview() async {
    if (_previewing) {
      await _audio.invokeMethod<void>('stop');
      return;
    }

    setState(() => _previewing = true);
    try {
      await _audio.invokeMethod<void>('preview', {'uri': widget.track.uri});
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không phát được file audio này.')),
      );
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  @override
  void dispose() {
    if (_previewing) _audio.invokeMethod<void>('stop');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GlassScaffold(
      title: const Text('Chuẩn bị karaoke'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
        children: [
          const Center(
            child: OrangeTile(icon: Icons.music_note_rounded, size: 132),
          ),
          const SizedBox(height: 28),
          Text(
            widget.track.displayTitle,
            textAlign: TextAlign.center,
            style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            widget.track.subtitle,
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: 32),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    if (_previewing) await _audio.invokeMethod<void>('stop');
                    if (!context.mounted) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => KaraokeScreen(
                          source: widget.track.uri,
                          title: widget.track.displayTitle,
                          artist: widget.track.knownArtist,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.mic_rounded),
                  label: const Text('Tạo karaoke'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => addToQueue(context, widget.track.queued),
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: const Text('Thêm vào hàng đợi'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _preview,
                  icon: Icon(
                    _previewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    _previewing ? 'Dừng nghe thử' : 'Nghe thử bản gốc',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
