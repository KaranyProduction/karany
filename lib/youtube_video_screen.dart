import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'karaoke_engine.dart' show keepScreenOn;
import 'karaoke_screen.dart';
import 'now_playing.dart';
import 'queue_screen.dart';
import 'song_queue.dart';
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

/// The player page. State 0 is "ended"; errors 100, 101 and 150 mean the
/// video is gone or its owner does not allow embedding.
const _page = r"""
<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
#player,iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
</head><body><div id="player"></div>
<script>
function onYouTubeIframeAPIReady() {
  new YT.Player('player', {
    videoId: '{id}',
    // Turning the phone sideways fills the screen instead of fs.
    playerVars: {autoplay: 1, playsinline: 1, rel: 0, fs: 0, origin: '{origin}'},
    events: {
      onReady: function (e) { e.target.playVideo(); },
      onStateChange: function (e) { if (e.data === 0) Karany.postMessage('ended'); },
      onError: function (e) { Karany.postMessage('error ' + e.data); }
    }
  });
}
</script>
<script src="https://www.youtube.com/iframe_api"></script>
</body></html>
""";

class _YoutubeVideoScreenState extends State<YoutubeVideoScreen> {
  WebViewController? _web;
  String? _error;

  /// Seconds before the next queued song starts, once the video ended (or
  /// cannot play); null otherwise.
  int? _nextUp;
  Timer? _countdown;

  void _onPlayer(JavaScriptMessage message) {
    if (!mounted || SongQueue.instance.next == null || _nextUp != null) return;
    if (message.message == 'ended' || message.message.startsWith('error')) {
      setState(() => _nextUp = NowPlaying.nextUpSeconds);
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
        final left = (_nextUp ?? 1) - 1;
        if (left <= 0) {
          _go();
        } else {
          setState(() => _nextUp = left);
        }
      });
    }
  }

  void _stay() {
    _countdown?.cancel();
    setState(() => _nextUp = null);
  }

  void _go() {
    _countdown?.cancel();
    playNextInQueue(context);
  }

  @override
  void initState() {
    super.initState();
    keepScreenOn(true);
    // A video plays on its own: stop the karaoke song playing in the
    // background, as opening any other song does.
    NowPlaying.instance.close();
    _load();
  }

  @override
  void dispose() {
    keepScreenOn(false);
    _countdown?.cancel();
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
      // Ends and errors come back through this channel, to move on to the
      // next queued song.
      await web.addJavaScriptChannel('Karany', onMessageReceived: _onPlayer);
      // YouTube only plays embeds inside a web page with an origin, as on a
      // website, so the player sits on such a page, made by YouTube's IFrame
      // API, which reports when the video ends.
      await web.loadHtmlString(
        _page.replaceAll('{id}', id).replaceAll('{origin}', _origin),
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
    Widget withNextUp(Widget screen) => Stack(
      children: [
        Positioned.fill(child: screen),
        if (_nextUp != null)
          Positioned.fill(
            child: NextUpCard(seconds: _nextUp!, onStay: _stay, onGo: _go),
          ),
      ],
    );
    if (landscape) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: withNextUp(_player()),
      );
    }
    final text = Theme.of(context).textTheme;
    return GlassScaffold(
      showBottomBar: false,
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: const [SkipButton()],
      body: withNextUp(
        ListView(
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
      ),
    );
  }
}
