import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'karaoke_screen.dart';
import 'song_cache.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';

String formatBytes(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) {
    return '${(bytes / (1024 * mb)).toStringAsFixed(1)} GB';
  }
  return '${(bytes / mb).toStringAsFixed(bytes < 10 * mb ? 1 : 0)} MB';
}

class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  List<CachedSong>? _songs;
  int _models = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final songs = await listCachedSongs();
    final root = await cacheRoot();
    final models = await directorySize(Directory('${root.path}/models-v1'));
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _models = models;
    });
  }

  Future<void> _delete(List<CachedSong> songs, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final song in songs) {
      if (await song.dir.exists()) await song.dir.delete(recursive: true);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;
    final total = songs?.fold(0, (sum, s) => sum + s.bytes) ?? 0;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: AppColors.muted);
    return GlassScaffold(
      title: const Text('Bộ nhớ'),
      body: songs == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 64, 16, 24),
              children: [
                GlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bài đã xử lý',
                        style: text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${songs.length} bài · ${formatBytes(total)} / '
                        '${formatBytes(maxCacheBytes)}',
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (total / maxCacheBytes).clamp(0, 1),
                          minHeight: 6,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Bài lâu không mở sẽ tự xóa khi vượt giới hạn.',
                        style: muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                GlassCard(
                  child: Row(
                    children: [
                      const Icon(Icons.memory_rounded, color: AppColors.orange),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Model tách giọng và nhận diện lời'),
                            Text(formatBytes(_models), style: muted),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (songs.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _delete(
                      songs,
                      'Xóa ${songs.length} bài đã xử lý? Lần sau hát lại '
                      'các bài này sẽ phải tách và nhận diện lời từ đầu.',
                    ),
                    icon: const Icon(Icons.delete_sweep_rounded),
                    label: const Text('Xóa tất cả bài đã xử lý'),
                  ),
                  const SizedBox(height: 20),
                ],
                for (final song in songs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: GlassCard(
                      radius: 20,
                      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                      // YouTube songs open from here, offline too, as
                      // search needs the network. Audio files open from
                      // the library.
                      onTap: switch (cachedSource(song)) {
                        final source? => () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => KaraokeScreen(
                              source: source.url,
                              title: song.title,
                              video: source.video,
                              autoplay: true,
                            ),
                          ),
                        ),
                        null => null,
                      },
                      child: Row(
                        children: [
                          OrangeTile(
                            icon: cachedSource(song)?.video ?? false
                                ? Icons.smart_display_rounded
                                : Icons.music_note_rounded,
                            size: 40,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(formatBytes(song.bytes), style: muted),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Xóa',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () => _delete([
                              song,
                            ], 'Xóa bản karaoke "${song.title}"?'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
