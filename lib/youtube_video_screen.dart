import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'karaoke_engine.dart' show keepScreenOn;
import 'karaoke_screen.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';
import 'youtube.dart';

/// Plays a YouTube karaoke video, which shows its own lyrics, in YouTube's
/// embedded player. Nothing is downloaded or separated. If the video is not
/// karaoke after all, the user can make karaoke from it instead.
class YoutubeVideoScreen extends StatefulWidget {
  const YoutubeVideoScreen({super.key, required this.url, required this.title});

  final String url;
  final String title;

  @override
  State<YoutubeVideoScreen> createState() => _YoutubeVideoScreenState();
}

/// The page the player is embedded in claims this origin.
const _origin = 'https://karany.app';

class _YoutubeVideoScreenState extends State<YoutubeVideoScreen> {
  WebViewController? _web;
  String? _error;

  @override
  void initState() {
    super.initState();
    keepScreenOn(true);
    _load();
  }

  @override
  void dispose() {
    keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Sideways, the video takes the whole screen, system bars hidden.
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    SystemChrome.setEnabledSystemUIMode(
      landscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  Future<void> _load() async {
    try {
      final id = await youtubeId(widget.url);
      final web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.black);
      final platform = web.platform;
      if (platform is AndroidWebViewController) {
        // Start playing without a tap on the video first.
        await platform.setMediaPlaybackRequiresUserGesture(false);
      }
      // YouTube only plays embeds inside a web page with an origin, as on a
      // website, so the player sits in an iframe on such a page.
      final player = Uri.https('www.youtube.com', '/embed/$id', {
        'autoplay': '1',
        'playsinline': '1',
        'rel': '0',
        // Turning the phone sideways fills the screen instead.
        'fs': '0',
        'origin': _origin,
      });
      await web.loadHtmlString(
        '<!doctype html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<style>html,body{margin:0;height:100%;background:#000;'
        'overflow:hidden}iframe{position:fixed;inset:0;width:100%;'
        'height:100%;border:0}</style></head><body>'
        '<iframe src="$player" allow="autoplay; encrypted-media" '
        'referrerpolicy="strict-origin-when-cross-origin"></iframe>'
        '</body></html>',
        baseUrl: _origin,
      );
      if (mounted) setState(() => _web = web);
    } on Object {
      if (mounted) setState(() => _error = 'Không mở được video.');
    }
  }

  void _makeKaraoke() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => KaraokeScreen(source: widget.url, title: widget.title),
      ),
    );
  }

  Widget _player() {
    final web = _web;
    if (web != null) return WebViewWidget(controller: web);
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Text(_error!, style: const TextStyle(color: AppColors.muted)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape) {
      return Scaffold(backgroundColor: Colors.black, body: _player());
    }
    final text = Theme.of(context).textTheme;
    return GlassScaffold(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: AspectRatio(aspectRatio: 16 / 9, child: _player()),
          ),
          const SizedBox(height: 16),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.subtitles_rounded,
                      color: AppColors.orange,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Video karaoke có sẵn lời trên hình nên được phát '
                        'trực tiếp. Xoay ngang điện thoại để xem toàn màn hình.',
                        style: text.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _makeKaraoke,
                  icon: const Icon(Icons.graphic_eq_rounded),
                  label: const Text('Không phải karaoke? Tách lời'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
