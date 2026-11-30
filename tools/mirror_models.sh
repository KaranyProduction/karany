#!/bin/sh
# Copies every model file the app downloads (lib/models.dart) from Hugging
# Face to the public repository's "models-v1" release, which the app tries
# first. Each file is checked against its SHA-256 before upload. Uploads go
# through the organisation's GitHub App (tools/app_token.sh).
#
#   tools/mirror_models.sh
#
# Bump modelMirror in lib/models.dart and RELEASE here together if files
# ever change; app versions in use keep reading the old release.
set -eu

RELEASE=models-v1
. "$(dirname "$0")/app_token.sh"
export GH_TOKEN="$TOKEN"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$(git rev-parse --show-toplevel)"
dart run tools/model_list.dart > "$WORK/list.tsv"

while IFS="$(printf '\t')" read -r url name sum; do
  echo "Downloading $name"
  curl -sSfL -o "$WORK/$name" "$url"
  echo "$sum  $WORK/$name" | shasum -a 256 -c --quiet -
done < "$WORK/list.tsv"

if ! gh release view "$RELEASE" -R "$ORG/$REPO" >/dev/null 2>&1; then
  # Not marked latest: releases/latest must stay the newest APK.
  gh release create "$RELEASE" -R "$ORG/$REPO" --latest=false \
    --title "Models v1" \
    --notes "Unmodified copies of the models Karany downloads on first use, checked by SHA-256. Credits and licences: see the README (Zipformer-vi 30M by hynt, CC BY-NC-ND 4.0; Zipformer-en, Apache-2.0; Spleeter by Deezer, MIT)."
fi
cut -f2 "$WORK/list.tsv" | sed "s|^|$WORK/|" | xargs gh release upload "$RELEASE" -R "$ORG/$REPO" --clobber
echo "Mirrored $(wc -l < "$WORK/list.tsv" | tr -d ' ') files to https://github.com/$ORG/$REPO/releases/tag/$RELEASE"
