# Claude на вашем компьютере: настройка за 5 минут

[![Проверка установщиков](https://github.com/yshishenya/claude-desktop-cpa-onboarding/actions/workflows/test.yml/badge.svg)](https://github.com/yshishenya/claude-desktop-cpa-onboarding/actions/workflows/test.yml)
[![Релиз](https://img.shields.io/github/v/release/yshishenya/claude-desktop-cpa-onboarding?label=версия)](https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows)](#windows)
[![macOS](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple)](#macos)
[![Лицензия: MIT](https://img.shields.io/badge/лицензия-MIT-blue)](LICENSE)

Это помощник, который сам устанавливает и настраивает **Claude** на вашем
компьютере. Вам нужно вставить одну команду и один раз ввести свой ключ.
Дальше всё делается автоматически.

**Что вы получите**

- Приложение **Claude Desktop**: вкладка **Code** для работы с кодом и файлами,
  а также Chat, Cowork и Artifacts (макеты и презентации).
- **Claude Code** в терминале (команда `claude`) и готовность к работе в **Orca**:
  установщик сам ставит или обновляет CLI `claude` и записывает все модели CPA.
- Готовый список моделей: **Sonnet 5.6** (по умолчанию), **Opus 5.6**,
  **Haiku 5.5**, **Fable 5.2**, модели **GPT**, **Gemini 4** и **DeepSeek**.
  В списке будут только те модели, которые администратор открыл вашему ключу.
- Всё работает через сервер вашей команды (он называется **CPA**). Заводить
  свой аккаунт на claude.ai **не нужно**.

## С чего начать

1. Получите **ключ** у администратора CPA. Без ключа установка не пройдёт.
2. Выберите свою систему:

| Если у вас | Инструкция |
|---|---|
| Компьютер с Windows 10 или 11 | [Windows](#windows) |
| MacBook, iMac или Mac mini (macOS 13 или новее) | [macOS](#macos) |

Нужен только интернет. Установка занимает несколько минут.

> [!WARNING]
> Ключ — это ваш личный пароль к CPA. Не отправляйте его в чат или письмо,
> не вставляйте в обращения на GitHub и не делайте с ним снимков экрана.

---

## Windows

### Шаг 1. Откройте PowerShell

1. Нажмите кнопку **Пуск**.
2. Напечатайте `PowerShell`.
3. Откройте **Windows PowerShell** (значок на синем фоне).

Обычно запускать от имени администратора не нужно. Если Windows скажет, что для
установки нужны права администратора (ошибка `0x80073D28`), скрипт сам покажет
запрос: нажмите «Да». Если прав администратора нет, откройте PowerShell через
правый щелчок «Запуск от имени администратора» или попросите помощи у ИТ.
«Командная строка» (`cmd`) не подойдёт: нужен именно PowerShell.

### Шаг 2. Вставьте команду

Скопируйте строку целиком, вставьте её в окно (<kbd>Ctrl</kbd> + <kbd>V</kbd>)
и нажмите <kbd>Enter</kbd>:

```powershell
iex ([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1')))
```

### Шаг 3. Введите ключ

Когда появится строка `CPA API key`, вставьте ключ и нажмите <kbd>Enter</kbd>.
Букв на экране не будет: так и должно быть.

Если ключ уже есть в настройках Claude Code или Codex, скрипт найдёт его сам и
не спросит.

### Шаг 4. Дождитесь слова «Готово»

Пакет весит около 300 МБ, поэтому ждать нужно несколько минут. В конце
откроется Claude. Перейдите на вкладку **Code**: в списке моделей будут
те, что открыл ваш ключ: Claude Sonnet 5.6, Opus 5.6, Haiku 5.5, Fable 5.2 и
модели GPT. Если какой-то модели нет, скрипт в конце напишет, какой именно и что
сказать администратору.

> [!NOTE]
> **Если Claude уже стоит на компьютере старым установщиком (`.exe`).**
> Такая версия не умеет просмотр файлов (например, таблиц XLS) и Cowork, а часть
> настроек не знает. Скрипт увидит её и спросит `[Y/n]`, заменить ли её на
> новую. Нажмите <kbd>Enter</kbd>. Сначала он скачает и проверит новый пакет,
> потом удалит старую версию и поставит новую. Ваши разговоры и настройки
> остаются на диске. Если ответить `n`, всё остальное настроится, но просмотр
> файлов и Cowork не заработают.

> [!NOTE]
> **Платформа виртуальной машины.** Просмотру файлов и Cowork нужен компонент
> Windows «Платформа виртуальной машины». Если он выключен, в конце скрипт
> спросит `[Y/n]`, включить ли его. Нажмите <kbd>Enter</kbd>: Windows покажет
> запрос разрешения администратора, и компонент включится. После этого
> **перезагрузите компьютер**. Если ответить `n` или запустить скрипт с `-Yes`,
> он только подскажет, как включить компонент вручную.

---

## macOS

### Шаг 1. Откройте Терминал

1. Нажмите <kbd>Command</kbd> + <kbd>Пробел</kbd>.
2. Напечатайте `Терминал` и нажмите <kbd>Enter</kbd>.

### Шаг 2. Вставьте команду

Скопируйте строку целиком, вставьте её в окно (<kbd>Command</kbd> + <kbd>V</kbd>)
и нажмите <kbd>Enter</kbd>:

```bash
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash
```

### Шаг 3. Введите ключ

Когда появится строка `CPA API key`, вставьте ключ и нажмите <kbd>Enter</kbd>.
Символов на экране не будет: так и должно быть.

Если скрипт попросит пароль, введите пароль от вашего Mac. Он нужен, только
если вашей учётной записи нельзя самой ставить программы.

Если ключ уже есть в настройках Claude Code или Codex, скрипт найдёт его сам и
не спросит.

### Шаг 4. Дождитесь слова «Готово»

В конце откроется Claude. Перейдите на вкладку **Code**: в списке моделей будут
те, что открыл ваш ключ: Claude Sonnet 5.6, Opus 5.6, Haiku 5.5, Fable 5.2 и
модели GPT. Если какой-то модели нет, скрипт в конце напишет, какой именно и что
сказать администратору.

---

## Как пользоваться

**Claude Desktop.** Откройте приложение и работайте во вкладке **Code**. Новая
сессия всегда начинается с Sonnet 5.6 и уровня усилий **high**. Модель можно
сменить в списке: это не ломает настройку.

**Claude Code в терминале и Orca.** Установщик сам ставит или обновляет
программу `claude` и записывает настройки в файл `.claude/settings.json` в вашей
домашней папке. Откройте новое окно терминала в нужной папке и введите `claude`,
либо откройте **Orca** — агент Claude сразу подхватит все модели CPA
(в `Settings → AI Provider Accounts` в Orca оставьте `System default`).

**Какую модель выбрать**

| Модель | Когда подходит |
|---|---|
| Sonnet 5.6 | Для большинства задач. Выбрана по умолчанию. |
| Opus 5.6 | Для самых сложных задач, когда нужен лучший результат. |
| Haiku 5.5 | Быстрые и простые задачи. |
| Fable 5.2 | Дополнительная модель. Появляется, только если администратор открыл её вашему ключу. |
| GPT 6.3 Astra, GPT 6.2 Astra, GPT 6.2 Sol, GPT 6.1 Terra, GPT-6 Luna | Модели GPT (есть и в Claude Desktop, и в Claude Code `/model`, и в Orca). Бывают недоступны или отвечают с задержкой. Если видите «перегружено» или «лимит», выберите модель Claude. |
| DeepSeek V4.1 Flash | Лёгкая быстрая модель (OpenCode Go). Есть и в Claude Desktop, и в Claude Code (команда `/model`). Появляется, только если администратор открыл её вашему ключу. |
| Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Helium | Модели Google. Есть и в Claude Desktop, и в Claude Code (команда `/model`). Появляются, только если администратор открыл их вашему ключу. |

## Новые модели появляются сами

Claude Desktop показывает только те модели, что записаны в его настройке, поэтому
модель, добавленную в CPA позже, сам он не увидит. Чтобы вам не приходилось
запускать установку заново, установщик ставит маленькую фоновую задачу
(macOS: LaunchAgent, Windows: задача в Планировщике заданий). Она раз в час и
при входе в систему:

- спрашивает у CPA, какие модели доступны вашему ключу;
- добавляет новые модели вида `opus-…-claude-code`, `sonnet-…-claude-code`,
  `haiku-…-claude-code` и убирает те, которых в CPA больше нет — и в профиле
  Claude Desktop, и в `modelPicker` настроек Claude Code (для терминала и Orca);
- не трогает остальные настройки, ключ и ваши модели с другими именами.

Что важно знать:

- Список меняется, только пока Claude **закрыт**. Новая модель появится после
  того, как вы закроете и снова откроете Claude.
- Если CPA не отвечает или не принял ключ, список остаётся как был: ничего не
  удаляется.
- Ключ отправляется только на адрес CPA из вашей настройки. На Windows приложение
  со временем шифрует ключ в своём профиле; тогда используется ключ из настроек
  Claude Code или Codex для того же адреса.
- Установка с параметром `--claude-only` (macOS) или `-ClaudeOnly` (Windows)
  запоминается: модели GPT фоновая задача не добавляет, но убирает исчезнувшие.
- Копия установщика для задачи лежит в `~/.config/claude-desktop-cpa/sync`
  (macOS) или `%LOCALAPPDATA%\claude-desktop-cpa\sync` (Windows). Если команда
  запущена без файла (`curl … | bash`, `irm … | iex`), копия скачивается из
  последнего выпуска и сверяется с `SHA256SUMS`. Что изменилось, записано в
  `sync.log` рядом.
- Проверить состояние: `--check` (macOS) или `-Check` (Windows), строка
  `auto_sync`. Запустить сверку вручную: `--sync-models` или `-SyncModels`.

Не нужно автообновление? Добавьте при запуске установки `--no-auto-sync`
(macOS) или `-NoAutoSync` (Windows): задача будет удалена.

## Что настроил установщик

- Подключил Claude к серверу CPA по вашему ключу.
- Выбрал **Sonnet 5.6** моделью по умолчанию и уровень усилий **high**. Для
  Opus и Fable в Claude Code уровень усилий выше: **xhigh**.
- Включил в Claude Desktop режим **standard**: Code, Chat, анализ файлов, Cowork,
  Artifacts (с Design и Slides), Project coordinator и **встроенный браузер**.
  Для моделей, которые это умеют, включён контекст 1M.
- Включил автоматический список моделей, проверку навыков (skills) и
  **расширения** Claude Desktop (файлы `.dxt` и `.mcpb`).
- Отключил отправку статистики использования и отчётов об ошибках в Anthropic.
- Оставил **автообновления** включёнными: Claude обновляется сам.
- Включил **автообновление списка моделей**: раз в час и при входе в систему
  установщик сверяет список с CPA и сам добавляет новые модели, а исчезнувшие
  убирает. Подробности: [«Новые модели появляются сами»](#новые-модели-появляются-сами).
- Установил (или обновил) CLI **Claude Code** (`claude`) и записал настройки в
  `.claude/settings.json`. Ваши прежние настройки в этом файле сохранены, а
  копия файла лежит рядом (`settings.json.bak-cpa-…`).
- Проверил, какие модели GPT, Google (Gemini 4 Neon, Carbon, Helium) и
  DeepSeek V4.1 Flash открыты вашему ключу, и добавил их в список моделей
  Claude Desktop и в `modelPicker` Claude Code (команда `/model` и выбор модели
  в Orca). В конце скрипт пишет, каких моделей нет и что сказать администратору.
- Записал только те настройки, которые знает ваша версия приложения. Если
  приложение старое, новые настройки пропускаются, чтобы не появлялось окно
  «Configuration may need attention».

> [!WARNING]
> Расширение запускает программу на вашем компьютере. Ставьте только расширения
> от тех, кому доверяете. Не нужны расширения — запустите установку с
> параметром `--no-extensions` (macOS) или `-NoExtensions` (Windows), см.
> [«Изменить настройку»](#изменить-настройку).

> [!NOTE]
> Мы проверили вкладку Code и Claude Code. Если Chat или Cowork просят войти в
> аккаунт claude.ai, работайте во вкладке Code и сообщите нам об этом.

## Изменить настройку

Запустите команду установки ещё раз и добавьте нужный параметр. Если в списке
нет вашего случая, смотрите раздел [«Для администраторов»](#для-администраторов).

| Что нужно | macOS (после `--`) | Windows |
|---|---|---|
| Только вкладка Code, без Chat, Cowork и Artifacts | `--code-only` | `-CodeOnly` |
| Не разрешать расширения Claude Desktop (по умолчанию они разрешены) | `--no-extensions` | `-NoExtensions` |
| Не блокировать телеметрию | `--keep-telemetry` | `-KeepTelemetry` |
| Не ставить CLI Claude Code и не трогать его настройки | `--no-claude-code` | `-NoClaudeCode` |
| Ввести другой ключ | `--ask-key` | `-AskKey` |
| Выключить автообновление списка моделей | `--no-auto-sync` | `-NoAutoSync` |
| Сверить список моделей вручную, не запуская установку | `--sync-models` | `-SyncModels` |

Пример (macOS), только вкладка Code:

```bash
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --code-only
```

Пример (Windows), только вкладка Code:

```powershell
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -CodeOnly
```

## Если что-то пошло не так

| Что вы видите | Что делать |
|---|---|
| `HTTP 401`, `Ключ ... не прошёл проверку` | Ключ скопирован не целиком, с ошибкой или не действует. Скрипт напишет, сколько символов получил, и «отпечаток» введённого ключа: сверьте их с данными администратора. Скопируйте ключ ещё раз целиком и запустите команду снова. |
| `Claude-модель вернула HTTP ...`, `ни одной модели ему не выдано` | У ключа нет доступа к моделям. Попросите администратора выдать их. |
| `не прошло проверку подлинности`, `Контрольная сумма ... не совпала` | Скрипт ничего не установил. Попробуйте позже. Если повторяется, [сообщите нам](#помощь). |
| `Не удалось закрыть Claude` | Закройте Claude вручную и запустите команду снова. На Windows закройте и значок Claude у часов. |
| **Mac:** `нужен пароль администратора, но терминал недоступен` | Запустите команду в приложении «Терминал». |
| **Windows:** `0x80073CFF` | Windows запрещает ставить приложения не из Microsoft Store. Попросите администратора включить «Allow all trusted apps to install». |
| **Windows:** `Установлена старая версия Claude Desktop (установщик .exe)` | Скрипт спросит, заменить ли её на новую. Согласитесь (<kbd>Enter</kbd> или `Y`): настройки и данные останутся на диске. Чтобы не отвечать на вопрос, добавьте `-Yes`. Если отказаться, вкладка Code работает, а просмотр файлов и Cowork нет. |
| **Windows:** при просмотре таблицы (XLS, XLSX) и других файлов окно «This preview needs Claude's workspace. This installation of the desktop app doesn't include it» | Claude установлен старым установщиком `.exe`, а рабочему пространству (просмотр файлов, Cowork) нужна версия MSIX. Запустите команду установки из раздела [Windows](#windows) и согласитесь заменить старую версию. Кнопку «Reinstall» в окне не нажимайте. Пока можно открыть файл кнопкой «View as text anyway». Если после замены видите «requires the Virtual Machine Platform», запустите установку ещё раз и согласитесь включить компонент (см. следующую строку). |
| **Windows:** «This preview needs Claude's workspace. Claude's workspace requires the Virtual Machine Platform on Windows» | Выключен компонент Windows «Платформа виртуальной машины». Запустите установку ещё раз и согласитесь его включить, потом перезагрузите компьютер. Вручную: «Пуск» → «Включение или отключение компонентов Windows» → «Платформа виртуальной машины», перезагрузка. Если не помогло, включите виртуализацию (Intel VT-x или AMD SVM) в BIOS; на рабочем компьютере может понадобиться администратор. |
| В Claude окно «Configuration may need attention»: `not a recognized configuration key` | Приложение старое и не знает новых настроек. Запустите установку ещё раз: на Windows скрипт заменит старую версию, а настройки, которых нет в вашей версии, не запишет. |
| В Code долго идёт загрузка | Это первая докачка компонентов. Подождите несколько минут. |
| Chat или Cowork просят войти в claude.ai | Работайте во вкладке Code. |
| В списке нет моделей GPT, хотя установка прошла | Ключу не выданы alias моделей GPT. Claude Desktop не принимает имена с `gpt`, поэтому сырые имена `gpt-6.2-astra` и подобные не помогают. Скрипт выводит, каких alias не хватает. Передайте это администратору: он выдаёт alias через `scripts/sync-cpa-main-models.py`. Потом запустите установку ещё раз. |
| Нет моделей Gemini или DeepSeek V4.1 Flash в Claude Desktop или в Claude Code (`/model`) | Ключу не выданы их alias: скрипт пишет об этом в конце. Передайте администратору имена `sonnet-neon-4-claude-code`, `sonnet-carbon-4-claude-code`, `haiku-helium-4-claude-code`, `haiku-flash-4-1-claude-code` (он выдаёт их через `scripts/sync-cpa-main-models.py`) и запустите установку ещё раз. Для `/model` нужен Claude Code версии 2.1.242 или новее. |
| В списке нет какой-то модели Claude | Ключ её не открывает, и скрипт её не добавил. Попросите администратора выдать модель и запустите установку ещё раз. |
| Модель GPT отвечает ошибкой или долго думает | Выберите модель Claude: GPT на сервере временами перегружен. |
| Claude Code в терминале не подключается к CPA | Запустите установку ещё раз (без `--no-claude-code`), откройте новое окно терминала и запустите [проверку](#проверка-и-смена-ключа). |

Не помогло? Запустите [проверку](#проверка-и-смена-ключа) и приложите её
результат к [обращению](#помощь). Ключ в результате не показывается.

### Проверить ключ отдельно от установщика

Если ключ не принимается (`HTTP 401`), так можно увидеть, что именно вы
вводите. Команда спросит ключ скрытым вводом, покажет число символов и
«отпечаток» (сам ключ не выводится) и спросит у сервера, принимает ли он его.
Сравните цифры с теми, что назвал администратор. Если они не совпадают, при
копировании потерялся или заменился символ: скопируйте ключ ещё раз целиком.

**macOS** (Терминал):

```bash
printf 'Вставьте ключ и нажмите Enter: '; read -rs K; echo; printf 'символов: %s\nотпечаток: %s\n' "$(printf %s "$K" | wc -c | tr -d ' ')" "$(printf %s "$K" | shasum -a 256 | cut -c1-8)"; printf 'x-api-key: %s\n' "$K" | curl -sS -o /dev/null -w 'ответ сервера: HTTP %{http_code}\n' -H @- https://cpa.2brain.pro/v1/models
```

**Windows** (PowerShell):

```powershell
$s = Read-Host 'Вставьте ключ и нажмите Enter' -AsSecureString
$k = [Net.NetworkCredential]::new('', $s).Password
$h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($k))
'символов: ' + [Text.Encoding]::UTF8.GetByteCount($k)
'отпечаток: ' + (-join ($h[0..3] | ForEach-Object { $_.ToString('x2') }))
try { $r = (Invoke-WebRequest https://cpa.2brain.pro/v1/models -Headers @{ 'x-api-key' = $k } -UseBasicParsing).StatusCode } catch { if ($_.Exception.Response) { $r = [int]$_.Exception.Response.StatusCode } else { $r = 'нет ответа' } }
'ответ сервера: HTTP ' + $r
```

Нормальный результат: `HTTP 200`. Ответ `401` означает, что сервер не принял
ключ, `нет ответа` — что нет связи с сервером.

## Проверка и смена ключа

**Windows** (PowerShell):

```powershell
# проверить, всё ли настроено (ничего не меняет)
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -Check

# ввести новый ключ
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -ConfigureOnly -AskKey
```

**macOS** (Терминал):

```bash
# проверить, всё ли настроено (ничего не меняет)
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --check

# ввести новый ключ
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --configure-only --ask-key
```

Обновлять приложение вручную обычно не нужно: Claude обновляется сам. Чтобы
заново применить настройку, запустите команду установки ещё раз.

## Как вернуть всё обратно

**Claude Desktop.** Закройте Claude и удалите папку `configLibrary`. Так
советует Anthropic: в ней только настройка подключения. Историю разговоров это
не затронет.

**Claude Code в терминале.** В папке `.claude` лежат копии
`settings.json.bak-cpa-…`. Чтобы вернуть прежние настройки, замените
`settings.json` самой нужной копией.

| | Windows | macOS |
|---|---|---|
| Папка `configLibrary` | `%LOCALAPPDATA%\Claude-3p\configLibrary` | `~/Library/Application Support/Claude-3p/configLibrary` |
| Резервные копии Desktop | `%LOCALAPPDATA%\Claude-3p\.cpa-backups` | `~/Library/Application Support/Claude-3p/.cpa-backups` |
| Настройки Claude Code | `%USERPROFILE%\.claude\settings.json` | `~/.claude/settings.json` |
| Удалить приложение | «Параметры → Приложения → Claude» | перетащить Claude из «Программ» в Корзину |

> [!WARNING]
> В резервных копиях могут быть старые ключи. Никому их не пересылайте.

## Безопасность

- Ключ идёт только на адрес CPA и только для проверки. Скрипт не печатает его и
  не передаёт в аргументах команд.
- Скрипт берёт ключ из настроек Claude Code и Codex, только если там указан
  адрес этого же CPA. Ключи Anthropic, OpenAI и других сервисов не
  используются. Если в `.claude/settings.json` лежит ключ другого сервиса
  (`ANTHROPIC_API_KEY`), скрипт убирает его оттуда, чтобы не отправить в CPA.
  Он остаётся в резервной копии.
- Команды в этой инструкции берут установщик из **выпуска** (`releases/latest`),
  а не из рабочей ветки. Это проверенная версия.
- Код вкладки Code может ходить по любым адресам в интернете
  (`coworkEgressAllowedHosts: ["*"]`), иначе не работает, например, установка
  пакетов. Строгий список можно задать в профиле вручную.
- Хотите сначала прочитать скрипт? Скачайте `install.ps1` или `install.sh` со
  страницы [выпуска](https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest),
  сверьте их с файлом `SHA256SUMS`, откройте и запустите сами.
- О найденных уязвимостях сообщайте по правилам из [SECURITY.md](SECURITY.md),
  а не в открытых обращениях.

## Помощь

[Создайте обращение](https://github.com/yshishenya/claude-desktop-cpa-onboarding/issues/new/choose)
и приложите результат проверки. **Никогда не вставляйте ключ CPA** в обращения
и комментарии.

---

## Для администраторов

<details>
<summary>Модели, параметры, устройство</summary>

**Основные модели CPA.** Alias создаются один раз на сервере скриптом
`scripts/sync-cpa-main-models.py` (нужен management key); пользователю он не
нужен. Установщик добавляет только те alias, которые доступны ключу. Скрипт
выдаёт ключу и четыре базовые модели Claude (Opus 5.6, Sonnet 5.6, Haiku 5.5,
Fable 5.2): их alias на сервере уже есть, новые не создаются. Fable 5.2 попадает
в список Claude Desktop и в Claude Code, только если ключ его открывает
(установщик проверяет это одним пробным запросом).

Имя alias говорит, на какую модель он указывает и для чего он: `семейство-модель-версия-claude-code`.
Первое слово (`opus`, `sonnet`, `haiku`) нужно приложению, чтобы понять класс
модели, а `claude-code` означает, что alias сделан для Claude Code. Слова `gpt`,
`codex`, `deepseek`, `gemini` в имени нельзя: Claude Desktop такие имена
отбрасывает.

| Подпись в Claude | Alias | Модель в CPA |
|---|---|---|
| GPT 6.3 Astra | `opus-astra-6-3-claude-code` | `gpt-6.3-astra` |
| GPT 6.2 Astra | `opus-astra-6-2-claude-code` | `gpt-6.2-astra` |
| GPT 6.2 Sol | `sonnet-sol-6-2-claude-code` | `gpt-6.2-sol` |
| GPT 6.1 Terra | `sonnet-terra-6-1-claude-code` | `gpt-6.1-terra` |
| GPT-6 Luna | `haiku-luna-6-claude-code` | `gpt-6-luna` |
| Gemini 4 Neon | `sonnet-neon-4-claude-code` | `gemini-4-neon` |
| Gemini 4 Carbon | `sonnet-carbon-4-claude-code` | `gemini-4-carbon` |
| Gemini 4 Helium | `haiku-helium-4-claude-code` | `gemini-4-helium` |
| DeepSeek V4.1 Flash | `haiku-flash-4-1-claude-code` | `opencode-go/deepseek-v4.1-flash` |

Когда в каталоге появится `gpt-6.2-terra`, достаточно сменить модель для Terra
(поле `source` в скрипте и имя alias).

Выдать доступ **одному ключу** (рекомендуется), сначала посмотрев план:

```bash
export CPA_MANAGEMENT_KEY=...   # либо --management-key-file
python3 scripts/sync-cpa-main-models.py --key-name 'ИМЯ_КЛЮЧА'           # показать план
python3 scripts/sync-cpa-main-models.py --key-name 'ИМЯ_КЛЮЧА' --apply   # применить
```

Для всех существующих ключей: `--all-keys` вместо `--key-name`.

**Забрать старые alias у ключа** (режим отзыва, ничего не выдаёт и не удаляет
глобальные alias; нужны `--key-name`, а `--all-keys` не допускается):

```bash
python3 scripts/sync-cpa-main-models.py --key-name 'ИМЯ_КЛЮЧА' --revoke-alias opus-6-2-astra-cpa            # план
python3 scripts/sync-cpa-main-models.py --key-name 'ИМЯ_КЛЮЧА' --revoke-alias opus-6-2-astra-cpa --apply    # применить
```

Скрипт отказывается отзывать alias из управляемого набора (GPT 6.x и Claude
5.6 и Haiku 5.5), меняет оба поля ключа (`models` и `aliases`) вместе, сохраняет снимок под
новым именем (старый снимок не перезаписывается) и после изменения проверяет,
что не поменялось ничего, кроме отозванных alias. Перед
изменением скрипт сохраняет снимок политики (права `600`), а после читает её
заново и проверяет результат. Старые GPT-alias
(`opus-6-2-astra-cpa`, `sonnet-6-2-sol-cpa`, `haiku-6-luna-cpa`) и
`sonnet-4-argon-cpa` с сервера удалены (DeepSeek-alias `sonnet-4-5-cpa` и
`haiku-4-5-cpa` остались). Установщик при каждом запуске сам убирает эти
четыре имени из своего списка на компьютере. Глобальный alias на сервере
безопасно удалять, только когда ни один ключ на него не ссылается: ссылка на
несуществующий alias однажды выключила Key Policy для всех ключей.

**Где управлять ключами.** Ключи выдают, отключают и удаляют только в панели
Key Policy. В `access.api-keys` в `config.yaml` ключей нет, планы и маршруты в CPA
Key Billing не настраивают: он только считает запросы. Но имя ключа он хранит
отдельной копией (`label`), и без неё в нём видна безымянная строка «Usage
tracking only». Копию делает `scripts/sync-cpa-key-labels.py`: он берёт имя из
политик и меняет только подпись в биллинге, больше ничего. На сервере его
запускает таймер каждые 5 минут (`scripts/cpa-key-labels.service` и
`cpa-key-labels.timer`, скрипт лежит в `/opt/projects/cliproxyapi/tools/`), так
что подпись нового ключа появляется сама после его первого реального запроса.
Бейдж «Usage tracking only» у ключей из политик остаётся: он значит только «ключа
нет в `config.yaml`». Посмотреть расхождения вручную:

```bash
python3 scripts/sync-cpa-key-labels.py --management-key-file ФАЙЛ          # показать
python3 scripts/sync-cpa-key-labels.py --management-key-file ФАЙЛ --apply  # записать
```

**Свои модели.** Claude Desktop отбрасывает имена с `deepseek`, `gpt`,
`gemini` и другими чужими названиями, поэтому такую модель публикуют в CPA под
alias с `claude-` или `sonnet`/`haiku` в имени. Формат: `ID`, `ID=Подпись` или
`ID=Подпись=Claude-модель` (третий элемент задаёт лимиты и уровни effort).
Модели хранятся в `models.json` (Windows: `%LOCALAPPDATA%\claude-desktop-cpa`,
Mac: `~/.config/claude-desktop-cpa`), ключей в файле нет. Базовые модели Claude
всегда первые.

```powershell
# Windows: посмотреть, добавить, убрать
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -ListModels
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -AddModel 'claude-opus-4-8=Opus 4.8' -ConfigureOnly
& ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -RemoveModel claude-opus-4-8 -ConfigureOnly
```

```bash
# macOS: посмотреть, добавить, убрать
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --list-models
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --add-model 'claude-opus-4-8=Opus 4.8' --configure-only
curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --remove-model claude-opus-4-8 --configure-only
```

`--claude-only` / `-ClaudeOnly` не удаляет ранее добавленные модели, а только
не добавляет новые.

**Резерв для DeepSeek (TokenHarbor).** Когда у OpenCode Go кончается недельный
лимит, модель `opencode-go/deepseek-v4.1-flash` перестаёт отвечать (`429`). Чтобы
этого не замечали, на сервере CPA подключён второй провайдер, TokenHarbor
(`https://tokenharbor.ai/v1`). Он опубликован под **тем же именем модели**,
поэтому клиентам и установщику ничего менять не нужно, а alias в Key Policy
новые не создаются. Настройка лежит только на сервере, в этом репозитории её
нет и ключ TokenHarbor здесь не хранится.

- В `settings/config.yaml` CPA есть блок `api-keys` → `openai-compatibility` с
  провайдером `tokenharbor`: `base-url`, ключ в `keys`, модель
  `deepseek-v4.1-flash:free` с `alias: opencode-go/deepseek-v4.1-flash`.
- Порядок задаёт `priority`: у ключей OpenCode Go в `auths/OpenCode-Go*.json`
  стоит `-10`, у TokenHarbor `-20`. Значит, TokenHarbor берёт запрос, только
  когда оба ключа OpenCode Go вернули ошибку. Если поставить ему `0` или выше,
  он станет основным.
- Конфиг CPA применяется на лету, перезапуск контейнера не нужен. Перед правкой
  сделайте копию `config.yaml`.
- Проверка: в `auths/logs/main.log` видно сначала `429` от `OpenCode-Go*.json`,
  потом `Use API key thk_...` и `200`.
- На аккаунте TokenHarbor нужен тариф или баланс. Без них платные модели
  отвечают `402`, и работает только бесплатная `deepseek-v4.1-flash:free`. После
  пополнения замените `name` на `deepseek-v4.1-flash`, `alias` оставьте.

**Если ключ не принят (`401`).** Скрипт убирает из ключа лишние пробелы,
переводы строк и коды вставки, а при отказе пишет длину и отпечаток (первые 8
символов SHA-256) того, что получил, но не сам ключ. Ожидаемые значения
администратор считает так: `printf '%s' "$KEY" | wc -c` и
`printf '%s' "$KEY" | shasum -a 256 | cut -c1-8`. Если они не совпадают, при
копировании потерялся или заменился символ (например, русская «с» вместо
латинской `c`).

**Параметры.**

| Mac | Windows | Что делает |
|---|---|---|
| `--check` | `-Check` | Проверить состояние, ничего не меняя |
| `--dry-run` | `-DryRun` | Показать план, ничего не меняя |
| `--configure-only` | `-ConfigureOnly` | Только настройка, без установки приложения |
| `--no-update` | `-NoUpdate` | Не обновлять приложение |
| `--no-restart` | `-NoRestart` | Не запускать Claude |
| `--code-only` | `-CodeOnly` | Только вкладка Code (`desktopHome: off`): без Chat, Cowork и Artifacts |
| `--no-extensions` | `-NoExtensions` | Не разрешать расширения Claude Desktop (`.dxt`, `.mcpb`). По умолчанию они разрешены |
| `--with-extensions` | `-WithExtensions` | Устарело, ничего не делает: расширения включены по умолчанию |
| `--keep-telemetry` | `-KeepTelemetry` | Не блокировать телеметрию Claude Desktop и Claude Code |
| `--no-claude-code` | `-NoClaudeCode` | Не менять настройки Claude Code в терминале |
| `--with-chat` | `-WithChat` | Устарело, ничего не делает: Chat входит в режим `standard` |
| `--ask-key` | `-AskKey` | Не искать сохранённый ключ, спросить новый |
| `--yes` | `-Yes` | Не задавать вопросов. На Windows это ещё и согласие заменить старую установку `.exe` на MSIX. Платформу виртуальной машины с `-Yes` скрипт сам не включает, а только подсказывает, как |
| `--force` | `-Force` | Записать настройку, даже если ключ не прошёл проверку |
| `--base-url URL` | `-BaseUrl URL` | Другой адрес CPA |
| `--dmg-url URL` | — | Свой файл DMG или ZIP (проверка подлинности остаётся) |
| — | `-VerifyDownload` | Только скачать и проверить установщик |
| `--key KEY` | `-Key KEY` | Ключ в команде (не рекомендуется: останется в истории) |
| `--with-main-models`, `--claude-only` | `-WithMainModels`, `-ClaudeOnly` | Основные модели вкл./выкл. |
| `--list-models`, `--add-model`, `--remove-model` | `-ListModels`, `-AddModel`, `-RemoveModel` | Управление списком моделей |

**Что записывается в профиль Claude Desktop.** Кроме подключения и списка
моделей: `desktopHome` (`standard` или `off`), `defaultModelEffort: high`,
`alwaysStartWithDefaultModel: true`, при `standard` ещё `artifactsEnabled`,
`artifactsDesignEnabled`, `artifactsSlidesEnabled`,
`artifactsDesignSystemsEnabled` и `projectCoordinatorEnabled`, всегда
`builtinBrowserEnabled` и `modelPrefer1mContext`, `modelDiscoveryEnabled`,
`skillScanningEnabled`, `isDesktopExtensionEnabled` (включено, выключается
параметром `--no-extensions`), `inferenceCredentialKind: static` и
`inferenceGatewayManagedClaudeCode`, а также запрет отправки диагностических
данных: `disableEssentialTelemetry`, `disableNonessentialTelemetry` и
`disableNonessentialServices` (без `--keep-telemetry`). Для Claude Code то же
делает `DISABLE_TELEMETRY=1`. Расширения запускают код на компьютере
пользователя, поэтому ставьте только доверенные.

**Настройки зависят от версии приложения.** Установщик читает версию
установленного Claude Desktop и не пишет ключи, которых она не знает (иначе
приложение показывает «Configuration may need attention»). Если версия
неизвестна, ключи пишутся. Уже записанные ключи, которых старая версия не
знает, из профиля убираются.

| Ключ | С какой версии |
|---|---|
| `projectCoordinatorEnabled` | 18.57950.1 |
| `artifactsDesignSystemsEnabled` | 19.9903.1 |

Устаревшие `chatTabEnabled`, `coworkTabEnabled` и
`chatAdvancedFileAnalysisEnabled` удаляются: Claude Desktop перестаёт их
принимать 2026-12-17. Автообновления не трогаются. «Block nonessential services» отключает значки коннекторов и
размещённые превью и виджеты MCP Apps; сами Artifacts при этом показываются
локально.

**Встроенный браузер.** Страницы открываются на вашем компьютере, входы на
сайты остаются на нём. Перед открытием публичного сайта Claude Desktop сверяет
его адрес (без параметров) со списком безопасных сайтов Anthropic на
`releases.claude.com`. Адреса из локальной сети туда не отправляются.

**Что записывается в `~/.claude/settings.json`.** Всегда: `ANTHROPIC_BASE_URL`,
`ANTHROPIC_AUTH_TOKEN` и модели по умолчанию для Opus, Sonnet, Haiku (и Fable).
Только если у пользователя этого ещё нет: `model: sonnet`, `fallbackModel`,
`modelSettings` с уровнем усилий для каждой модели (верхнеуровневый
`effortLevel` для моделей 5.x игнорируется, поэтому используется
`modelSettings`), `alwaysThinkingEnabled`, `showThinkingSummaries`,
`skipWebFetchPreflight`, `API_TIMEOUT_MS`, `DISABLE_TELEMETRY` и (на Mac с
`jq`) строка состояния. Перед правкой делается копия `settings.json.bak-cpa-*`
(хранятся три последние). Файл, который не читается как JSON, скрипт не
трогает.

**Модели Google и DeepSeek.** Это обычные основные модели установщика (Gemini 4
Neon, Carbon, Helium и DeepSeek V4.1 Flash, таблица выше): Claude Desktop получает их так же, как GPT, то есть
по alias, а имена с `gemini` и `deepseek` он отбрасывает. Для Claude Code установщик ещё делает
пробный запрос `POST /v1/messages` к каждому alias (401, 403 или 404 значит «не
выдан») и записывает открытые в `modelPicker.options` в `~/.claude/settings.json`
(Claude Code от 2.1.242). Свои строки пользователя в `modelPicker`, а также его
`replaceBuiltInOptions`, не трогаются; строки наших моделей, которые ключ
потерял, убираются. Если `modelPicker` в файле имеет другой вид, скрипт его не
меняет. Список зашит в установщик; новые модели Google нужно добавить в
`MAIN_MODEL_SPECS` и `MainModels` и в `scripts/sync-cpa-main-models.py`. Alias
создаёт и выдаёт тот же скрипт (на сервере общие alias `gemini-4-*` идут через
провайдер `antigravity`).

**Устройство.** Настройка пишется в профиль режима third-party inference
(3P): `configLibrary\<uuid>.json`, `configLibrary\_meta.json` и
`claude_desktop_config.json` (`deploymentMode: "3p"`) в папке `Claude-3p`. Ключ
проверяется запросом `GET /v1/models`, затем пробным `POST /v1/messages` к
модели, которая ключу выдана (по очереди Haiku, Sonnet, Opus, alias на `-claude-code`,
первая модель из списка). Если ни одна не выдана, установщик пишет «Ключ принят,
но ни одной модели ему не выдано». CPA отвечает `401` и на неверный ключ, и на
модель, которая ключу не выдана.

- **Mac:** источник — Homebrew cask API `formulae.brew.sh/api/cask/claude.json`.
  Проверки: SHA256, bundle id, `codesign`, Team ID `Q6L2SF6YDW`, `spctl`
  (`Notarized Developer ID`). Права файлов `600`, каталогов `700`.
- **Windows:** источник — пакет MSIX с `downloads.claude.ai`; адрес и SHA256 из
  манифеста winget. Проверки: SHA256, имя пакета и идентификатор издателя
  `pzs8sxrjxfjjc`, подпись Authenticode (`Valid`, Anthropic), затем сама
  Windows при установке. Ставится на пользователя, права администратора не
  нужны. Старая установка `.exe` (Squirrel) не даёт просмотра файлов и Cowork
  (`msix_required`), поэтому после подтверждения `[Y/n]` (или с `-Yes`) её
  удаляют командой `Update.exe --uninstall -s`, но только после того, как новый
  пакет скачан и проверен. Без окна (нет интерактивного ввода) и без `-Yes`
  старая установка остаётся, а скрипт предупреждает. Для просмотра файлов и Cowork нужна ещё
  Virtual Machine Platform (`hcs_not_available`, если её нет). Установщик
  определяет её по `Win32_OptionalFeature` или службе `vmcompute`. Если
  компонента нет, он после подтверждения `[Y/n]` включает его командой
  `dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart`
  в окне с запросом прав администратора (код 0 или 3010 считается успехом) и
  просит перезагрузиться. Без подтверждения (с `-Yes` или без окна) компонент не
  трогается. Папка настроек —
  `%LOCALAPPDATA%\Claude-3p`; на Windows 10 с MSIX может быть в
  `%LOCALAPPDATA%\Packages\Claude_pzs8sxrjxfjjc\LocalCache\Local\Claude-3p`.
- **Кодировка:** `install.ps1` сохранён в UTF-8 без BOM. Команды запуска
  скачивают файл как байты и читают их как UTF-8: обычный `irm` в Windows
  PowerShell 5.1 читает файл из выпуска (его отдают без указания кодировки) как
  Latin-1, и русский текст превращается в «кракозябры». Скачанную копию
  запускайте так:
  `& ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 .\install.ps1)))`.

</details>

## Для разработчиков

Как предложить изменение, читайте в [CONTRIBUTING.md](CONTRIBUTING.md). История
изменений — в [CHANGELOG.md](CHANGELOG.md).

```bash
bash tests/test-script.sh   # Mac и Linux (включая тесты моделей и настроек)
shellcheck -x install.sh tests/*.sh
```

```powershell
./tests/test-windows.ps1   # Windows PowerShell 5.1 или PowerShell 7
```

CI запускает ShellCheck, PSScriptAnalyzer, тесты и пробный запуск на macOS и
Windows. Проверка `windows-e2e` проходит весь путь пользователя на настоящем
сервере Windows без настоящего ключа: скачивает пакет Claude, проверяет и
устанавливает его, подключает к поддельному CPA на `127.0.0.1`, запускает
приложение, запускает установщик второй раз и сохраняет снимок экрана (в
артефактах запуска). Тесты работают во временной домашней папке и не читают
ваши настройки.

## Лицензия

[MIT](LICENSE)
