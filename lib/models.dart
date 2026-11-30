// The model files the app downloads on first use. Pure Dart, so
// tools/model_list.dart can read it to mirror them.

/// Copies of every model file, published by tools/mirror_models.sh. The app
/// tries these first and falls back to the original host on Hugging Face.
const modelMirror =
    'https://github.com/KaranyProduction/karany/releases/download/models-v1';

/// A model file at a fixed revision, checked by its SHA-256, so every source
/// must serve the same bytes.
class ModelFile {
  const ModelFile(this.group, this.base, this.name, this.sha256);

  /// Prefix of the mirrored copy's name; the groups share file names.
  final String group;

  /// The original folder on Hugging Face, at a pinned revision.
  final String base;
  final String name;
  final String sha256;

  Uri get original => Uri.parse('$base/$name');
  Uri get mirrored => Uri.parse('$modelMirror/$group-$name');

  /// Where to download from, in order.
  List<Uri> get sources => [mirrored, original];
}

const _hf = 'https://huggingface.co/csukuangfj';

// Spleeter 2-stems by Deezer (MIT), converted to fp16 ONNX by sherpa-onnx.
const _spleeter =
    '$_hf/sherpa-onnx-spleeter-2stems-fp16/resolve/93ba771920ade509f8cbd6825b1a90856c797e08';

const spleeterModels = [
  ModelFile(
    'spleeter',
    _spleeter,
    'vocals.fp16.onnx',
    '24cef84aedcd1fe87c0b743ef3370ad34dc1fabf6c9014d6128a75a538c7b668',
  ),
  ModelFile(
    'spleeter',
    _spleeter,
    'accompaniment.fp16.onnx',
    'd14cea55793cc531a5875f5f4da08207d1c5ab9292e8e0099a104eecb014fcc0',
  ),
];

// Zipformer transducer trained on ~6000 h of Vietnamese speech, by hynt
// (huggingface.co/hynt/Zipformer-30M-RNNT-6000h), packaged by sherpa-onnx.
// Licence CC BY-NC-ND 4.0: non-commercial use only; the mirror holds
// unmodified copies, credited in the app and README. The Apache-2.0
// sherpa-onnx-zipformer-vi-int8-2025-04-20 scored a little lower in
// tools/eval and is the replacement if that ever matters.
//
// In tools/eval this Zipformer got 35% of syllables wrong on songs and 41%
// on remixes, against 70% and 76% for Whisper base, and it gives word times.
const _zipformer =
    'https://huggingface.co/csukuangfj2/sherpa-onnx-zipformer-vi-30M-int8-2026-02-09/resolve/83e140db6d23fbb8480fd5fb868f74ab80e7092c';

const vietnameseModels = [
  ModelFile(
    'zipformer-vi-30m',
    _zipformer,
    'encoder.int8.onnx',
    '8ef5286dd427eb108055c2ddc1982aa31e544706072d5ea228729292dacade68',
  ),
  ModelFile(
    'zipformer-vi-30m',
    _zipformer,
    'decoder.onnx',
    'cf2aa385b82c9d5d40cd29c3188af52d0249b3b78f0d4b7eb84ad502d50c7e7f',
  ),
  ModelFile(
    'zipformer-vi-30m',
    _zipformer,
    'joiner.int8.onnx',
    '7311d2e17b810ecea515d79c71cc4668af8759256a06fa01d27047772320c821',
  ),
  ModelFile(
    'zipformer-vi-30m',
    _zipformer,
    'tokens.txt',
    'ca8171f8bbd516c050b627582f2125c8f5f1f6ed967ab41b0fa9aae2cf61b492',
  ),
];

// English Zipformer (Apache-2.0, LibriSpeech), packaged by sherpa-onnx. In
// tools/eval it timed English songs best of five English models: 70.5% of
// lines within 1 s. Downloaded the first time an English song is processed.
const _zipformerEn =
    'https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-en-2023-06-26/resolve/11a70a47ec5fd969c17b8d0818681d222a147781';

const englishModels = [
  ModelFile(
    'zipformer-en',
    _zipformerEn,
    'encoder-epoch-99-avg-1.int8.onnx',
    '52a48f46c17b19a36fe3927c4d59479bb16eeb2493313ed82c4bf775c2cb8bc8',
  ),
  ModelFile(
    'zipformer-en',
    _zipformerEn,
    'decoder-epoch-99-avg-1.onnx',
    '8740937f38aeb155e7ccc0623fe4053d10b9db36a0d4f264e79d7a6debe2246a',
  ),
  ModelFile(
    'zipformer-en',
    _zipformerEn,
    'joiner-epoch-99-avg-1.int8.onnx',
    '48de5d6467a2ab1e72cb5c4d828330be06524d877bc458118b6a4198ca031357',
  ),
  ModelFile(
    'zipformer-en',
    _zipformerEn,
    'tokens.txt',
    '49e3c2646595fd907228b3c6787069658f67b17377c60aeb8619c4551b2316fb',
  ),
];

const allModels = [...spleeterModels, ...vietnameseModels, ...englishModels];
