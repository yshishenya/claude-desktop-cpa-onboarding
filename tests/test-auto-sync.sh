#!/usr/bin/env bash
# Tests for the model list sync (--sync-models) and the LaunchAgent that runs it.
# Everything happens in a throwaway HOME against a tiny local server that plays
# CPA: it never touches the network and never launchd.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fake_home="$(mktemp -d)"
server_pid=""
cleanup_all() {
  [[ -n "$server_pid" ]] && kill "$server_pid" 2>/dev/null || true
  cleanup 2>/dev/null || true
  rm -rf "$fake_home"
}

export HOME="$fake_home"
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$HOME"

export CPA_INSTALL_SOURCE_ONLY=1
# shellcheck source=install.sh
source "$repo_dir/install.sh"
trap cleanup_all EXIT
set +E

fail() { echo "FAIL: $*" >&2; exit 1; }

# --- a fake CPA ------------------------------------------------------------
ids_file="$fake_home/ids.txt"
mode_file="$fake_home/mode.txt"
port_file="$fake_home/port.txt"
echo "ok" > "$mode_file"
python3 - "$ids_file" "$mode_file" "$port_file" <<'PY' &
import http.server, json, sys
ids_file, mode_file, port_file = sys.argv[1:4]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        mode = open(mode_file).read().strip()
        if self.headers.get("x-api-key") != "cpa-test-key-0123456789" or mode == "401":
            self.send_response(401); self.end_headers(); return
        ids = [l.strip() for l in open(ids_file) if l.strip()]
        body = json.dumps({"data": [{"id": i} for i in ids]}).encode()
        self.send_response(200); self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
srv = http.server.HTTPServer(("127.0.0.1", 0), H)
open(port_file, "w").write(str(srv.server_port))
srv.serve_forever()
PY
server_pid=$!
# A loaded CI runner can take several seconds to start Python: wait up to 30 s,
# but stop at once if the server has already died.
for _ in $(seq 1 300); do
  [[ -s "$port_file" ]] && break
  kill -0 "$server_pid" 2>/dev/null || fail "the fake CPA exited before it started"
  sleep 0.1
done
[[ -s "$port_file" ]] || fail "the fake CPA did not start"
BASE_URL="http://127.0.0.1:$(cat "$port_file")"
KEY="cpa-test-key-0123456789"

set_ids() { printf '%s\n' "$@" > "$ids_file"; }
profile_file() {
  python3 - "$SUPPORT_DIR" <<'PY'
import json, os, sys
lib = os.path.join(sys.argv[1], "configLibrary")
print(os.path.join(lib, json.load(open(os.path.join(lib, "_meta.json")))["appliedId"] + ".json"))
PY
}
profile_models() {
  python3 -c 'import json,sys; print(",".join(m["name"] for m in json.load(open(sys.argv[1]))["inferenceModels"]))' "$(profile_file)"
}
assert_profile() { # assert_profile <python expression over p>
  python3 -c "
import json, sys
p = json.load(open(sys.argv[2]))
assert $1, sys.argv[1]
" "$1" "$(profile_file)" || fail "profile check failed: $1"
}

# Never touch the real launchd of whoever runs the tests.
launchctl() { :; }

# The app is "installed" and closed; each test changes this when it needs to.
APP_RUNNING=0
app_installed() { return 0; }
app_running() { return "$((1 - APP_RUNNING))"; }
app_version() { echo "19.9903.1"; }

# --- a profile as the installer writes it, with the 6.2 alias -----------------
mkdir -p "$CONFIG_DIR"
update_models_file add \
  'sonnet-4-5-cpa=DeepSeek V4 Pro=claude-sonnet-5' \
  'opus-astra-6-2-claude-code=GPT 6.2 Astra=claude-opus-5-6' >/dev/null
SONNET_OK=1 OPUS_OK=1 HAIKU_OK=1 FABLE_OK=0
write_config >/dev/null
[[ "$(profile_models)" == "claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,sonnet-4-5-cpa,opus-astra-6-2-claude-code" ]] \
  || fail "unexpected starting profile: $(profile_models)"
cp "$(profile_file)" "$fake_home/profile.before"

# --- 1. the key holds 6.3, no longer 6.2, and a new alias nobody listed -------
set_ids claude-sonnet-5-6 claude-opus-5-6 claude-haiku-5-5 gpt-6.3-astra \
  opus-astra-6-3-claude-code sonnet-sol-6-2-claude-code haiku-lumen-7-claude-code
out="$(sync_models)"
grep -q 'Список моделей обновлён' <<<"$out" || fail "the sync must say that it changed the list: $out"
[[ "$(profile_models)" == "claude-sonnet-5-6,claude-opus-5-6,claude-haiku-5-5,sonnet-4-5-cpa,haiku-lumen-7-claude-code,opus-astra-6-3-claude-code,sonnet-sol-6-2-claude-code" ]] \
  || fail "wrong list after the sync: $(profile_models)"
assert_profile '[m["labelOverride"] for m in p["inferenceModels"] if m["name"] == "sonnet-sol-6-2-claude-code"] == ["GPT 6.2 Sol"]'
assert_profile '[m["labelOverride"] for m in p["inferenceModels"] if m["name"] == "opus-astra-6-3-claude-code"] == ["GPT 6.3 Astra"]'
assert_profile '[m["labelOverride"] for m in p["inferenceModels"] if m["name"] == "haiku-lumen-7-claude-code"] == ["Lumen 7"]'
assert_profile '[m["behavesAs"] for m in p["inferenceModels"] if m["name"] == "haiku-lumen-7-claude-code"] == ["claude-haiku-5-5"]'
assert_profile '[m["name"] for m in p["inferenceModels"] if m["name"] == "sonnet-4-5-cpa"] == ["sonnet-4-5-cpa"]'
# Nothing but the model list may change.
python3 - "$fake_home/profile.before" "$(profile_file)" <<'PY' || fail "the sync changed something besides inferenceModels"
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
a.pop("inferenceModels"); b.pop("inferenceModels")
assert a == b, [k for k in set(a) | set(b) if a.get(k) != b.get(k)]
PY
[[ -f "$SUPPORT_DIR/.cpa-backups/sync-$(basename "$(profile_file)")" ]] || fail "the sync must keep a copy of the profile"
[[ "$(python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$(profile_file)")" == "600" ]] \
  || fail "the profile must stay 0600"

# The result must equal what a full configure run writes for the same models.json.
cp "$(profile_file)" "$fake_home/profile.synced"
write_config >/dev/null
python3 - "$fake_home/profile.synced" "$(profile_file)" <<'PY' || fail "sync and write_config disagree on the model list"
import json, sys
a, b = (json.load(open(p))["inferenceModels"] for p in sys.argv[1:3])
assert a == b, (a, b)
PY

# --- 2. a second run changes nothing ------------------------------------------
cp "$(profile_file)" "$fake_home/profile.once"
out="$(sync_models)"
[[ -z "$out" ]] || fail "a sync with nothing to do must stay silent: $out"
cmp -s "$fake_home/profile.once" "$(profile_file)" || fail "a second sync changed the profile"

# --- 3. Claude is running: nothing is written ----------------------------------
set_ids claude-sonnet-5-6 claude-opus-5-6 claude-haiku-5-5 opus-astra-6-3-claude-code opus-astra-6-4-claude-code
APP_RUNNING=1
sync_models >/dev/null
cmp -s "$fake_home/profile.once" "$(profile_file)" || fail "the sync wrote while Claude was running"
APP_RUNNING=0

# --- 4. the key is refused or CPA is down: nothing is removed ------------------
echo 401 > "$mode_file"
sync_models >/dev/null
cmp -s "$fake_home/profile.once" "$(profile_file)" || fail "a refused key must not change the list"
echo ok > "$mode_file"
: > "$ids_file"
sync_models >/dev/null
cmp -s "$fake_home/profile.once" "$(profile_file)" || fail "an empty answer must not wipe the list"

# --- 5. --claude-only: nothing is added, revoked aliases still go -------------
set_ids claude-sonnet-5-6 claude-opus-5-6 claude-haiku-5-5 opus-astra-6-4-claude-code opus-astra-6-3-claude-code
WITH_MAIN_MODELS=0 sync_models >/dev/null
names="$(profile_models)"
[[ "$names" != *opus-astra-6-4-claude-code* ]] || fail "--claude-only must not add models"
[[ "$names" != *sonnet-sol-6-2-claude-code* && "$names" != *haiku-lumen-7-claude-code* ]] || fail "a revoked alias must be removed even with --claude-only"
[[ "$names" == *opus-astra-6-3-claude-code* && "$names" == *sonnet-4-5-cpa* ]] || fail "kept models disappeared: $names"

# --- 6. other fixes: a vendor name is refused without breaking the run --------
set_ids claude-sonnet-5-6 opus-astra-6-3-claude-code opus-gpt-9-claude-code sonnet-fresh-1-claude-code
sync_models >/dev/null 2>&1 || fail "one refused name must not fail the sync"
names="$(profile_models)"
[[ "$names" != *opus-gpt-9-claude-code* ]] || fail "a name Claude Desktop drops must not be added"
[[ "$names" == *sonnet-fresh-1-claude-code* ]] || fail "the good new alias must still be added: $names"

# --- 6b. Claude Code modelPicker in ~/.claude/settings.json syncs too ----------
mkdir -p "$CLAUDE_CODE_DIR"
cat > "$CLAUDE_CODE_DIR/settings.json" <<JSON
{
  "env": {"ANTHROPIC_BASE_URL": "$BASE_URL", "ANTHROPIC_AUTH_TOKEN": "$KEY"},
  "theme": "custom:orca",
  "modelPicker": {
    "options": [
      {"model": "my-own", "label": "Mine"},
      {"model": "opus-hydrogen-4-claude-code", "label": "Legacy"},
      {"model": "sonnet-gone-9-claude-code", "label": "Gone"}
    ]
  }
}
JSON
# Even when models.json already matches /v1/models, a first sync brings settings.json in sync.
out="$(sync_models)"
grep -q 'Список моделей Claude Code обновлён' <<<"$out" || fail "sync must update stale Claude Code modelPicker: $out"
python3 - "$CLAUDE_CODE_DIR/settings.json" <<'PY' || fail "Claude Code modelPicker was not synced"
import json, sys
s = json.load(open(sys.argv[1]))
assert s["theme"] == "custom:orca", s
models = [o["model"] for o in s["modelPicker"]["options"]]
assert models == ["my-own", "opus-astra-6-3-claude-code", "sonnet-fresh-1-claude-code"], models
PY
cp "$CLAUDE_CODE_DIR/settings.json" "$fake_home/settings.synced"
out="$(sync_models)"
[[ -z "$out" ]] || fail "a second sync with synced settings.json must stay silent: $out"
cmp -s "$fake_home/settings.synced" "$CLAUDE_CODE_DIR/settings.json" || fail "a second sync touched settings.json"
# A settings.json pointing at another host is never touched by sync.
cat > "$CLAUDE_CODE_DIR/settings.json" <<'JSON'
{"env": {"ANTHROPIC_BASE_URL": "https://other.example.test", "ANTHROPIC_AUTH_TOKEN": "k"}, "modelPicker": {"options": [{"model": "sonnet-gone-9-claude-code", "label": "Keep"}]}}
JSON
cp "$CLAUDE_CODE_DIR/settings.json" "$fake_home/settings.other"
sync_models >/dev/null
cmp -s "$fake_home/settings.other" "$CLAUDE_CODE_DIR/settings.json" || fail "sync touched settings.json of another gateway"
rm -f "$CLAUDE_CODE_DIR/settings.json"

# --- 7. an unconfigured Mac: silent, no error ----------------------------------
rm -rf "$SUPPORT_DIR/configLibrary"
sync_models >/dev/null || fail "an unconfigured profile must not fail the sync"

# --- 8. the LaunchAgent plist --------------------------------------------------
render_auto_sync_plist "/x/y/install.sh" "/x/y/sync.log" > "$fake_home/agent.plist"
python3 - "$fake_home/agent.plist" "$AUTO_SYNC_LABEL" <<'PY' || fail "the LaunchAgent plist is wrong"
import plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
assert p["Label"] == sys.argv[2]
assert p["ProgramArguments"] == ["/bin/bash", "/x/y/install.sh", "--sync-models"], p["ProgramArguments"]
assert p["RunAtLoad"] is True and p["StartInterval"] == 3600
assert p["StandardOutPath"] == "/x/y/sync.log"
PY

# --- 9. the runner: a file run directly is copied, nothing else is needed ------
if install_auto_sync_runner; then
  [[ -x "$AUTO_SYNC_RUNNER" ]] || fail "the runner must be executable"
  grep -q -- '--sync-models' "$AUTO_SYNC_RUNNER" || fail "the runner must support --sync-models"
else
  fail "the runner could not be prepared from the local file"
fi
remove_auto_sync
[[ ! -e "$AUTO_SYNC_RUNNER" && ! -e "$AUTO_SYNC_PLIST" ]] || fail "--no-auto-sync must remove the runner and the plist"

echo "auto-sync tests OK"
