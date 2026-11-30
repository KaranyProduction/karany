#!/bin/sh
# Runs the remix set through every separator: lyrics pipeline (app config),
# Whisper on the separated music (vocals left in the karaoke track), and
# Whisper on the separated vocals. Logs separation time per model.
cd "$(dirname "$0")"
for sep in spleeter UVR_MDXNET_9482 UVR_MDXNET_KARA_2 UVR-MDX-NET-Inst_HQ_4 UVR-MDX-NET-Voc_FT; do
  for input in music mix vocals; do
    pauses=""; [ "$input" != vocals ] && pauses="--pauses vocals"
    echo "== $sep $input"
    .venv/bin/python transcribe.py --songs songs_remix.json --separator "$sep" \
      --input "$input" $pauses 2>/dev/null | grep -E "separation|lines" | tail -9
  done
done
