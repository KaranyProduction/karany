import 'package:material_ui/material_ui.dart';

import 'duet.dart';
import 'now_playing.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';

String _clock(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Sets who sings each line of a duet: the guess from pitch, corrected by
/// hand. Saving rebuilds the duet mix if one is playing.
class VoiceEditorScreen extends StatefulWidget {
  const VoiceEditorScreen({super.key, required this.session});

  final KaraokeSession session;

  @override
  State<VoiceEditorScreen> createState() => _VoiceEditorScreenState();
}

class _VoiceEditorScreenState extends State<VoiceEditorScreen> {
  Map<int, Voice>? _voices;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    widget.session.voicesForEditing().then((voices) {
      if (mounted) setState(() => _voices = voices);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await widget.session.setVoices(_voices!);
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.pop(context, error ?? 'Đã lưu giọng cho từng câu.');
  }

  /// Sets [voice] from line [index] on, until the next line set otherwise:
  /// verses usually belong to one singer.
  void _set(int index, Voice voice) {
    final lines = widget.session.lyrics;
    final voices = _voices!;
    final old = voices[lines[index].start];
    voices[lines[index].start] = voice;
    for (var i = index + 1; i < lines.length; i++) {
      if (voices[lines[i].start] != old) break;
      voices[lines[i].start] = voice;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final voices = _voices;
    final lines = widget.session.lyrics;
    final text = Theme.of(context).textTheme;
    return GlassScaffold(
      title: const Text('Giọng từng câu'),
      actions: [
        TextButton(
          onPressed: voices == null || _saving ? null : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Lưu'),
        ),
      ],
      body: voices == null
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Đang nghe giọng từng câu…'),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: lines.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'App đoán theo cao độ: giọng trầm là Nam, giọng cao là '
                      'Nữ. Sửa câu nào sai; các câu liền sau cùng giọng '
                      'cũng đổi theo.',
                      style: text.bodySmall?.copyWith(color: AppColors.muted),
                    ),
                  );
                }
                final i = index - 1;
                final line = lines[i];
                final voice = voices[line.start] ?? Voice.both;
                return GlassCard(
                  radius: 18,
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_clock(line.start)}  ${line.text}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<Voice>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          selectedBackgroundColor: AppColors.orange,
                          selectedForegroundColor: AppColors.onOrange,
                        ),
                        segments: [
                          for (final v in Voice.values)
                            ButtonSegment(value: v, label: Text(v.label)),
                        ],
                        selected: {voice},
                        onSelectionChanged: (s) => _set(i, s.single),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
