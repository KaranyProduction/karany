import 'dart:math';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The app background: dark, with two soft orange glows. Static, so it is
/// painted once and cached.
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return const RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(color: AppColors.background),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _Glow(Alignment(-1.1, -1.0), AppColors.orange, 0.30),
            _Glow(Alignment(1.2, 0.6), AppColors.coral, 0.18),
          ],
        ),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow(this.center, this.color, this.strength);

  final Alignment center;
  final Color color;
  final double strength;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: center,
          radius: 1.1,
          colors: [
            color.withValues(alpha: strength),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    );
  }
}

/// A screen on the app background. Each screen paints its own background,
/// so screens do not show through each other during page transitions.
class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    this.title,
    this.actions = const [],
    this.background = const GlassBackground(),
    this.showBottomBar = true,
    this.maxWidth = readableWidth,
    required this.body,
  });

  /// Content wider than this is hard to read; on tablets and sideways
  /// phones the content stays this wide, in the middle.
  static const readableWidth = 760.0;

  /// Width of screens that lay out a grid on wide screens.
  static const wideWidth = 1200.0;

  /// Shown under every screen's body that allows it: the now-playing bar,
  /// set by the app at start so this file need not know about playback.
  static Widget Function()? bottomBar;

  final Widget? title;
  final List<Widget> actions;
  final Widget body;

  /// Painted behind [body]; the app background unless a screen has its own.
  final Widget background;

  /// Screens that play themselves leave [bottomBar] out.
  final bool showBottomBar;

  /// The widest the body (and bottom bar) gets; null to use the whole
  /// screen, as the karaoke screen does.
  final double? maxWidth;

  Widget _limit(Widget child) {
    final width = maxWidth;
    if (width == null) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: title == null && actions.isEmpty
          ? null
          : AppBar(title: title, actions: actions),
      body: Stack(
        fit: StackFit.expand,
        children: [
          background,
          SafeArea(
            child: _limit(
              showBottomBar && bottomBar != null
                  ? Column(
                      children: [
                        Expanded(child: body),
                        bottomBar!(),
                      ],
                    )
                  : body,
            ),
          ),
        ],
      ),
    );
  }
}

/// A rounded translucent surface with a thin bright edge.
///
/// [blur] adds a backdrop blur. It is costly on low-end phones, so it is
/// only used for surfaces that float over changing content: the player's
/// controls and the bottom sheet. Other cards sit on the static background,
/// where a translucent fill looks the same.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 24,
    this.blur = false,
    this.strong = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool blur;

  /// A more opaque fill, for cards that need to stand out.
  final bool strong;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    Widget card = DecoratedBox(
      decoration: BoxDecoration(
        color: strong || blur ? AppColors.glassStrong : AppColors.glass,
        borderRadius: shape,
        border: Border.all(color: AppColors.edge),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: shape,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    if (blur) {
      card = ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: card,
        ),
      );
    }
    return card;
  }
}

/// A square with the orange gradient and an icon, used as cover art.
class OrangeTile extends StatelessWidget {
  const OrangeTile({super.key, required this.icon, this.size = 48});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.amber, AppColors.orange, AppColors.coral],
        ),
      ),
      child: Icon(icon, color: AppColors.onOrange, size: size * 0.5),
    );
  }
}

/// A modal bottom sheet on blurred glass.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  showDragHandle: false,
  builder: (context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
    child: GlassCard(
      blur: true,
      radius: 28,
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.muted,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          Flexible(child: builder(context)),
        ],
      ),
    ),
  ),
);

/// Songs as a list on phones, and as a grid of columns about [cellWidth]
/// wide where there is room, as on tablets and sideways phones. Rows in the
/// grid are [rowHeight] tall, scaled with the system text size.
class SongList extends StatelessWidget {
  const SongList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.rowHeight,
    this.cellWidth = 400,
    this.footer,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double rowHeight;
  final double cellWidth;

  /// Shown after the songs, across the whole width.
  final Widget? footer;

  static const _gap = 10.0;
  static const _padding = EdgeInsets.fromLTRB(16, 8, 16, 24);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = ((box.maxWidth - 32 + _gap) / (cellWidth + _gap))
            .floor()
            .clamp(1, 4);
        if (columns == 1) {
          return ListView.separated(
            padding: _padding,
            itemCount: itemCount + (footer == null ? 0 : 1),
            separatorBuilder: (_, _) => const SizedBox(height: _gap),
            itemBuilder: (context, index) =>
                index == itemCount ? footer! : itemBuilder(context, index),
          );
        }
        final scale = MediaQuery.textScalerOf(context).scale(1);
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: _padding.copyWith(bottom: footer == null ? 24 : 8),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: _gap,
                  crossAxisSpacing: _gap,
                  mainAxisExtent: rowHeight * max(1.0, scale),
                ),
                itemCount: itemCount,
                itemBuilder: itemBuilder,
              ),
            ),
            if (footer != null) SliverToBoxAdapter(child: footer),
          ],
        );
      },
    );
  }
}
