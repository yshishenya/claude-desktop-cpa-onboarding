#!/usr/bin/env bash
# claude-desktop-cpa
#
# macOS: install/update Claude Desktop and configure its native
# "third-party inference" (3P) mode to use CPA.
#
# Design notes:
# - Claude Desktop keeps 3P data in ~/Library/Application Support/Claude-3p.
#   The normal ~/Library/Application Support/Claude (1P / claude.ai) is not touched.
# - 3P gateway config lives in Claude-3p/configLibrary/<uuid>.json and is
#   selected by Claude-3p/configLibrary/_meta.json:appliedId.
# - Claude-3p/claude_desktop_config.json must contain deploymentMode="3p".
# - The public Homebrew cask can lag the app's own update channel. This script
#   never uses `brew upgrade --cask claude`, so it cannot downgrade a newer app.
# - The official Homebrew cask API is used for install/update (the public
#   claude.com/download page currently serves Claude Science, not Desktop).
#   The artifact version is compared with the installed app before replacing.
# - The CPA key is only written to a 0600 profile file and a 0600 temporary file;
#   it is never printed and never placed in argv.
# - Keys found in Claude Code / Codex settings are reused only when those
#   settings already point at the same CPA host. Unrelated keys (for example a
#   direct Anthropic or OpenAI key) are never sent to CPA.
# - The installed app must be signed by Anthropic (Team ID below) and
#   notarized by Apple before the quarantine attribute is removed.

set -Eeuo pipefail
umask 077

readonly APP_PATH="/Applications/Claude.app"
readonly APP_BUNDLE_ID="com.anthropic.claudefordesktop"
readonly APP_TEAM_ID="Q6L2SF6YDW"
readonly APP_NAME="Claude"
readonly DEFAULT_BASE_URL="https://cpa.2brain.pro"
readonly SUPPORT_DIR="${HOME}/Library/Application Support/Claude-3p"
readonly LOG_DIR="${HOME}/Library/Logs/Claude-3p"
readonly PROFILE_NAME="CPA"
readonly CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/claude-desktop-cpa"
readonly MODELS_FILE="${CONFIG_DIR}/models.json"
readonly MODEL_SONNET="claude-sonnet-5-6"
readonly MODEL_OPUS="claude-opus-5-6"
readonly MODEL_HAIKU="claude-haiku-5-5"
readonly MODEL_FABLE="claude-fable-5-2"
readonly CLAUDE_CODE_DIR="${HOME}/.claude"
readonly CLAUDE_CODE_RELEASES_URL="https://downloads.claude.ai/claude-code-releases"

# Main non-Claude models. Alias names say which model they point to (astra, sol,
# terra, luna + version) and that they are for Claude Code; they cannot contain
# gpt/codex/deepseek, because Claude Desktop drops such names. Keep in sync with
# scripts/sync-cpa-main-models.py.
MAIN_MODEL_SPECS=(
  'opus-astra-6-3-claude-code=GPT 6.3 Astra=claude-opus-5-6'
  'opus-astra-6-2-claude-code=GPT 6.2 Astra=claude-opus-5-6'
  'sonnet-sol-6-2-claude-code=GPT 6.2 Sol=claude-sonnet-5'
  'sonnet-terra-6-1-claude-code=GPT 6.1 Terra=claude-sonnet-5'
  'haiku-luna-6-claude-code=GPT-6 Luna=claude-haiku-5-5'
  'sonnet-neon-4-claude-code=Gemini 4 Neon=claude-sonnet-5'
  'sonnet-carbon-4-claude-code=Gemini 4 Carbon=claude-sonnet-5'
  'haiku-helium-4-claude-code=Gemini 4 Helium=claude-haiku-5-5'
  'haiku-flash-4-1-claude-code=DeepSeek V4.1 Flash=claude-haiku-5-5'
)

# Old default aliases that were deleted from the CPA server. An installer that
# ran earlier may have saved them in models.json; every run removes them, so
# Claude Desktop does not list models that now answer 401.
LEGACY_ALIASES=(
  'opus-6-2-astra-cpa'
  'sonnet-6-2-sol-cpa'
  'haiku-6-luna-cpa'
  'sonnet-4-argon-cpa'
  'opus-hydrogen-4-claude-code'
)

BASE_URL="${DEFAULT_BASE_URL}"
KEY=""
DMG_URL=""
DO_INSTALL=1
DO_UPDATE=1
DO_CONFIGURE=1
DO_RESTART=1
CODE_ONLY=0
WITH_EXTENSIONS=1
KEEP_TELEMETRY=0
DO_CLAUDE_CODE=1
CLAUDE_CODE_OK=0
FABLE_OK=0
GOOGLE_PICKER=""          # lines id=label=1|0 for write_claude_code_config
GOOGLE_ADDED_LABELS=""
GOOGLE_SKIPPED_LABELS=""
MAIN_ADDED_LABELS=""
MAIN_SKIPPED_LABELS=""
MAIN_PROBED_OK=""
# Claude models the key can use (1 until a probe shows a definite refusal).
SONNET_OK=1
OPUS_OK=1
HAIKU_OK=1
WITH_MAIN_MODELS=1
FORCE=0
ASSUME_YES=0
ASK_KEY=0
CHECK=0
DRY_RUN=0
LIST_MODELS=0
ADD_MODELS=()
REMOVE_MODELS=()
SYNC_MODELS=0
# 1: after a configure run, keep the model list up to date with a LaunchAgent.
AUTO_SYNC=1
readonly AUTO_SYNC_LABEL="pro.2brain.claude-cpa-model-sync"
readonly AUTO_SYNC_PLIST="${HOME}/Library/LaunchAgents/${AUTO_SYNC_LABEL}.plist"
readonly AUTO_SYNC_DIR="${CONFIG_DIR}/sync"
readonly AUTO_SYNC_RUNNER="${AUTO_SYNC_DIR}/install.sh"
readonly AUTO_SYNC_LOG="${CONFIG_DIR}/sync.log"
readonly RELEASE_BASE_URL="https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download"

TMP_DIR=""
MOUNT_DIR=""
TMP_FILES=()

cleanup() {
  set +e
  if [[ -n "${MOUNT_DIR:-}" ]]; then
    hdiutil detach "${MOUNT_DIR}" >/dev/null 2>&1 || true
  fi
  if [[ ${#TMP_FILES[@]} -gt 0 ]]; then
    for f in "${TMP_FILES[@]}"; do
      [[ -n "${f:-}" ]] && rm -f "${f}" 2>/dev/null || true
    done
  fi
  if [[ -n "${TMP_DIR:-}" ]]; then
    rm -rf "${TMP_DIR}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

log()  { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "Не найдена команда: $1"
}

new_tmp_file() {
  local f
  f="$(mktemp "${TMPDIR:-/tmp}/claude-cpa.XXXXXX")"
  TMP_FILES+=("$f")
  printf '%s\n' "$f"
}

# True when a controlling terminal can actually be opened. `curl ... | bash`
# leaves stdin as a pipe, but /dev/tty is still usable for prompts and sudo.
have_tty() {
  [[ -t 0 ]] && return 0
  { : </dev/tty; } 2>/dev/null
}

read_secret() {
  local prompt="$1" var="$2"
  if [[ -t 0 ]]; then
    printf '%s' "$prompt" >&2
    IFS= read -r -s "${var?}"
    printf '\n' >&2
    return 0
  fi
  if have_tty; then
    printf '%s' "$prompt" > /dev/tty
    IFS= read -r -s "${var?}" < /dev/tty
    printf '\n' > /dev/tty
    return 0
  fi
  return 1
}

# Extra models are persisted outside the 3P profile, because the profile is
# rewritten on every run. Only model IDs and labels are stored here; keys
# never reach this file.
update_models_file() {
  local mode="$1"
  shift
  [[ $# -gt 0 ]] || return 0
  mkdir -p "$CONFIG_DIR" || die "Не удалось создать $CONFIG_DIR"
  chmod 700 "$CONFIG_DIR" 2>/dev/null || true
  python3 - "$MODELS_FILE" "$mode" "$@" <<'PY'
import json, os, re, sys

path, mode, specs = sys.argv[1], sys.argv[2], sys.argv[3:]
try:
    data = json.load(open(path, encoding="utf-8"))
except Exception:
    data = []
if not isinstance(data, list):
    data = []
data = [x for x in data if isinstance(x, dict) and isinstance(x.get("name"), str)]

TIERS = ("fable", "mythos", "opus", "haiku", "sonnet")
ALLOWED = (
    "name", "labelOverride", "supports1m", "prefer1m",
    "anthropicFamilyTier", "isFamilyDefault", "behavesAs", "maxEffort",
)
# Claude Desktop drops inferenceModels entries whose names contain another
# vendor's name, even when behavesAs is set. Keep the same rule here instead
# of writing a model the app will silently ignore.
NON_ANTHROPIC = re.compile(
    r"ark-code|astron|command-r|deepseek|doubao|gemini|gemma|glm|gpt|grok|"
    r"hermes|hy3|kimi|lfm|\bling\b|llama|longcat|mimo|minimax|mistral|"
    r"mixtral|moonshot|nemotron|openai|phi-|qianfan|qwen|tc-code|\bunic\b|"
    r"yi-|stepfun|step-3|seed-|bytedance|hunyuan|granite|amazon\.nova|nova-|"
    r"devstral|ministral|ernie|codex|arcee|trinity|abab|phi\d|\bk2\.|\bm2\.|"
    r"jamba|arctic|solar|mercury|zamba|kat-coder|\bds-|dpsk/",
    re.I,
)

def tier_for(name):
    low = name.lower()
    for tier in TIERS:
        if tier in low:
            return tier
    return "sonnet"

def clean(entry):
    return {k: entry[k] for k in ALLOWED if k in entry}

if mode == "add":
    index = {x.get("name"): i for i, x in enumerate(data)}
    for spec in specs:
        parts = spec.split("=", 2)
        name = parts[0].strip()
        label = parts[1].strip() if len(parts) > 1 else ""
        behaves = parts[2].strip() if len(parts) > 2 else ""
        if not name:
            raise SystemExit("пустой ID модели")
        bad = NON_ANTHROPIC.search(name)
        if bad:
            raise SystemExit(
                "Claude Desktop отбросит «%s»: в имени есть «%s». "
                "Опубликуйте модель в CPA под alias с «claude-» или названием "
                "семейства (sonnet, haiku) в имени, например sonnet-sol-6-2-claude-code, "
                "и добавьте этот alias." % (name, bad.group(0))
            )
        entry = {
            "name": name,
            "supports1m": False,
            "labelOverride": label or name,
            "anthropicFamilyTier": tier_for(behaves or name),
        }
        if behaves:
            # Lets Claude Desktop apply Claude's limits and effort levels to
            # an alias it cannot identify, such as a DeepSeek gateway ID.
            entry["behavesAs"] = behaves
        if name in index:
            data[index[name]] = entry
        else:
            index[name] = len(data)
            data.append(entry)
        print("добавлена модель:", name)
else:
    removing = {s.strip() for s in specs if s.strip()}
    before = len(data)
    data = [x for x in data if x.get("name") not in removing]
    print("удалено моделей:", before - len(data))

data = [clean(x) for x in data]
os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

# Drops the legacy aliases from models.json (quiet when there is nothing to drop).
prune_legacy_models() {
  [[ -f "$MODELS_FILE" ]] || return 0
  local out
  out="$(update_models_file remove "${LEGACY_ALIASES[@]}")" || return 0
  if [[ "$out" != *"удалено моделей: 0"* ]]; then
    log "Убрал устаревшие alias, которых больше нет на сервере CPA."
  fi
}

# Comma-separated names of models added through --add-model, for logs.
models_summary() {
  python3 - "$MODELS_FILE" <<'PY' 2>/dev/null || true
import json, sys
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit(0)
names = [x.get("name") for x in data if isinstance(x, dict) and x.get("name")]
print(", ".join(names))
PY
}

# Prints the lowercase host of a URL (no scheme, port, path or credentials).
url_host() {
  local u="${1#*://}"
  u="${u%%/*}"
  u="${u##*@}"
  u="${u%%:*}"
  printf '%s\n' "$u" | tr '[:upper:]' '[:lower:]'
}

usage() {
  cat <<'EOF'
claude-desktop-cpa — установка/обновление Claude Desktop и настройка CPA.

Использование:
  claude-desktop-cpa [опции]

Опции:
  --check              Только проверить состояние, ничего не менять.
  --dry-run            Показать план действий, ничего не менять.
  --configure-only     Не устанавливать/не обновлять приложение.
  --no-update          Не обновлять приложение.
  --no-restart         Записать конфиг, но не запускать Claude.
  --code-only          Только вкладка Code: скрыть Chat, Cowork и Artifacts
                       (desktopHome=off). По умолчанию включён режим standard.
  --with-chat          Устарело и ничего не делает: Chat входит в режим standard.
  --no-extensions      Не разрешать расширения Claude Desktop (.dxt, .mcpb).
                       По умолчанию они разрешены, как в настройках автора.
                       Расширение запускает код, поэтому ставьте только доверенные.
  --with-extensions    Устарело: расширения и так включены по умолчанию.
  --keep-telemetry     Не блокировать телеметрию Claude Desktop и Claude Code.
  --no-claude-code     Не устанавливать CLI Claude Code (claude) и не трогать
                       ~/.claude/settings.json.
  --with-main-models   Добавить основные модели CPA (включено по умолчанию).
  --claude-only        Только базовые модели Claude, без GPT, Gemini и DeepSeek.
  --list-models        Показать модели Claude, доступные ключу CPA.
  --add-model SPEC     Добавить модель в список Claude. SPEC: ID,
                       ID=Подпись или ID=Подпись=Claude-модель.
                       Можно повторять. Пример:
                       --add-model 'claude-opus-4-8=Opus 4.8'
  --remove-model ID    Убрать модель, добавленную через --add-model.
  --key KEY            CPA API-ключ. Ключ, набранный в команде, остаётся
                       в истории терминала; безопаснее ввести его по запросу.
  --base-url URL       Адрес CPA (по умолчанию https://cpa.2brain.pro).
  --dmg-url URL        Свой URL DMG или ZIP для установки/обновления.
                       Приложение всё равно должно быть подписано Anthropic
                       и заверено Apple.
  --sync-models        Один раз сверить список моделей Claude Desktop с тем, что
                       открыто ключу CPA: добавить новые и убрать отозванные alias.
                       Ничего не пишет, пока Claude запущен или менять нечего.
  --no-auto-sync       Не включать и выключить автоматическую сверку списка
                       моделей (по умолчанию установщик включает её: раз в час и
                       при входе в систему, см. «Автообновление списка моделей»).
  --force              Записать конфиг даже если проверка Claude не прошла.
  --yes                Не задавать вопросов (если ключ уже найден).
  --ask-key            Не искать сохранённый ключ, а спросить новый
                       (например, после замены или отзыва ключа).
  --help               Эта справка.

Запуск с опциями без скачивания репозитория:
  curl -fsSL <адрес install.sh> | bash -s -- --check

Ключ ищется в таком порядке:
  1. --key
  2. CPA_API_KEY
  3. текущий профиль Claude-3p, если он смотрит на тот же адрес CPA
  4. ~/.claude/settings.json (ANTHROPIC_AUTH_TOKEN / ANTHROPIC_API_KEY),
     только если ANTHROPIC_BASE_URL указывает на тот же адрес CPA
  5. ~/.codex/config.toml, только из раздела провайдера, у которого
     base_url указывает на тот же адрес CPA
  6. ввод по запросу
Ключи для других сервисов (например, прямые ключи Anthropic или OpenAI)
не используются и никуда не отправляются.

Что настраивается:
  - ~/Library/Application Support/Claude-3p/configLibrary/<uuid>.json
  - ~/Library/Application Support/Claude-3p/configLibrary/_meta.json
  - ~/Library/Application Support/Claude-3p/claude_desktop_config.json
  - CLI Claude Code (~/.local/bin/claude, для терминала и Orca; пропускается с
    --configure-only и --no-claude-code)
  - ~/.claude/settings.json (Claude Code и агент Claude в Orca; перед правкой
    делается копия settings.json.bak-cpa-*, ваши прочие настройки сохраняются)

Настройки профиля Claude Desktop (кроме моделей):
  - desktopHome=standard (Chat, анализ файлов, Cowork), с --code-only: off;
  - модель по умолчанию — первая в списке (Sonnet 5.6), новые сессии всегда
    начинаются с неё; уровень effort по умолчанию — high;
  - Artifacts с Design, Slides и design systems, Project coordinator;
  - блокировка телеметрии и необязательных сервисов Anthropic;
  - автообновления Claude остаются включёнными.

Claude Code (~/.claude/settings.json):
  - адрес CPA, ключ и модели по умолчанию записываются всегда;
  - остальное (модель sonnet, effort по моделям, запасные модели, строка
    состояния) ставится, только если у вас этого ещё не задано;
  - ключ других сервисов (ANTHROPIC_API_KEY) из этого файла не используется
    и не отправляется в CPA.

Список моделей:
  - по умолчанию: claude-sonnet-5-6, claude-opus-5-6, claude-haiku-5-5 и
    claude-fable-5-2 (если ключ его открывает);
  - --add-model добавляет модель в inferenceModels и сохраняет выбор в
    ~/.config/claude-desktop-cpa/models.json, поэтому повторный запуск
    установщика его не потеряет;
  - для моделей не от Anthropic нужен alias с «claude-» или названием
    семейства (sonnet, haiku) в имени, опубликованный в CPA; третий
    элемент задает Claude-модель, чьи лимиты и уровни effort использовать:
    ID=Подпись=claude-sonnet-5;
  - tier (sonnet/opus/haiku/fable/mythos) определяется по ID модели;
  - после изменения списка Claude нужно перезапустить.

Автообновление списка моделей:
  - после настройки установщик включает LaunchAgent
    ~/Library/LaunchAgents/pro.2brain.claude-cpa-model-sync.plist: раз в час и при
    входе в систему он запускает свою копию установщика с --sync-models;
  - копия лежит в ~/.config/claude-desktop-cpa/sync/install.sh (скачана из выпуска
    и сверена с SHA256SUMS), журнал: ~/.config/claude-desktop-cpa/sync.log;
  - он берёт адрес и ключ из профиля Claude Desktop, спрашивает у CPA список
    моделей (ключ уходит только на адрес из этого же профиля) и правит только список
    моделей: добавляет новые alias вида opus-…-claude-code, sonnet-…-claude-code,
    haiku-…-claude-code и убирает отозванные;
  - пока Claude запущен, он ничего не пишет и повторит попытку позже; новые
    модели видны после перезапуска Claude;
  - выключить: --no-auto-sync (удалит LaunchAgent и копию).

Основные модели CPA:
  - по умолчанию добавляются GPT 6.3 Astra, GPT 6.2 Astra, GPT 6.2 Sol,
    GPT 6.1 Terra и GPT-6 Luna (alias вида opus-astra-6-3-claude-code);
  - alias для них создаются один раз на сервере скриптом
    scripts/sync-cpa-main-models.py (нужен management key);
  - обычному пользователю management key не нужен: установщик только
    проверяет доступ и записывает alias в профиль Claude;
  - --claude-only оставляет только три базовые модели Claude.

Источник установки:
  - официальный Homebrew cask claude (ZIP), актуальная версия из
    https://formulae.brew.sh/api/cask/claude.json;
  - страница claude.com/download сейчас отдаёт Claude Science и не используется;
  - если установленная версия новее публичного cask, скрипт не откатывает
    приложение: обновление выполняет сам Claude Desktop.

Важно:
  - Основной режим — вкладка Code: она работает через CPA. Chat и Cowork
    включены профилем standard; если Chat просит войти в claude.ai, работайте
    во вкладке Code или запустите установку с --code-only.
  - Первый запуск Code скачивает runtime Claude Code; это не авторизация.
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --check) CHECK=1; DO_INSTALL=0; DO_UPDATE=0; DO_CONFIGURE=0; DO_RESTART=0 ;;
      --dry-run) DRY_RUN=1; DO_INSTALL=0; DO_UPDATE=0; DO_CONFIGURE=0 ;;
      --configure-only) DO_INSTALL=0; DO_UPDATE=0 ;;
      --no-update) DO_UPDATE=0 ;;
      --no-restart) DO_RESTART=0 ;;
      --with-chat) : ;; # устарело: Chat входит в режим standard и включён по умолчанию
      --code-only) CODE_ONLY=1 ;;
      --with-extensions) WITH_EXTENSIONS=1 ;;
      --no-extensions) WITH_EXTENSIONS=0 ;;
      --keep-telemetry) KEEP_TELEMETRY=1 ;;
      --no-claude-code) DO_CLAUDE_CODE=0 ;;
      --with-main-models) WITH_MAIN_MODELS=1 ;;
      --claude-only) WITH_MAIN_MODELS=0 ;;
      --list-models) LIST_MODELS=1; DO_INSTALL=0; DO_UPDATE=0; DO_CONFIGURE=0; DO_RESTART=0 ;;
      --add-model) shift; [[ $# -gt 0 ]] || die "--add-model требует значение"; ADD_MODELS+=("$1") ;;
      --add-model=*) ADD_MODELS+=("${1#*=}") ;;
      --remove-model) shift; [[ $# -gt 0 ]] || die "--remove-model требует значение"; REMOVE_MODELS+=("$1") ;;
      --remove-model=*) REMOVE_MODELS+=("${1#*=}") ;;
      --sync-models) SYNC_MODELS=1; DO_INSTALL=0; DO_UPDATE=0; DO_CONFIGURE=0; DO_RESTART=0; DO_CLAUDE_CODE=0; ASSUME_YES=1 ;;
      --auto-sync) AUTO_SYNC=1 ;;
      --no-auto-sync) AUTO_SYNC=0 ;;
      --force) FORCE=1 ;;
      --yes) ASSUME_YES=1 ;;
      --ask-key) ASK_KEY=1 ;;
      --key) shift; [[ $# -gt 0 ]] || die "--key требует значение"; KEY="$1" ;;
      --key=*) KEY="${1#*=}" ;;
      --base-url) shift; [[ $# -gt 0 ]] || die "--base-url требует значение"; BASE_URL="$1" ;;
      --base-url=*) BASE_URL="${1#*=}" ;;
      --dmg-url) shift; [[ $# -gt 0 ]] || die "--dmg-url требует значение"; DMG_URL="$1" ;;
      --dmg-url=*) DMG_URL="${1#*=}" ;;
      -h|--help) usage; exit 0 ;;
      *) die "Неизвестная опция: $1 (см. --help)" ;;
    esac
    shift
  done
  BASE_URL="${BASE_URL%/}"
  [[ "$BASE_URL" == https://* || "$BASE_URL" == http://* ]] || die "Некорректный --base-url: $BASE_URL"
}

require_env() {
  [[ "$(uname -s)" == "Darwin" ]] || die "Скрипт предназначен только для macOS."
  need python3
  need curl
  need osascript
  need defaults
  need pgrep
  need pkill
  need shasum
  need mktemp
  need hdiutil
  need codesign
  [[ -n "${HOME:-}" ]] || die "HOME не задан."
}

app_installed() { [[ -d "$APP_PATH" && -f "$APP_PATH/Contents/Info.plist" ]]; }

app_version() {
  defaults read "$APP_PATH/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || true
}

app_bundle_id() {
  defaults read "$APP_PATH/Contents/Info.plist" CFBundleIdentifier 2>/dev/null || true
}

app_running() { pgrep -x "$APP_NAME" >/dev/null 2>&1; }

quit_app() {
  app_running || return 0
  log "Закрываю Claude..."
  osascript -e 'tell application "Claude" to quit' >/dev/null 2>&1 || true
  local i
  for i in $(seq 1 30); do
    app_running || return 0
    sleep 0.5
  done
  warn "Claude не закрылся штатно, отправляю TERM."
  pkill -TERM -x "$APP_NAME" >/dev/null 2>&1 || true
  for i in $(seq 1 20); do
    app_running || return 0
    sleep 0.5
  done
  die "Не удалось закрыть Claude. Закрой его вручную и повтори."
}

version_gt() {
  python3 - "$1" "$2" <<'PY'
import re, sys
def parts(v):
    return [int(x) for x in re.findall(r"\d+", v or "")]
a, b = parts(sys.argv[1]), parts(sys.argv[2])
n = max(len(a), len(b))
a += [0] * (n - len(a))
b += [0] * (n - len(b))
sys.exit(0 if a > b else 1)
PY
}

ARTIFACT_URL=""
ARTIFACT_VERSION=""
ARTIFACT_SHA256=""

# The public claude.com/download page currently serves Claude Science
# (Claude-Science-*.dmg), not Claude Desktop. The official Homebrew cask API
# points at the Claude Desktop zip and is the source used here.
load_artifact_info() {
  ARTIFACT_URL=""
  ARTIFACT_VERSION=""
  ARTIFACT_SHA256=""

  if [[ -n "$DMG_URL" ]]; then
    ARTIFACT_URL="$DMG_URL"
    return 0
  fi

  local json info
  json="$(curl -fsSL --max-time 20 https://formulae.brew.sh/api/cask/claude.json 2>/dev/null || true)"
  if [[ -z "$json" ]]; then
    warn "Не удалось получить метаданные официального cask claude."
    return 1
  fi

  info="$(printf '%s' "$json" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print((d.get("version") or "").split(",")[0])
print(d.get("url") or "")
print(d.get("sha256") or "")
' 2>/dev/null || true)"

  ARTIFACT_VERSION="$(printf '%s\n' "$info" | sed -n '1p')"
  ARTIFACT_URL="$(printf '%s\n' "$info" | sed -n '2p')"
  ARTIFACT_SHA256="$(printf '%s\n' "$info" | sed -n '3p')"

  if [[ -z "$ARTIFACT_URL" ]]; then
    warn "В метаданных cask claude нет URL."
    return 1
  fi
  return 0
}

run_root() {
  if [[ "${USE_SUDO:-0}" -eq 1 ]]; then
    have_tty || die "Для изменения /Applications нужен пароль администратора, но терминал недоступен. Запусти скрипт в приложении «Терминал»."
    # stdin comes from /dev/tty so nothing can eat the script when it is
    # piped through `curl ... | bash`; sudo asks for the password on the tty.
    # shellcheck disable=SC2024 # the redirect is sudo's stdin on purpose
    sudo "$@" </dev/tty
  else
    "$@"
  fi
}

# Succeeds only for a Claude.app signed by Anthropic and notarized by Apple.
verify_app_trust() {
  local app="$1" team assess
  if ! codesign --verify --deep --strict "$app" >/dev/null 2>&1; then
    warn "Подпись приложения повреждена или отсутствует."
    return 1
  fi
  team="$(codesign -dv --verbose=2 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -1)"
  if [[ "$team" != "$APP_TEAM_ID" ]]; then
    warn "Приложение подписано не Anthropic (Team ID: ${team:-нет}, ожидается $APP_TEAM_ID)."
    return 1
  fi
  assess="$(spctl --assess --type execute -vv "$app" 2>&1 || true)"
  if ! grep -q 'source=Notarized Developer ID' <<<"$assess"; then
    warn "Apple не подтвердила проверку (нотаризацию) приложения."
    return 1
  fi
  return 0
}

install_app_from_src() {
  local src="$1" installed="$2"
  local newver newid cur
  newver="$(defaults read "$src/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || true)"
  newid="$(defaults read "$src/Contents/Info.plist" CFBundleIdentifier 2>/dev/null || true)"

  [[ "$newid" == "$APP_BUNDLE_ID" ]] || {
    warn "В артефакте не Claude Desktop (bundle id: ${newid:-unknown})."
    return 1
  }

  if [[ "$installed" -eq 1 ]]; then
    cur="$(app_version)"
    if [[ -z "$newver" ]]; then
      warn "Не удалось определить версию в артефакте; обновление пропущено, чтобы не откатиться."
      return 0
    fi
    if ! version_gt "$newver" "$cur"; then
      log "Установлено $cur, в артефакте $newver — обновление не требуется."
      return 0
    fi
    log "Обновляю Claude Desktop: $cur -> $newver"
  else
    log "Устанавливаю Claude Desktop ${newver:-unknown}."
  fi

  # Check the downloaded app before touching the installed one.
  verify_app_trust "$src" || { warn "Скачанное приложение не прошло проверку подлинности; установка отменена."; return 1; }

  USE_SUDO=0
  [[ -w /Applications ]] || USE_SUDO=1
  if [[ "$USE_SUDO" -eq 1 ]]; then
    have_tty || die "Для установки в /Applications нужен пароль администратора, но терминал недоступен."
    log "Для установки в /Applications нужен пароль администратора Mac."
    log "При вводе пароля символы не отображаются — это нормально."
    # shellcheck disable=SC2024 # the redirect is sudo's stdin on purpose
    sudo -v </dev/tty || { warn "Пароль администратора не принят."; return 1; }
  fi

  quit_app

  local ts old
  ts="$(date +%Y%m%d-%H%M%S)"
  old="${APP_PATH}.old.${ts}"

  if [[ -d "$APP_PATH" ]]; then
    run_root mv "$APP_PATH" "$old" || { warn "Не удалось отодвинуть старую копию."; return 1; }
  fi

  if ! run_root ditto "$src" "$APP_PATH"; then
    warn "ditto не смог установить приложение; восстанавливаю старую копию."
    if [[ -d "$old" ]]; then run_root rm -rf "$APP_PATH" 2>/dev/null || true; run_root mv "$old" "$APP_PATH" 2>/dev/null || true; fi
    return 1
  fi

  if ! verify_app_trust "$APP_PATH"; then
    warn "Установленная копия не прошла проверку подлинности; откатываю."
    run_root rm -rf "$APP_PATH" 2>/dev/null || true
    if [[ -d "$old" ]]; then run_root mv "$old" "$APP_PATH" 2>/dev/null || true; fi
    return 1
  fi

  # Signed by Anthropic and notarized (checked above): skip the first-launch
  # quarantine prompt.
  run_root xattr -dr com.apple.quarantine "$APP_PATH" >/dev/null 2>&1 || true

  if [[ -d "$old" ]]; then
    run_root rm -rf "$old" >/dev/null 2>&1 || true
  fi
  log "Claude Desktop установлен: $(app_version)."
  return 0
}

install_from_artifact() {
  local artifact="$1" installed="$2"
  local clean="${ARTIFACT_URL%%\?*}"
  local src=""

  case "$clean" in
    *.zip)
      local dir="$TMP_DIR/extract"
      mkdir -p "$dir"
      if ! ditto -x -k "$artifact" "$dir" >/dev/null 2>&1; then
        warn "Не удалось распаковать ZIP."
        return 1
      fi
      src="$(find "$dir" -type d -name "Claude.app" 2>/dev/null | head -1 || true)"
      ;;
    *.dmg)
      local mnt="$TMP_DIR/mnt"
      mkdir -p "$mnt"
      MOUNT_DIR="$mnt"
      hdiutil attach -nobrowse -readonly -mountpoint "$mnt" "$artifact" >/dev/null 2>&1 \
        || { warn "Не удалось смонтировать DMG."; return 1; }
      src="$(find "$mnt" -maxdepth 1 -type d -name '*.app' 2>/dev/null | head -1 || true)"
      if [[ -z "$src" ]]; then
        src="$(find "$mnt" -type d -name "Claude.app" 2>/dev/null | head -1 || true)"
      fi
      ;;
    *)
      warn "Неподдерживаемый формат артефакта: $ARTIFACT_URL"
      return 1
      ;;
  esac

  [[ -n "$src" ]] || { warn "В артефакте не найден Claude.app."; return 1; }
  install_app_from_src "$src" "$installed"
}

# Succeeds only for a standalone Mach-O binary signed by Anthropic.
verify_claude_code_binary() {
  local bin="$1" team
  if ! codesign --verify --strict "$bin" >/dev/null 2>&1; then
    warn "Подпись Claude Code CLI повреждена или отсутствует."
    return 1
  fi
  team="$(codesign -dv --verbose=2 "$bin" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -1)"
  if [[ "$team" != "$APP_TEAM_ID" ]]; then
    warn "Claude Code CLI подписан не Anthropic (Team ID: ${team:-нет}, ожидается $APP_TEAM_ID)."
    return 1
  fi
  return 0
}

# Prints "<version>\t<path>" for an installed Claude Code CLI binary, or fails.
find_claude_code_cli() {
  local cand ver out
  local -a candidates=("$HOME/.local/bin/claude" "/opt/homebrew/bin/claude" "/usr/local/bin/claude")
  if command -v claude >/dev/null 2>&1; then
    candidates+=("$(command -v claude)")
  fi
  for cand in "${candidates[@]}"; do
    [[ -n "$cand" && -x "$cand" ]] || continue
    out="$("$cand" --version 2>/dev/null || true)"
    ver="$(printf '%s\n' "$out" | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?' | head -1 || true)"
    if [[ -n "$ver" ]]; then
      printf '%s\t%s\n' "$ver" "$cand"
      return 0
    fi
  done
  return 1
}

# Installs or updates the official Claude Code CLI (`claude`, used in terminal
# and by Orca). Never fails the whole run: on any error it warns and carries on.
install_or_update_claude_code_cli() {
  if [[ "$DO_CLAUDE_CODE" -eq 0 ]] || { [[ "$DO_INSTALL" -eq 0 && "$DO_UPDATE" -eq 0 ]]; }; then
    return 0
  fi

  local found="" cur="" cur_path=""
  if found="$(find_claude_code_cli)"; then
    cur="${found%%$'\t'*}"
    cur_path="${found#*$'\t'}"
  fi

  if [[ -n "$cur" && "$DO_UPDATE" -eq 0 ]]; then
    log "Claude Code CLI $cur установлен ($cur_path); обновление отключено."
    export PATH="$HOME/.local/bin:$PATH"
    return 0
  fi

  local latest
  latest="$(curl -fsSL --connect-timeout 15 --max-time 20 "$CLAUDE_CODE_RELEASES_URL/latest" 2>/dev/null | tr -d '[:space:]' || true)"
  if [[ ! "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?$ ]]; then
    if [[ -n "$cur" ]]; then
      warn "Не удалось проверить обновление Claude Code CLI; оставляю установленную версию $cur."
      export PATH="$HOME/.local/bin:$PATH"
    else
      warn "Не удалось получить версию Claude Code CLI; пропускаю установку команды claude (в Orca её можно поставить кнопкой Install)."
    fi
    return 0
  fi

  if [[ -n "$cur" ]] && ! version_gt "$latest" "$cur"; then
    log "Claude Code CLI $cur установлен — обновление не требуется."
    export PATH="$HOME/.local/bin:$PATH"
    return 0
  fi

  local arch platform
  case "$(uname -m)" in
    arm64|aarch64) arch="arm64" ;;
    x86_64|amd64)
      if [[ "$(sysctl -n sysctl.proc_translated 2>/dev/null || true)" == "1" ]]; then
        arch="arm64"
      else
        arch="x64"
      fi
      ;;
    *)
      warn "Неподдерживаемая архитектура для Claude Code CLI: $(uname -m)."
      return 0
      ;;
  esac
  platform="darwin-${arch}"

  local manifest info checksum size
  manifest="$(curl -fsSL --connect-timeout 15 --max-time 30 "$CLAUDE_CODE_RELEASES_URL/$latest/manifest.json" 2>/dev/null || true)"
  info="$(printf '%s' "$manifest" | python3 -c '
import json, sys
p = sys.argv[1]
try:
    d = json.load(sys.stdin).get("platforms", {}).get(p) or {}
    print((d.get("checksum") or "").lower())
    print(d.get("size") or "")
except Exception:
    pass
' "$platform" 2>/dev/null || true)"
  checksum="$(printf '%s\n' "$info" | sed -n '1p')"
  size="$(printf '%s\n' "$info" | sed -n '2p')"
  if [[ ! "$checksum" =~ ^[0-9a-f]{64}$ ]]; then
    warn "В манифесте Claude Code CLI $latest нет контрольной суммы для $platform; установка CLI пропущена."
    return 0
  fi

  if [[ -n "$cur" ]]; then
    log "Обновляю Claude Code CLI: $cur -> $latest..."
  else
    log "Устанавливаю Claude Code CLI $latest..."
  fi

  local cli_tmp bin verified=0 actual zst_manifest zst_checksum
  cli_tmp="$(mktemp -d "${TMPDIR:-/tmp}/claude-code-cli.XXXXXX")"
  bin="$cli_tmp/claude-$latest-$platform"

  if command -v zstd >/dev/null 2>&1 && [[ "$size" =~ ^[1-9][0-9]*$ ]]; then
    zst_manifest="$(curl -fsSL --connect-timeout 15 --max-time 20 "$CLAUDE_CODE_RELEASES_URL/$latest/manifest.zst.json" 2>/dev/null || true)"
    zst_checksum="$(printf '%s' "$zst_manifest" | python3 -c '
import json, sys
try:
    print((json.load(sys.stdin).get("platforms", {}).get(sys.argv[1], {}).get("checksum") or "").lower())
except Exception:
    pass
' "$platform" 2>/dev/null || true)"
    if [[ "$zst_checksum" =~ ^[0-9a-f]{64}$ ]]; then
      if curl -fL --retry 2 --connect-timeout 20 --max-time 600 -sS -o "$bin.zst" "$CLAUDE_CODE_RELEASES_URL/$latest/$platform/claude.zst" 2>/dev/null; then
        actual="$(shasum -a 256 "$bin.zst" | awk '{print $1}')"
        if [[ "$actual" == "$zst_checksum" ]]; then
          zstd -d -q -c "$bin.zst" 2>/dev/null | head -c "$size" > "$bin" || true
          actual="$(shasum -a 256 "$bin" 2>/dev/null | awk '{print $1}' || true)"
          [[ "$actual" == "$checksum" ]] && verified=1
        fi
      fi
      rm -f "$bin.zst"
    fi
  fi

  if [[ "$verified" -eq 0 ]]; then
    if ! curl -fL --retry 2 --connect-timeout 20 --max-time 900 -sS -o "$bin" "$CLAUDE_CODE_RELEASES_URL/$latest/$platform/claude"; then
      warn "Не удалось скачать Claude Code CLI $latest."
      rm -rf "$cli_tmp"
      return 0
    fi
    actual="$(shasum -a 256 "$bin" | awk '{print $1}')"
    if [[ "$actual" != "$checksum" ]]; then
      warn "SHA256 Claude Code CLI не совпал; установка CLI отменена."
      rm -rf "$cli_tmp"
      return 0
    fi
  fi

  chmod 700 "$bin"
  if ! verify_claude_code_binary "$bin"; then
    warn "Скачанный Claude Code CLI не прошёл проверку подписи Anthropic; установка CLI отменена."
    rm -rf "$cli_tmp"
    return 0
  fi

  local install_out="" install_rc=0
  install_out="$(cd "$cli_tmp" && "$bin" install latest 2>&1)" || install_rc=$?
  rm -rf "$cli_tmp"
  if [[ "$install_rc" -ne 0 ]]; then
    warn "Установщик Claude Code CLI завершился с кодом $install_rc${install_out:+: $install_out}"
    return 0
  fi

  export PATH="$HOME/.local/bin:$PATH"
  if found="$(find_claude_code_cli)"; then
    log "Claude Code CLI установлен: ${found%%$'\t'*} (${found#*$'\t'})."
  else
    log "Claude Code CLI $latest установлен."
  fi
  return 0
}

install_or_update_app() {
  if [[ "$DO_INSTALL" -eq 0 && "$DO_UPDATE" -eq 0 ]]; then
    return 0
  fi

  local installed=0
  app_installed && installed=1

  if [[ "$installed" -eq 1 && "$DO_UPDATE" -eq 0 ]]; then
    log "Claude Desktop $(app_version) установлен; обновление отключено."
    return 0
  fi

  if ! load_artifact_info; then
    if [[ "$installed" -eq 1 ]]; then
      warn "Не удалось проверить обновление; продолжаю с установленной версией."
      return 0
    fi
    die "Не удалось получить информацию об установщике. Укажи --dmg-url (DMG или ZIP)."
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$installed" -eq 1 ]]; then
      if [[ -n "$ARTIFACT_VERSION" ]] && version_gt "$ARTIFACT_VERSION" "$(app_version)"; then
        log "DRY-RUN: обновил бы $(app_version) -> $ARTIFACT_VERSION из $ARTIFACT_URL."
      else
        log "DRY-RUN: установлено $(app_version); официальный cask ${ARTIFACT_VERSION:-unknown} не новее — обновление не требуется."
      fi
    else
      log "DRY-RUN: установил бы Claude Desktop ${ARTIFACT_VERSION:-unknown} из $ARTIFACT_URL."
    fi
    return 0
  fi

  if [[ "$installed" -eq 1 ]]; then
    local cur
    cur="$(app_version)"
    if [[ -n "$ARTIFACT_VERSION" ]] && ! version_gt "$ARTIFACT_VERSION" "$cur"; then
      log "Установлено $cur, официальный cask $ARTIFACT_VERSION — обновление не требуется."
      return 0
    fi
    log "Обновляю Claude Desktop: $cur -> ${ARTIFACT_VERSION:-из артефакта}"
  else
    log "Устанавливаю Claude Desktop ${ARTIFACT_VERSION:-из артефакта}."
  fi

  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-cpa-artifact.XXXXXX")"
  local clean="${ARTIFACT_URL%%\?*}"
  local ext="bin"
  case "$clean" in *.zip) ext="zip" ;; *.dmg) ext="dmg" ;; esac
  local artifact="$TMP_DIR/Claude.${ext}"

  log "Скачиваю Claude Desktop: $ARTIFACT_URL"
  if ! curl -fL --retry 3 --connect-timeout 20 --max-time 1800 -o "$artifact" "$ARTIFACT_URL"; then
    warn "Не удалось скачать артефакт: $ARTIFACT_URL"
    rm -rf "$TMP_DIR"; TMP_DIR=""
    [[ "$installed" -eq 1 ]] || die "Приложение не установлено, а установщик скачать не удалось."
    return 0
  fi

  if [[ -n "$ARTIFACT_SHA256" ]]; then
    local actual
    actual="$(shasum -a 256 "$artifact" | awk '{print $1}')"
    if [[ "$actual" != "$ARTIFACT_SHA256" ]]; then
      warn "SHA256 артефакта не совпал; установка отменена."
      rm -rf "$TMP_DIR"; TMP_DIR=""
      [[ "$installed" -eq 1 ]] || die "Проверка SHA256 не прошла."
      return 0
    fi
  fi

  if install_from_artifact "$artifact" "$installed"; then
    :
  else
    [[ "$installed" -eq 1 ]] || die "Не удалось установить Claude Desktop."
    warn "Обновление не применилось; продолжаю с установленной версией."
  fi

  if [[ -n "${MOUNT_DIR:-}" ]]; then
    hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || true
    MOUNT_DIR=""
  fi
  rm -rf "$TMP_DIR"; TMP_DIR=""
}

# All key_from_* helpers print a key only when its settings already point at
# the CPA host ($1). Keys for other services are never returned, so they are
# never sent to CPA for validation.

# Prints the current CPA key from the applied Claude-3p profile, if present.
key_from_profile() {
  python3 - "$SUPPORT_DIR" "$1" <<'PY' 2>/dev/null || true
import json, os, sys
from urllib.parse import urlsplit
base, want = sys.argv[1], sys.argv[2].lower()
meta_path = os.path.join(base, "configLibrary", "_meta.json")
try:
    meta = json.load(open(meta_path))
except Exception:
    sys.exit(0)
applied = meta.get("appliedId")
if not applied:
    sys.exit(0)
path = os.path.join(base, "configLibrary", applied + ".json")
try:
    p = json.load(open(path))
except Exception:
    sys.exit(0)
if (urlsplit(p.get("inferenceGatewayBaseUrl") or "").hostname or "").lower() != want:
    sys.exit(0)
key = p.get("inferenceGatewayApiKey")
# After the first launch Claude Desktop imports the gateway key into the
# macOS Keychain and replaces the profile value with an opaque keychain
# reference (long token). Only short/direct keys can be validated against CPA.
if isinstance(key, str) and key.strip() and len(key.strip()) <= 100:
    print(key.strip())
PY
}

key_from_claude_settings() {
  python3 - "$HOME/.claude/settings.json" "$1" <<'PY' 2>/dev/null || true
import json, sys
from urllib.parse import urlsplit
want = sys.argv[2].lower()
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
env = d.get("env") or {}
if not isinstance(env, dict):
    sys.exit(0)
if (urlsplit(env.get("ANTHROPIC_BASE_URL") or "").hostname or "").lower() != want:
    sys.exit(0)
for k in ("ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY"):
    v = env.get(k)
    if isinstance(v, str) and v.strip():
        print(v.strip())
        sys.exit(0)
PY
}

key_from_codex() {
  python3 - "$HOME/.codex/config.toml" "$1" <<'PY' 2>/dev/null || true
# Minimal line-based reader (system python3 may be older than 3.11, so
# tomllib is not guaranteed). A key is taken only from a provider whose
# base_url points at the CPA host; [model_providers.X.http_headers]
# sub-tables belong to provider X.
import re, sys
from urllib.parse import urlsplit
want = sys.argv[2].lower()
try:
    lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
except Exception:
    sys.exit(0)
groups = {}
group = ""
key_res = [
    re.compile(r'^\s*experimental_bearer_token\s*=\s*"([^"]+)"'),
    re.compile(r'"?X-Api-Key"?\s*=\s*"([^"]+)"', re.I),
    re.compile(r'^\s*api_key\s*=\s*"([^"]+)"'),
]
for line in lines:
    m = re.match(r'^\s*\[+\s*([^\]]+?)\s*\]+\s*$', line)
    if m:
        parts = [x.strip().strip('"') for x in m.group(1).split(".")]
        group = ".".join(parts[:2]) if parts[0] == "model_providers" else ".".join(parts)
        continue
    g = groups.setdefault(group, {"base": None, "keys": []})
    b = re.match(r'^\s*base_url\s*=\s*"([^"]+)"', line)
    if b:
        g["base"] = b.group(1)
        continue
    for r in key_res:
        k = r.search(line)
        if k:
            g["keys"].append(k.group(1).strip())
            break
for g in groups.values():
    if g["base"] and (urlsplit(g["base"]).hostname or "").lower() == want and g["keys"]:
        print(g["keys"][0])
        sys.exit(0)
PY
}

key_fingerprint() {
  printf '%s' "$1" | shasum -a 256 | awk '{print substr($1,1,8)}'
}

# Removes what a paste can add around a key: terminal escape sequences, other
# control characters and surrounding whitespace. The inside of the key is kept.
clean_key() {
  local v
  v="$(printf '%s' "${1:-}" \
    | LC_ALL=C sed -e $'s/\033\\[[0-9;]*[A-Za-z~]//g' \
    | LC_ALL=C tr -d '\000-\010\013-\037\177')"
  # Trim the whole value, not line by line, so a leading blank line goes too.
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  printf '%s' "$v"
}

# Says what was actually received, without showing the key. A typo, a lost
# character or an invisible or lookalike character shows up when the length and
# fingerprint are compared with the issued key.
describe_key() {
  local k="${1:-}" bytes
  bytes="$(printf '%s' "$k" | wc -c | tr -d ' ')"
  warn "Введено символов: ${bytes}, отпечаток: $(key_fingerprint "$k"). Сверьте с выданным ключом."
  if printf '%s' "$k" | LC_ALL=C grep -q '[^ -~]'; then
    warn "В ключе есть невидимые знаки или символы не из латиницы (например, русская «с» вместо латинской c). Скопируйте ключ ещё раз."
  elif [[ "$k" == *[[:space:]]* ]]; then
    warn "В середине ключа есть пробел. Скопируйте ключ целиком, без переносов."
  fi
}

validate_key() {
  local key="$1" hdr body code
  hdr="$(new_tmp_file)"
  body="$(new_tmp_file)"
  printf 'x-api-key: %s\n' "$key" > "$hdr"

  code="$(curl -sS --max-time 25 -o "$body" -w '%{http_code}' -H @"$hdr" "$BASE_URL/v1/models" 2>/dev/null || echo 000)"
  if [[ "$code" != "200" ]]; then
    warn "CPA /v1/models вернул HTTP $code — ключ не принят."
    case "$code" in 400|401|403) describe_key "$key" ;; esac
    return 1
  fi

  local model_info
  model_info="$(python3 - "$body" "$MODEL_SONNET" "$MODEL_OPUS" "$MODEL_HAIKU" <<'PY' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
ids = {m.get("id") for m in (d.get("data") or []) if isinstance(m, dict)}
targets = sys.argv[2:5]
print("models=%d; %s" % (len(ids), "; ".join("%s=%s" % (t, "yes" if t in ids else "no") for t in targets)))
PY
)"
  [[ -n "$model_info" ]] && log "  $model_info"

  # Ping a model the key really holds. CPA answers 401 both for a wrong key and for a
  # model that was not granted, so pinging Haiku would call a valid key without Haiku wrong.
  local ping_model
  ping_model="$(python3 - "$body" "$MODEL_HAIKU" "$MODEL_SONNET" "$MODEL_OPUS" <<'PY' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
ids = [m.get("id") for m in (d.get("data") or []) if isinstance(m, dict) and m.get("id")]
for name in sys.argv[2:5]:
    if name in ids:
        print(name)
        sys.exit(0)
for name in ids:
    if name.endswith("-claude-code"):
        print(name)
        sys.exit(0)
if ids:
    print(ids[0])
PY
)"
  if [[ -z "$ping_model" ]]; then
    warn "Ключ принят, но ни одной модели ему не выдано. Попросите администратора CPA выдать модели."
    return 1
  fi

  local req
  req="$(new_tmp_file)"
  cat > "$req" <<JSON
{"model":"$ping_model","max_tokens":8,"messages":[{"role":"user","content":"ping"}]}
JSON
  code="$(curl -sS --max-time 40 -o "$body" -w '%{http_code}' \
    -X POST "$BASE_URL/v1/messages" \
    -H @"$hdr" \
    -H 'anthropic-version: 2023-06-01' \
    -H 'content-type: application/json' \
    --data-binary @"$req" 2>/dev/null || echo 000)"

  if [[ "$code" == "200" ]]; then
    if python3 - "$body" <<'PY' >/dev/null 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("type") == "message" else 1)
PY
    then
      log "  Проверочный запрос к модели $ping_model: OK"
      return 0
    fi
    warn "Ответ /v1/messages не похож на Anthropic message."
    return 1
  fi

  if [[ "$code" == "429" || "$code" =~ ^5 ]]; then
    warn "Claude-модель вернула HTTP $code (временная ошибка/лимит); конфиг можно записать, но проверь позже."
    return 0
  fi

  warn "Ключ принят для /v1/models, но Claude-модель вернула HTTP $code."
  warn "Проверь, что native Claude добавлен этому ключу в CPA."
  return 1
}

# Asks for a key on the terminal (up to 3 attempts); dies when none works.
# One cheap request to see whether the current CPA key can use an alias.
# Modes: (none) 429 and 5xx count as access; "strict" a server error (5xx) is not
# access; "denied" only a definite refusal (401/403/404) says no, so a network
# blip or a server error never removes a model.
probe_model() {
  local model="$1" strict="${2:-}" hdr body req code
  hdr="$(new_tmp_file)"
  body="$(new_tmp_file)"
  req="$(new_tmp_file)"
  printf 'x-api-key: %s\n' "$KEY" > "$hdr"
  printf '{"model":"%s","max_tokens":16,"messages":[{"role":"user","content":"ping"}]}\n' "$model" > "$req"
  code="$(curl -sS --max-time 45 -o "$body" -w '%{http_code}' \
    -X POST "$BASE_URL/v1/messages" \
    -H @"$hdr" \
    -H 'anthropic-version: 2023-06-01' \
    -H 'content-type: application/json' \
    --data-binary @"$req" 2>/dev/null || echo 000)"
  if [[ "$strict" == denied ]]; then
    case "$code" in
      401|403|404) return 1 ;;
      *) return 0 ;;
    esac
  fi
  case "$code" in
    200)
      python3 - "$body" <<'PY' >/dev/null 2>&1
import json, sys
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    sys.exit(1)
sys.exit(0 if data.get("type") == "message" else 1)
PY
      ;;
    429) return 0 ;;
    5*) [[ "$strict" == strict ]] && return 1 || return 0 ;;
    *) return 1 ;;
  esac
}

# Keeps only the Claude models the key can use, so the picker never offers one
# that fails with an error. If every probe is refused, the key itself is the
# problem: keep the full list and let the normal key checks report it.
resolve_claude_models() {
  SONNET_OK=1 OPUS_OK=1 HAIKU_OK=1
  probe_model "$MODEL_SONNET" denied || SONNET_OK=0
  probe_model "$MODEL_OPUS" denied || OPUS_OK=0
  probe_model "$MODEL_HAIKU" denied || HAIKU_OK=0
  if [[ "$SONNET_OK$OPUS_OK$HAIKU_OK" == "000" ]]; then
    warn "Ключ не открыл ни одну базовую модель Claude; список моделей не меняю."
    SONNET_OK=1 OPUS_OK=1 HAIKU_OK=1
    return 0
  fi
  [[ "$SONNET_OK" -eq 1 ]] || warn "Модель $MODEL_SONNET этому ключу недоступна — в список не добавляю."
  [[ "$OPUS_OK" -eq 1 ]] || warn "Модель $MODEL_OPUS этому ключу недоступна — в список не добавляю."
  [[ "$HAIKU_OK" -eq 1 ]] || warn "Модель $MODEL_HAIKU этому ключу недоступна — в список не добавляю."
  return 0
}

# The model behind a main-model alias (what the key may hold under its own name).
main_model_source() {
  case "$1" in
    opus-astra-6-3-claude-code) echo "gpt-6.3-astra" ;;
    opus-astra-6-2-claude-code) echo "gpt-6.2-astra" ;;
    sonnet-sol-6-2-claude-code) echo "gpt-6.2-sol" ;;
    sonnet-terra-6-1-claude-code) echo "gpt-6.1-terra" ;;
    haiku-luna-6-claude-code) echo "gpt-6-luna" ;;
    sonnet-neon-4-claude-code) echo "gemini-4-neon" ;;
    sonnet-carbon-4-claude-code) echo "gemini-4-carbon" ;;
    haiku-helium-4-claude-code) echo "gemini-4-helium" ;;
    haiku-flash-4-1-claude-code) echo "opencode-go/deepseek-v4.1-flash" ;;
  esac
}

# Model IDs the key can list (one per line); empty when the request fails.
key_model_ids() {
  local hdr body
  hdr="$(new_tmp_file)"
  body="$(new_tmp_file)"
  printf 'x-api-key: %s\n' "$KEY" > "$hdr"
  curl -sS --max-time 30 -o "$body" -H @"$hdr" "$BASE_URL/v1/models" >/dev/null 2>&1 || return 0
  python3 - "$body" <<'PY' 2>/dev/null || true
import json, sys
try:
    for m in json.load(open(sys.argv[1], encoding="utf-8")).get("data", []):
        if isinstance(m, dict) and m.get("id"):
            print(m["id"])
except Exception:
    pass
PY
}

# Explains why GPT models are missing: Claude Desktop drops names with "gpt" in
# them, so the key needs the alias, not the plain model name.
explain_skipped_main_models() {
  local ids alias src seen=0
  ids="$(key_model_ids)"
  warn "Не все основные модели (GPT, Gemini, DeepSeek) добавлены: у ключа нет доступа к их alias."
  for alias in "$@"; do
    src="$(main_model_source "$alias")"
    if [[ -n "$src" ]] && printf '%s\n' "$ids" | grep -qx "$src"; then
      warn "  $alias: у ключа есть $src, но Claude Desktop такие имена не принимает."
      seen=1
    fi
  done
  warn "Попросите администратора CPA выдать ключу alias (scripts/sync-cpa-main-models.py)"
  warn "и запустите установку ещё раз. Claude-модели при этом уже работают."
  [[ "$seen" -eq 1 ]] || true
}

# Add only the main models that the configured CPA key can actually use.
apply_main_models() {
  local -a good=()
  local -a skipped=()
  local spec alias
  log "Проверяю основные модели CPA..."
  local label
  MAIN_ADDED_LABELS=""
  MAIN_SKIPPED_LABELS=""
  MAIN_PROBED_OK=""
  for spec in "${MAIN_MODEL_SPECS[@]}"; do
    alias="${spec%%=*}"
    label="${spec#*=}"
    label="${label%%=*}"
    if probe_model "$alias"; then
      good+=("$spec")
      MAIN_PROBED_OK="${MAIN_PROBED_OK} ${alias} "
      MAIN_ADDED_LABELS="${MAIN_ADDED_LABELS:+$MAIN_ADDED_LABELS, }$label"
      log "  $alias: OK"
    else
      skipped+=("$alias")
      MAIN_SKIPPED_LABELS="${MAIN_SKIPPED_LABELS:+$MAIN_SKIPPED_LABELS, }$label"
    fi
  done
  if [[ ${#good[@]} -eq 0 ]]; then
    warn "Основные модели CPA недоступны этому ключу; добавляю только Claude."
    explain_skipped_main_models "${skipped[@]}"
    warn "Если нужны только Claude-модели, используй --claude-only."
    return 0
  fi
  if [[ ${#skipped[@]} -gt 0 ]]; then
    warn "Пропущены модели без доступа: ${skipped[*]}"
    explain_skipped_main_models "${skipped[@]}"
  fi
  update_models_file add "${good[@]}"
}

# Checks which main non-Claude aliases (GPT, Gemini, DeepSeek in MAIN_MODEL_SPECS)
# the key can use; write_claude_code_config adds those to the Claude Code / Orca
# model picker (modelPicker) and removes the ones the key lost.
resolve_google_models() {
  local spec id label ok
  GOOGLE_PICKER="" GOOGLE_ADDED_LABELS="" GOOGLE_SKIPPED_LABELS=""
  log "Проверяю основные модели CPA для Claude Code..."
  for spec in "${MAIN_MODEL_SPECS[@]}"; do
    id="${spec%%=*}"
    label="${spec#*=}"
    label="${label%%=*}"
    if [[ "$MAIN_PROBED_OK" == *" ${id} "* ]] || probe_model "$id" denied; then
      ok=1
      GOOGLE_ADDED_LABELS="${GOOGLE_ADDED_LABELS:+$GOOGLE_ADDED_LABELS, }$label"
      log "  $id: OK"
    else
      ok=0
      GOOGLE_SKIPPED_LABELS="${GOOGLE_SKIPPED_LABELS:+$GOOGLE_SKIPPED_LABELS, }$label"
    fi
    GOOGLE_PICKER="${GOOGLE_PICKER}${id}=${label}=${ok}"$'\n'
  done
}

prompt_key() {
  have_tty || die "Нет терминала для ввода ключа. Передай --key или CPA_API_KEY."
  local _
  for _ in 1 2 3; do
    read_secret 'CPA API key: ' KEY || die "Нет терминала для ввода ключа. Передай --key или CPA_API_KEY."
    KEY="$(clean_key "$KEY")"
    [[ -n "$KEY" ]] || continue
    if validate_key "$KEY"; then
      KEY_SOURCE="interactive"
      log "Использую CPA-ключ (fingerprint $(key_fingerprint "$KEY"))."
      return 0
    fi
    warn "Ключ не прошёл проверку. Попробуй ещё раз."
  done
  die "Не удалось получить рабочий CPA-ключ."
}

resolve_key() {
  local -a keys=()
  local -a sources=()
  local k src

  add_candidate() {
    local v="$1" s="$2" i
    [[ -n "$v" ]] || return 0
    for i in "${!keys[@]}"; do
      [[ "${keys[$i]}" == "$v" ]] && return 0
    done
    keys+=("$v")
    sources+=("$s")
  }

  # An explicitly supplied key is authoritative: never silently fall back to
  # another key when the user passed one and it was rejected.
  if [[ -n "$KEY" ]]; then
    log "Проверяю ключ из --key..."
    if validate_key "$KEY"; then
      KEY_SOURCE="--key"
      log "Использую CPA-ключ из --key (fingerprint $(key_fingerprint "$KEY"))."
      return 0
    fi
    if [[ "$CHECK" -eq 1 || "$DRY_RUN" -eq 1 ]]; then
      warn "Ключ из --key не прошёл проверку."
      return 1
    fi
    [[ "$FORCE" -eq 1 ]] || die "Ключ из --key не прошёл проверку."
    KEY_SOURCE="--key"
    warn "Записываю конфиг с ключом из --key несмотря на ошибку проверки (--force)."
    return 0
  fi
  if [[ -n "${CPA_API_KEY:-}" ]]; then
    log "Проверяю ключ из CPA_API_KEY..."
    if validate_key "$CPA_API_KEY"; then
      KEY="$CPA_API_KEY"
      KEY_SOURCE="CPA_API_KEY"
      log "Использую CPA-ключ из CPA_API_KEY (fingerprint $(key_fingerprint "$KEY"))."
      return 0
    fi
    if [[ "$CHECK" -eq 1 || "$DRY_RUN" -eq 1 ]]; then
      warn "Ключ из CPA_API_KEY не прошёл проверку."
      return 1
    fi
    [[ "$FORCE" -eq 1 ]] || die "Ключ из CPA_API_KEY не прошёл проверку."
    KEY="$CPA_API_KEY"
    KEY_SOURCE="CPA_API_KEY"
    warn "Записываю конфиг с ключом из CPA_API_KEY несмотря на ошибку проверки (--force)."
    return 0
  fi

  # --ask-key: the user wants to enter a new key (the stored one may be
  # revoked or replaced), so saved keys are not even looked at.
  if [[ "$ASK_KEY" -eq 1 && "$CHECK" -eq 0 && "$DRY_RUN" -eq 0 ]]; then
    [[ "$ASSUME_YES" -eq 1 ]] && die "--ask-key требует ввода ключа, а --yes запрещает вопросы."
    log "Введите новый CPA-ключ."
    prompt_key
    return 0
  fi

  local host
  host="$(url_host "$BASE_URL")"
  k="$(key_from_profile "$host")";         [[ -n "$k" ]] && add_candidate "$k" "Claude-3p profile"
  k="$(key_from_claude_settings "$host")"; [[ -n "$k" ]] && add_candidate "$k" "Claude CLI settings"
  k="$(key_from_codex "$host")";           [[ -n "$k" ]] && add_candidate "$k" "Codex config"

  if [[ ${#keys[@]} -eq 0 ]]; then
    if [[ "$CHECK" -eq 1 || "$DRY_RUN" -eq 1 ]]; then
      warn "CPA-ключ не найден."
      return 1
    fi
    [[ "$ASSUME_YES" -eq 1 ]] && die "CPA-ключ не найден, а --yes запрещает вопросы. Передай --key или CPA_API_KEY."
    have_tty || die "CPA-ключ не найден. Передай --key или CPA_API_KEY."
    prompt_key
    return 0
  fi

  local i
  for i in "${!keys[@]}"; do
    k="${keys[$i]}"
    src="${sources[$i]}"
    if [[ "$CHECK" -eq 1 || "$DRY_RUN" -eq 1 ]]; then
      log "Проверяю ключ из $src (fingerprint $(key_fingerprint "$k"))..."
    else
      log "Проверяю ключ из $src..."
    fi
    if validate_key "$k"; then
      KEY="$k"
      KEY_SOURCE="$src"
      log "Использую CPA-ключ из $src (fingerprint $(key_fingerprint "$KEY"))."
      return 0
    fi
  done

  if [[ "$CHECK" -eq 1 || "$DRY_RUN" -eq 1 ]]; then
    warn "Ни один найденный ключ не прошёл проверку."
    return 1
  fi

  # A stored key that no longer works was most likely revoked or replaced:
  # ask for the new one instead of failing.
  if [[ "$ASSUME_YES" -eq 0 ]] && have_tty; then
    warn "Сохранённый CPA-ключ не подошёл (возможно, его заменили или отозвали)."
    prompt_key
    return 0
  fi
  [[ "$FORCE" -eq 1 ]] || die "Ни один CPA-ключ не прошёл проверку. Передай новый ключ через CPA_API_KEY или запусти в Терминале с --ask-key."
  KEY="${keys[0]}"
  KEY_SOURCE="${sources[0]}"
  warn "Записываю конфиг с ключом из $KEY_SOURCE несмотря на ошибку проверки (--force)."
}

list_models() {
  resolve_key || die "Не удалось получить рабочий CPA-ключ."
  local hdr body code
  hdr="$(new_tmp_file)"
  body="$(new_tmp_file)"
  printf 'x-api-key: %s\n' "$KEY" > "$hdr"
  code="$(curl -sS --max-time 30 -o "$body" -w '%{http_code}' -H @"$hdr" "$BASE_URL/v1/models" 2>/dev/null || echo 000)"
  [[ "$code" == "200" ]] || die "CPA /v1/models вернул HTTP $code"
  python3 - "$body" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    raise SystemExit("не удалось разобрать ответ /v1/models")
ids = sorted({m.get("id") for m in (data.get("data") or []) if isinstance(m, dict) and m.get("id")})
claude = [i for i in ids if i.lower().startswith("claude")]
other = [i for i in ids if i not in claude]
print("Модели Claude, доступные ключу CPA:")
for i in claude:
    print("  " + i)
print()
print("Прочие модели: %d. Через CPA они возможны, но в Claude Desktop" % len(other))
print("не тестировались: приложение отправляет Anthropic-формат запросов.")
print()
print("Пример: claude-desktop-cpa --add-model 'claude-opus-4-8=Opus 4.8' --configure-only")
PY
}

inspect_config() {
  python3 - "$SUPPORT_DIR" "$BASE_URL" <<'PY'
import hashlib, json, os, sys
base, want_base = sys.argv[1], sys.argv[2].rstrip("/")
meta_path = os.path.join(base, "configLibrary", "_meta.json")
desktop_path = os.path.join(base, "claude_desktop_config.json")
print("support_dir:", base)
try:
    meta = json.load(open(meta_path))
except Exception:
    meta = {}
print("applied_id:", meta.get("appliedId") or "(none)")
profile_path = None
applied = meta.get("appliedId")
if applied:
    profile_path = os.path.join(base, "configLibrary", applied + ".json")
profile = {}
if profile_path:
    try:
        profile = json.load(open(profile_path))
    except Exception:
        profile = {}
print("profile_path:", profile_path or "(none)")
print("provider:", profile.get("inferenceProvider") or "(none)")
print("base_url:", profile.get("inferenceGatewayBaseUrl") or "(none)")
print("base_matches:", "yes" if (profile.get("inferenceGatewayBaseUrl") or "").rstrip("/") == want_base else "no")
key = profile.get("inferenceGatewayApiKey")
key_kind = "none"
if isinstance(key, str) and key:
    key_kind = "direct" if len(key) <= 100 else "keychain"
print("key_present:", "yes" if isinstance(key, str) and key else "no")
print("key_kind:", key_kind)
print("key_len:", len(key) if isinstance(key, str) else 0)
if isinstance(key, str) and key and key_kind == "direct":
    print("key_fingerprint:", hashlib.sha256(key.encode()).hexdigest()[:8])
models = profile.get("inferenceModels") or []
names = [m.get("name") for m in models if isinstance(m, dict) and m.get("name")]
print("models:", ", ".join(names) if names else "(none)")
print("auth_scheme:", profile.get("inferenceGatewayAuthScheme") or "(none)")
print("desktop_home:", profile.get("desktopHome") or "(none)")
print("default_effort:", profile.get("defaultModelEffort") or "(none)")
if "chatTabEnabled" in profile:
    print("deprecated_key: chatTabEnabled (запустите установку ещё раз, чтобы заменить его на desktopHome)")
try:
    desktop = json.load(open(desktop_path))
except Exception:
    desktop = {}
print("deploymentMode:", desktop.get("deploymentMode") or "(none)")
prefs = desktop.get("preferences") or {}
print("sidebarMode:", prefs.get("sidebarMode") or "(none)")
PY
}

write_config() {
  local keyfile
  keyfile="$(new_tmp_file)"
  printf '%s' "$KEY" > "$keyfile"

  python3 - "$SUPPORT_DIR" "$BASE_URL" "$CODE_ONLY" "$PROFILE_NAME" "$keyfile" "$MODELS_FILE" \
    "$FABLE_OK" "$WITH_EXTENSIONS" "$KEEP_TELEMETRY" "$SONNET_OK" "$OPUS_OK" "$HAIKU_OK" \
    "$(app_version)" <<'PY'
import datetime, json, os, re, shutil, sys, uuid

support, base, code_only_s, profile_name, keyfile, models_file = sys.argv[1:7]
fable_ok, with_extensions, keep_telemetry = (a == "1" for a in sys.argv[7:10])
sonnet_ok, opus_ok, haiku_ok = (a == "1" for a in sys.argv[10:13])
app_version = sys.argv[13] if len(sys.argv) > 13 else ""


def app_has(minimum):
    """True when the installed app is at least this version, or the version is unknown.
    An older app prints "not a recognized configuration key" for newer keys."""
    found = re.match(r"\d+(\.\d+){0,3}", app_version.strip())
    if not found:
        return True
    have = [int(x) for x in found.group(0).split(".")]
    need = [int(x) for x in minimum.split(".")]
    return have >= need
base = base.rstrip("/")
code_only = code_only_s == "1"
key = open(keyfile, encoding="utf-8").read().strip()
if not key:
    raise SystemExit("empty key")

config_lib = os.path.join(support, "configLibrary")
os.makedirs(config_lib, mode=0o700, exist_ok=True)
os.chmod(support, 0o700)
os.chmod(config_lib, 0o700)

ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
backup_root = os.path.join(support, ".cpa-backups")
backup_dir = os.path.join(backup_root, ts)
n = 1
while os.path.exists(backup_dir):
    backup_dir = os.path.join(backup_root, ts + "-" + str(n))
    n += 1
os.makedirs(backup_root, mode=0o700, exist_ok=True)
os.chmod(backup_root, 0o700)
os.makedirs(backup_dir, mode=0o700)
os.chmod(backup_dir, 0o700)
for name in ("_meta.json",):
    p = os.path.join(config_lib, name)
    if os.path.exists(p):
        shutil.copy2(p, os.path.join(backup_dir, name))
dpath = os.path.join(support, "claude_desktop_config.json")
if os.path.exists(dpath):
    shutil.copy2(dpath, os.path.join(backup_dir, "claude_desktop_config.json"))

meta_path = os.path.join(config_lib, "_meta.json")
try:
    meta = json.load(open(meta_path, encoding="utf-8"))
except Exception:
    meta = {}
entries = meta.get("entries")
if not isinstance(entries, list):
    entries = []

def profile_path(uid):
    return os.path.join(config_lib, uid + ".json")

# Reuse an existing profile named CPA, else one already pointing at this base.
chosen = None
for e in entries:
    if isinstance(e, dict) and e.get("name") == profile_name and e.get("id"):
        chosen = e
        break
if chosen is None:
    for e in entries:
        if not isinstance(e, dict) or not e.get("id"):
            continue
        try:
            p = json.load(open(profile_path(e["id"]), encoding="utf-8"))
        except Exception:
            continue
        if (p.get("inferenceGatewayBaseUrl") or "").rstrip("/") == base:
            chosen = e
            if not e.get("name"):
                e["name"] = profile_name
            break
if chosen is None:
    chosen = {"id": str(uuid.uuid4()), "name": profile_name}
    entries.append(chosen)

uid = chosen["id"]
ppath = profile_path(uid)
if os.path.exists(ppath):
    shutil.copy2(ppath, os.path.join(backup_dir, uid + ".json"))
try:
    profile = json.load(open(ppath, encoding="utf-8"))
except Exception:
    profile = {}

# Only the Claude models the key can use; Sonnet stays first when it is there.
models = [
    m for m, ok in (
        ({"name": "claude-sonnet-5-6", "supports1m": False, "labelOverride": "Claude Sonnet 5.6", "anthropicFamilyTier": "sonnet"}, sonnet_ok),
        ({"name": "claude-opus-5-6", "supports1m": False, "labelOverride": "Claude Opus 5.6", "anthropicFamilyTier": "opus"}, opus_ok),
        ({"name": "claude-haiku-5-5", "supports1m": False, "labelOverride": "Claude Haiku 5.5", "anthropicFamilyTier": "haiku"}, haiku_ok),
    ) if ok
]
# Fable 5.2 is added only when the key can use it (checked before this runs).
if fable_ok:
    models.append({"name": "claude-fable-5-2", "supports1m": False, "labelOverride": "Claude Fable 5.2", "anthropicFamilyTier": "fable"})

# Extra models added through --add-model. Built-ins stay first, so Sonnet 5.6
# remains the default model; extras are appended in the order they were added.
try:
    extra_models = json.load(open(models_file, encoding="utf-8"))
except Exception:
    extra_models = []
if isinstance(extra_models, list):
    allowed = (
        "name", "labelOverride", "supports1m", "prefer1m",
        "anthropicFamilyTier", "isFamilyDefault", "behavesAs", "maxEffort",
    )
    seen = {m["name"] for m in models}
    for entry in extra_models:
        if not isinstance(entry, dict):
            continue
        name = entry.get("name")
        if not isinstance(name, str) or not name.strip() or name in seen:
            continue
        item = {k: entry[k] for k in allowed if k in entry}
        item["name"] = name
        item.setdefault("supports1m", False)
        if item.get("anthropicFamilyTier") not in ("sonnet", "opus", "haiku", "fable", "mythos"):
            low = name.lower()
            item["anthropicFamilyTier"] = next(
                (t for t in ("fable", "mythos", "opus", "haiku", "sonnet") if t in low),
                "sonnet",
            )
        models.append(item)
        seen.add(name)

profile.update({
    "coworkEgressAllowedHosts": ["*"],
    "inferenceProvider": "gateway",
    "inferenceGatewayBaseUrl": base,
    "inferenceGatewayApiKey": key,
    "inferenceGatewayAuthScheme": "x-api-key",
    "inferenceModels": models,
    "disableDeploymentModeChooser": True,
    "modelDiscoveryEnabled": True,
    "inferenceStreamIdleTimeoutSec": 1800,
    # Same as the author's profile: a static key, Claude Code in gateway mode,
    # and scanning of skills.
    "inferenceCredentialKind": "static",
    "inferenceGatewayManagedClaudeCode": True,
    "skillScanningEnabled": True,
    # The built-in browser pane and 1M context where a model has it.
    "builtinBrowserEnabled": True,
    "modelPrefer1mContext": True,
    # The first model in the list is the default; every new session starts on
    # it, with "high" effort.
    "defaultModelEffort": "high",
    "alwaysStartWithDefaultModel": True,
    "desktopHome": "off" if code_only else "standard",
})

# chatTabEnabled and its siblings are deprecated in favour of desktopHome and
# stop being accepted on 2026-12-17: remove them so the profile stays valid.
for old_key in ("chatTabEnabled", "coworkTabEnabled", "chatAdvancedFileAnalysisEnabled"):
    profile.pop(old_key, None)

if not code_only:
    profile.update({
        "artifactsEnabled": True,
        "artifactsDesignEnabled": True,
        "artifactsSlidesEnabled": True,
    })
    # Newer keys: an older app does not know them and warns "not a recognized
    # configuration key", so they are written only for an app that has them.
    for new_key, since in (("artifactsDesignSystemsEnabled", "19.9903.1"), ("projectCoordinatorEnabled", "18.57950.1")):
        if app_has(since):
            profile[new_key] = True
        else:
            profile.pop(new_key, None)  # left by an earlier run: remove it so the warning goes away
if with_extensions:
    profile["isDesktopExtensionEnabled"] = True
if not keep_telemetry:
    profile.update({
        "disableEssentialTelemetry": True,
        "disableNonessentialTelemetry": True,
        "disableNonessentialServices": True,
    })

meta["appliedId"] = uid
meta["entries"] = entries

def atomic_json(path, obj, mode=0o600):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)

atomic_json(ppath, profile)
atomic_json(meta_path, meta)

try:
    desktop = json.load(open(dpath, encoding="utf-8"))
except Exception:
    desktop = {}
desktop["deploymentMode"] = "3p"
prefs = desktop.get("preferences")
if not isinstance(prefs, dict):
    prefs = {}
# Keep the app's current Code UI choice ("code" or the newer "epitaxy");
# only seed a value when the app has none.
if prefs.get("sidebarMode") not in ("code", "epitaxy"):
    prefs["sidebarMode"] = "code"
desktop["preferences"] = prefs
atomic_json(dpath, desktop)

# Keep only the newest 5 config backups (they can contain old API keys).
backups = sorted(
    (os.path.join(backup_root, n) for n in os.listdir(backup_root) if os.path.isdir(os.path.join(backup_root, n))),
    reverse=True,
)
for old in backups[5:]:
    shutil.rmtree(old, ignore_errors=True)

print("profile:", ppath)
print("applied_id:", uid)
print("models:", ", ".join(m["name"] for m in models))
print("sidebarMode:", prefs.get("sidebarMode"))
print("desktopHome:", profile["desktopHome"])
print("backup:", backup_dir)
PY
}

# Claude Code in the terminal reads ~/.claude/settings.json. The CPA address,
# the key and the default models are always written; everything else is set only
# when the user has not chosen a value yet, so personal settings survive.
write_claude_code_config() {
  local keyfile have_jq=0
  keyfile="$(new_tmp_file)"
  printf '%s' "$KEY" > "$keyfile"
  command -v jq >/dev/null 2>&1 && have_jq=1

  python3 - "$CLAUDE_CODE_DIR" "$BASE_URL" "$keyfile" "$FABLE_OK" "$KEEP_TELEMETRY" "$have_jq" "$SONNET_OK" "$OPUS_OK" "$HAIKU_OK" "$GOOGLE_PICKER" <<'PY'
import datetime, json, os, shlex, shutil, sys

code_dir, base, keyfile, fable_ok_s, keep_tel_s, have_jq_s = sys.argv[1:7]
fable_ok, keep_telemetry, have_jq = fable_ok_s == "1", keep_tel_s == "1", have_jq_s == "1"
sonnet_ok, opus_ok, haiku_ok = (a == "1" for a in sys.argv[7:10])
google_specs = [l.split("=") for l in sys.argv[10].splitlines() if l.count("=") == 2]
base = base.rstrip("/")
key = open(keyfile, encoding="utf-8").read().strip()
if not key:
    raise SystemExit("empty key")

os.makedirs(code_dir, mode=0o700, exist_ok=True)
path = os.path.join(code_dir, "settings.json")
data = {}
if os.path.exists(path):
    # utf-8-sig: a file saved with a BOM is still valid; an empty file is {}.
    text = open(path, encoding="utf-8-sig").read()
    try:
        data = json.loads(text) if text.strip() else {}
    except ValueError:
        raise SystemExit("~/.claude/settings.json не читается как JSON; исправьте файл и запустите установку снова. Настройки Claude Code не изменены.")
    if not isinstance(data, dict):
        raise SystemExit("~/.claude/settings.json должен быть JSON-объектом. Настройки Claude Code не изменены.")
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup = path + ".bak-cpa-" + ts
    n = 1
    while os.path.exists(backup):
        backup = path + ".bak-cpa-" + ts + "-" + str(n)
        n += 1
    shutil.copy2(path, backup)
    os.chmod(backup, 0o600)
    # Backups can hold old keys: keep only the newest three.
    old = sorted(n for n in os.listdir(code_dir) if n.startswith("settings.json.bak-cpa-"))
    for n in old[:-3]:
        os.remove(os.path.join(code_dir, n))

env = data.get("env")
if not isinstance(env, dict):
    env = {}
notes = []
# A key for another service must never be sent to CPA.
other = env.get("ANTHROPIC_API_KEY")
if isinstance(other, str) and other and other != key:
    del env["ANTHROPIC_API_KEY"]
    notes.append("убран ANTHROPIC_API_KEY (ключ другого сервиса; он остался в копии settings.json.bak-cpa-*)")
if env.get("ANTHROPIC_MODEL"):
    notes.append("в env задан ANTHROPIC_MODEL: он главнее модели по умолчанию и закрепляет одну модель")

env.update({
    "ANTHROPIC_BASE_URL": base,
    "ANTHROPIC_AUTH_TOKEN": key,
    "ANTHROPIC_DEFAULT_OPUS_MODEL": "claude-opus-5-6",
    "ANTHROPIC_DEFAULT_SONNET_MODEL": "claude-sonnet-5-6",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL": "claude-haiku-5-5",
    "ANTHROPIC_SMALL_FAST_MODEL": "claude-haiku-5-5",
})
if fable_ok:
    env["ANTHROPIC_DEFAULT_FABLE_MODEL"] = "claude-fable-5-2"
else:
    # The installer owns this variable: drop it when the key has lost access.
    env.pop("ANTHROPIC_DEFAULT_FABLE_MODEL", None)
env.setdefault("API_TIMEOUT_MS", "600000")
if not keep_telemetry:
    env.setdefault("DISABLE_TELEMETRY", "1")
data["env"] = env

# Default model and fallbacks only name models the key can use.
data.setdefault("model", "sonnet" if sonnet_ok else ("opus" if opus_ok else "haiku"))
wanted_fallback = (["claude-opus-5-6"] if opus_ok else []) + (["claude-fable-5-2"] if fable_ok else [])
if wanted_fallback:
    data.setdefault("fallbackModel", wanted_fallback)
lost = {"claude-opus-5-6"} if not opus_ok else set()
if not fable_ok:
    lost.add("claude-fable-5-2")
if lost and isinstance(data.get("fallbackModel"), list) and any(m in lost for m in data["fallbackModel"]):
    data["fallbackModel"] = [m for m in data["fallbackModel"] if m not in lost]
    if not data["fallbackModel"]:
        del data["fallbackModel"]
for k in ("alwaysThinkingEnabled", "showThinkingSummaries", "skipWebFetchPreflight"):
    data.setdefault(k, True)

# The top-level effortLevel is ignored for the 5.x models; effort has to be set
# per model under modelSettings.
settings = data.get("modelSettings")
if not isinstance(settings, dict):
    settings = {}
for name, effort in (("claude-opus-5-6", "xhigh"), ("claude-sonnet-5-6", "high"), ("claude-fable-5-2", "xhigh")):
    if (name == "claude-fable-5-2" and not fable_ok) or (name == "claude-opus-5-6" and not opus_ok):
        # Remove only the entry the installer itself wrote (effort and nothing else).
        if settings.get(name) == {"effortLevel": effort}:
            del settings[name]
        continue
    entry = settings.get(name)
    if not isinstance(entry, dict):
        entry = {}
    entry.setdefault("effortLevel", effort)
    settings[name] = entry
data["modelSettings"] = settings

# Main CPA models (GPT, Gemini, DeepSeek): modelPicker (Claude Code 2.1.242+ and Orca).
# The user's own rows stay; legacy and revoked rows for our model ids are removed.
LEGACY_PICKER_IDS = {
    "opus-6-2-astra-cpa",
    "sonnet-6-2-sol-cpa",
    "haiku-6-luna-cpa",
    "sonnet-4-argon-cpa",
    "opus-hydrogen-4-claude-code",
}

def picker_desc(label):
    if label.startswith("GPT"):
        return "OpenAI через CPA"
    if label.startswith("Gemini"):
        return "Google через CPA"
    if label.startswith("DeepSeek"):
        return "DeepSeek через CPA"
    return "Через CPA"

picker = data.get("modelPicker")
if picker is not None and not (isinstance(picker, dict) and isinstance(picker.get("options", []), list)):
    notes.append("modelPicker в settings.json имеет другой вид: основные модели CPA не добавлены")
elif google_specs:
    picker = picker or {}
    drop = {mid for mid, _, _ in google_specs} | LEGACY_PICKER_IDS
    options = [o for o in picker.get("options", []) if not (isinstance(o, dict) and o.get("model") in drop)]
    options += [{"model": mid, "label": label, "description": picker_desc(label)} for mid, label, ok in google_specs if ok == "1"]
    if options:
        picker["options"] = options
        data["modelPicker"] = picker
    else:
        picker.pop("options", None)
        if picker:
            data["modelPicker"] = picker
        else:
            data.pop("modelPicker", None)

STATUSLINE = r'''#!/bin/bash
# Строка состояния Claude Code: модель, effort, заполнение контекста, лимит 5 часов.
j=$(cat)
model=$(echo "$j" | jq -r '.model.display_name // .model.id // "?"')
effort=$(echo "$j" | jq -r '.effort.level // empty')
ctx=$(echo "$j" | jq -r '.context_window.used_percentage // empty')
five=$(echo "$j" | jq -r '.rate_limits.five_hour.used_percentage // empty')
out="[$model"
[ -n "$effort" ] && out="$out · $effort"
out="$out]"
[ -n "$ctx" ] && out="$out ctx $(printf '%.0f' "$ctx")%"
[ -n "$five" ] && out="$out · 5ч $(printf '%.0f' "$five")%"
echo "$out"
'''
if "statusLine" not in data:
    if have_jq:
        script = os.path.join(code_dir, "statusline.sh")
        with open(script, "w", encoding="utf-8") as f:
            f.write(STATUSLINE)
        os.chmod(script, 0o755)
        data["statusLine"] = {"type": "command", "command": shlex.quote(script)}
    else:
        notes.append("строка состояния пропущена: не найдена команда jq")

def atomic_json(p, obj, mode=0o600):
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, p)

atomic_json(path, data)
print("claude_code_settings:", path)
fb = data.get("fallbackModel") or "—"
print("model:", data["model"], "| fallback:", ", ".join(fb) if isinstance(fb, list) else fb)
for n in notes:
    print("заметка:", n)
PY
}

start_app() {
  log "Запускаю Claude..."
  open -a "$APP_NAME"
  local i
  for i in $(seq 1 40); do
    app_running && break
    sleep 0.5
  done
  app_running || die "Claude не запустился."
  log "Claude запущен. Жду инициализацию 3P..."
  local logf="$LOG_DIR/main.log"
  for i in $(seq 1 45); do
    if [[ -f "$logf" ]] && tail -200 "$logf" 2>/dev/null | grep -q "provider: 'gateway'"; then
      log "3P gateway активен."
      return 0
    fi
    sleep 1
  done
  warn "Claude запущен, но строка 'provider: gateway' пока не появилась. Первый запуск может скачивать runtime; проверь вкладку Code."
}

check_mode() {
  local check_ok=1
  log "== Claude Desktop =="
  if app_installed; then
    log "path: $APP_PATH"
    log "version: $(app_version)"
    log "bundle: $(app_bundle_id)"
    log "running: $(app_running && echo yes || echo no)"
    if verify_app_trust "$APP_PATH" 2>/dev/null; then
      log "signature: Anthropic ($APP_TEAM_ID), notarized"
    else
      warn "Приложение не прошло проверку подлинности (подпись Anthropic / нотаризация Apple)."
      check_ok=0
    fi
  else
    warn "Claude Desktop не установлен."
  fi
  if load_artifact_info; then
    log "official cask: ${ARTIFACT_VERSION:-unknown} ($ARTIFACT_URL)"
    if app_installed; then
      if [[ -n "$ARTIFACT_VERSION" ]] && version_gt "$ARTIFACT_VERSION" "$(app_version)"; then
        log "update available via cask: $(app_version) -> $ARTIFACT_VERSION"
      else
        log "installed is current or newer; Claude's own updater handles updates"
      fi
    fi
  else
    warn "Could not load official cask metadata."
  fi
  app_installed || check_ok=0

  log
  log "== CPA / 3P config =="
  local cfg
  cfg="$(inspect_config)"
  log "$cfg"
  if ! printf '%s\n' "$cfg" | grep -q "provider: gateway"; then check_ok=0; fi
  if ! printf '%s\n' "$cfg" | grep -q "base_matches: yes"; then check_ok=0; fi
  if ! printf '%s\n' "$cfg" | grep -q "models: .*$MODEL_SONNET"; then check_ok=0; fi
  if printf '%s\n' "$cfg" | grep -q "^deprecated_key:"; then
    warn "В профиле остался устаревший ключ chatTabEnabled: запустите установку ещё раз."
    check_ok=0
  fi
  log
  log "== Автообновление списка моделей =="
  if [[ -f "$AUTO_SYNC_PLIST" && -x "$AUTO_SYNC_RUNNER" ]]; then
    log "auto_sync: on ($AUTO_SYNC_LABEL)"
  else
    log "auto_sync: off (включится при следующей настройке; выключить насовсем: --no-auto-sync)"
  fi
  log

  log "== Claude Code (~/.claude/settings.json) =="
  local cli_found=""
  if cli_found="$(find_claude_code_cli)"; then
    log "cli: ${cli_found%%$'\t'*} (${cli_found#*$'\t'})"
  else
    log "cli: not installed"
  fi
  python3 - "$CLAUDE_CODE_DIR/settings.json" "$BASE_URL" <<'PY' || true
import json, sys
path, want = sys.argv[1], sys.argv[2].rstrip("/")
try:
    d = json.load(open(path, encoding="utf-8"))
except Exception:
    print("settings.json не найден или не читается (Claude Code в терминале не настроен)")
    sys.exit(0)
env = d.get("env") or {}
print("base_url_matches:", "yes" if (env.get("ANTHROPIC_BASE_URL") or "").rstrip("/") == want else "no")
print("token_present:", "yes" if env.get("ANTHROPIC_AUTH_TOKEN") else "no")
print("model:", d.get("model") or "(none)")
PY
  log

  local key_kind
  key_kind="$(printf '%s\n' "$cfg" | awk -F': ' '/^key_kind:/{print $2}')"

  log "== Key validation =="
  if resolve_key; then
    log "key_source: $KEY_SOURCE"
    if [[ "$key_kind" == "keychain" ]]; then
      log "3P profile key is keychain-managed; the app uses the macOS Keychain. Direct validation skipped."
    elif [[ "$KEY_SOURCE" != "Claude-3p profile" ]]; then
      warn "Applied 3P profile has a direct key but a different valid key was found."
      warn "Run the script without --check to rewrite the profile with the valid key."
      check_ok=0
    fi
  else
    if [[ "$key_kind" == "keychain" ]]; then
      warn "3P profile key is keychain-managed; direct validation skipped."
      if tail -200 "$LOG_DIR/main.log" 2>/dev/null | grep -q "ConfigHealth.*healthy"; then
        log "App logs confirm gateway healthy."
      else
        warn "No gateway health line in recent app logs."
        check_ok=0
      fi
    else
      warn "Рабочий CPA-ключ не найден."
      check_ok=0
    fi
  fi

  log
  log "== Runtime logs =="
  local logf="$LOG_DIR/main.log"
  if [[ -f "$logf" ]]; then
    tail -200 "$logf" 2>/dev/null | grep -E "provider: 'gateway'|ConfigHealth|sidebar_mode|Binary preflight|Bundle verified" | tail -8 || true
  else
    log "no log file at $logf"
  fi

  if [[ "$check_ok" -eq 1 ]]; then
    log
    log "OK: Claude Desktop настроен на CPA. Для работы используй вкладку Code."
    exit 0
  fi
  log
  warn "Конфигурация неполная или ключ не прошёл проверку."
  exit 1
}

# --- Model list sync ---------------------------------------------------------
# Claude Desktop shows only the models written into its profile (inferenceModels
# replaces discovery), so a new CPA alias never appears by itself. The sync below
# reads the profile, asks CPA which models the key holds and changes only the
# model list: it adds aliases named <opus|sonnet|haiku>-...-claude-code that the
# key holds and drops those the key no longer holds. It never touches the other
# profile settings, and it writes nothing while Claude runs or when nothing changed.

# Prints the plan: "A<TAB>spec" (add), "R<TAB>id" (remove), "P<TAB>profile path".
# $1 is a file with a key to try, or empty to use the key stored in the profile;
# a key from a file is sent only when the profile points at the host in $2.
# Exit 0 = plan printed (possibly empty), 3 = the key was refused or CPA is
# unreachable, 4 = Claude Desktop is not configured for CPA yet, 5 = the profile
# holds no usable key.
sync_models_plan() {
  python3 - "$SUPPORT_DIR" "$MODELS_FILE" "$WITH_MAIN_MODELS" "${1:-}" "${2:-}" "${MAIN_MODEL_SPECS[@]}" <<'PY'
import json, os, re, sys, urllib.request
from urllib.parse import urlsplit

support, models_file, with_main, keyfile, want_host = sys.argv[1:6]
specs = sys.argv[6:]
cfg = os.path.join(support, "configLibrary")
try:
    uid = json.load(open(os.path.join(cfg, "_meta.json"), encoding="utf-8")).get("appliedId")
    ppath = os.path.join(cfg, uid + ".json")
    profile = json.load(open(ppath, encoding="utf-8"))
except Exception:
    sys.exit(4)
if profile.get("inferenceProvider") != "gateway":
    sys.exit(4)
base = (profile.get("inferenceGatewayBaseUrl") or "").rstrip("/")
if not base.startswith(("https://", "http://")):
    sys.exit(4)
if keyfile:
    # A key found elsewhere (Claude Code, Codex) goes only to the host it was saved for.
    if (urlsplit(base).hostname or "").lower() != want_host.lower():
        sys.exit(5)
    key = open(keyfile, encoding="utf-8").read()
else:
    key = profile.get("inferenceGatewayApiKey")
if not isinstance(key, str) or not key.strip():
    sys.exit(5)

# The key goes only to the address that already holds it in the profile.
try:
    req = urllib.request.Request(base + "/v1/models", headers={"x-api-key": key.strip()})
    with urllib.request.urlopen(req, timeout=25) as resp:
        data = json.load(resp)
    ids = sorted({m["id"] for m in data.get("data", []) if isinstance(m, dict) and isinstance(m.get("id"), str)})
except Exception:
    sys.exit(3)
if not ids:
    sys.exit(3)

CONVENTION = re.compile(r"^(opus|sonnet|haiku)-[a-z0-9]+(-[a-z0-9]+)*-claude-code$")
BEHAVES = {"opus": "claude-opus-5-6", "sonnet": "claude-sonnet-5", "haiku": "claude-haiku-5-5"}
known = {s.split("=", 2)[0]: s for s in specs}

def derived(name):
    tier = name.split("-", 1)[0]
    middle = name[len(tier) + 1:-len("-claude-code")].split("-")
    words = [w.title() for w in middle if not w.isdigit()]
    nums = [w for w in middle if w.isdigit()]
    label = " ".join(words + ([".".join(nums)] if nums else [])) or name
    return "%s=%s=%s" % (name, label, BEHAVES[tier])

try:
    current = json.load(open(models_file, encoding="utf-8"))
except Exception:
    current = []
have = {m.get("name") for m in current if isinstance(m, dict)}
held = [i for i in ids if CONVENTION.match(i)]
if with_main == "1":
    for name in held:
        if name not in have:
            print("A\t" + (known.get(name) or derived(name)))
for name in sorted(have):
    if isinstance(name, str) and CONVENTION.match(name) and name not in ids:
        print("R\t" + name)
for name in ids:
    if CONVENTION.match(name):
        print("I\t" + name)
print("P\t" + ppath)
PY
}

# Updates modelPicker.options in ~/.claude/settings.json when that file already
# exists and points at the same CPA host. Keeps the user's own non-CPA rows,
# preserves every other setting, and writes nothing when the picker did not change.
sync_claude_code_picker() {
  local want_host="$1" live_ids="$2"
  [[ -f "$CLAUDE_CODE_DIR/settings.json" ]] || return 0
  python3 - "$CLAUDE_CODE_DIR" "$MODELS_FILE" "$want_host" "$WITH_MAIN_MODELS" "$live_ids" "${MAIN_MODEL_SPECS[@]}" <<'PY'
import copy, datetime, json, os, re, shutil, sys
from urllib.parse import urlsplit

code_dir, models_file, want_host, with_main, live_ids_raw = sys.argv[1:6]
specs = sys.argv[6:]
path = os.path.join(code_dir, "settings.json")
try:
    text = open(path, encoding="utf-8-sig").read()
    data = json.loads(text) if text.strip() else {}
except Exception:
    sys.exit(0)
if not isinstance(data, dict):
    sys.exit(0)
env = data.get("env")
if not isinstance(env, dict):
    sys.exit(0)
if (urlsplit(env.get("ANTHROPIC_BASE_URL") or "").hostname or "").lower() != want_host.lower():
    sys.exit(0)
old_picker = data.get("modelPicker")
if old_picker is not None and not (isinstance(old_picker, dict) and isinstance(old_picker.get("options", []), list)):
    sys.exit(0)

CONVENTION = re.compile(r"^(opus|sonnet|haiku)-[a-z0-9]+(-[a-z0-9]+)*-claude-code$")
LEGACY = {
    "opus-6-2-astra-cpa",
    "sonnet-6-2-sol-cpa",
    "haiku-6-luna-cpa",
    "sonnet-4-argon-cpa",
    "opus-hydrogen-4-claude-code",
}
live_ids = {n for n in live_ids_raw.splitlines() if n}
known_order = [s.split("=", 2)[0] for s in specs]
known_labels = {s.split("=", 2)[0]: s.split("=", 2)[1] for s in specs if "=" in s}

try:
    stored = json.load(open(models_file, encoding="utf-8"))
except Exception:
    stored = []
stored_labels = {
    m["name"]: (m.get("labelOverride") or m["name"])
    for m in (stored if isinstance(stored, list) else [])
    if isinstance(m, dict) and isinstance(m.get("name"), str)
}

def desc_for(label):
    if label.startswith("GPT"):
        return "OpenAI через CPA"
    if label.startswith("Gemini"):
        return "Google через CPA"
    if label.startswith("DeepSeek"):
        return "DeepSeek через CPA"
    return "Через CPA"

existing_opts = (old_picker or {}).get("options", [])
existing_cpa = {
    o.get("model") for o in existing_opts
    if isinstance(o, dict) and isinstance(o.get("model"), str) and CONVENTION.match(o["model"])
}
kept_user = [
    o for o in existing_opts
    if not (isinstance(o, dict) and isinstance(o.get("model"), str) and (CONVENTION.match(o["model"]) or o["model"] in LEGACY))
]

target_ids = [n for n in stored_labels if CONVENTION.match(n) and n in live_ids]
if with_main != "1":
    target_ids = [n for n in target_ids if n in existing_cpa]
order_index = {n: idx for idx, n in enumerate(known_order)}
target_ids.sort(key=lambda n: (order_index.get(n, len(known_order)), n))

cpa_rows = []
for mid in target_ids:
    label = known_labels.get(mid) or stored_labels.get(mid) or mid
    cpa_rows.append({"model": mid, "label": label, "description": desc_for(label)})

new_picker = copy.deepcopy(old_picker) if isinstance(old_picker, dict) else {}
new_opts = kept_user + cpa_rows
if new_opts:
    new_picker["options"] = new_opts
    new_val = new_picker
else:
    new_picker.pop("options", None)
    new_val = new_picker if new_picker else None

if new_val == old_picker:
    sys.exit(0)

ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
backup = path + ".bak-cpa-" + ts
n = 1
while os.path.exists(backup):
    backup = path + ".bak-cpa-" + ts + "-" + str(n)
    n += 1
shutil.copy2(path, backup)
os.chmod(backup, 0o600)
old_baks = sorted(fn for fn in os.listdir(code_dir) if fn.startswith("settings.json.bak-cpa-"))
for fn in old_baks[:-3]:
    os.remove(os.path.join(code_dir, fn))

if new_val is None:
    data.pop("modelPicker", None)
else:
    data["modelPicker"] = new_val
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
print("updated")
PY
}

# Rebuilds inferenceModels in the applied profile: entries named in $removed or
# $added are replaced, everything else (the built-in Claude models, other
# settings) stays as it is. Extras come from models.json the same way
# write_config builds them.
sync_models_apply() {
  local profile="$1" removed="$2" added="$3"
  python3 - "$SUPPORT_DIR" "$MODELS_FILE" "$profile" "$removed" "$added" <<'PY'
import json, os, shutil, sys

support, models_file, ppath, removed, added = sys.argv[1:6]
touch = {n for n in (removed + "\n" + added).split("\n") if n}
profile = json.load(open(ppath, encoding="utf-8"))
models = [m for m in profile.get("inferenceModels", []) if isinstance(m, dict) and m.get("name") not in touch]
seen = {m["name"] for m in models if isinstance(m.get("name"), str)}
allowed = ("name", "labelOverride", "supports1m", "prefer1m", "anthropicFamilyTier", "isFamilyDefault", "behavesAs", "maxEffort")
try:
    extra = json.load(open(models_file, encoding="utf-8"))
except Exception:
    extra = []
for entry in extra if isinstance(extra, list) else []:
    name = entry.get("name") if isinstance(entry, dict) else None
    if not isinstance(name, str) or not name.strip() or name in seen:
        continue
    item = {k: entry[k] for k in allowed if k in entry}
    item["name"] = name
    item.setdefault("supports1m", False)
    if item.get("anthropicFamilyTier") not in ("sonnet", "opus", "haiku", "fable", "mythos"):
        low = name.lower()
        item["anthropicFamilyTier"] = next((t for t in ("fable", "mythos", "opus", "haiku", "sonnet") if t in low), "sonnet")
    models.append(item)
    seen.add(name)

backups = os.path.join(support, ".cpa-backups")
os.makedirs(backups, mode=0o700, exist_ok=True)
shutil.copy2(ppath, os.path.join(backups, "sync-" + os.path.basename(ppath)))
os.chmod(os.path.join(backups, "sync-" + os.path.basename(ppath)), 0o600)
profile["inferenceModels"] = models
tmp = ppath + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(profile, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, ppath)
PY
}

sync_models() {
  app_installed || return 0
  local say=0
  [[ -t 1 ]] && say=1
  if app_running; then
    [[ "$say" -eq 0 ]] || log "Claude запущен: список моделей не меняю, попробую позже."
    return 0
  fi
  local plan="" rc=0 kind value profile="" candidate keyfile host
  local -a add=() remove=()
  local -a candidates=("")
  host="$(url_host "$BASE_URL")"
  candidate="$(key_from_claude_settings "$host" 2>/dev/null || true)"
  [[ -z "$candidate" ]] || candidates+=("$candidate")
  candidate="$(key_from_codex "$host" 2>/dev/null || true)"
  [[ -z "$candidate" ]] || candidates+=("$candidate")
  keyfile="$(new_tmp_file)"
  for candidate in "${candidates[@]}"; do
    if [[ -n "$candidate" ]]; then
      printf '%s' "$candidate" > "$keyfile"
      rc=0
      plan="$(sync_models_plan "$keyfile" "$host")" || rc=$?
    else
      rc=0
      plan="$(sync_models_plan "" "")" || rc=$?
    fi
    # 3 (refused or unreachable) and 5 (no key here) move on to the next key.
    [[ "$rc" -eq 3 || "$rc" -eq 5 ]] || break
  done
  case "$rc" in
    0) ;;
    3|5) [[ "$say" -eq 0 ]] || warn "CPA недоступен или ключ не принят: список моделей не менял."; return 0 ;;
    4) [[ "$say" -eq 0 ]] || log "Claude Desktop ещё не настроен на CPA: запустите установку."; return 0 ;;
    *) warn "Сверка списка моделей не удалась (код $rc)."; return 1 ;;
  esac
  local live_ids="" picker_changed=""
  while IFS=$'\t' read -r kind value; do
    case "$kind" in
      A) add+=("$value") ;;
      R) remove+=("$value") ;;
      I) live_ids="${live_ids}${value}"$'\n' ;;
      P) profile="$value" ;;
    esac
  done <<<"$plan"
  if [[ ${#add[@]} -eq 0 && ${#remove[@]} -eq 0 ]]; then
    picker_changed="$(sync_claude_code_picker "$host" "$live_ids")"
    if [[ -n "$picker_changed" ]]; then
      log "$(date '+%Y-%m-%d %H:%M') Список моделей Claude Code обновлён."
    else
      [[ "$say" -eq 0 ]] || log "Список моделей уже актуален."
    fi
    return 0
  fi
  [[ -n "$profile" ]] || return 0
  local spec added_names="" removed_names=""
  if [[ ${#remove[@]} -gt 0 ]]; then
    update_models_file remove "${remove[@]}" >/dev/null
    removed_names="$(printf '%s\n' "${remove[@]}")"
  fi
  for spec in "${add[@]+"${add[@]}"}"; do
    if update_models_file add "$spec" >/dev/null 2>&1; then
      added_names="${added_names}${spec%%=*}"$'\n'
    else
      [[ "$say" -eq 0 ]] || warn "Не добавил ${spec%%=*}: Claude Desktop не принимает такое имя."
    fi
  done
  if [[ -z "$removed_names" && -z "$added_names" ]]; then
    picker_changed="$(sync_claude_code_picker "$host" "$live_ids")"
    if [[ -n "$picker_changed" ]]; then
      log "$(date '+%Y-%m-%d %H:%M') Список моделей Claude Code обновлён."
    else
      [[ "$say" -eq 0 ]] || log "Список моделей уже актуален."
    fi
    return 0
  fi
  sync_models_apply "$profile" "$removed_names" "$added_names"
  sync_claude_code_picker "$host" "$live_ids" >/dev/null
  log "$(date '+%Y-%m-%d %H:%M') Список моделей обновлён. Добавлено: ${added_names//$'\n'/ }| убрано: ${removed_names//$'\n'/ }| перезапусти Claude, чтобы увидеть."
}

# --- Auto-sync (LaunchAgent) -------------------------------------------------

# The LaunchAgent plist (a pure function of its arguments, so tests can read it).
render_auto_sync_plist() {
  local runner="$1" logfile="$2" extra="" arg
  shift 2
  for arg in "$@"; do
    extra="${extra}    <string>${arg}</string>"$'\n'
  done
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${AUTO_SYNC_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${runner}</string>
    <string>--sync-models</string>
${extra}  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>StartInterval</key>
  <integer>3600</integer>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>${logfile}</string>
  <key>StandardErrorPath</key>
  <string>${logfile}</string>
</dict>
</plist>
EOF
}

# Puts the runner (a copy of this installer) in place. A file run directly is
# copied; `curl | bash` has no file, so the release copy is downloaded and
# checked against SHA256SUMS of the same release.
install_auto_sync_runner() {
  mkdir -p "$AUTO_SYNC_DIR" || return 1
  chmod 700 "$AUTO_SYNC_DIR" 2>/dev/null || true
  local src="${BASH_SOURCE[0]:-}" tmp sums want got
  tmp="$(new_tmp_file)"
  if [[ -n "$src" && -f "$src" ]] && grep -q -- '--sync-models' "$src"; then
    cp "$src" "$tmp" || return 1
  else
    sums="$(new_tmp_file)"
    curl -fsSL --max-time 60 -o "$tmp" "$RELEASE_BASE_URL/install.sh" || return 1
    curl -fsSL --max-time 60 -o "$sums" "$RELEASE_BASE_URL/SHA256SUMS" || return 1
    want="$(awk '$2 == "install.sh" || $2 == "*install.sh" {print $1}' "$sums" | head -n1)"
    got="$(shasum -a 256 "$tmp" | awk '{print $1}')"
    [[ -n "$want" && "$want" == "$got" ]] || { warn "Контрольная сумма install.sh из выпуска не совпала."; return 1; }
    grep -q -- '--sync-models' "$tmp" || { warn "В последнем выпуске ещё нет режима --sync-models."; return 1; }
  fi
  bash -n "$tmp" || return 1
  install -m 700 "$tmp" "$AUTO_SYNC_RUNNER" || return 1
}

remove_auto_sync() {
  local uid_domain
  uid_domain="gui/$(id -u)"
  launchctl bootout "$uid_domain/$AUTO_SYNC_LABEL" >/dev/null 2>&1 || true
  rm -f "$AUTO_SYNC_PLIST" "$AUTO_SYNC_RUNNER" 2>/dev/null || true
  rmdir "$AUTO_SYNC_DIR" 2>/dev/null || true
}

# Never fails the installer: a problem here only means no auto-update.
enable_auto_sync() {
  if [[ "$AUTO_SYNC" -eq 0 ]]; then
    if [[ -f "$AUTO_SYNC_PLIST" || -f "$AUTO_SYNC_RUNNER" ]]; then
      remove_auto_sync
      log "Автообновление списка моделей выключено."
    fi
    return 0
  fi
  if ! install_auto_sync_runner; then
    warn "Автообновление списка моделей не включено: не удалось подготовить копию установщика. Список обновится при следующем запуске установки."
    return 0
  fi
  mkdir -p "$(dirname "$AUTO_SYNC_PLIST")" "$CONFIG_DIR" || return 0
  local -a extra_args=()
  # --claude-only is remembered: the sync then never adds the GPT models.
  [[ "$WITH_MAIN_MODELS" -eq 1 ]] || extra_args+=(--claude-only)
  render_auto_sync_plist "$AUTO_SYNC_RUNNER" "$AUTO_SYNC_LOG" "${extra_args[@]+"${extra_args[@]}"}" > "$AUTO_SYNC_PLIST" || return 0
  chmod 600 "$AUTO_SYNC_PLIST" 2>/dev/null || true
  local uid_domain
  uid_domain="gui/$(id -u)"
  launchctl bootout "$uid_domain/$AUTO_SYNC_LABEL" >/dev/null 2>&1 || true
  if launchctl bootstrap "$uid_domain" "$AUTO_SYNC_PLIST" >/dev/null 2>&1; then
    log "Автообновление списка моделей включено (раз в час и при входе; выключить: --no-auto-sync)."
  else
    warn "LaunchAgent не загрузился. Новые модели появятся при следующем запуске установки."
  fi
}

main() {
  parse_args "$@"
  require_env

  if [[ "$SYNC_MODELS" -eq 1 ]]; then
    sync_models
    exit $?
  fi

  # A key copied from a chat or an email often carries an extra space, a line
  # break or terminal escape codes; clean it before it is used or validated.
  KEY="$(clean_key "$KEY")"
  CPA_API_KEY="$(clean_key "${CPA_API_KEY:-}")"

  if [[ "$LIST_MODELS" -eq 1 ]]; then
    list_models
    exit 0
  fi

  if [[ "$DRY_RUN" -eq 0 && "$CHECK" -eq 0 ]]; then
    if [[ ${#ADD_MODELS[@]} -gt 0 ]]; then
      update_models_file add "${ADD_MODELS[@]}"
    fi
    if [[ ${#REMOVE_MODELS[@]} -gt 0 ]]; then
      update_models_file remove "${REMOVE_MODELS[@]}"
    fi
  fi

  if [[ "$CHECK" -eq 1 ]]; then
    check_mode
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "DRY-RUN: изменения не применяются."
    if app_installed; then
      log "app: $(app_version) at $APP_PATH"
    else
      log "app: not installed"
    fi
    if load_artifact_info; then
      log "official cask: ${ARTIFACT_VERSION:-unknown} ($ARTIFACT_URL)"
    else
      warn "Could not load official cask metadata."
    fi
    log "3P config: $SUPPORT_DIR"
    log "models: $MODEL_SONNET, $MODEL_OPUS, $MODEL_HAIKU, $MODEL_FABLE (если ключ его открывает)"
    log "desktopHome: $([[ "$CODE_ONLY" -eq 1 ]] && echo off || echo standard)"
    if [[ "$DO_CLAUDE_CODE" -eq 1 ]]; then
      local dry_cli=""
      if dry_cli="$(find_claude_code_cli)"; then
        log "Claude Code CLI: ${dry_cli%%$'\t'*} (${dry_cli#*$'\t'})"
      else
        log "Claude Code CLI: был бы установлен (~/.local/bin/claude)."
      fi
      log "Claude Code: был бы обновлён $CLAUDE_CODE_DIR/settings.json (с копией)."
    fi
    if [[ "$WITH_MAIN_MODELS" -eq 1 ]]; then
      log "main models:"
      local main_spec
      for main_spec in "${MAIN_MODEL_SPECS[@]}"; do
        log "  ${main_spec%%=*}"
      done
    fi
    local extra
    extra="$(models_summary)"
    [[ -n "$extra" ]] && log "extra models: $extra"
    resolve_key || true
    log "Были бы записаны профиль CPA, _meta.json и deploymentMode=3p."
    log "Автообновление списка моделей: $([[ "$AUTO_SYNC" -eq 1 ]] && echo "было бы включено (LaunchAgent, раз в час)" || echo "было бы выключено")."
    log "Claude был бы перезапущен: $([[ "$DO_RESTART" -eq 1 ]] && echo yes || echo no)."
    exit 0
  fi

  install_or_update_app
  [[ "$DO_CLAUDE_CODE" -eq 1 ]] && install_or_update_claude_code_cli

  if [[ "$DO_CONFIGURE" -eq 1 ]] && ! app_installed; then
    die "Claude Desktop не установлен. Убери --configure-only или установи приложение."
  fi

  if [[ "$DO_CONFIGURE" -eq 1 ]]; then
    resolve_key
    KEY_SOURCE="${KEY_SOURCE:-unknown}"
    prune_legacy_models
    resolve_claude_models
    if probe_model "$MODEL_FABLE" strict; then
      FABLE_OK=1
      log "Модель $MODEL_FABLE: OK"
    else
      warn "Модель $MODEL_FABLE этому ключу недоступна — в список не добавляю."
    fi
    if [[ "$WITH_MAIN_MODELS" -eq 1 ]]; then
      apply_main_models
      [[ "$DO_CLAUDE_CODE" -eq 1 ]] && resolve_google_models
    fi
    quit_app
    write_config
    # A problem here must not leave Claude Desktop closed and half configured:
    # warn and carry on.
    if [[ "$DO_CLAUDE_CODE" -eq 1 ]]; then
      if write_claude_code_config; then
        CLAUDE_CODE_OK=1
      else
        warn "Настройки Claude Code в терминале не записаны (причина выше). Claude Desktop настроен."
      fi
    fi
    if [[ "$DO_RESTART" -eq 1 ]]; then
      start_app
    else
      log "Конфиг записан. Claude не запускался (--no-restart)."
    fi
    enable_auto_sync
  fi

  log
  log "Готово."
  log "Claude Desktop: $(app_version 2>/dev/null || echo unknown)"
  log "3P профиль: $SUPPORT_DIR/configLibrary"
  log "Модели Claude: $([[ "$SONNET_OK" -eq 1 ]] && printf '%s ' "$MODEL_SONNET")$([[ "$OPUS_OK" -eq 1 ]] && printf '%s ' "$MODEL_OPUS")$([[ "$HAIKU_OK" -eq 1 ]] && printf '%s' "$MODEL_HAIKU")"
  local extra
  extra="$(models_summary)"
  [[ -n "$extra" ]] && log "Доп. модели: $extra"
  if [[ "$WITH_MAIN_MODELS" -eq 1 && "$DO_CONFIGURE" -eq 1 ]]; then
    if [[ -n "$MAIN_ADDED_LABELS" ]]; then
      log "Основные модели (GPT, Gemini, DeepSeek) в списке: $MAIN_ADDED_LABELS"
    fi
    if [[ -n "$MAIN_SKIPPED_LABELS" ]]; then
      warn "Основные модели (GPT, Gemini, DeepSeek), которых нет в списке (ключу не выданы): $MAIN_SKIPPED_LABELS"
      warn "Передайте это администратору CPA и запустите установку ещё раз."
    fi
  fi
  if [[ "$DO_CONFIGURE" -eq 1 && "$DO_CLAUDE_CODE" -eq 1 && "$WITH_MAIN_MODELS" -eq 1 ]]; then
    [[ -n "$GOOGLE_ADDED_LABELS" ]] && log "Основные модели (GPT, Gemini, DeepSeek) в Claude Code и Orca (/model): $GOOGLE_ADDED_LABELS"
    if [[ -n "$GOOGLE_SKIPPED_LABELS" ]]; then
      warn "Основные модели, которых нет в Claude Code и Orca (ключу не выданы): $GOOGLE_SKIPPED_LABELS"
      warn "Если они нужны, попросите администратора CPA выдать их ключу и запустите установку ещё раз."
    fi
  fi
  log "Открой вкладку Code. Если Chat просит войти в claude.ai, работай во вкладке Code."
  if [[ "$CLAUDE_CODE_OK" -eq 1 ]]; then
    log "Claude Code в терминале тоже настроен: команда claude."
  fi
  log "Первый запуск Code может скачивать runtime — это не авторизация."
}

# Tests source the script with CPA_INSTALL_SOURCE_ONLY=1 to reach the helpers
# without running the installer. `curl | bash` never sets it.
if [[ "${CPA_INSTALL_SOURCE_ONLY:-0}" != "1" ]]; then
  main "$@"
fi
