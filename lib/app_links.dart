// Plain Dart, so tools/eval can use the lyrics search that names the app.

/// Where the app is published. GPLv3 (through NewPipeExtractor) asks that
/// users can get the source, which [sourceUrl] points to.
const websiteUrl = 'https://karanyproduction.github.io/karany/';
const sourceUrl = 'https://github.com/KaranyProduction/karany';

/// The app's name as users see it. A private build with more features sets
/// its own with --dart-define=APP_NAME=….
const appName = String.fromEnvironment('APP_NAME', defaultValue: 'Karany');
