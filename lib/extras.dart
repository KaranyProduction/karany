import 'package:material_ui/material_ui.dart';

/// A quick action that a build with more features adds to the home screen.
class ExtraAction {
  const ExtraAction({
    required this.label,
    required this.hint,
    required this.icon,
    required this.open,
  });

  final String label, hint;
  final IconData icon;

  /// The screen it opens.
  final Widget Function() open;
}

/// Karany has none. A private build replaces this file, so merging
/// Karany's changes into it does not conflict.
List<ExtraAction> get extraActions => const [];

/// A screen to open over the library when the app starts, if the build
/// starts elsewhere; back from it reaches the library. Karany has none.
Widget Function()? get startScreen => null;

/// Opens a YouTube [link] shared to the app some other way than making it
/// into karaoke, if the build offers one. Returns false to make karaoke as
/// Karany does.
Future<bool> openSharedLink(BuildContext context, String link) async => false;
