# История изменений

Формат основан на [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/),
версии — по [семантическому версионированию](https://semver.org/lang/ru/).

## [Не выпущено]

### Добавлено

- **Автоматическая установка и обновление CLI Claude Code (`claude`)** на macOS
  (`~/.local/bin/claude`) и Windows (`%USERPROFILE%\.local\bin\claude.exe`).
  Скачанный файл проверяется по SHA-256 из официального манифеста и по цифровой
  подписи Anthropic перед запуском; с `--configure-only` / `-ConfigureOnly` и
  `--no-claude-code` / `-NoClaudeCode` установка пропускается. Благодаря этому
  терминальный `claude` и агент Claude в **Orca** работают сразу после запуска
  установщика.
- **Модели GPT из CPA в `modelPicker` Claude Code и Orca** (macOS и Windows):
  теперь в `~/.claude/settings.json` (`%USERPROFILE%\.claude\settings.json`)
  добавляются не только Gemini и DeepSeek, но и все открытые ключу модели GPT
  (`GPT 6.3 Astra`, `GPT 6.2 Astra`, `GPT 6.2 Sol`, `GPT 6.1 Terra`,
  `GPT-6 Luna`), а устаревшие alias автоматически убираются.
- **Автообновление `modelPicker` в Claude Code и Orca.** Фоновая сверка
  (`--sync-models` / `-SyncModels`) теперь обновляет список моделей не только в
  Claude Desktop, но и в `.claude/settings.json`, если он настроен на тот же
  адрес CPA.

## [1.8.0] — 2026-12-30

### Удалено

- **Gemini 4 Hydrogen (`opus-hydrogen-4-claude-code`)** убрана из установщиков
  macOS и Windows, скрипта `scripts/sync-cpa-main-models.py` и документации —
  вместо неё остаётся актуальная **Gemini 4 Helium (`haiku-helium-4-claude-code`)**.
  Старое имя `opus-hydrogen-4-claude-code` перенесено в список устаревших alias:
  при следующем автообновлении или запуске установщика строка сама исчезнет из
  настроек Claude Desktop и Claude Code.

### Добавлено

- **Подписи ключей в CPA Key Billing.** `scripts/sync-cpa-key-labels.py` копирует
  имя ключа из Key Policy в биллинг (только подпись, ничего не удаляет). На сервере
  его запускает systemd-таймер раз в 5 минут. Для администратора, пользователю
  ничего делать не нужно.

## [1.7.0] — 2026-12-23

### Изменено

- **Claude Opus 5.6 и Sonnet 5.6 вместо 5.5** в Claude Desktop и в Claude Code
  (macOS и Windows): базовые модели, модель по умолчанию, `behavesAs` для GPT и
  Gemini, запасные модели и уровни усилий. Haiku 5.5 и Fable 5.2 остаются. Ключ
  должен иметь `claude-opus-5-6` и `claude-sonnet-5-6`: в списке будут только
  модели, которые ключу выданы. Скрипт `sync-cpa-main-models.py` теперь выдаёт
  5.6 вместо 5.5.

## [1.6.2] — 2026-12-23

### Исправлено

- **Windows: «требуются права администратора» (ошибка `0x80073D28`).** Пакет Claude
  Desktop содержит службу Windows, и у обычного пользователя его регистрация может
  не пройти. Теперь установщик в этом случае сам повторяет установку с запросом
  прав администратора (окно Windows, нажать «Да»). Если запрос отклонён или прав
  нет, он объясняет, что делать. Раньше установка просто обрывалась с текстом ошибки.

## [1.6.1] — 2026-12-19

### Исправлено

- **Windows: «кракозябры» вместо русского текста.** `irm` в Windows PowerShell 5.1
  читал `install.ps1` из выпуска как Latin-1: GitHub отдаёт файл без указания
  кодировки. Команды запуска в README, SECURITY и шаблоне обращения теперь
  скачивают файл как байты и декодируют его как UTF-8. Проверка в CI скачивает
  файл из последнего выпуска именно так и ищет в нём русский текст.

## [1.6.0] — 2026-12-18

### Добавлено

- **Gemini 4 Helium** в Claude Desktop и в Claude Code (macOS и Windows): alias
  `haiku-helium-4-claude-code` (в CPA `gemini-4-helium`, у провайдера Antigravity
  это `gemini-helium-high`). Установщик добавляет модель, только если ключу выдан
  alias; для Claude Code пробный запрос и запись в `modelPicker` те же, что у
  остальных Gemini. Alias создаёт и выдаёт `scripts/sync-cpa-main-models.py`.

## [1.5.0] — 2026-12-18

### Добавлено

- **DeepSeek V4.1 Flash** в Claude Desktop и в Claude Code (macOS и Windows): alias
  `haiku-flash-4-1-claude-code` (в CPA `opencode-go/deepseek-v4.1-flash`).
  Установщик добавляет модель, только если ключу выдан alias; для Claude Code
  пробный запрос и запись в `modelPicker` те же, что у Gemini. Alias создаёт и выдаёт
  `scripts/sync-cpa-main-models.py`. В выводе установщика и в предупреждении о
  недоступных моделях теперь «GPT, Gemini, DeepSeek», а предупреждение больше не
  говорит «не добавлены», когда часть моделей всё же добавлена.

## [1.4.0] — 2026-12-18

### Добавлено

- **Модели Google (Gemini 4 Hydrogen, Neon, Carbon)** в Claude Desktop и в
  Claude Code (macOS и Windows). Это три новых основных модели: alias
  `opus-hydrogen-4-claude-code`, `sonnet-neon-4-claude-code` и
  `sonnet-carbon-4-claude-code` (Claude Desktop отбрасывает имена с `gemini`).
  Alias создаёт и выдаёт ключам `scripts/sync-cpa-main-models.py`. В Claude Desktop
  они попадают так же, как GPT, и только если ключу выданы. Для Claude Code
  установщик пробным запросом проверяет доступ и записывает открытые в
  `modelPicker` в `~/.claude/settings.json` (команда `/model`, нужен Claude Code
  2.1.242 или новее). Свои строки пользователя в `modelPicker` сохраняются,
  потерянные ключом модели убираются, в конце скрипт пишет, каких моделей нет.

### Документация

- В разделе «Для администраторов» описан резерв для DeepSeek: на сервере CPA
  TokenHarbor подключён под именем `opencode-go/deepseek-v4.1-flash` с более
  низким приоритетом, чем OpenCode Go, и берёт запросы, когда у OpenCode Go
  кончился недельный лимит. Код установщиков не менялся.

## [1.3.0] — 2026-12-13

### Добавлено

- **Автообновление списка моделей** (macOS и Windows, включено по умолчанию).
  Claude Desktop показывает только модели из своего списка, поэтому новый alias
  не появлялся без повторной установки. Теперь установщик ставит фоновую задачу
  (LaunchAgent на macOS, задача Планировщика на Windows): раз в час и при входе
  она сверяет `/v1/models` с профилем, добавляет новые alias вида
  `opus|sonnet|haiku-<имя>-claude-code` и убирает исчезнувшие. Меняются только
  `inferenceModels` и `models.json`; пока Claude запущен, список не трогается;
  если CPA не ответил или ключ не принят, ничего не удаляется. Ключ уходит только
  на адрес из профиля. Параметры: `--no-auto-sync` / `-NoAutoSync` (выключить и
  убрать задачу), `--sync-models` / `-SyncModels` (одна сверка вручную),
  `--check` / `-Check` показывает состояние. Копия установщика для задачи берётся
  из запущенного файла или скачивается из последнего выпуска и проверяется по
  `SHA256SUMS`, поэтому режим заработает для `curl | bash` и `irm | iex` только
  после выпуска версии с этим изменением.
- Модель **GPT 6.3 Astra** (alias `opus-astra-6-3-claude-code`, в CPA
  `gpt-6.3-astra`) в списке основных моделей установщиков и в скрипте выдачи
  alias `scripts/sync-cpa-main-models.py`. Установщик добавляет её, только если
  ключу выдан этот alias. GPT 6.2 Astra остаётся. Чтобы модель появилась у
  пользователя, администратор один раз запускает скрипт выдачи alias.

## [1.2.5] — 2026-12-12

### Добавлено

- **Windows:** если выключен компонент «Платформа виртуальной машины» (без него
  не работают просмотр файлов и Cowork, ошибка `hcs_not_available`), в конце
  установки скрипт спрашивает `[Y/n]` и включает его сам (запрос прав
  администратора от Windows, потом нужна перезагрузка). С `-Yes` и без окна он
  ничего не меняет, а только подсказывает, как включить компонент вручную.
  Состояние компонента теперь определяется и по службе `vmcompute`, если нет
  класса `Win32_OptionalFeature`.

## [1.2.4] — 2026-12-12

### Исправлено

- **Windows:** если Claude Desktop установлен старым установщиком `.exe`, скрипт
  теперь предлагает заменить его на новую версию (MSIX) и делает это сам:
  сначала скачивает и проверяет новый пакет, потом удаляет старую версию и
  ставит новую. Без этого не работали просмотр файлов (XLS и другие) и Cowork.
  Согласие: вопрос `[Y/n]` или `-Yes`; без окна и без `-Yes` старая версия не
  трогается. Настройки и данные остаются на диске.
- Настройки `artifactsDesignSystemsEnabled` и `projectCoordinatorEnabled`
  пишутся только для приложения, которое их знает (от 19.9903.1 и 18.57950.1).
  У старой версии они вызывали окно «Configuration may need attention»; из
  уже записанного профиля они убираются.

### Изменено

- README приведён в соответствие с поведением установщика: расширения включены
  по умолчанию, описана замена старой установки `.exe`, зависимость настроек от
  версии приложения и проверка ключа по выданной модели.

## [1.2.3] — 2026-12-12

### Исправлено

- Проверка ключа больше не считает рабочий ключ неверным, если ему не выдана
  модель Haiku. Проверочный запрос идёт к модели, которую ключ реально открывает
  (Haiku, Sonnet, Opus, alias GPT). Если ключу не выдано ни одной модели,
  установщик так и пишет.

### Изменено

- Профиль Claude Desktop теперь совпадает с профилем автора и по остальным
  настройкам: `modelDiscoveryEnabled`, `skillScanningEnabled`,
  `inferenceCredentialKind: static`, `inferenceGatewayManagedClaudeCode` и
  `isDesktopExtensionEnabled`. Расширения (`.dxt`, `.mcpb`) теперь разрешены по
  умолчанию; отключить: `--no-extensions` (`-NoExtensions`). `--with-extensions`
  осталось, но ничего не делает. Запрет отправки диагностических данных
  (`disableEssentialTelemetry`, `disableNonessentialTelemetry`,
  `disableNonessentialServices`) уже был и остаётся.
- В конце установки скрипт перечисляет, какие модели GPT попали в список, а каких
  нет (ключу не выданы), и что сказать администратору.

## [1.2.2] — 2026-12-12

### Изменено

- Установщик проверяет, какие базовые модели Claude (Sonnet, Opus, Haiku)
  открывает ключ, и добавляет в список только их. Раньше Opus показывался и
  тем, у кого он не выдан. Настройки Claude Code подстраиваются так же:
  модель по умолчанию и запасные модели берутся из доступных.
- Если моделей GPT нет, установщик объясняет почему: ключу не выданы alias.
  Если у ключа есть сырое имя (например `gpt-6.2-astra`), скрипт пишет, что
  Claude Desktop такие имена не принимает, и что нужно попросить администратора
  выдать alias.

## [1.2.1] — 2026-12-11

### Добавлено

- Встроенный браузер Claude Desktop (`builtinBrowserEnabled`) и контекст 1M
  там, где модель его поддерживает (`modelPrefer1mContext`).

## [1.2.0] — 2026-12-11

### Добавлено

- Настройка **Claude Code в терминале**: установщик записывает адрес CPA, ключ,
  модели по умолчанию, уровни усилий по моделям и запасные модели в
  `~/.claude/settings.json`. Прежние настройки пользователя сохраняются, перед
  правкой делается копия `settings.json.bak-cpa-*` (три последние).
- Модель **Claude Fable 5.2**: добавляется в список, если ключ её открывает.
  Скрипт для администратора теперь выдаёт её ключам вместе с остальными
  моделями Claude.
- Настройки Claude Desktop: Sonnet 5.5 всегда по умолчанию, уровень усилий
  `high`, Artifacts с Design и Slides, Project coordinator, блокировка
  телеметрии.
- Параметры `--code-only`, `--with-extensions`, `--keep-telemetry`,
  `--no-claude-code` (на Windows: `-CodeOnly`, `-WithExtensions`,
  `-KeepTelemetry`, `-NoClaudeCode`).
- Тесты настроек: `tests/test-config.sh`.
- Автоматическая сборка выпуска по тегу `v*`, файл `CHANGELOG.md`,
  `CONTRIBUTING.md`, `CODEOWNERS`.

### Изменено

- Вместо устаревшего `chatTabEnabled` в профиль записывается `desktopHome`
  (`standard`, с `--code-only` — `off`). Устаревшие ключи удаляются из профиля:
  Claude Desktop перестаёт их принимать 2026-12-17.
- По умолчанию включён режим `standard`: Chat, анализ файлов и Cowork доступны
  вместе с Code. Параметр `--with-chat` оставлен для совместимости и ничего не
  делает.
- README переписан для обычных пользователей. Команды установки берут скрипт из
  выпуска (`releases/latest`), а не из ветки `main`.

### Важно при обновлении

- Расширения Claude Desktop по умолчанию выключены. Включить: `--with-extensions`.
- Чтобы Fable 5.2 попала в список, её нужно выдать ключу на сервере
  (`scripts/sync-cpa-main-models.py`).

## [1.1.0] — 2026-11-22

- Установщик для Windows (`install.ps1`).
- Основные модели GPT 6.x с понятными alias для Claude Code.
- Диагностика ключа: очистка вставки и понятное объяснение отказа (HTTP 401).
- Скрипт для администратора: выдача и отзыв alias.

## [1.0.0] — 2026-11-22

- Первый выпуск: установщик Claude Desktop для macOS с подключением к CPA.

[Не выпущено]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.6.2...HEAD
[1.7.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.6.2...v1.7.0
[1.6.2]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.6.1...v1.6.2
[1.6.1]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.6.0...v1.6.1
[1.6.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.5...v1.3.0
[1.2.5]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.4...v1.2.5
[1.2.4]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.3...v1.2.4
[1.2.3]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.2...v1.2.3
[1.2.2]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/tag/v1.0.0
