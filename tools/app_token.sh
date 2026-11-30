# Sourced by tools/publish.sh and tools/mirror_models.sh. Sets TOKEN to a
# short-lived installation token of the organisation's GitHub App, so public
# activity shows the app's bot, not a personal account. Needs:
#   KARANY_APP_ID   (or ~/.karany/app_id)
#   KARANY_APP_KEY  path to the app's .pem (default ~/.karany/publisher.pem)
ORG=KaranyProduction
REPO=karany
APP_ID=${KARANY_APP_ID:-$(cat "$HOME/.karany/app_id" 2>/dev/null || true)}
APP_KEY=${KARANY_APP_KEY:-$HOME/.karany/publisher.pem}
[ -n "$APP_ID" ] || { echo "Set KARANY_APP_ID or write it to ~/.karany/app_id." >&2; exit 1; }
[ -r "$APP_KEY" ] || { echo "No GitHub App key at $APP_KEY." >&2; exit 1; }

# A JWT signed with the app's key buys the installation token.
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

# Never fall back to a personal login stored for github.com.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
export GIT_TERMINAL_PROMPT=0
