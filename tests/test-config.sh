#!/usr/bin/env bash
# Tests for the config files the installer writes: the Claude Desktop profile
# and ~/.claude/settings.json. Everything happens in a throwaway HOME.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fake_home="$(mktemp -d)"
trap 'rm -rf "$fake_home"' EXIT

export HOME="$fake_home"
export XDG_CONFIG_HOME="$HOME/.config"
mkdir -p "$HOME"

export CPA_INSTALL_SOURCE_ONLY=1
# shellcheck source=install.sh
source "$repo_dir/install.sh"
# install.sh sets its own EXIT trap; keep the cleanup of the fake HOME too.
trap 'cleanup; rm -rf "$fake_home"' EXIT
set +E

fail() { echo "FAIL: $*" >&2; exit 1; }
mode_of() { python3 -c 'import os,sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$1"; }

# A fake key; never printed by a passing test.
KEY="cpa-test-key-0123456789"
BASE_URL="https://cpa.example.test"

profile_json() {
  python3 - "$SUPPORT_DIR" <<'PY'
import json, os, sys
lib = os.path.join(sys.argv[1], "configLibrary")
meta = json.load(open(os.path.join(lib, "_meta.json")))
print(open(os.path.join(lib, meta["appliedId"] + ".json"), encoding="utf-8").read())
PY
}

assert_profile() { # assert_profile <python expression over p>
  profile_json | python3 -c "
import json, sys
p = json.load(sys.stdin)
assert $1, p
" || fail "profile check failed: $1"
}

# The tests must not depend on the Claude app installed on this computer.
app_version() { printf '%s' "${TEST_APP_VERSION:-}"; }

# --- Claude Desktop profile: the default (standard) ---------------------------
CODE_ONLY=0 FABLE_OK=1 WITH_EXTENSIONS=1 KEEP_TELEMETRY=0
write_config >/dev/null
assert_profile 'p["desktopHome"] == "standard"'
assert_profile '"chatTabEnabled" not in p and "coworkTabEnabled" not in p'
assert_profile 'p["inferenceModels"][0]["name"] == "claude-sonnet-5-6"'
assert_profile '[m["name"] for m in p["inferenceModels"][:4]] == ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5", "claude-fable-5-2"]'
assert_profile 'p["inferenceModels"][3]["anthropicFamilyTier"] == "fable"'
assert_profile 'p["defaultModelEffort"] == "high" and p["alwaysStartWithDefaultModel"] is True'
assert_profile 'all(p[k] is True for k in ("artifactsEnabled", "artifactsDesignEnabled", "artifactsSlidesEnabled", "artifactsDesignSystemsEnabled", "projectCoordinatorEnabled"))'
assert_profile 'p["builtinBrowserEnabled"] is True and p["modelPrefer1mContext"] is True'
assert_profile 'all(p[k] is True for k in ("disableEssentialTelemetry", "disableNonessentialTelemetry", "disableNonessentialServices"))'
# Everything else from the author's own profile: extensions, skill scanning, model discovery, static key.
assert_profile 'p["isDesktopExtensionEnabled"] is True and p["skillScanningEnabled"] is True'
assert_profile 'p["modelDiscoveryEnabled"] is True and p["inferenceCredentialKind"] == "static" and p["inferenceGatewayManagedClaudeCode"] is True'
assert_profile '"disableAutoUpdates" not in p'
assert_profile 'p["inferenceGatewayBaseUrl"] == "https://cpa.example.test" and p["inferenceGatewayAuthScheme"] == "x-api-key"'

# --- keys an older app does not know are not written (and are removed) --------
TEST_APP_VERSION="18.0.0" write_config >/dev/null
assert_profile '"artifactsDesignSystemsEnabled" not in p and "projectCoordinatorEnabled" not in p and p["artifactsEnabled"] is True'
TEST_APP_VERSION="18.57950.1" write_config >/dev/null
assert_profile 'p["projectCoordinatorEnabled"] is True and "artifactsDesignSystemsEnabled" not in p'
TEST_APP_VERSION="19.9903.1" write_config >/dev/null
assert_profile 'p["projectCoordinatorEnabled"] is True and p["artifactsDesignSystemsEnabled"] is True'
TEST_APP_VERSION="" write_config >/dev/null
assert_profile 'p["projectCoordinatorEnabled"] is True and p["artifactsDesignSystemsEnabled"] is True'

# --- an old profile with the deprecated key is migrated -----------------------
lib="$SUPPORT_DIR/configLibrary"
applied="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['appliedId'])" "$lib/_meta.json")"
python3 - "$lib/$applied.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
p["chatTabEnabled"] = False
p["isDesktopExtensionEnabled"] = True  # a user's own choice must not be touched
json.dump(p, open(sys.argv[1], "w"))
PY
inspect_config | grep -q '^deprecated_key: chatTabEnabled' || fail "inspect_config must flag the deprecated key"
WITH_EXTENSIONS=0   # --no-extensions: the user's own value stays as it is
write_config >/dev/null
assert_profile '"chatTabEnabled" not in p'
assert_profile 'p["desktopHome"] == "standard"'
assert_profile 'p["isDesktopExtensionEnabled"] is True'
rm -rf "$SUPPORT_DIR"
write_config >/dev/null
assert_profile '"isDesktopExtensionEnabled" not in p'
WITH_EXTENSIONS=1

# --- options ---------------------------------------------------------------
CODE_ONLY=1 FABLE_OK=0 WITH_EXTENSIONS=1 KEEP_TELEMETRY=1
rm -rf "$SUPPORT_DIR"
write_config >/dev/null
assert_profile 'p["desktopHome"] == "off"'
assert_profile 'p["isDesktopExtensionEnabled"] is True'
assert_profile 'not any(m["name"] == "claude-fable-5-2" for m in p["inferenceModels"])'
assert_profile '"disableEssentialTelemetry" not in p and "artifactsEnabled" not in p'

# --- the profile file is private -------------------------------------------
applied="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['appliedId'])" "$lib/_meta.json")"
perm="$(mode_of "$lib/$applied.json")"
[[ "$perm" == "600" ]] || fail "profile must be mode 600, got $perm"

# --- Claude Code settings.json ---------------------------------------------
settings="$CLAUDE_CODE_DIR/settings.json"
settings_json() { python3 -c "import json,sys; print(json.dumps(json.load(open(sys.argv[1]))))" "$settings"; }
assert_settings() {
  settings_json | python3 -c "
import json, sys
s = json.load(sys.stdin)
assert $1, s
" || fail "settings check failed: $1"
}

FABLE_OK=1 KEEP_TELEMETRY=0 DO_CLAUDE_CODE=1
# 1. A fresh machine gets the full setup.
write_claude_code_config >/dev/null
assert_settings 's["env"]["ANTHROPIC_BASE_URL"] == "https://cpa.example.test"'
assert_settings 's["env"]["ANTHROPIC_AUTH_TOKEN"] == "cpa-test-key-0123456789"'
assert_settings 's["env"]["ANTHROPIC_DEFAULT_SONNET_MODEL"] == "claude-sonnet-5-6" and s["env"]["ANTHROPIC_DEFAULT_FABLE_MODEL"] == "claude-fable-5-2"'
assert_settings 's["model"] == "sonnet" and s["fallbackModel"] == ["claude-opus-5-6", "claude-fable-5-2"]'
assert_settings 's["modelSettings"]["claude-opus-5-6"]["effortLevel"] == "xhigh" and s["modelSettings"]["claude-sonnet-5-6"]["effortLevel"] == "high"'
assert_settings 's["env"]["DISABLE_TELEMETRY"] == "1" and s["env"]["API_TIMEOUT_MS"] == "600000"'
assert_settings 's["skipWebFetchPreflight"] is True'
perm="$(mode_of "$settings")"
[[ "$perm" == "600" ]] || fail "settings.json must be mode 600, got $perm"
if command -v jq >/dev/null 2>&1; then
  assert_settings 's["statusLine"]["command"].endswith("statusline.sh")'
  [[ -x "$CLAUDE_CODE_DIR/statusline.sh" ]] || fail "statusline.sh must be executable"
  [[ "$(printf '{"model":{"display_name":"Sonnet 5.6"},"effort":{"level":"high"},"context_window":{"used_percentage":12.4}}' | "$CLAUDE_CODE_DIR/statusline.sh")" == "[Sonnet 5.6 · high] ctx 12%" ]] \
    || fail "statusline.sh printed an unexpected line"
fi

# 2. A second run changes nothing but leaves a backup, and is idempotent.
before="$(settings_json)"
write_claude_code_config >/dev/null
[[ "$(settings_json)" == "$before" ]] || fail "a second run must not change settings.json"
[[ -n "$(find "$CLAUDE_CODE_DIR" -name 'settings.json.bak-cpa-*' | head -1)" ]] || fail "a backup copy must be created"

# 3. The user's own choices survive; CPA address, key and models are rewritten.
cat > "$settings" <<'JSON'
{
  "model": "opus",
  "theme": "dark",
  "env": {
    "ANTHROPIC_BASE_URL": "https://api.anthropic.com",
    "ANTHROPIC_AUTH_TOKEN": "old-token",
    "ANTHROPIC_API_KEY": "sk-ant-direct-key-must-not-reach-cpa",
    "MY_VAR": "keep"
  },
  "modelSettings": {"claude-sonnet-5-6": {"effortLevel": "low"}},
  "statusLine": {"type": "command", "command": "/usr/local/bin/mine.sh"}
}
JSON
write_claude_code_config >/dev/null
assert_settings 's["model"] == "opus" and s["theme"] == "dark" and s["env"]["MY_VAR"] == "keep"'
assert_settings 's["modelSettings"]["claude-sonnet-5-6"]["effortLevel"] == "low"'
assert_settings 's["statusLine"]["command"] == "/usr/local/bin/mine.sh"'
assert_settings 's["env"]["ANTHROPIC_BASE_URL"] == "https://cpa.example.test" and s["env"]["ANTHROPIC_AUTH_TOKEN"] == "cpa-test-key-0123456789"'
assert_settings '"ANTHROPIC_API_KEY" not in s["env"]'
# The direct key is gone from settings.json but kept in the backup copy.
grep -rq 'sk-ant-direct-key-must-not-reach-cpa' "$CLAUDE_CODE_DIR"/settings.json.bak-cpa-* \
  || fail "the removed key must stay in the backup copy"

# 4a. An empty file and a file with a BOM are valid.
: > "$settings"
write_claude_code_config >/dev/null || fail "an empty settings.json must be accepted"
assert_settings 's["env"]["ANTHROPIC_BASE_URL"] == "https://cpa.example.test"'
printf '\xef\xbb\xbf{"theme": "dark"}' > "$settings"
write_claude_code_config >/dev/null || fail "settings.json with a BOM must be accepted"
assert_settings 's["theme"] == "dark"'

# 4. A broken settings.json is never overwritten.
printf '{ not json' > "$settings"
if write_claude_code_config >/dev/null 2>&1; then fail "a broken settings.json must stop the installer"; fi
[[ "$(cat "$settings")" == "{ not json" ]] || fail "a broken settings.json must stay untouched"

# 4b. Two runs within one second must not overwrite the first backup.
rm -f "$CLAUDE_CODE_DIR"/settings.json.bak-cpa-*
printf '{"theme": "original-user-setting"}' > "$settings"
write_claude_code_config >/dev/null
write_claude_code_config >/dev/null
# The user's setting survives in the live file too, so compare the whole backup.
found=0
for b in "$CLAUDE_CODE_DIR"/settings.json.bak-cpa-*; do
  [[ "$(cat "$b")" == '{"theme": "original-user-setting"}' ]] && found=1
done
[[ "$found" -eq 1 ]] || fail "the backup of the user's own settings was overwritten"

# 4c. A server error is not proof that the key can use a model (strict probe).
KEY="cpa-test-key-0123456789" BASE_URL="https://cpa.example.test"
curl() { printf '503'; }
if probe_model "claude-fable-5-2" strict; then fail "a 5xx answer must not enable the model in strict mode"; fi
probe_model "some-main-alias" || fail "a 5xx answer must stay acceptable in the lenient mode"
curl() { printf '429'; }
probe_model "claude-fable-5-2" strict || fail "a 429 answer means the key has access"
unset -f curl

# 4c2. Claude models: only a definite refusal (401/403/404) removes one.
STUB_DENY=""
STUB_IDS="gpt-6.2-astra"
curl() {
  local out="" data="" url="" prev="" a model
  for a in "$@"; do
    case "$prev" in -o) out="$a" ;; --data-binary) data="${a#@}" ;; esac
    prev="$a"
    url="$a"
  done
  if [[ "$url" == */v1/models ]]; then
    printf '{"data":[{"id":"%s"}]}' "$STUB_IDS" > "$out"
    return 0
  fi
  model="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"])' "$data")"
  case " $STUB_DENY " in *" $model "*) printf '401' ;; *) printf '200' ;; esac
}
STUB_DENY="claude-opus-5-6"
resolve_claude_models 2>/dev/null
[[ "$SONNET_OK$OPUS_OK$HAIKU_OK" == "101" ]] || fail "a key without Opus must not list Opus (got $SONNET_OK$OPUS_OK$HAIKU_OK)"
STUB_DENY="claude-sonnet-5-6 claude-opus-5-6 claude-haiku-5-5"
resolve_claude_models 2>/dev/null
[[ "$SONNET_OK$OPUS_OK$HAIKU_OK" == "111" ]] || fail "when every model is refused the list must stay as it is"
curl() { printf '503'; }
probe_model "claude-opus-5-6" denied || fail "a server error must not remove a model"
curl() { printf '000'; }
probe_model "claude-opus-5-6" denied || fail "a network failure must not remove a model"
SONNET_OK=1 OPUS_OK=1 HAIKU_OK=1

# Key check: it pings a model the key holds. A valid key without Haiku is not "wrong".
curl() {
  local out="" data="" url="" prev="" a model
  for a in "$@"; do
    case "$prev" in -o) out="$a" ;; --data-binary) data="${a#@}" ;; esac
    prev="$a"
    url="$a"
  done
  if [[ "$url" == */v1/models ]]; then
    printf '{"data":[{"id":"%s"}]}' "$STUB_IDS" > "$out"
    printf '200'
    return 0
  fi
  model="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"])' "$data")"
  printf '%s\n' "$model" >> "$tmp_pings"
  case " $STUB_DENY " in *" $model "*) printf '401' ;; *) printf '200' ;; esac
  printf '{"type":"message"}' > "$out"
}
tmp_pings="$(mktemp)"
STUB_DENY="claude-haiku-5-5"; STUB_IDS="claude-sonnet-5-6"
validate_key "k" >/dev/null 2>&1 || fail "a key without Haiku, but with Sonnet, must pass the key check"
[[ "$(tail -1 "$tmp_pings")" == "claude-sonnet-5-6" ]] || fail "the key check must ping Sonnet when Haiku is not granted"
STUB_DENY=""; STUB_IDS="haiku-luna-6-claude-code"
validate_key "k" >/dev/null 2>&1 || fail "a key with only a GPT alias must pass the key check"
[[ "$(tail -1 "$tmp_pings")" == "haiku-luna-6-claude-code" ]] || fail "the key check must ping the alias the key holds"
STUB_IDS=""
if validate_key "k" >/dev/null 2>&1; then fail "a key with no models must not pass the key check"; fi
rm -f "$tmp_pings"
SONNET_OK=1 OPUS_OK=1 HAIKU_OK=1

# The profile lists only the models the key can use, Sonnet first.
CODE_ONLY=0 FABLE_OK=0 WITH_EXTENSIONS=0 KEEP_TELEMETRY=0
OPUS_OK=0 write_config >/dev/null
assert_profile '[m["name"] for m in p["inferenceModels"]][:2] == ["claude-sonnet-5-6", "claude-haiku-5-5"] and "claude-opus-5-6" not in [m["name"] for m in p["inferenceModels"]]'
SONNET_OK=0 OPUS_OK=0 write_config >/dev/null
assert_profile '[m["name"] for m in p["inferenceModels"]][0] == "claude-haiku-5-5"'
SONNET_OK=1 OPUS_OK=1 FABLE_OK=1 write_config >/dev/null
assert_profile '[m["name"] for m in p["inferenceModels"]][:3] == ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5"]'

# Claude Code: default model and fallbacks only name models the key can use.
printf '{}' > "$settings"
OPUS_OK=0 FABLE_OK=0 write_claude_code_config >/dev/null
assert_settings 's["model"] == "sonnet" and "fallbackModel" not in s and "claude-opus-5-6" not in s["modelSettings"]'
printf '{}' > "$settings"
SONNET_OK=0 OPUS_OK=0 FABLE_OK=0 write_claude_code_config >/dev/null
assert_settings 's["model"] == "haiku"'
printf '{}' > "$settings"
FABLE_OK=1 write_claude_code_config >/dev/null
OPUS_OK=0 FABLE_OK=1 write_claude_code_config >/dev/null
assert_settings 's["fallbackModel"] == ["claude-fable-5-2"] and "claude-opus-5-6" not in s["modelSettings"]'
SONNET_OK=1 OPUS_OK=1 FABLE_OK=1

# Main CPA models for Claude Code / Orca: only the ones the key can use; the user's own picker rows stay.
# shellcheck disable=SC2329  # the stub is called by probe_model
curl() {
  local out="" data="" prev="" a model
  for a in "$@"; do case "$prev" in -o) out="$a" ;; --data-binary) data="${a#@}" ;; esac; prev="$a"; done
  model="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["model"])' "$data")"
  printf '{"type":"message"}' > "$out"
  case " $STUB_DENY " in *" $model "*) printf '401' ;; *) case " $STUB_ERR " in *" $model "*) printf '503' ;; *) printf '200' ;; esac ;; esac
}
# A server error is not a refusal: the model stays in the list.
MAIN_PROBED_OK=""
STUB_DENY="" STUB_ERR="sonnet-neon-4-claude-code"
resolve_google_models >/dev/null 2>&1
[[ "$GOOGLE_SKIPPED_LABELS" == "" ]] || fail "a 5xx answer must not drop a main model (got $GOOGLE_SKIPPED_LABELS)"
STUB_DENY="opus-astra-6-2-claude-code sonnet-neon-4-claude-code" STUB_ERR=""
resolve_google_models >/dev/null 2>&1
[[ "$GOOGLE_ADDED_LABELS" == "GPT 6.3 Astra, GPT 6.2 Sol, GPT 6.1 Terra, GPT-6 Luna, Gemini 4 Carbon, Gemini 4 Helium, DeepSeek V4.1 Flash" ]] || fail "main models the key can use must be listed (got $GOOGLE_ADDED_LABELS)"
[[ "$GOOGLE_SKIPPED_LABELS" == "GPT 6.2 Astra, Gemini 4 Neon" ]] || fail "refused main models must be reported (got $GOOGLE_SKIPPED_LABELS)"
printf '{"modelPicker":{"options":[{"model":"my-own","label":"Mine"},{"model":"opus-hydrogen-4-claude-code","label":"Old"}],"replaceBuiltInOptions":true}}' > "$settings"
write_claude_code_config >/dev/null
assert_settings '[o["model"] for o in s["modelPicker"]["options"]] == ["my-own", "opus-astra-6-3-claude-code", "sonnet-sol-6-2-claude-code", "sonnet-terra-6-1-claude-code", "haiku-luna-6-claude-code", "sonnet-carbon-4-claude-code", "haiku-helium-4-claude-code", "haiku-flash-4-1-claude-code"] and s["modelPicker"]["replaceBuiltInOptions"] is True'
assert_settings 's["modelPicker"]["options"][1]["description"] == "OpenAI через CPA" and s["modelPicker"]["options"][5]["description"] == "Google через CPA" and s["modelPicker"]["options"][7]["description"] == "DeepSeek через CPA"'
write_claude_code_config >/dev/null
assert_settings '[o["model"] for o in s["modelPicker"]["options"]].count("opus-astra-6-3-claude-code") == 1'
STUB_DENY="opus-astra-6-3-claude-code opus-astra-6-2-claude-code sonnet-sol-6-2-claude-code sonnet-terra-6-1-claude-code haiku-luna-6-claude-code sonnet-neon-4-claude-code sonnet-carbon-4-claude-code haiku-helium-4-claude-code haiku-flash-4-1-claude-code"
resolve_google_models >/dev/null 2>&1
write_claude_code_config >/dev/null
assert_settings '[o["model"] for o in s["modelPicker"]["options"]] == ["my-own"]'
printf '{}' > "$settings"
write_claude_code_config >/dev/null
assert_settings '"modelPicker" not in s'
printf '{"modelPicker":"odd"}' > "$settings"
write_claude_code_config >/dev/null
assert_settings 's["modelPicker"] == "odd"'
GOOGLE_PICKER=""
unset -f curl

# A key that holds gpt-6.2-astra but not its alias: the installer says why.
STUB_IDS="gpt-6.2-astra"
curl() {
  local out="" prev="" a
  for a in "$@"; do case "$prev" in -o) out="$a" ;; esac; prev="$a"; done
  printf '{"data":[{"id":"gpt-6.2-astra"}]}' > "$out"
}
hint="$(explain_skipped_main_models opus-astra-6-2-claude-code sonnet-sol-6-2-claude-code 2>&1)"
grep -q 'gpt-6.2-astra' <<<"$hint" || fail "the hint must name the model the key already holds"
grep -q 'sync-cpa-main-models' <<<"$hint" || fail "the hint must tell the administrator what to do"
if grep -q 'gpt-6.2-sol' <<<"$hint"; then fail "the hint must not name a model the key does not hold"; fi
unset -f curl

# 4d. A home folder with a space: the status line command must stay one command.
if command -v jq >/dev/null 2>&1; then
  spaced_home="$fake_home/dir with space"
  mkdir -p "$spaced_home"
  # A fresh process: CLAUDE_CODE_DIR is read-only once install.sh is sourced.
  HOME="$spaced_home" XDG_CONFIG_HOME="$spaced_home/.config" CPA_INSTALL_SOURCE_ONLY=1 \
    bash -c 'source "$1/install.sh"; set +E
             KEY="cpa-test-key-0123456789" BASE_URL="https://cpa.example.test"
             FABLE_OK=1 KEEP_TELEMETRY=0 DO_CLAUDE_CODE=1
             write_claude_code_config >/dev/null' _ "$repo_dir" \
    || fail "installer failed in a home folder with a space"
  python3 -I - "$spaced_home/.claude/settings.json" "$spaced_home/.claude/statusline.sh" <<'PY' \
    || fail "status line command with a space is not a single quoted path"
import json, shlex, sys
cmd = json.load(open(sys.argv[1]))["statusLine"]["command"]
sys.exit(0 if shlex.split(cmd) == [sys.argv[2]] else 1)
PY
fi

# 4e. A key that lost Fable access: the installer's own Fable entries go away.
printf '{}' > "$settings"
FABLE_OK=1 write_claude_code_config >/dev/null
assert_settings '"ANTHROPIC_DEFAULT_FABLE_MODEL" in s["env"] and "claude-fable-5-2" in s["fallbackModel"]'
FABLE_OK=0 write_claude_code_config >/dev/null
assert_settings '"ANTHROPIC_DEFAULT_FABLE_MODEL" not in s["env"] and "claude-fable-5-2" not in s["fallbackModel"] and "claude-fable-5-2" not in s["modelSettings"]'
FABLE_OK=1

# 4f. Two profile writes within one second must both succeed.
write_config >/dev/null || fail "write_config failed"
write_config >/dev/null || fail "two write_config runs within a second must not collide"

# 5. At most three backup copies are kept.
printf '{}' > "$settings"
for _ in 1 2 3 4 5; do sleep 1; write_claude_code_config >/dev/null; done
[[ "$(find "$CLAUDE_CODE_DIR" -name 'settings.json.bak-cpa-*' | wc -l | tr -d ' ')" -le 3 ]] || fail "too many backup copies"

# 5b. find_claude_code_cli detects ~/.local/bin/claude and extracts its version.
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/claude" <<'SH'
#!/bin/sh
echo "2.1.358 (Claude Code)"
SH
chmod 755 "$HOME/.local/bin/claude"
cli_found="$(find_claude_code_cli)" || fail "find_claude_code_cli must find ~/.local/bin/claude"
[[ "$cli_found" == "2.1.358"$'\t'"$HOME/.local/bin/claude" ]] || fail "unexpected find_claude_code_cli output: $cli_found"
rm -f "$HOME/.local/bin/claude"

# The key must never appear in anything the installer prints.
out="$(write_claude_code_config 2>&1; write_config 2>&1)"
if grep -q 'cpa-test-key-0123456789' <<<"$out"; then fail "the key was printed"; fi

echo "config tests OK"
