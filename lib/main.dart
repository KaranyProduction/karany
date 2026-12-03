import 'package:file_picker/file_picker.dart';

import 'about_screen.dart';
import 'app_updater.dart';
import 'app_info.dart';
import 'extras.dart';
import 'karaoke_screen.dart';
import 'media_controls.dart';
import 'now_playing_bar.dart';
import 'queue_screen.dart';
import 'song_queue.dart';
import 'storage_screen.dart';
import 'update_check.dart';
import 'youtube.dart';
import 'youtube_screen.dart';
import 'youtube_search_screen.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

const _audio = MethodChannel('karaoke_anything/audio');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Media notification, lock screen and headset controls.
  await MediaControls.init();
  registerLicenses();
  SongQueue.instance.load();
  // Every screen shows the song being sung, as music apps do.
  GlassScaffold.bottomBar = () => const NowPlayingBar();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.openStartScreen = true});

  /// Whether to open the build's [startScreen]; tests of the library don't.
  final bool openStartScreen;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      theme: appTheme(),
      home: MusicLibrary(openStartScreen: openStartScreen),
    );
  }
}

const _marked =
    'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ';
const _plain =
    'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';

/// [text] in lower case without Vietnamese marks, for searching as people
/// type, often without them.
String foldVietnamese(String text) {
  final out = StringBuffer();
  for (final char in text.toLowerCase().split('')) {
    final i = _marked.indexOf(char);
    out.write(i < 0 ? char : _plain[i]);
  }
  return out.toString();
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

  /// Whether [query] is in the title or artist, ignoring case; true for
  /// an empty one.
  /// Vietnamese typed without its marks matches too ("lac troi" finds
  /// "Lạc Trôi").
  bool matches(String query) {
    final q = foldVietnamese(query.trim());
    return q.isEmpty ||
        foldVietnamese(displayTitle).contains(q) ||
        foldVietnamese(artist).contains(q);
  }
}

class MusicLibrary extends StatefulWidget {
  const MusicLibrary({super.key, this.openStartScreen = true});

  final bool openStartScreen;

  @override
  State<MusicLibrary> createState() => _MusicLibraryState();
}

class _MusicLibraryState extends State<MusicLibrary>
    with WidgetsBindingObserver {
  List<AudioTrack> _tracks = [];

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The app often stays in the background for days: back in front, it
  /// looks for a new release again (at most every few hours).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _update == null) _checkUpdate();
  }

  String? _error;
  bool _scanning = false;

  /// A newer release to tell about, if any.
  String? _update;

  Future<void> _checkUpdate() async {
    final version = await newerVersion();
    // This is the newest: an update downloaded before was installed.
    if (version == null) AppUpdater.cleanUp();
    if (mounted && version != null) setState(() => _update = version);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (startScreen case final open? when widget.openStartScreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => open()));
      });
    }
    _scan();
    _checkUpdate();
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
    openSharedLink(context, link).then((handled) {
      if (!handled && mounted) _openYoutube(link);
    });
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
      // Not waited on for long: the search matters more than the offer.
      final data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(milliseconds: 500));
      copied = findYoutubeLink(data?.text ?? '');
    } on Object {
      // No clipboard (tests, some phones): nothing to offer.
      copied = null;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => YoutubeSearchScreen(
          copiedLink: copied,
          local: (context, query) => [
            for (final track in _tracks)
              if (track.matches(query)) _trackTile(context, track),
          ],
        ),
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

  /// A song on the device: sing it, or queue it.
  Widget _trackTile(BuildContext context, AudioTrack track) {
    final text = Theme.of(context).textTheme;
    return GlassCard(
      radius: 20,
      padding: const EdgeInsets.all(12),
      // With songs queued or playing, ask where this one goes.
      onTap: () => singOrQueue(
        context,
        track.queued,
        whenIdle: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => TrackScreen(track: track),
          ),
        ),
        singNow: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => KaraokeScreen(
              source: track.uri,
              title: track.displayTitle,
              artist: track.knownArtist,
            ),
          ),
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
                  style: text.bodySmall?.copyWith(color: AppColors.muted),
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
  }

  @override
  Widget build(BuildContext context) {
    final matches = _tracks;
    final text = Theme.of(context).textTheme;

    // Sideways phones are short: the search sits beside the title and the
    // actions shrink to one line, leaving room for the songs.
    final short = MediaQuery.sizeOf(context).height < 560;
    // One search for YouTube and the device, on its own screen.
    final searchField = Semantics(
      button: true,
      label: 'Tìm bài hát',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openYoutubeSearch,
        // Looks like the search field it opens, but only opens it.
        child: const AbsorbPointer(
          child: TextField(
            readOnly: true,
            canRequestFocus: false,
            decoration: InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Tìm bài hát hoặc dán link YouTube',
            ),
          ),
        ),
      ),
    );
    return GlassScaffold(
      // Songs fill a grid on tablets.
      maxWidth: GlassScaffold.wideWidth,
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
                        appName,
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
                if (short)
                  Expanded(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: searchField,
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
          if (_update case final version?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _UpdateCard(
                version: version,
                onDismiss: () {
                  dismissVersion(version);
                  setState(() => _update = null);
                },
              ),
            ),
          SizedBox(height: short ? 10 : 16),
          if (!short) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: searchField,
            ),
            const SizedBox(height: 12),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _Action(
                  compact: short,
                  label: 'Chọn file',
                  hint: 'Chọn file audio',
                  icon: Icons.folder_open_rounded,
                  onTap: _pickFile,
                ),
                const SizedBox(width: 10),
                _Action(
                  compact: short,
                  label: 'Bộ nhớ',
                  hint: 'Bộ nhớ',
                  icon: Icons.storage_rounded,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const StorageScreen(),
                    ),
                  ),
                ),
                for (final extra in extraActions) ...[
                  const SizedBox(width: 10),
                  _Action(
                    compact: short,
                    label: extra.label,
                    hint: extra.hint,
                    icon: extra.icon,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => extra.open()),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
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
                              'Chưa có nhạc trên máy. Tìm bài hát ở ô trên '
                                  'để hát từ YouTube.',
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
              child: SongList(
                itemCount: matches.length,
                // Card padding and border around the 48 tall tile.
                rowHeight: 76,
                itemBuilder: (context, index) =>
                    _trackTile(context, matches[index]),
              ),
            ),
          const QueueBar(),
        ],
      ),
    );
  }
}

/// Tells about a newer release, with a button to download it.
class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.version, required this.onDismiss});

  final String version;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final updater = AppUpdater.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final step = updater.step;
        final downloading = step == UpdateStep.downloading;
        return GlassCard(
          strong: true,
          radius: 20,
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.system_update_rounded,
                    color: AppColors.orange,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Có bản mới $version',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          updater.describe(),
                          style: text.bodySmall?.copyWith(
                            color: step == UpdateStep.failed
                                ? AppColors.coral
                                : AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: downloading
                        ? null
                        : () => updater.update(version),
                    child: Text(switch (step) {
                      UpdateStep.idle => 'Cập nhật',
                      UpdateStep.downloading => 'Đang tải',
                      UpdateStep.failed => 'Thử lại',
                      _ => 'Cài đặt',
                    }),
                  ),
                  IconButton(
                    tooltip: 'Để sau',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: downloading ? null : onDismiss,
                  ),
                ],
              ),
              if (downloading)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 12, 2),
                  child: LinearProgressIndicator(
                    value: updater.progress,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(2),
                    backgroundColor: AppColors.edge,
                  ),
                ),
              if (step == UpdateStep.failed && browserCanUpdate)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => AboutScreen.open(latestApkUrl),
                    child: const Text('Tải bằng trình duyệt'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// A quick action on the library screen.
class _Action extends StatelessWidget {
  const _Action({
    this.compact = false,
    required this.label,
    required this.hint,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String hint;
  final IconData icon;
  final VoidCallback onTap;

  /// Icon and label side by side, for short screens.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        this.label,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
    );
    final icon = Icon(this.icon, color: AppColors.orange, size: 26);
    return Expanded(
      child: Semantics(
        label: hint,
        button: true,
        excludeSemantics: true,
        child: GlassCard(
          radius: 20,
          padding: EdgeInsets.symmetric(
            vertical: compact ? 10 : 14,
            horizontal: 8,
          ),
          onTap: onTap,
          // The label shrinks to fit rather than being cut off when the
          // phone uses large system text.
          child: compact
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    icon,
                    const SizedBox(width: 8),
                    Flexible(child: label),
                  ],
                )
              : Column(children: [icon, const SizedBox(height: 6), label]),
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
    final details = [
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
    ];
    final actions = GlassCard(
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
            label: Text(_previewing ? 'Dừng nghe thử' : 'Nghe thử bản gốc'),
          ),
        ],
      ),
    );
    final size = MediaQuery.sizeOf(context);
    // Sideways phones: the song on the left, what to do on the right.
    if (size.width > size.height && size.height < 560) {
      return GlassScaffold(
        title: const Text('Chuẩn bị karaoke'),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 64, 24, 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const OrangeTile(
                        icon: Icons.music_note_rounded,
                        size: 96,
                      ),
                      const SizedBox(height: 16),
                      ...details,
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(child: actions),
              ],
            ),
          ),
        ),
      );
    }
    return GlassScaffold(
      title: const Text('Chuẩn bị karaoke'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 72, 24, 24),
        children: [
          const Center(
            child: OrangeTile(icon: Icons.music_note_rounded, size: 132),
          ),
          const SizedBox(height: 28),
          ...details,
          const SizedBox(height: 32),
          actions,
        ],
      ),
    );
  }
}
