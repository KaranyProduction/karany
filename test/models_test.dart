import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_anything/models.dart';

void main() {
  test('downloads from our copy first, then the original host', () {
    final model = vietnameseModels.first;
    expect(model.sources, [model.mirrored, model.original]);
    expect(
      model.mirrored.toString(),
      '$modelMirror/zipformer-vi-30m-encoder.int8.onnx',
    );
    expect(model.original.host, 'huggingface.co');
  });

  test('every mirrored copy has its own name', () {
    final names = allModels.map((m) => m.mirrored.pathSegments.last);
    expect(names.toSet().length, allModels.length);
  });
}
