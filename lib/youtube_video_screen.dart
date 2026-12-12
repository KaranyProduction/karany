import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'karaoke_engine.dart' show karaokeVideoFolder, keepScreenOn;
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
// Going in or out of full screen pauses the video: it plays on if it was
// playing then.
var player, playing = false, pausedAt = 0, fullScreenAt = 0;
function playOn() { setTimeout(function () { player.playVideo(); }, 300); }
document.addEventListener('fullscreenchange', function () {
  fullScreenAt = Date.now();
  if (playing || Date.now() - pausedAt < 1500) playOn();
});
function onYouTubeIframeAPIReady() {
  player = new YT.Player('player', {
    videoId: '{id}',
    // Its full-screen button turns the video sideways, as does turning the
    // phone.
    playerVars: {autoplay: 1, playsinline: 1, rel: 0, fs: 1, origin: '{origin}'},
    events: {
      onReady: function (e) { e.target.playVideo(); },
      onStateChange: function (e) {
        if (e.data === 1) playing = true;
        if (e.data === 2) {
          if (playing && Date.now() - fullScreenAt < 1500) playOn();
          playing = false;
          pausedAt = Date.now();
        }
        if (e.data === 0) Karany.postMessage('ended');
      },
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

  /// YouTube's full-screen view of the video, while its full-screen button
  /// has it shown, and what tells the player it was left.
  Widget? _fullView;
  VoidCallback? _fullViewLeft;

  /// Moves the player, not a new one, as the layout changes.
  final _playerKey = GlobalKey();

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
    _start();
  }

  Future<void> _start() async {
    // Downloaded before: sing that, offline and with the key changeable.
    try {
      if (await (await karaokeVideoFolder(widget.url)).exists()) {
        if (mounted) _singDownloaded();
        return;
      }
    } on Object {
      // Plays online instead.
    }
    if (!mounted) return;
    // A video plays on its own: stop the karaoke song playing in the
    // background, as opening any other song does.
    NowPlaying.instance.close();
    _load();
  }

  /// Sings the downloaded copy of this video, downloading it first if
  /// needed, starting in [tone].
  void _singDownloaded({int tone = 0}) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => KaraokeScreen(
          source: widget.url,
          title: widget.title,
          video: true,
          initialTone: tone,
        ),
      ),
    );
  }

  /// Changing the key needs the sound on the phone: asks to download.
  Future<void> _askDownload({int tone = 0}) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tone == 0 ? 'Tải về để hát offline' : 'Chỉnh tone cần tải bài về máy',
        ),
        content: const Text(
          'Video 480p và nhạc được tải về máy, khoảng 5 MB mỗi phút. Lời '
          'vẫn hiện trên video như cũ; nhạc phát từ bản tải về nên chỉnh '
          'được tone, hát được khi tắt màn hình và khi không có mạng.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Để sau'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Tải về'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) _singDownloaded(tone: tone);
  }

  /// The player's full-screen button: the video fills the screen sideways,
  /// whichever way the phone is held.
  void _showFullView(Widget view, VoidCallback left) {
    if (!mounted) return;
    setState(() {
      _fullView = view;
      _fullViewLeft = left;
    });
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// Full screen left from the player; the phone turns as it is held again.
  void _hideFullView() {
    if (_fullView == null) return;
    _fullViewLeft = null;
    SystemChrome.setPreferredOrientations(const []);
    if (mounted) setState(() => _fullView = null);
  }

  /// Full screen left with Back: the player is told.
  void _leaveFullView() {
    final left = _fullViewLeft;
    _hideFullView();
    left?.call();
  }

  @override
  void dispose() {
    keepScreenOn(false);
    _countdown?.cancel();
    if (_fullView != null) SystemChrome.setPreferredOrientations(const []);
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
        await platform.setCustomWidgetCallbacks(
          onShowCustomWidget: _showFullView,
          onHideCustomWidget: _hideFullView,
        );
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
    if (web != null) {
      return WebViewWidget(key: _playerKey, controller: web);
    }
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
    final fullView = _fullView;
    if (landscape || fullView != null) {
      return PopScope(
        canPop: fullView == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leaveFullView();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: withNextUp(
            Stack(
              children: [
                Positioned.fill(child: _player()),
                if (fullView != null) Positioned.fill(child: fullView),
              ],
            ),
          ),
        ),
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
                          'trực tiếp. Bấm nút toàn màn hình trên video hoặc '
                          'xoay ngang điện thoại để hát toàn màn hình.',
                          style: text.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Chỉnh tone',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hạ tone',
                        icon: const Icon(Icons.remove_rounded),
                        onPressed: () => _askDownload(tone: -1),
                      ),
                      const Text(
                        'Tone gốc',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.muted,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Tăng tone',
                        icon: const Icon(Icons.add_rounded),
                        onPressed: () => _askDownload(tone: 1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FilledButton.tonalIcon(
                    onPressed: _askDownload,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Tải về: chỉnh tone, hát offline'),
                  ),
                  const SizedBox(height: 8),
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
