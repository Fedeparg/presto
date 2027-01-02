#!/bin/zsh
# Rehearses an update of the whole app, 0.2.0 -> 0.2.1, without GitHub, without the real key and without touching the installed Presto.
#
# Usage: Scripts/update-rehearsal.sh <Presto.app> [quit|reopen]
#
# <Presto.app> is a development build (Scripts/build.sh Release): the published one cannot ask a server on this Mac. The versions are two
# copies of it that only differ in the number. They have another identifier, so macOS keeps their preferences, caches and permissions apart,
# and their own data folder, written in Info.plist because the app that opens again does not inherit any variable. The signing key is
# made here and goes with everything else at the end.
set -euo pipefail
zmodload zsh/datetime
cd "$(dirname "$0")/.."
SOURCE=${1:?the path of a development build} MODE=${2:-reopen}
[[ "$MODE" == (quit|reopen) ]] || { echo "quit or reopen" >&2; exit 2 }
[[ -d "$SOURCE" ]] || { echo "There is no app at $SOURCE" >&2; exit 1 }
strings -a "$SOURCE/Contents/MacOS/Presto" | grep -c PRESTO_UPDATE_REOPEN > /dev/null || { echo "$SOURCE is not a development build" >&2; exit 1 }

ID=app.presto.update-rehearsal
# Without links in the path, which is how the app sees itself.
ROOT=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/presto-rehearsal.XXXXXX")" && pwd -P)
INSTALLED="$ROOT/Applications/Presto.app" DATA="$ROOT/Data" WWW="$ROOT/www" SERVER=""
running() { pgrep -f "^$INSTALLED/Contents/MacOS/Presto" || true }
cleanup() {
  for pid in $(running) $SERVER; do kill "$pid" 2>/dev/null || true; done
  for _ in {1..50}; do [[ -n "$(running)" ]] || break; sleep 0.1; done
  # Whatever is left would be using a folder that is about to go.
  for pid in $(running); do kill -9 "$pid" 2>/dev/null || true; done
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$INSTALLED" > /dev/null 2>&1 || true
  rm -rf "$ROOT"
  defaults delete "$ID" > /dev/null 2>&1 || true
  # Deleting them leaves an empty file, written a moment later.
  for _ in {1..30}; do [[ ! -e "$HOME/Library/Preferences/$ID.plist" ]] || break; sleep 0.1; done
  rm -f "$HOME/Library/Preferences/$ID.plist"
  rm -rf "$HOME/Library/Caches/$ID" "$HOME/Library/HTTPStorages/$ID" "$HOME/Library/HTTPStorages/$ID.binarycookies" "$HOME/Library/WebKit/$ID" "$HOME/Library/Saved Application State/$ID.savedState"
}
trap cleanup EXIT
fail() { echo "✗ $1" >&2; [[ ! -f "$ROOT/requests.log" ]] || cat "$ROOT/requests.log" >&2; exit 1 }

swift build --package-path Packages/PrestoKit --product UpdateSigner >&2
SIGNER="$(swift build --package-path Packages/PrestoKit --show-bin-path)/UpdateSigner"
PUBLIC=$("$SIGNER" new-key "$ROOT/throwaway.key")
mkdir -p "$ROOT/Applications" "$DATA" "$WWW/download/v0.2.1" "$ROOT/new"

# The port has to be known before the apps are signed.
PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')

make_app() { # <version> <where>
  ditto "$SOURCE" "$2"
  local plist="$2/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$ID" "$plist"
  plutil -replace CFBundleShortVersionString -string "$1" "$plist"
  plutil -replace PrestoUpdateKey -string "$PUBLIC" "$plist"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
  plutil -replace LSEnvironment -json "{\"PRESTO_DATA_DIR\":\"$DATA\"}" "$plist"
  # It opens by itself, and whoever is using the Mac must not lose the keyboard to it.
  [[ "$1" == 0.2.0 ]] || plutil -replace LSBackgroundOnly -bool true "$plist"
  xattr -cr "$2"
  # With the hardened runtime, like the published one, and ad hoc: the certificate of those is not needed to rehearse.
  codesign --force --options runtime --entitlements App/Presto.entitlements --sign - --identifier "$ID" "$2" 2> /dev/null
}
make_app 0.2.0 "$INSTALLED"
make_app 0.2.1 "$ROOT/new/Presto.app"
ditto -c -k --norsrc --keepParent "$ROOT/new/Presto.app" "$WWW/download/v0.2.1/Presto-0.2.1.zip"
printf '## [0.2.1]\n\n### Fixed\n\n- Something made up.\n' > "$ROOT/CHANGELOG.md"
# With the program and the check that a real release goes through.
SIGNED=$("$SIGNER" sign "$ROOT/throwaway.key" "$ROOT/new/Presto.app" "$WWW/download/v0.2.1/Presto-0.2.1.zip" "$ROOT/CHANGELOG.md" "$WWW/download/v0.2.1")
"$SIGNER" verify "$INSTALLED" "$WWW/download/v0.2.1/Presto-0.2.1.zip" "$SIGNED" > /dev/null 2>&1 && fail "0.2.0 passed for 0.2.1"
"$SIGNER" verify "$ROOT/new/Presto.app" "$WWW/download/v0.2.1/Presto-0.2.1.zip" "$SIGNED"
echo '[{"tag_name":"v0.2.1","draft":false,"prerelease":true,"assets":[{"name":"Presto-0.2.1.zip"},{"name":"Presto-0.2.1.update.json"}]}]' > "$WWW/releases"
python3 -I -m http.server "$PORT" --bind 127.0.0.1 --directory "$WWW" > /dev/null 2> "$ROOT/requests.log" &
SERVER=$!
for _ in {1..100}; do curl -fs -o /dev/null "http://127.0.0.1:$PORT/releases" && break; sleep 0.1; done

version() { plutil -extract CFBundleShortVersionString raw "$INSTALLED/Contents/Info.plist" }
start=$EPOCHREALTIME
open -g -n "$INSTALLED" --env PRESTO_UPDATE_CHECK=$PORT --env PRESTO_UPDATE_REOPEN=$([[ $MODE == reopen ]] && echo 1 || echo 0)
for _ in {1..100}; do old=$(running); [[ -z "$old" ]] || break; sleep 0.05; done
[[ -n "$old" ]] || fail "0.2.0 did not open"
# By its number: on opening, Presto runs itself again in the same process, and for a moment it is not found by name.
for _ in {1..600}; do kill -0 "$old" 2>/dev/null || break; sleep 0.1; done
! kill -0 "$old" 2>/dev/null || fail "0.2.0 did not quit"
[[ "$(version)" == 0.2.1 ]] || fail "what is installed is still $(version)"
codesign --verify --deep --strict "$INSTALLED" || fail "the installed app is not whole"
printf '0.2.0 quit with 0.2.1 in its place, after %.1f s\n' $(( EPOCHREALTIME - start ))
[[ -f "$DATA/Presto.sqlite" ]] || fail "0.2.0 did not use its own data folder"
database=$(stat -f %i "$DATA/Presto.sqlite")
[[ ! -e "$DATA/Caches/Updates" ]] || fail "the download was not deleted"

if [[ $MODE == reopen ]]; then
  for _ in {1..300}; do new=$(running); [[ -z "$new" ]] || break; sleep 0.1; done
  [[ -n "$new" ]] || fail "0.2.1 did not open by itself"
  printf '0.2.1 opened by itself, after %.1f s\n' $(( EPOCHREALTIME - start ))
  sleep 5
  [[ "$(running)" == "$new" ]] || fail "0.2.1 did not stay open, or there are two"
  lsof -p "$new" 2>/dev/null | grep -qF "$DATA/Presto.sqlite" || fail "0.2.1 is not using the same data folder"
  [[ "$(stat -f %i "$DATA/Presto.sqlite")" == "$database" ]] || fail "the database is not the one 0.2.0 left"
  ! lsof -p "$new" 2>/dev/null | grep -F "$HOME/Library/Application Support/Presto" || fail "0.2.1 opened the real data"
else
  sleep 2
  [[ -z "$(running)" ]] || fail "0.2.1 opened, and nobody asked for it"
fi
echo "✓ 0.2.0 -> 0.2.1, $MODE"
