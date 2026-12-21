#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SELECTION_TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$SELECTION_TEST_ROOT"' EXIT
export TMPDIR="$SELECTION_TEST_ROOT/tmp"
mkdir -p "$TMPDIR"
export PASTE_LOG="$SELECTION_TEST_ROOT/paste.log"

fail() {
  printf 'selection-shortcuts: %s\n' "$1" >&2
  exit 1
}

CLIPBOARD_FILE="$SELECTION_TEST_ROOT/clipboard"
OPEN_LOG="$SELECTION_TEST_ROOT/open.log"
OSASCRIPT_LOG="$SELECTION_TEST_ROOT/osascript.log"
SAY_LOG="$SELECTION_TEST_ROOT/say.log"
CURL_LOG="$SELECTION_TEST_ROOT/curl.log"
STUB_BIN="$SELECTION_TEST_ROOT/bin"
SCRIPT_ROOT="$SELECTION_TEST_ROOT/script"
mkdir -p "$STUB_BIN" "$SCRIPT_ROOT/lib"

cat > "$STUB_BIN/pbpaste" <<'EOF'
#!/bin/bash
set -euo pipefail

if [[ "${REQUIRE_ENGLISH_LOCALE:-0}" == 1 ]] &&
  [[ "${LANG:-}" != "en_US.UTF-8" || "${LC_ALL:-}" != "en_US.UTF-8" ]]; then
  printf 'pbpaste stub: UTF-8 locale was not selected\n' >&2
  exit 42
fi

if [[ -n "${CLIPBOARD_FILE:-}" && -f "$CLIPBOARD_FILE" ]]; then
  /bin/cat "$CLIPBOARD_FILE"
else
  printf '%s' "${PBPaste_VALUE:-}"
fi
EOF

cat > "$STUB_BIN/pbcopy" <<'EOF'
#!/bin/bash
set -euo pipefail

: "${CLIPBOARD_FILE:?}"
if [[ "${PBCOPY_MODE:-normal}" == unchanged ]]; then
  /bin/cat >/dev/null
else
  /bin/cat > "$CLIPBOARD_FILE"
fi
EOF

cat > "$STUB_BIN/open" <<'EOF'
#!/bin/bash
set -euo pipefail

[[ "$#" == 1 ]] || exit 64
printf '%s\n' "${1:-}" > "$OPEN_LOG"
if [[ "${OPEN_MODE:-success}" == fail ]]; then
  exit 1
fi
EOF

cat > "$STUB_BIN/osascript" <<'EOF'
#!/bin/bash
set -euo pipefail
if [[ "${1:-}" == -l && "${2:-}" == JavaScript ]]; then
  printf '%s\n' "$4" >> "$PASTE_LOG"
  case "$4" in
    app-id) printf '%s' "${PASTE_APP_ID-com.openai.codex}" ;;
    paste) printf '%s' "${PASTE_RESULT-paste_sent}" ;;
    *) exit 1 ;;
  esac
  exit 0
fi
script="$(/bin/cat)"
if [[ "$script" == *'display notification'* ]]; then
  printf notification >> "$OSASCRIPT_LOG"
fi
# Clipboard fallback can be deliberately ineffective in the stale-copy test.
exit 0
EOF

cat > "$STUB_BIN/curl" <<'EOF'
#!/bin/bash
set -euo pipefail

printf '%s\n' "$*" >> "$CURL_LOG"

if [[ "$*" != *"--connect-timeout 5"* || "$*" != *"--max-time 15"* ]]; then
  exit 64
fi

has_endpoint=0
for argument in "$@"; do
  if [[ "$argument" == "https://translation.googleapis.com/language/translate/v2" ]]; then
    has_endpoint=1
  fi
done
[[ "$has_endpoint" == 1 ]] || exit 64

has_key=0
has_content_type=0
has_body=0
for argument in "$@"; do
  if [[ "$argument" == "X-goog-api-key: ${CURL_EXPECTED_KEY:-}" ]]; then
    has_key=1
  fi
  if [[ "$argument" == "Content-Type: application/json; charset=utf-8" ]]; then
    has_content_type=1
  fi
  if [[ "$argument" == '{'* ]]; then
    has_body=1
    /usr/bin/python3 -c '
import json
import sys

payload = json.loads(sys.argv[1])
expected = {
    "q": sys.argv[2],
    "source": sys.argv[3],
    "target": sys.argv[4],
    "format": "text",
}
raise SystemExit(payload != expected)
' "$argument" "${CURL_EXPECTED_Q:-}" "${CURL_EXPECTED_SL:-}" "${CURL_EXPECTED_TL:-}"
  fi
done
[[ "$has_key" == 1 && "$has_content_type" == 1 && "$has_body" == 1 ]] || exit 64

case "${CURL_MODE:-success}" in
  success|malformed|empty)
    printf '%s\n%s' "${CURL_RESPONSE:-}" "${CURL_HTTP_STATUS:-200}"
    ;;
  rate-limited)
    printf '\n%s' "${CURL_HTTP_STATUS:-429}"
    exit 56
    ;;
  auth-failure)
    printf '\n%s' "${CURL_HTTP_STATUS:-403}"
    exit 22
    ;;
  network-failure)
    printf '\n000'
    exit 28
    ;;
  transport-failure)
    printf '\n000'
    exit 56
    ;;
  *)
    exit 64
    ;;
esac
EOF

cat > "$STUB_BIN/say" <<'EOF'
#!/bin/bash
set -euo pipefail

printf '%s\n' "$@" > "$SAY_LOG"
EOF

chmod +x "$STUB_BIN"/*
cp "$ROOT/bin/lib/selection.sh" "$SCRIPT_ROOT/lib/selection.sh"

stage_script() {
  local source="$1"
  local target="$2"

  sed \
    -e "s|/usr/bin/pbpaste|$STUB_BIN/pbpaste|g" \
    -e "s|/usr/bin/pbcopy|$STUB_BIN/pbcopy|g" \
    -e "s|/usr/bin/open|$STUB_BIN/open|g" \
    -e "s|/usr/bin/osascript|$STUB_BIN/osascript|g" \
    -e "s|/usr/bin/curl|$STUB_BIN/curl|g" \
    -e "s|/usr/bin/say|$STUB_BIN/say|g" \
    -e "s|export PATH=\"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin\"|export PATH=\"$STUB_BIN:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin\"|" \
    "$ROOT/bin/$source" > "$SCRIPT_ROOT/$target"
  chmod +x "$SCRIPT_ROOT/$target"
}

stage_script lookup-selection lookup-selection
stage_script translate-selection translate-selection
stage_script speak-selection speak-selection

run_lookup() {
  local value="$1"
  local output status

  : > "$OPEN_LOG"
  rm -f "$CLIPBOARD_FILE"
  if output="$(env \
    LANG=C \
    LC_ALL=C \
    PATH="$STUB_BIN:/usr/bin:/bin" \
    CLIPBOARD_FILE="$CLIPBOARD_FILE" \
    OPEN_LOG="$OPEN_LOG" \
    PBPaste_VALUE="$value" \
    REQUIRE_ENGLISH_LOCALE=1 \
    "$SCRIPT_ROOT/lookup-selection" --from-clipboard 2>&1)"; then
    status=0
  else
    status=$?
  fi

  printf '%s\n%s' "$status" "$output"
}

run_translation() {
  local value="$1"
  local mode="$2"
  local response="$3"
  local source_language="${4:-en}"
  local target_language="${5:-ja}"
  local open_mode="${6:-success}"
  local http_status="${7:-200}"
  local api_key="${8-test-key}"
  local output status

  rm -f "$CLIPBOARD_FILE"
  : > "$OPEN_LOG"
  : > "$OSASCRIPT_LOG"
  : > "$CURL_LOG"
  : > "$PASTE_LOG"
  if output="$(env \
    PATH="$STUB_BIN:/usr/bin:/bin" \
    LOCAL_TRANSLATE_CLIENT=/nonexistent \
    CLIPBOARD_FILE="$CLIPBOARD_FILE" \
    CURL_MODE="$mode" \
    CURL_RESPONSE="$response" \
    CURL_EXPECTED_SL="$source_language" \
    CURL_EXPECTED_TL="$target_language" \
    CURL_EXPECTED_Q="$value" \
    CURL_EXPECTED_KEY="$api_key" \
    CURL_HTTP_STATUS="$http_status" \
    CURL_LOG="$CURL_LOG" \
    GOOGLE_CLOUD_TRANSLATE_API_KEY="$api_key" \
    GOOGLE_CLOUD_TRANSLATE_DISABLE_KEYCHAIN=1 \
    OPEN_LOG="$OPEN_LOG" \
    OPEN_MODE="$open_mode" \
    OSASCRIPT_LOG="$OSASCRIPT_LOG" \
    PASTE_LOG="$PASTE_LOG" \
    PBPaste_VALUE="$value" \
    "$SCRIPT_ROOT/translate-selection" --from-clipboard 2>&1)"; then
    status=0
  else
    status=$?
  fi

  [[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"
  [[ ! -s "$PASTE_LOG" ]] || fail "recovery called native paste helper"
  printf '%s\n%s' "$status" "$output"
}

run_speech() {
  local value="$1"
  local voice_mode="$2"
  local voice="$3"
  local rate="$4"
  local output status

  : > "$SAY_LOG"
  case "$voice_mode" in
    unset)
      if output="$(env \
        -u SPEAK_SELECTION_VOICE \
        -u SPEAK_SELECTION_RATE \
        PATH="$STUB_BIN:/usr/bin:/bin" \
        PBPaste_VALUE="$value" \
        SAY_LOG="$SAY_LOG" \
        "$SCRIPT_ROOT/speak-selection" --from-clipboard 2>&1)"; then
        status=0
      else
        status=$?
      fi
      ;;
    empty)
      if output="$(env \
        SPEAK_SELECTION_VOICE= \
        SPEAK_SELECTION_RATE="$rate" \
        PATH="$STUB_BIN:/usr/bin:/bin" \
        PBPaste_VALUE="$value" \
        SAY_LOG="$SAY_LOG" \
        "$SCRIPT_ROOT/speak-selection" --from-clipboard 2>&1)"; then
        status=0
      else
        status=$?
      fi
      ;;
    override)
      if output="$(env \
        SPEAK_SELECTION_VOICE="$voice" \
        SPEAK_SELECTION_RATE="$rate" \
        PATH="$STUB_BIN:/usr/bin:/bin" \
        PBPaste_VALUE="$value" \
        SAY_LOG="$SAY_LOG" \
        "$SCRIPT_ROOT/speak-selection" --from-clipboard 2>&1)"; then
        status=0
      else
        status=$?
      fi
      ;;
    *)
      fail "unknown speech voice mode: $voice_mode"
      ;;
  esac

  printf '%s\n%s' "$status" "$output"
}

japanese_result="$(run_lookup '日本語 selection')"
japanese_status="${japanese_result%%$'\n'*}"
japanese_output="${japanese_result#*$'\n'}"
[[ "$japanese_status" == 0 ]] || fail "Japanese lookup failed: $japanese_output"
[[ "$(/bin/cat "$OPEN_LOG")" == 'dict:///%E6%97%A5%E6%9C%AC%E8%AA%9E%20selection' ]] || \
  fail "Japanese term was not URL encoded at the open boundary"

ascii_result="$(run_lookup 'plain text')"
ascii_status="${ascii_result%%$'\n'*}"
ascii_output="${ascii_result#*$'\n'}"
[[ "$ascii_status" == 0 ]] || fail "ASCII lookup failed: $ascii_output"
[[ "$(/bin/cat "$OPEN_LOG")" == 'dict:///plain%20text' ]] || \
  fail "ASCII term was not URL encoded at the open boundary"

empty_result="$(run_lookup '')"
empty_status="${empty_result%%$'\n'*}"
empty_output="${empty_result#*$'\n'}"
[[ "$empty_status" == 1 ]] || fail "empty clipboard should fail"
[[ "$empty_output" == *"選択テキストをコピーできませんでした"* ]] || \
  fail "empty clipboard error was not reported"
[[ ! -s "$OPEN_LOG" ]] || fail "empty clipboard unexpectedly opened Dictionary"

translation_result="$(run_translation 'Hello world' success '{"data":{"translations":[{"translatedText":"こんにちは"},{"translatedText":"世界"}]}}' en ja)"
translation_status="${translation_result%%$'\n'*}"
translation_output="${translation_result#*$'\n'}"
[[ "$translation_status" == 0 ]] || fail "English translation failed: $translation_output"
[[ "$translation_output" == *'→ 日本語'* ]] || fail "English direction was not reported"
[[ "$(/bin/cat "$CLIPBOARD_FILE")" == 'こんにちは世界' ]] || fail "multi-segment translation was not copied"
[[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"

translation_result="$(run_translation 'こんにちは世界' success '{"data":{"translations":[{"translatedText":"Hello world"}]}}' ja en)"
translation_status="${translation_result%%$'\n'*}"
translation_output="${translation_result#*$'\n'}"
[[ "$translation_status" == 0 ]] || fail "Japanese translation failed: $translation_output"
[[ "$translation_output" == *'→ English'* ]] || fail "Japanese direction was not reported"
[[ "$(/bin/cat "$CLIPBOARD_FILE")" == 'Hello world' ]] || fail "Japanese translation was not copied"

rate_limited_input='$(echo pwned) 日本語 & ?'
rate_result="$(run_translation "$rate_limited_input" rate-limited '' ja en success 429)"
rate_status="${rate_result%%$'\n'*}"
rate_output="${rate_result#*$'\n'}"
rate_url='https://translate.google.com/?sl=ja&tl=en&text=%24%28echo%20pwned%29%20%E6%97%A5%E6%9C%AC%E8%AA%9E%20%26%20%3F&op=translate'
[[ "$rate_status" == 0 ]] || fail "rate-limited translation should open Google Translate: $rate_output"
[[ "$rate_output" != *"$rate_limited_input"* ]] || fail "rate-limited fallback logged user input"
[[ "$rate_output" != *'https://translate.google.com/'* ]] || fail "rate-limited fallback logged its URL"
[[ ! -e "$CLIPBOARD_FILE" ]] || fail "rate-limited fallback overwrote the clipboard"
[[ "$(/bin/cat "$OPEN_LOG")" == "$rate_url" ]] || fail "rate-limited fallback URL was not encoded exactly"
[[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"

rate_result="$(run_translation "$rate_limited_input" rate-limited '' ja en fail 429)"
rate_status="${rate_result%%$'\n'*}"
rate_output="${rate_result#*$'\n'}"
[[ "$rate_status" == 1 ]] || fail "failed rate-limited open should fail"
[[ "$rate_output" == *'接続制限中'* ]] || fail "failed rate-limited open was not reported"
[[ "$rate_output" != *"$rate_limited_input"* ]] || fail "failed rate-limited open logged user input"
[[ "$rate_output" != *'https://translate.google.com/'* ]] || fail "failed rate-limited open logged its URL"
[[ ! -e "$CLIPBOARD_FILE" ]] || fail "failed rate-limited open overwrote the clipboard"
[[ "$(/bin/cat "$OPEN_LOG")" == "$rate_url" ]] || fail "failed rate-limited open used the wrong URL"
[[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"

assert_translation_failure() {
  local mode="$1"
  local response="$2"
  local result status output

  result="$(run_translation 'Secret input' "$mode" "$response" en ja)"
  status="${result%%$'\n'*}"
  output="${result#*$'\n'}"
  [[ "$status" != 0 ]] || fail "$mode translation should fail"
  [[ "$output" == *"翻訳に失敗しました"* ]] || fail "$mode failure was not reported"
  [[ "$output" != *'Secret input'* ]] || fail "$mode failure logged user input"
  [[ ! -e "$CLIPBOARD_FILE" ]] || fail "$mode failure overwrote the clipboard"
  [[ ! -s "$OPEN_LOG" ]] || fail "$mode failure unexpectedly opened Google Translate"
  [[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"
}

assert_translation_fallback() {
  local mode="$1"
  local response="$2"
  local result status output
  local fallback_url='https://translate.google.com/?sl=en&tl=ja&text=Secret%20input&op=translate'

  result="$(run_translation 'Secret input' "$mode" "$response" en ja)"
  status="${result%%$'\n'*}"
  output="${result#*$'\n'}"
  [[ "$status" == 0 ]] || fail "$mode translation should open Google Translate: $output"
  [[ "$output" != *'Secret input'* ]] || fail "$mode fallback logged user input"
  [[ "$output" != *'https://translate.google.com/'* ]] || fail "$mode fallback logged its URL"
  [[ ! -e "$CLIPBOARD_FILE" ]] || fail "$mode fallback overwrote the clipboard"
  [[ "$(/bin/cat "$OPEN_LOG")" == "$fallback_url" ]] || fail "$mode fallback URL was not encoded exactly"
  [[ ! -s "$OSASCRIPT_LOG" ]] || fail "translation emitted an unwanted notification"
}

assert_translation_fallback network-failure ''
assert_translation_fallback transport-failure ''
assert_translation_fallback malformed 'not-json'
assert_translation_fallback empty '{"data":{"translations":[{"translatedText":""}]}}'

auth_result="$(run_translation 'Secret input' auth-failure '' en ja success 403)"
auth_status="${auth_result%%$'\n'*}"
auth_output="${auth_result#*$'\n'}"
[[ "$auth_status" != 0 ]] || fail "authentication failure should fail"
[[ "$auth_output" == *"Google Cloud Translationの認証を確認してください"* ]] || \
  fail "authentication failure was not reported"
[[ "$auth_output" != *'Secret input'* ]] || fail "authentication failure logged user input"
[[ ! -e "$CLIPBOARD_FILE" ]] || fail "authentication failure overwrote the clipboard"
[[ ! -s "$OPEN_LOG" ]] || fail "authentication failure unexpectedly opened Google Translate"

auth_result="$(run_translation 'Secret input' auth-failure '' en ja success 401)"
auth_status="${auth_result%%$'\n'*}"
auth_output="${auth_result#*$'\n'}"
[[ "$auth_status" != 0 ]] || fail "401 authentication failure should fail"
[[ "$auth_output" == *"Google Cloud Translationの認証を確認してください"* ]] || \
  fail "401 authentication failure was not reported"
[[ ! -s "$OPEN_LOG" ]] || fail "401 authentication failure unexpectedly opened Google Translate"

missing_key_result="$(run_translation 'Secret input' success '{"data":{"translations":[{"translatedText":"秘密の入力"}]}}' en ja success 200 '')"
missing_key_status="${missing_key_result%%$'\n'*}"
missing_key_output="${missing_key_result#*$'\n'}"
[[ "$missing_key_status" != 0 ]] || fail "missing API key should fail"
[[ "$missing_key_output" == *"Google Cloud Translation APIキーが設定されていません"* ]] || \
  fail "missing API key was not reported"
[[ ! -s "$CURL_LOG" ]] || fail "missing API key unexpectedly called the API"

speech_result="$(run_speech 'Hello world' unset '' 170)"
speech_status="${speech_result%%$'\n'*}"
[[ "$speech_status" == 0 ]] || fail "English speech failed: ${speech_result#*$'\n'}"
[[ "$(sed -n '2p' "$SAY_LOG")" == 'Samantha' ]] || fail "English speech did not choose Samantha"
[[ "$(sed -n '4p' "$SAY_LOG")" == 170 ]] || fail "default speech rate changed"

speech_result="$(run_speech 'こんにちは' empty '' 170)"
speech_status="${speech_result%%$'\n'*}"
[[ "$speech_status" == 0 ]] || fail "Japanese speech failed: ${speech_result#*$'\n'}"
[[ "$(sed -n '2p' "$SAY_LOG")" == 'Kyoko' ]] || fail "Japanese speech did not choose Kyoko"

speech_result="$(run_speech 'こんにちは' override 'Alex' 210)"
speech_status="${speech_result%%$'\n'*}"
[[ "$speech_status" == 0 ]] || fail "voice override speech failed: ${speech_result#*$'\n'}"
[[ "$(sed -n '2p' "$SAY_LOG")" == 'Alex' ]] || fail "explicit speech voice was not honored"
[[ "$(sed -n '4p' "$SAY_LOG")" == 210 ]] || fail "explicit speech rate was not honored"

# Translation+copy recovery must succeed without any native paste helper.
export PASTE_RESULT=paste_event_failed
translation_result="$(run_translation 'Hello world' success '{"data":{"translations":[{"translatedText":"Synthetic translation"}]}}' en ja)"
[[ "${translation_result%%$'\n'*}" == 0 ]] || fail "translation+copy recovery failed"
[[ "$(cat "$CLIPBOARD_FILE")" == 'Synthetic translation' ]] || fail "translation missing from mocked clipboard"
paste_status_file="$TMPDIR/dotfiles-translate-${UID}.paste-status"
[[ "$(cat "$paste_status_file")" == translation_copied ]] || fail "copy success status inaccurate"
[[ "$(stat -f %Lp "$paste_status_file")" == 600 ]] || fail "status not private"
[[ "$(wc -c < "$paste_status_file")" -le 25 ]] || fail "status grew"
translation_result="$(run_translation 'Hello world' network-failure '' en ja)"
[[ ! -e "$CLIPBOARD_FILE" ]] || fail "API failure changed clipboard"
[[ "$(cat "$paste_status_file")" == paste_not_sent ]] || fail "API failure status inaccurate"
export PBCOPY_MODE=unchanged
translation_result="$(run_translation 'Hello world' success '{"data":{"translations":[{"translatedText":"Synthetic translation"}]}}' en ja)"
[[ "${translation_result%%$'\n'*}" != 0 ]] || fail "unconfirmed copy should fail"
[[ "$(cat "$paste_status_file")" == paste_copy_unconfirmed ]] || fail "copy verification failed"
unset PBCOPY_MODE
translation_result="$(run_translation 'Hello world' success '{"data":{"translations":[{"translatedText":"Synthetic translation"}]}}' en ja)"
[[ "${translation_result%%$'\n'*}" == 0 ]] || fail "recovery still depends on native helper"

guard_lock="$TMPDIR/dotfiles-translate-${UID}.lock"
mkdir "$guard_lock"
translation_result="$(run_translation 'Hello world' success '{"data":{"translations":[{"translatedText":"Synthetic translation"}]}}' en ja)"
[[ "${translation_result%%$'\n'*}" != 0 ]] || fail "overlapping operation should fail"
[[ ! -s "$CURL_LOG" && ! -s "$PASTE_LOG" ]] || fail "busy operation ran API or paste"
[[ -d "$guard_lock" ]] || fail "removed other operation lock"
export SELECTION_COPY_LOG="$SELECTION_TEST_ROOT/selection-copy.log"
cat > "$SCRIPT_ROOT/lib/selection.sh" <<'EOF'
copy_selection_to_clipboard() {
  printf called > "$SELECTION_COPY_LOG"
  printf synthetic
}
EOF
if env OSASCRIPT_LOG="$OSASCRIPT_LOG" GOOGLE_CLOUD_TRANSLATE_DISABLE_KEYCHAIN=1 \
    GOOGLE_CLOUD_TRANSLATE_API_KEY=test-key "$SCRIPT_ROOT/translate-selection" >/dev/null 2>&1; then
  fail "normal overlap should fail"
fi
[[ ! -e "$SELECTION_COPY_LOG" ]] || fail "normal overlap captured selection"
rmdir "$guard_lock"

# On-demand cold start for local plamo translation.
LOCAL_CLIENT_STUB="$STUB_BIN/local-translate-client"
LOCAL_START_STUB="$STUB_BIN/local-translate-start"
LOCAL_NOOP_START_STUB="$STUB_BIN/local-translate-noop-start"
LOCAL_SOCKET="$SELECTION_TEST_ROOT/plamo.sock"
LOCAL_START_PID_FILE="$SELECTION_TEST_ROOT/plamo-start.pid"

cat > "$LOCAL_CLIENT_STUB" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ "${1:-}" == "--client" ]] || exit 1
socket_path="${2:-}"
[[ -S "$socket_path" ]] || exit 1
cat >/dev/null
printf 'ローカル翻訳'
EOF

cat > "$LOCAL_START_STUB" <<EOF
#!/bin/bash
set -euo pipefail
socket_path="\$1"
/usr/bin/python3 -c '
import os, socket, sys, time
sock_path = sys.argv[1]
time.sleep(0.3)
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(1)
time.sleep(3)
srv.close()
' "\$socket_path" >/dev/null 2>&1 &
printf '%s' "\$!" > "$LOCAL_START_PID_FILE"
EOF

cat > "$LOCAL_NOOP_START_STUB" <<'EOF'
#!/bin/bash
exit 0
EOF

chmod +x "$LOCAL_CLIENT_STUB" "$LOCAL_START_STUB" "$LOCAL_NOOP_START_STUB"

rm -f "$CLIPBOARD_FILE" "$LOCAL_SOCKET" "$LOCAL_START_PID_FILE"
: > "$CURL_LOG"
: > "$OSASCRIPT_LOG"
ondemand_output="$(env \
  PATH="$STUB_BIN:/usr/bin:/bin" \
  TRANSLATE_ENGINE=plamo \
  LOCAL_TRANSLATE_CLIENT="$LOCAL_CLIENT_STUB" \
  PLAMO_TRANSLATE_SOCKET="$LOCAL_SOCKET" \
  PLAMO_TRANSLATE_START_BIN="$LOCAL_START_STUB" \
  PLAMO_TRANSLATE_START_TIMEOUT_SEC=5 \
  CLIPBOARD_FILE="$CLIPBOARD_FILE" \
  PBPaste_VALUE="Hello world" \
  "$SCRIPT_ROOT/translate-selection" --from-clipboard 2>&1)"
if [[ -f "$LOCAL_START_PID_FILE" ]]; then
  kill "$(cat "$LOCAL_START_PID_FILE")" 2>/dev/null || true
fi
[[ "$ondemand_output" == *'→ 日本語'* ]] || fail "on-demand local translation did not report direction"
[[ "$(cat "$CLIPBOARD_FILE")" == 'ローカル翻訳' ]] || fail "on-demand local translation was not copied"
[[ ! -s "$CURL_LOG" ]] || fail "on-demand local translation unexpectedly called Google API"

# Autostart timeout should fall back to Google Cloud Translation.
rm -f "$CLIPBOARD_FILE" "$LOCAL_SOCKET"
: > "$CURL_LOG"
timeout_fallback_output="$(env \
  PATH="$STUB_BIN:/usr/bin:/bin" \
  TRANSLATE_ENGINE=plamo \
  LOCAL_TRANSLATE_CLIENT="$LOCAL_CLIENT_STUB" \
  PLAMO_TRANSLATE_SOCKET="$LOCAL_SOCKET" \
  PLAMO_TRANSLATE_START_BIN="$LOCAL_NOOP_START_STUB" \
  PLAMO_TRANSLATE_START_TIMEOUT_SEC=1 \
  CLIPBOARD_FILE="$CLIPBOARD_FILE" \
  CURL_MODE=success \
  CURL_RESPONSE='{"data":{"translations":[{"translatedText":"フォールバック翻訳"}]}}' \
  CURL_EXPECTED_SL=en \
  CURL_EXPECTED_TL=ja \
  CURL_EXPECTED_Q="Hello world" \
  CURL_EXPECTED_KEY="test-key" \
  CURL_HTTP_STATUS=200 \
  CURL_LOG="$CURL_LOG" \
  GOOGLE_CLOUD_TRANSLATE_API_KEY=test-key \
  GOOGLE_CLOUD_TRANSLATE_DISABLE_KEYCHAIN=1 \
  PBPaste_VALUE="Hello world" \
  "$SCRIPT_ROOT/translate-selection" --from-clipboard 2>&1)"
[[ "$timeout_fallback_output" == *'→ 日本語'* ]] || fail "autostart timeout fallback did not report direction"
[[ "$(cat "$CLIPBOARD_FILE")" == 'フォールバック翻訳' ]] || fail "autostart timeout did not fall back to Google API"
[[ -s "$CURL_LOG" ]] || fail "autostart timeout fallback did not call Google API"

/usr/bin/python3 -c 'import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)' \
  "$ROOT/bin/lib/plamo_translate_daemon.py" "$SELECTION_TEST_ROOT/plamo_translate_daemon.pyc"

printf 'selection-shortcuts: passed (translation+copy recovery; no automatic paste)\n'
