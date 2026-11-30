// ignore_for_file: avoid_print
// Prints the app's model files for tools/mirror_models.sh, one per line:
// original URL, mirrored name, SHA-256, separated by tabs.
import 'package:karaoke_anything/models.dart';

void main() {
  for (final model in allModels) {
    print(
      '${model.original}\t${model.mirrored.pathSegments.last}\t${model.sha256}',
    );
  }
}
