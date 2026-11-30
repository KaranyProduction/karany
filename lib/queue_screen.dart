import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'karaoke_screen.dart';
import 'song_queue.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube_video_screen.dart';

/// The screen that sings [item], starting by itself as in a karaoke room.
Widget screenFor(QueueItem item) => item.kind == QueueKind.video
    ? YoutubeVideoScreen(url: item.source, title: item.title)
    : KaraokeScreen(
        source: item.source,
        title: item.title,
        artist: item.artist,
        autoplay: true,
      );

/// Replaces the current song's screen with the next queued song's.
void playNextInQueue(BuildContext context) {
  final item = SongQueue.instance.takeNext();
  if (item == null) return;
  Navigator.of(
    context,
  ).pushReplacement(MaterialPageRoute<void>(builder: (_) => screenFor(item)));
}

/// Asks whether [item] goes next or to the end of the queue, and adds it.
Future<void> addToQueue(BuildContext context, QueueItem item) async {
  final next = await showGlassSheet<bool>(
    context: context,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add_rounded),
            title: const Text('Thêm vào hàng đợi'),
            onTap: () => Navigator.pop(context, false),
          ),
          ListTile(
            leading: const Icon(Icons.low_priority_rounded),
            title: const Text('Hát tiếp theo'),
            subtitle: const Text('Chen lên đầu hàng đợi'),
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ),
  );
  if (next == null || !context.mounted) return;
  SongQueue.instance.add(item, next: next);
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      // Snack bars with an action stay until dismissed unless told not to;
      // this one would cover the queue's buttons.
      persist: false,
      duration: const Duration(seconds: 3),
      content: Text(
        next ? 'Sẽ hát tiếp theo: ${item.title}' : 'Đã thêm vào hàng đợi',
      ),
      action: SnackBarAction(
        label: 'Xem',
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const QueueScreen())),
      ),
    ),
  );
}

/// Skips to the next queued song; shown while the queue has one.
class SkipButton extends StatelessWidget {
  const SkipButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SongQueue.instance,
      builder: (context, _) => SongQueue.instance.next == null
          ? const SizedBox.shrink()
          : IconButton(
              tooltip: 'Qua bài',
              icon: const Icon(Icons.skip_next_rounded),
              onPressed: () => playNextInQueue(context),
            ),
    );
  }
}

/// Shown when a song ends and another is queued: names it and starts it
/// after a short countdown, as karaoke rooms do.
class NextUpCard extends StatefulWidget {
  const NextUpCard({super.key, required this.onStay});

  /// The user chose to stay on this song.
  final VoidCallback onStay;

  /// Seconds before the next song starts by itself.
  static const seconds = 5;

  @override
  State<NextUpCard> createState() => _NextUpCardState();
}

class _NextUpCardState extends State<NextUpCard> {
  int _left = NextUpCard.seconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left <= 1) {
        _go();
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _go() {
    _timer?.cancel();
    playNextInQueue(context);
  }

  @override
  Widget build(BuildContext context) {
    final next = SongQueue.instance.next;
    if (next == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return ColoredBox(
      color: const Color(0xB3000000),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: GlassCard(
            blur: true,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Bài tiếp theo',
                  style: text.labelLarge?.copyWith(color: AppColors.orange),
                ),
                const SizedBox(height: 8),
                Text(
                  next.title,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                Text(
                  'Bắt đầu sau $_left giây',
                  style: text.bodyMedium?.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: () {
                        _timer?.cancel();
                        widget.onStay();
                      },
                      child: const Text('Ở lại'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _go,
                      icon: const Icon(Icons.mic_rounded),
                      label: const Text('Hát luôn'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A bar on the library screen while songs are queued.
class QueueBar extends StatelessWidget {
  const QueueBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SongQueue.instance,
      builder: (context, _) {
        final queue = SongQueue.instance;
        final next = queue.next;
        if (next == null) return const SizedBox.shrink();
        final text = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: GlassCard(
            strong: true,
            radius: 20,
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const QueueScreen()),
            ),
            child: Row(
              children: [
                const Icon(Icons.queue_music_rounded, color: AppColors.orange),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hàng đợi · ${queue.items.length} bài',
                        style: text.labelMedium?.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                      Text(
                        next.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () => _start(context),
                  child: const Text('Hát'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Starts singing the queue from its first song.
void _start(BuildContext context) {
  final item = SongQueue.instance.takeNext();
  if (item == null) return;
  Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screenFor(item)));
}

/// The queue: reorder by dragging, remove by swiping, start singing.
class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key});

  Future<void> _clear(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text('Xóa hết các bài trong hàng đợi?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Thôi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xóa hết'),
          ),
        ],
      ),
    );
    if (sure == true) SongQueue.instance.clear();
  }

  @override
  Widget build(BuildContext context) {
    final queue = SongQueue.instance;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final items = queue.items;
        final text = Theme.of(context).textTheme;
        return GlassScaffold(
          title: const Text('Hàng đợi'),
          actions: [
            if (items.isNotEmpty)
              IconButton(
                tooltip: 'Xóa hết',
                icon: const Icon(Icons.delete_sweep_rounded),
                onPressed: () => _clear(context),
              ),
          ],
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: GlassCard(
                  padding: EdgeInsets.zero,
                  radius: 20,
                  child: SwitchListTile(
                    value: queue.prepareAhead,
                    onChanged: (value) => queue.prepareAhead = value,
                    title: const Text('Chuẩn bị trước bài kế tiếp'),
                    subtitle: Text(
                      'Tách lời bài sau trong lúc đang hát, tới lượt là hát '
                      'ngay. Tắt nếu máy nóng hoặc giật.',
                      style: text.bodySmall?.copyWith(color: AppColors.muted),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            'Chưa có bài nào. Bấm nút thêm vào hàng đợi ở '
                            'thư viện nhạc hoặc kết quả tìm YouTube.',
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        itemCount: items.length,
                        // Dragging starts on the handle; long presses are
                        // left to scrolling and swiping.
                        buildDefaultDragHandles: false,
                        onReorderItem: queue.move,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final ready = queue.isReady(item);
                          return Dismissible(
                            key: ValueKey(item.id),
                            direction: DismissDirection.endToStart,
                            onDismissed: (_) => queue.remove(item.id),
                            background: const Align(
                              alignment: Alignment.centerRight,
                              child: Padding(
                                padding: EdgeInsets.only(right: 24),
                                child: Icon(
                                  Icons.delete_rounded,
                                  color: AppColors.coral,
                                ),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: GlassCard(
                                radius: 20,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  4,
                                  12,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 28,
                                      child: Text(
                                        '${index + 1}',
                                        style: text.titleMedium?.copyWith(
                                          color: AppColors.orange,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            queue.statusOf(item),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: text.bodySmall?.copyWith(
                                              color: ready
                                                  ? AppColors.orange
                                                  : AppColors.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: Icon(
                                          Icons.drag_handle_rounded,
                                          color: AppColors.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              if (items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _start(context),
                      icon: const Icon(Icons.mic_rounded),
                      label: const Text('Bắt đầu hát'),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
