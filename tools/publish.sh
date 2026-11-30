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
# Pushes go through the organisation's GitHub App (tools/app_token.sh).
set -eu

. "$(dirname "$0")/app_token.sh"

PUBLIC="https://x-access-token:$TOKEN@github.com/$ORG/$REPO.git"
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
