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
