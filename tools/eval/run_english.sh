#!/bin/sh
# English recognizers on the English set, and the cross-language runs used
# to tell Vietnamese and English songs apart by model confidence.
cd "$(dirname "$0")"
run() { .venv/bin/python transcribe.py --model "$1" --songs "$2" --input mix --pauses vocals 2>/dev/null | tail -1; }
for m in zipformer-vi-30m zipformer-en zipformer-en-libriheavy whisper-base.en whisper-tiny.en; do run $m songs_en.json; echo "done $m en"; done
for f in songs.json songs_remix.json; do run zipformer-vi-30m $f; run zipformer-en $f; run zipformer-en-libriheavy $f; done
echo all done
