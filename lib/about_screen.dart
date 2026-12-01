import 'package:material_ui/material_ui.dart';

import 'app_links.dart';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_info.dart';
import 'app_updater.dart';
import 'song_backdrop.dart' show LogoArt;
import 'update_check.dart';
import 'ui/glass.dart';
import 'ui/theme.dart';

/// About the app: version, where it comes from and licences.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static Future<void> open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AppColors.muted);
    return GlassScaffold(
      title: const Text('Giới thiệu'),
      body: FutureBuilder<PackageInfo>(
        future: PackageInfo.fromPlatform(),
        builder: (context, info) {
          final version = info.data?.version ?? '';
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              const SizedBox(height: 16),
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(96 * 0.3),
                  child: const SizedBox.square(dimension: 96, child: LogoArt()),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                appName,
                textAlign: TextAlign.center,
                style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (version.isNotEmpty)
                Text(
                  'Phiên bản $version',
                  textAlign: TextAlign.center,
                  style: small,
                ),
              const SizedBox(height: 12),
              Text(
                'Tạo karaoke cho mọi bài hát, kể cả remix và bản phối lại: '
                'tách beat, nhận lời và chạy chữ ngay trên điện thoại.',
                textAlign: TextAlign.center,
                style: text.bodyMedium,
              ),
              const SizedBox(height: 24),
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    const _UpdateTile(),
                    ListTile(
                      leading: const Icon(Icons.public_rounded),
                      title: const Text('Trang web'),
                      subtitle: Text(websiteUrl, style: small),
                      onTap: () => open(websiteUrl),
                    ),
                    ListTile(
                      leading: const Icon(Icons.code_rounded),
                      title: const Text('Mã nguồn (GPLv3)'),
                      subtitle: Text(sourceUrl, style: small),
                      onTap: () => open(sourceUrl),
                    ),
                    ListTile(
                      leading: const Icon(Icons.gavel_rounded),
                      title: const Text('Giấy phép mã nguồn mở'),
                      subtitle: Text(
                        'Thư viện và model mà app sử dụng',
                        style: small,
                      ),
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: appName,
                        applicationVersion: version,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Mọi xử lý âm thanh chạy trên máy. App chỉ gửi tên bài lên '
                'LRCLIB để tìm lời, tải model ở lần dùng đầu, và vài giờ hỏi '
                'GitHub một lần xem có bản mới không. $appName không liên kết '
                'với YouTube hay Google.',
                style: small,
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Asks GitHub for a newer version when tapped, and offers it.
class _UpdateTile extends StatefulWidget {
  const _UpdateTile();

  @override
  State<_UpdateTile> createState() => _UpdateTileState();
}

class _UpdateTileState extends State<_UpdateTile> {
  bool _checking = false;

  /// What the last check found, shown under the title.
  String? _result;
  String? _newer;

  Future<void> _check() async {
    setState(() => _checking = true);
    String result;
    String? newer;
    try {
      newer = await checkForUpdateNow();
      result = newer == null
          ? 'Bạn đang dùng bản mới nhất.'
          : 'Có bản mới $newer. Chạm để tải, rồi cài đè.';
    } on Object {
      result = 'Không kết nối được GitHub. Kiểm tra mạng rồi thử lại.';
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = result;
      _newer = newer;
    });
  }

  @override
  Widget build(BuildContext context) {
    final newer = _newer;
    if (newer != null) return _UpdateNow(version: newer);
    final small = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: AppColors.muted);
    return ListTile(
      leading: const Icon(Icons.system_update_rounded),
      title: const Text('Kiểm tra bản mới'),
      subtitle: _result == null ? null : Text(_result!, style: small),
      trailing: _checking
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: _checking ? null : _check,
    );
  }
}

/// Downloads and installs [version] when tapped, showing how it goes.
class _UpdateNow extends StatelessWidget {
  const _UpdateNow({required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final updater = AppUpdater.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final step = updater.step;
        final downloading = step == UpdateStep.downloading;
        return ListTile(
          leading: const Icon(Icons.system_update_rounded),
          title: Text('Cập nhật lên bản $version'),
          subtitle: Text(
            updater.describe(),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: step == UpdateStep.failed
                  ? AppColors.coral
                  : AppColors.orange,
            ),
          ),
          trailing: downloading
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: updater.progress,
                  ),
                )
              : step == UpdateStep.failed && browserCanUpdate
              ? IconButton(
                  tooltip: 'Tải bằng trình duyệt',
                  icon: const Icon(Icons.open_in_browser_rounded),
                  onPressed: () => AboutScreen.open(latestApkUrl),
                )
              : null,
          onTap: downloading ? null : () => updater.update(version),
        );
      },
    );
  }
}
