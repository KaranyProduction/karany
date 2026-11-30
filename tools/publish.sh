#!/bin/sh
# Publishes this repository's current commit to the public repository as one
# commit under the project's name, so the private history (authors, emails,
# work in progress) stays private.
#
#   tools/publish.sh "Mô tả thay đổi" [v1.0.0]
#
# With a tag, GitHub Actions in the public repository builds and releases the
# APK. Uncommitted changes are not published.
#
# Pushes go through the organisation's GitHub App, so public activity shows
# the app's bot, not a personal account. Needs its App ID and private key:
#   KARANY_APP_ID   (or ~/.karany/app_id)
#   KARANY_APP_KEY  path to the .pem (default ~/.karany/publisher.pem)
set -eu

ORG=KaranyProduction
REPO=karany
APP_ID=${KARANY_APP_ID:-$(cat "$HOME/.karany/app_id" 2>/dev/null || true)}
APP_KEY=${KARANY_APP_KEY:-$HOME/.karany/publisher.pem}
[ -n "$APP_ID" ] || { echo "Set KARANY_APP_ID or write it to ~/.karany/app_id." >&2; exit 1; }
[ -r "$APP_KEY" ] || { echo "No GitHub App key at $APP_KEY." >&2; exit 1; }

# A short-lived installation token for the app, from a JWT signed with its key.
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
NOW=$(date +%s)
HEADER=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
PAYLOAD=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((NOW - 60)) $((NOW + 540)) "$APP_ID" | b64url)
SIGNATURE=$(printf '%s.%s' "$HEADER" "$PAYLOAD" | openssl dgst -sha256 -sign "$APP_KEY" | b64url)
JWT="$HEADER.$PAYLOAD.$SIGNATURE"
api() {
  auth=$1
  shift
  curl -sSf -H "Authorization: Bearer $auth" -H "Accept: application/vnd.github+json" "$@"
}
json() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }
INSTALLATION=$(api "$JWT" "https://api.github.com/repos/$ORG/$REPO/installation" | json "['id']")
TOKEN=$(api "$JWT" -X POST "https://api.github.com/app/installations/$INSTALLATION/access_tokens" | json "['token']")

PUBLIC="https://x-access-token:$TOKEN@github.com/$ORG/$REPO.git"
# Never fall back to a personal login stored for github.com.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
export GIT_TERMINAL_PROMPT=0
NAME=${KARANY_AUTHOR_NAME:-Karany}
EMAIL=${KARANY_AUTHOR_EMAIL:-noreply@karany.invalid}
MESSAGE=${1:?usage: tools/publish.sh "message" [tag]}
TAG=${2:-}

ROOT=$(git rev-parse --show-toplevel)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if git ls-remote --exit-code "$PUBLIC" main >/dev/null 2>&1; then
  git clone -q "$PUBLIC" "$WORK/public"
else
  git init -q -b main "$WORK/public"
  git -C "$WORK/public" remote add origin "$PUBLIC"
fi

# Replace the published files with this commit's files.
find "$WORK/public" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
git -C "$ROOT" archive HEAD | tar -x -C "$WORK/public"

cd "$WORK/public"
git add -A
# UTC, so commit times do not tell the time zone.
export TZ=UTC
export GIT_AUTHOR_NAME="$NAME" GIT_AUTHOR_EMAIL="$EMAIL"
export GIT_COMMITTER_NAME="$NAME" GIT_COMMITTER_EMAIL="$EMAIL"
if git diff --cached --quiet && git rev-parse -q --verify HEAD >/dev/null; then
  echo "Nothing changed since the last publish."
else
  git commit -q -m "$MESSAGE"
fi
if [ -n "$TAG" ]; then
  git tag -a "$TAG" -m "$TAG"
fi
git push -q origin main
if [ -n "$TAG" ]; then
  git push -q origin "$TAG"
fi
echo "Published to https://github.com/$ORG/$REPO${TAG:+ as $TAG}."
