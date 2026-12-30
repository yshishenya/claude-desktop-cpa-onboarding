<#
  claude-desktop-cpa (Windows)

  Installs or updates Claude Desktop (MSIX) on Windows and configures its
  native "third-party inference" (3P) mode to use CPA.

  Design notes:
  - 3P data lives in %LOCALAPPDATA%\Claude-3p (Anthropic docs). With the MSIX
    package on Windows builds before 22000 it can instead be at
    %LOCALAPPDATA%\Packages\Claude_pzs8sxrjxfjjc\LocalCache\Local\Claude-3p.
  - Gateway config: Claude-3p\configLibrary\<uuid>.json, selected by
    configLibrary\_meta.json:appliedId. Claude-3p\claude_desktop_config.json
    holds deploymentMode = "3p".
  - Install source: the official MSIX from downloads.claude.ai. The URL and
    SHA256 come from the winget manifest (microsoft/winget-pkgs). The package
    must be named "Claude" and its publisher must hash to the Anthropic
    publisher ID pzs8sxrjxfjjc; Windows verifies the signature on install.
  - Never downgrades. A legacy .exe install is left alone (it updates itself).
  - The CPA key is never printed and never passed on a command line. Keys
    from Claude Code / Codex settings are reused only when those settings
    already point at the same CPA host.
  - Works in Windows PowerShell 5.1 and PowerShell 7. Safe for `irm | iex`:
    it never calls `exit` in that case, so the user's window stays open.
  - Encoding: this file is UTF-8 WITHOUT a BOM, because a BOM would reach `iex`
    as a stray character and break parsing. Do NOT load it with `irm`: GitHub
    serves release assets as application/octet-stream without a charset, and
    Windows PowerShell 5.1 then decodes the text as Latin-1 (mojibake). Download
    the bytes and decode them as UTF-8 (see the commands below).
    Windows PowerShell 5.1 also reads a BOM-less file in the ANSI code page,
    so a downloaded copy must be run as:
      & ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 .\install.ps1)))
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$DryRun,
    [switch]$ConfigureOnly,
    [switch]$NoUpdate,
    [switch]$NoRestart,
    [switch]$WithChat,
    [switch]$CodeOnly,
    [switch]$WithExtensions,
    [switch]$NoExtensions,
    [switch]$KeepTelemetry,
    [switch]$NoClaudeCode,
    [switch]$Force,
    [switch]$Yes,
    [switch]$AskKey,
    [switch]$WithMainModels,
    [switch]$ClaudeOnly,
    [switch]$ListModels,
    [switch]$VerifyDownload,
    [switch]$SyncModels,
    [switch]$NoAutoSync,
    [switch]$Help,
    [string[]]$AddModel = @(),
    [string[]]$RemoveModel = @(),
    [string]$Key = '',
    [string]$BaseUrl = 'https://cpa.2brain.pro'
)

# Claude Desktop silently drops inferenceModels whose names contain another
# vendor's name. Keep in sync with NON_ANTHROPIC in install.sh (a test checks it).
$script:CpaNonAnthropicPattern = 'ark-code|astron|command-r|deepseek|doubao|gemini|gemma|glm|gpt|grok|' +
    'hermes|hy3|kimi|lfm|\bling\b|llama|longcat|mimo|minimax|mistral|' +
    'mixtral|moonshot|nemotron|openai|phi-|qianfan|qwen|tc-code|\bunic\b|' +
    'yi-|stepfun|step-3|seed-|bytedance|hunyuan|granite|amazon\.nova|nova-|' +
    'devstral|ministral|ernie|codex|arcee|trinity|abab|phi\d|\bk2\.|\bm2\.|' +
    'jamba|arctic|solar|mercury|zamba|kat-coder|\bds-|dpsk/'

$script:CpaConst = @{
    PackageName   = 'Claude'
    PublisherId   = 'pzs8sxrjxfjjc'
    PackageFamily = 'Claude_pzs8sxrjxfjjc'
    ProfileName   = 'CPA'
    ModelHaiku    = 'claude-haiku-5-5'
    ModelSonnet   = 'claude-sonnet-5-6'
    ModelOpus     = 'claude-opus-5-6'
    # Added to the list only when the key can use it (see Resolve-CpaFable).
    FableModel    = @{ name = 'claude-fable-5-2'; label = 'Claude Fable 5.2'; tier = 'fable' }
    ClaudeCodeBackupsKept = 3
    Models        = @(
        @{ name = 'claude-sonnet-5-6'; label = 'Claude Sonnet 5.6'; tier = 'sonnet' },
        @{ name = 'claude-opus-5-6';   label = 'Claude Opus 5.6';   tier = 'opus' },
        @{ name = 'claude-haiku-5-5';  label = 'Claude Haiku 5.5';  tier = 'haiku' }
    )
    # Old default aliases that were deleted from the CPA server. Every run removes
    # them from models.json, so Claude Desktop does not list models that now answer 401.
    LegacyAliases = @('opus-6-2-astra-cpa', 'sonnet-6-2-sol-cpa', 'haiku-6-luna-cpa', 'sonnet-4-argon-cpa', 'opus-hydrogen-4-claude-code')
    ModelTiers    = @('fable', 'mythos', 'opus', 'haiku', 'sonnet')
    ModelKeys     = @('name', 'labelOverride', 'supports1m', 'prefer1m', 'anthropicFamilyTier', 'isFamilyDefault', 'behavesAs', 'maxEffort')
    NonAnthropicRegex = [regex]::new($script:CpaNonAnthropicPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    # Main non-Claude models. Keep in sync with MAIN_MODEL_SPECS in install.sh
    # and scripts/sync-cpa-main-models.py (a test checks install.sh).
    MainModels    = @(
        @{ name = 'opus-astra-6-3-claude-code';    label = 'GPT 6.3 Astra'; behavesAs = 'claude-opus-5-6' },
        @{ name = 'opus-astra-6-2-claude-code';    label = 'GPT 6.2 Astra'; behavesAs = 'claude-opus-5-6' },
        @{ name = 'sonnet-sol-6-2-claude-code';    label = 'GPT 6.2 Sol';   behavesAs = 'claude-sonnet-5' },
        @{ name = 'sonnet-terra-6-1-claude-code';  label = 'GPT 6.1 Terra'; behavesAs = 'claude-sonnet-5' },
        @{ name = 'haiku-luna-6-claude-code';      label = 'GPT-6 Luna';    behavesAs = 'claude-haiku-5-5' },
        @{ name = 'sonnet-neon-4-claude-code';     label = 'Gemini 4 Neon';     behavesAs = 'claude-sonnet-5' },
        @{ name = 'sonnet-carbon-4-claude-code';   label = 'Gemini 4 Carbon';   behavesAs = 'claude-sonnet-5' },
        @{ name = 'haiku-helium-4-claude-code';    label = 'Gemini 4 Helium';   behavesAs = 'claude-haiku-5-5' },
        @{ name = 'haiku-flash-4-1-claude-code';   label = 'DeepSeek V4.1 Flash'; behavesAs = 'claude-haiku-5-5' }
    )
    CaskUrl       = 'https://formulae.brew.sh/api/cask/claude.json'
    WingetRaw     = 'https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/a/Anthropic/Claude'
    WingetApi     = 'https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/a/Anthropic/Claude'
    DownloadHost  = 'downloads.claude.ai'
    ClaudeCodeReleasesUrl = 'https://downloads.claude.ai/claude-code-releases'
}

$script:Opt = @{
    Check          = [bool]$Check
    DryRun         = [bool]$DryRun
    ConfigureOnly  = [bool]$ConfigureOnly
    NoUpdate       = [bool]$NoUpdate
    NoRestart      = [bool]$NoRestart
    WithChat       = [bool]$WithChat   # deprecated: accepted, does nothing (Chat is part of desktopHome=standard)
    CodeOnly       = [bool]$CodeOnly
    WithExtensions = (-not [bool]$NoExtensions)   # on by default
    WithExtensionsLegacy = [bool]$WithExtensions  # deprecated: accepted, does nothing (extensions are on by default)
    KeepTelemetry  = [bool]$KeepTelemetry
    NoClaudeCode   = [bool]$NoClaudeCode
    Force          = [bool]$Force
    Yes            = [bool]$Yes
    AskKey         = [bool]$AskKey
    MainModels     = $(if ($WithMainModels) { $true } else { -not $ClaudeOnly })
    ListModels     = [bool]$ListModels
    AddModel       = @($AddModel | Where-Object { $_ })
    RemoveModel    = @($RemoveModel | Where-Object { $_ })
    VerifyDownload = [bool]$VerifyDownload
    SyncModels     = [bool]$SyncModels
    AutoSync       = (-not [bool]$NoAutoSync)   # on by default
    Help           = [bool]$Help
    Key            = [string]$Key
    BaseUrl        = [string]$BaseUrl
}

$script:CpaSyncConst = @{
    TaskName    = 'claude-cpa-model-sync'
    ReleaseBase = 'https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download'
}
$script:CpaKey = ''
$script:CpaKeySource = ''
# Set to $true by Resolve-CpaFable when the key can use claude-fable-5-2.
$script:CpaFableOk = $false
# Claude models the key can use (true until a probe shows a definite refusal).
$script:CpaClaudeOk = @{ 'claude-sonnet-5-6' = $true; 'claude-opus-5-6' = $true; 'claude-haiku-5-5' = $true }
$script:CpaMainAdded = @()
$script:CpaMainSkipped = @()
$script:CpaMainProbedOk = @{}
# Main CPA models the key can use in Claude Code / Orca (name -> $true/$false); filled by Resolve-CpaGoogleModel.
$script:CpaGoogleOk = @{}
$script:CpaGoogleAdded = @()
$script:CpaGoogleSkipped = @()
$script:CpaRebootNeeded = $false

# --- output ------------------------------------------------------------------

function Write-CpaLog {
    param([string]$Message = '')
    Write-Host $Message
}

function Write-CpaWarn {
    param([string]$Message)
    Write-Host ('WARN: ' + $Message) -ForegroundColor Yellow
}

function Stop-Cpa {
    param([string]$Message)
    throw [System.InvalidOperationException]::new($Message)
}

function Show-CpaUsage {
    Write-Host @'
claude-desktop-cpa — установка/обновление Claude Desktop на Windows и настройка CPA.

Запуск одной командой (PowerShell):
  iex ([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://raw.githubusercontent.com/yshishenya/claude-desktop-cpa-onboarding/main/install.ps1')))

Запуск с параметрами без скачивания файла:
  & ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('<адрес install.ps1>'))))) -Check

Запуск скачанной копии (так PowerShell правильно прочитает русский текст):
  & ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 .\install.ps1))) -Check

Параметры:
  -Check           Только проверить состояние, ничего не менять.
  -DryRun          Показать план действий, ничего не менять.
  -ConfigureOnly   Не устанавливать и не обновлять приложение.
  -NoUpdate        Не обновлять приложение.
  -NoRestart       Записать настройку, но не запускать Claude.
  -CodeOnly        Только вкладка Code: скрыть Chat, Cowork и Artifacts
                   (desktopHome=off). По умолчанию включён режим standard.
  -WithChat        Устарело и ничего не делает: Chat входит в режим standard.
  -NoExtensions    Не разрешать расширения Claude Desktop (.dxt, .mcpb).
                   По умолчанию они разрешены, как в настройках автора.
                   Расширение запускает код, поэтому ставьте только доверенные.
  -WithExtensions  Устарело: расширения и так включены по умолчанию.
  -KeepTelemetry   Не блокировать телеметрию Claude Desktop и Claude Code.
  -NoClaudeCode    Не устанавливать CLI Claude Code (claude) и не трогать
                   %USERPROFILE%\.claude\settings.json.
  -WithMainModels  Добавить основные модели CPA (включено по умолчанию).
  -ClaudeOnly      Не добавлять основные модели CPA (GPT, Gemini, DeepSeek).
                   Модели, добавленные раньше, остаются в списке; чтобы
                   убрать их, используйте -RemoveModel.
  -ListModels      Показать модели Claude, доступные ключу CPA.
  -AddModel SPEC   Добавить модель в список Claude. SPEC: ID, ID=Подпись
                   или ID=Подпись=Claude-модель. Можно несколько через запятую.
                   Пример: -AddModel 'claude-opus-4-8=Opus 4.8'
  -RemoveModel ID  Убрать модель, добавленную через -AddModel.
  -Yes             Не задавать вопросов (если ключ уже найден). Старая версия
                   Claude Desktop (.exe) заменяется на новую без вопроса.
  -AskKey          Не искать сохранённый ключ, а спросить новый
                   (например, после замены или отзыва ключа).
  -Force           Записать настройку, даже если проверка ключа не прошла.
  -Key KEY         CPA API-ключ. Ключ, набранный в команде, остаётся
                   в истории PowerShell; безопаснее ввести его по запросу.
  -BaseUrl URL     Адрес CPA (по умолчанию https://cpa.2brain.pro).
  -NoAutoSync      Не включать (и выключить уже включённое) автообновление
                   списка моделей. См. «Автообновление списка моделей».
  -SyncModels      Один раз сверить список моделей с CPA и выйти (так
                   запускается задача планировщика; Claude должен быть закрыт).
  -VerifyDownload  Только скачать и проверить установщик (для проверок CI).
  -Help            Эта справка.

Ключ ищется в таком порядке:
  1. -Key
  2. переменная окружения CPA_API_KEY
  3. текущий профиль Claude-3p, если он смотрит на тот же адрес CPA
  4. %USERPROFILE%\.claude\settings.json (ANTHROPIC_AUTH_TOKEN / ANTHROPIC_API_KEY),
     только если ANTHROPIC_BASE_URL указывает на тот же адрес CPA
  5. %USERPROFILE%\.codex\config.toml, только из раздела провайдера, у которого
     base_url указывает на тот же адрес CPA
  6. ввод по запросу
Ключи для других сервисов (например, прямые ключи Anthropic или OpenAI)
не используются и никуда не отправляются.

Список моделей:
  - по умолчанию: claude-sonnet-5-6, claude-opus-5-6, claude-haiku-5-5 и
    claude-fable-5-2 (если ключ его открывает);
  - -AddModel добавляет модель в inferenceModels и сохраняет выбор в
    %LOCALAPPDATA%\claude-desktop-cpa\models.json, поэтому повторный запуск
    установщика его не потеряет;
  - для моделей не от Anthropic нужен alias с «claude-» или названием
    семейства (sonnet, haiku) в имени, опубликованный в CPA; третий элемент
    задаёт Claude-модель, чьи лимиты и уровни effort использовать:
    ID=Подпись=claude-sonnet-5;
  - по умолчанию добавляются основные модели CPA (GPT 6.3 Astra, GPT 6.2 Astra,
    GPT 6.2 Sol, GPT 6.1 Terra, GPT-6 Luna; alias вида opus-astra-6-3-claude-code), но только те, к которым
    есть доступ у ключа; alias для них администратор создаёт один раз на
    сервере скриптом scripts/sync-cpa-main-models.py;
  - после изменения списка Claude нужно перезапустить.

Автообновление списка моделей (включено по умолчанию, выключить: -NoAutoSync):
  - Claude Desktop показывает только модели из своего списка, поэтому новый
    alias сам не появится. Задача планировщика «claude-cpa-model-sync» раз в
    час и при входе сверяет список с CPA: добавляет новые alias вида
    opus|sonnet|haiku-<имя>-claude-code и убирает исчезнувшие. Остальное в
    профиле не трогается;
  - работает только пока Claude закрыт; если CPA не отвечает или не принял
    ключ, список остаётся как был;
  - ключ берётся из профиля, а если приложение его зашифровало, из
    %USERPROFILE%\.claude\settings.json или .codex\config.toml для того же
    адреса CPA; он отправляется только на адрес из профиля;
  - копия установщика лежит в %LOCALAPPDATA%\claude-desktop-cpa\sync, журнал:
    %LOCALAPPDATA%\claude-desktop-cpa\sync.log; без -ClaudeOnly задача сама
    добавляет и GPT-модели, с -ClaudeOnly только убирает исчезнувшие.

Что настраивается:
  %LOCALAPPDATA%\Claude-3p\configLibrary\<uuid>.json
  %LOCALAPPDATA%\Claude-3p\configLibrary\_meta.json
  %LOCALAPPDATA%\Claude-3p\claude_desktop_config.json
  CLI Claude Code (%USERPROFILE%\.local\bin\claude.exe, для терминала и Orca;
  пропускается с -ConfigureOnly и -NoClaudeCode)
  %USERPROFILE%\.claude\settings.json (Claude Code и агент Claude в Orca; перед
  правкой делается копия settings.json.bak-cpa-*, ваши прочие настройки сохраняются)

Настройки профиля Claude Desktop (кроме моделей):
  - desktopHome=standard (Chat, анализ файлов, Cowork), с -CodeOnly: off;
  - модель по умолчанию - первая в списке (Sonnet 5.6), новые сессии всегда
    начинаются с неё; уровень effort по умолчанию - high;
  - Artifacts с Design, Slides и design systems, Project coordinator;
  - блокировка телеметрии и необязательных сервисов Anthropic;
  - автообновления Claude остаются включёнными.

Claude Code (%USERPROFILE%\.claude\settings.json):
  - адрес CPA, ключ и модели по умолчанию записываются всегда;
  - остальное (модель sonnet, effort по моделям, запасные модели) ставится,
    только если у вас этого ещё не задано;
  - ключ других сервисов (ANTHROPIC_API_KEY) из этого файла не используется
    и не отправляется в CPA.

Важно:
  - Основной режим - вкладка Code: она работает через CPA. Chat и Cowork
    включены профилем standard; если Chat просит войти в claude.ai, работайте
    во вкладке Code или запустите установку с -CodeOnly.
  - Первый запуск Code скачивает runtime Claude Code; это не авторизация.
'@
}

# --- small helpers -------------------------------------------------------------

function Get-CpaUrlHost {
    param([string]$Url)
    if (-not $Url) { return '' }
    try { return ([uri]$Url).Host.ToLowerInvariant() } catch { return '' }
}

function Get-CpaFingerprint {
    param([string]$Value)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Value))
    } finally { $sha.Dispose() }
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 8)
}

# Windows package publisher ID: Crockford base32 of the first 8 bytes of
# SHA-256 over the UTF-16LE publisher string (65 bits, zero-padded).
function Get-CpaPublisherId {
    param([string]$Publisher)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash([System.Text.Encoding]::Unicode.GetBytes($Publisher))
    } finally { $sha.Dispose() }
    $bits = ''
    for ($i = 0; $i -lt 8; $i++) { $bits += [Convert]::ToString($hash[$i], 2).PadLeft(8, '0') }
    $bits += '0'
    $alphabet = '0123456789abcdefghjkmnpqrstvwxyz'
    $out = ''
    for ($i = 0; $i -lt 65; $i += 5) { $out += $alphabet[[Convert]::ToInt32($bits.Substring($i, 5), 2)] }
    return $out
}

function ConvertTo-CpaVersion {
    param([string]$Text)
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, '\d+(\.\d+){1,3}')
    if (-not $m.Success) { return $null }
    try { return [version]$m.Value } catch { return $null }
}

function Test-CpaInteractive {
    try {
        return ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected)
    } catch { return $false }
}

function Read-CpaSecret {
    param([string]$Prompt)
    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Read-CpaJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if (-not $text -or -not $text.Trim()) { return $null }
        return ($text | ConvertFrom-Json)
    } catch { return $null }
}

function Set-CpaProp {
    param($Object, [string]$Name, $Value)
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Write-CpaJsonFile {
    param([string]$Path, $Object)
    $json = ConvertTo-Json -InputObject $Object -Depth 20
    $tmp = $Path + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $json + "`n", (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Initialize-CpaNetwork {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { Write-Verbose 'TLS 1.2 is already the default.' }
    Add-Type -AssemblyName System.Net.Http
}

# Returns @{ Status = <int>; Body = <string> }. Status 0 means a network error.
function Invoke-CpaHttp {
    param(
        [string]$Method = 'GET',
        [string]$Url,
        [hashtable]$Headers = @{},
        [string]$Body = $null,
        [int]$TimeoutSec = 25
    )
    $client = New-Object System.Net.Http.HttpClient
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    try {
        $request = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::new($Method)), $Url
        $null = $request.Headers.TryAddWithoutValidation('User-Agent', 'claude-desktop-cpa-onboarding')
        foreach ($name in $Headers.Keys) { $null = $request.Headers.TryAddWithoutValidation($name, [string]$Headers[$name]) }
        if ($null -ne $Body -and $Body -ne '') {
            $request.Content = New-Object System.Net.Http.StringContent $Body, ([System.Text.Encoding]::UTF8), 'application/json'
        }
        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        return @{ Status = [int]$response.StatusCode; Body = $text }
    } catch {
        return @{ Status = 0; Body = '' }
    } finally {
        $client.Dispose()
    }
}

# --- platform and app detection -------------------------------------------------

function Test-CpaPlatform {
    $onWindows = ($env:OS -eq 'Windows_NT')
    if (-not $onWindows) { Stop-Cpa 'Этот скрипт предназначен для Windows. Для macOS используйте install.sh.' }
    $build = [Environment]::OSVersion.Version.Build
    if ($build -lt 19041) {
        Stop-Cpa ("Нужна Windows 10 версии 2004 (сборка 19041) или новее; у вас сборка $build.")
    }
}

function Get-CpaArch {
    $arch = $env:PROCESSOR_ARCHITEW6432
    if (-not $arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
    if ($arch -eq 'ARM64') { return 'arm64' }
    return 'x64'
}

$script:CpaAppxReady = $false
function Initialize-CpaAppx {
    if ($script:CpaAppxReady) { return }
    try {
        $null = Get-AppxPackage -Name 'Microsoft.WindowsStore' -ErrorAction Stop
    } catch {
        # PowerShell 7 on some Windows builds can only load Appx through the
        # Windows PowerShell compatibility layer.
        Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue -ErrorAction Stop
    }
    $script:CpaAppxReady = $true
}

function Get-CpaMsixPackage {
    try {
        Initialize-CpaAppx
        return (Get-AppxPackage -Name $script:CpaConst.PackageName -ErrorAction Stop |
            Where-Object { $_.PackageFamilyName -eq $script:CpaConst.PackageFamily } |
            Select-Object -First 1)
    } catch { return $null }
}

function Get-CpaLegacyInstall {
    $exe = Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { return $null }
    $version = $null
    try {
        $reg = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AnthropicClaude' -ErrorAction Stop
        $version = ConvertTo-CpaVersion $reg.DisplayVersion
    } catch { $version = $null }
    if (-not $version) { $version = ConvertTo-CpaVersion (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion }
    return @{ Kind = 'legacy'; Version = $version; Path = $exe; Package = $null }
}

# Returns @{ Kind = 'msix' | 'legacy'; Version; Path; Package } or $null.
function Get-CpaInstalledApp {
    $pkg = Get-CpaMsixPackage
    if ($pkg) {
        return @{ Kind = 'msix'; Version = (ConvertTo-CpaVersion ([string]$pkg.Version)); Path = $pkg.InstallLocation; Package = $pkg }
    }
    return (Get-CpaLegacyInstall)
}

function Get-CpaSupportDir {
    $local = Join-Path $env:LOCALAPPDATA 'Claude-3p'
    $packaged = Join-Path $env:LOCALAPPDATA ('Packages\' + $script:CpaConst.PackageFamily + '\LocalCache\Local\Claude-3p')
    foreach ($dir in @($local, $packaged)) {
        if (Test-Path -LiteralPath (Join-Path $dir 'configLibrary')) { return $dir }
    }
    foreach ($dir in @($local, $packaged)) {
        if (Test-Path -LiteralPath $dir) { return $dir }
    }
    if ([Environment]::OSVersion.Version.Build -lt 22000 -and (Get-CpaMsixPackage)) { return $packaged }
    return $local
}

# --- install source ------------------------------------------------------------------

# Parses the "Installers:" list of a winget installer manifest.
function ConvertFrom-CpaWingetInstaller {
    param([string]$Text)
    $entries = New-Object System.Collections.ArrayList
    $current = $null
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw
        if ($line -match '^- ') {
            if ($current) { $null = $entries.Add($current) }
            $current = @{}
            $line = '  ' + $line.Substring(2)
        }
        if ($null -ne $current -and $line -match '^ {2}([A-Za-z0-9]+):\s*(.*)$') {
            $current[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
        }
    }
    if ($current) { $null = $entries.Add($current) }
    return $entries.ToArray()
}

# Returns @{ Version; Url; Sha256; Source } for the newest official MSIX.
function Get-CpaLatestArtifact {
    $arch = Get-CpaArch
    $version = $null
    $cask = Invoke-CpaHttp -Url $script:CpaConst.CaskUrl -TimeoutSec 20
    if ($cask.Status -eq 200) {
        try { $version = ([string]($cask.Body | ConvertFrom-Json).version).Split(',')[0] } catch { $version = $null }
    }

    $manifest = $null
    if ($version) {
        $r = Invoke-CpaHttp -Url ('{0}/{1}/Anthropic.Claude.installer.yaml' -f $script:CpaConst.WingetRaw, $version) -TimeoutSec 20
        if ($r.Status -eq 200) { $manifest = $r.Body }
    }
    if (-not $manifest) {
        $list = Invoke-CpaHttp -Url $script:CpaConst.WingetApi -TimeoutSec 20
        if ($list.Status -eq 200) {
            try {
                $latest = @($list.Body | ConvertFrom-Json) |
                    Where-Object { $_.type -eq 'dir' -and (ConvertTo-CpaVersion $_.name) } |
                    Sort-Object { ConvertTo-CpaVersion $_.name } -Descending |
                    Select-Object -First 1
                if ($latest) {
                    $version = $latest.name
                    $r = Invoke-CpaHttp -Url ('{0}/{1}/Anthropic.Claude.installer.yaml' -f $script:CpaConst.WingetRaw, $version) -TimeoutSec 20
                    if ($r.Status -eq 200) { $manifest = $r.Body }
                }
            } catch { $manifest = $null }
        }
    }

    if ($manifest) {
        $entry = ConvertFrom-CpaWingetInstaller $manifest |
            Where-Object { $_['Architecture'] -eq $arch -and $_['InstallerType'] -eq 'msix' } |
            Select-Object -First 1
        if ($entry -and $entry['InstallerUrl'] -and (Get-CpaUrlHost $entry['InstallerUrl']) -eq $script:CpaConst.DownloadHost -and $entry['InstallerUrl'].StartsWith('https://')) {
            return @{ Version = (ConvertTo-CpaVersion $version); Url = $entry['InstallerUrl']; Sha256 = $entry['InstallerSha256']; Source = 'winget' }
        }
    }

    # Official download link without a published checksum: the package
    # identity and signature checks below still apply.
    return @{ Version = $null; Url = ('https://claude.ai/api/desktop/win32/{0}/msix/latest/redirect' -f $arch); Sha256 = $null; Source = 'claude.ai' }
}

function Get-CpaMsixIdentity {
    param([string]$Path)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $zip.GetEntry('AppxManifest.xml')
        if (-not $entry) { Stop-Cpa 'В установщике нет AppxManifest.xml: это не пакет MSIX.' }
        $reader = New-Object System.IO.StreamReader ($entry.Open())
        try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    $id = $xml.Package.Identity
    return @{
        Name         = [string]$id.Name
        Publisher    = [string]$id.Publisher
        Version      = (ConvertTo-CpaVersion ([string]$id.Version))
        Architecture = [string]$id.ProcessorArchitecture
    }
}

# Throws unless the file is the official Anthropic Claude MSIX.
function Test-CpaArtifact {
    param([string]$Path, [string]$Sha256)
    if ($Sha256) {
        $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        if ($actual -ne $Sha256) { Stop-Cpa 'Контрольная сумма установщика не совпала; установка отменена.' }
        Write-CpaLog '  Контрольная сумма SHA256: OK'
    } else {
        Write-CpaWarn 'Для этого файла нет опубликованной контрольной суммы; проверяю подпись и издателя.'
    }

    $identity = Get-CpaMsixIdentity $Path
    if ($identity.Name -ne $script:CpaConst.PackageName) {
        Stop-Cpa ("Установщик не похож на Claude Desktop (пакет: $($identity.Name)).")
    }
    $publisherId = Get-CpaPublisherId $identity.Publisher
    if ($publisherId -ne $script:CpaConst.PublisherId) {
        Stop-Cpa ("Установщик выпущен не Anthropic (издатель: $($identity.Publisher)).")
    }
    Write-CpaLog ('  Издатель: ' + $identity.Publisher + ' — OK')

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    switch ([string]$signature.Status) {
        'Valid' {
            $subject = [string]$signature.SignerCertificate.Subject
            if ($subject -notmatch 'Anthropic') { Stop-Cpa ("Установщик подписан не Anthropic ($subject).") }
            Write-CpaLog '  Цифровая подпись: OK'
        }
        { $_ -in @('NotSigned', 'HashMismatch', 'NotTrusted') } {
            Stop-Cpa ("Цифровая подпись установщика не прошла проверку ($($signature.Status)).")
        }
        default {
            Write-CpaLog '  Цифровую подпись Windows проверит при установке пакета.'
        }
    }
    return $identity
}

function Save-CpaArtifact {
    param([string]$Url, [string]$Directory)
    $file = Join-Path $Directory 'Claude.msix'
    Write-CpaLog ('Скачиваю Claude Desktop: ' + $Url)
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $Url -OutFile $file -UseBasicParsing -TimeoutSec 1800
    } catch {
        Stop-Cpa ('Не удалось скачать установщик: ' + $_.Exception.Message)
    } finally { $ProgressPreference = $old }
    return $file
}

function New-CpaTempDir {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('claude-cpa-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $dir
    return $dir
}

# Is the installed app at least this version? True when the version is unknown.
function Test-CpaAppHasVersion {
    param([string]$Minimum)
    $app = Get-CpaInstalledApp
    if (-not $app -or -not $app.Version) { return $true }
    return ($app.Version -ge [version]$Minimum)
}

# May the old .exe build be replaced? Yes with -Yes, otherwise ask; with no window and
# no -Yes the old app is left alone.
function Confirm-CpaLegacyReplace {
    if ($script:Opt.Yes) { return $true }
    if (-not (Test-CpaInteractive)) { return $false }
    $answer = Read-Host 'Установлена старая версия Claude Desktop. Заменить её на новую? Настройки и данные останутся на диске. [Y/n]'
    return ($answer -notmatch '^\s*(n|no|н|нет)\s*$')
}

# Removes the old Squirrel build with its own uninstaller. Returns $true when claude.exe is gone.
function Uninstall-CpaLegacyApp {
    param($Legacy)
    $root = Split-Path -Parent $Legacy.Path
    $updater = Join-Path $root 'Update.exe'
    if (-not (Test-Path -LiteralPath $updater -PathType Leaf)) { return $false }
    try {
        $null = Start-Process -FilePath $updater -ArgumentList @('--uninstall', '-s') -Wait -PassThru -ErrorAction Stop
    } catch {
        Write-CpaWarn ('Удаление старой версии не запустилось: ' + $_.Exception.Message)
        return $false
    }
    for ($i = 0; $i -lt 40; $i++) {
        if (-not (Test-Path -LiteralPath $Legacy.Path -PathType Leaf)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Install-CpaApp {
    $app = Get-CpaInstalledApp
    if ($app -and $script:Opt.NoUpdate) {
        Write-CpaLog ("Claude Desktop $($app.Version) установлен; обновление отключено.")
        return
    }
    # The old .exe build lacks Claude's workspace (file previews, Cowork) and newer settings.
    # Replace it with the current MSIX, but only after the new package is downloaded and
    # verified, so a failed download never leaves the person without the app.
    $legacy = $null
    if ($app -and $app.Kind -eq 'legacy') {
        if (-not (Confirm-CpaLegacyReplace)) {
            Write-CpaWarn 'Установлена старая версия Claude Desktop (установщик .exe). Ей не хватает рабочего пространства (просмотр файлов, Cowork) и новых настроек.'
            Write-CpaWarn 'Чтобы перейти на новую версию, запустите скрипт ещё раз и согласитесь на замену (или добавьте -Yes).'
            return
        }
        Write-CpaLog ("Найдена старая версия Claude Desktop $($app.Version) (установщик .exe). Заменю её на новую.")
        $legacy = $app
        $app = $null
    }

    $latest = Get-CpaLatestArtifact
    if ($app -and $latest.Version -and $app.Version -and -not ($latest.Version -gt $app.Version)) {
        Write-CpaLog ("Установлено $($app.Version), последняя версия $($latest.Version) — обновление не требуется.")
        return
    }

    $tmp = New-CpaTempDir
    try {
        $file = Save-CpaArtifact -Url $latest.Url -Directory $tmp
        Write-CpaLog 'Проверяю подлинность установщика...'
        $identity = Test-CpaArtifact -Path $file -Sha256 $latest.Sha256
        if ($app -and $app.Version -and $identity.Version -and -not ($identity.Version -gt $app.Version)) {
            Write-CpaLog ("Установлено $($app.Version), в установщике $($identity.Version) — обновление не требуется.")
            return
        }
        if ($app) { Write-CpaLog ("Обновляю Claude Desktop: $($app.Version) -> $($identity.Version)") }
        else { Write-CpaLog ("Устанавливаю Claude Desktop $($identity.Version)...") }

        if ($legacy) {
            Stop-CpaApp
            if (-not (Uninstall-CpaLegacyApp $legacy)) {
                Stop-Cpa 'Не удалось удалить старую версию Claude Desktop. Удалите её в «Параметры → Приложения» и запустите скрипт снова.'
            }
            Write-CpaLog 'Старая версия удалена. Ваши настройки и данные остались на диске.'
        }

        Initialize-CpaAppx
        $elevatedInstall = $false
        try {
            Add-AppxPackage -Path $file -ForceApplicationShutdown -ErrorAction Stop
        } catch {
            $msg = $_.Exception.Message
            if ($msg -match '0x80073CFF') {
                Stop-Cpa 'Windows запрещает устанавливать приложения не из Microsoft Store (ошибка 0x80073CFF). Попросите администратора разрешить установку доверенных приложений и запустите скрипт снова.'
            }
            if ($msg -notmatch '0x80073D28') {
                Stop-Cpa ('Windows не смогла установить Claude Desktop: ' + $msg)
            }
            # The package ships a Windows service, so a plain user may not register it: retry elevated.
            if (-not (Install-CpaPackageElevated $file)) {
                Stop-Cpa 'Для установки Claude Desktop нужны права администратора (ошибка 0x80073D28). Закройте это окно, откройте PowerShell через правый щелчок «Запуск от имени администратора» и вставьте команду снова. Если прав администратора нет, попросите помощи у ИТ.'
            }
            $elevatedInstall = $true
        }
        $installed = Get-CpaMsixPackage
        if (-not $installed -and $elevatedInstall) {
            # A different administrator account at the Windows prompt installs the app for that account only.
            Stop-Cpa 'Claude установился для другой учётной записи (той, чей пароль администратора вы ввели), а не для вашей. Откройте PowerShell из своей учётной записи через «Запуск от имени администратора» (если она в группе администраторов) и вставьте команду снова, либо попросите ИТ установить Claude для вас.'
        }
        if (-not $installed) { Stop-Cpa 'После установки пакет Claude не найден.' }
        Write-CpaLog ("Claude Desktop установлен: $($installed.Version).")
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Installs the MSIX in an elevated window (Windows shows its own "Yes/No" prompt).
# Returns $true when the elevated install exits with 0.
function Install-CpaPackageElevated {
    param([Parameter(Mandatory)][string]$Path)
    Write-CpaWarn 'Для установки нужны права администратора. Сейчас Windows покажет запрос: нажмите «Да».'
    $command = "Add-AppxPackage -Path '" + $Path.Replace("'", "''") + "' -ForceApplicationShutdown -ErrorAction Stop"
    try {
        # Windows PowerShell 5.1 has Add-AppxPackage built in; PowerShell 7 would need the compatibility layer.
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $run = Start-Process -FilePath $powershell -ArgumentList @('-NoProfile', '-Command', ('"' + $command + '"')) -Verb RunAs -Wait -PassThru -ErrorAction Stop
    } catch {
        Write-CpaWarn ('Установить с правами администратора не удалось: ' + $_.Exception.Message)
        return $false
    }
    return ($run.ExitCode -eq 0)
}

function Add-CpaLocalBinPath {
    $localBin = Join-Path $env:USERPROFILE '.local\bin'
    if (-not (Test-Path -LiteralPath $localBin -PathType Container)) { return }
    $parts = @($env:PATH -split ';' | Where-Object { $_ })
    if ($parts -notcontains $localBin) {
        $env:PATH = $localBin + ';' + $env:PATH
    }
}

# Finds an installed Claude Code CLI (`claude.exe`), excluding the Claude Desktop GUI app.
function Get-CpaClaudeCodeCli {
    $candidates = New-Object System.Collections.ArrayList
    $localBin = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
    if (Test-Path -LiteralPath $localBin -PathType Leaf) { $null = $candidates.Add($localBin) }
    foreach ($cmd in @(Get-Command 'claude.exe', 'claude.cmd', 'claude' -ErrorAction SilentlyContinue)) {
        $src = [string]$cmd.Source
        if (-not $src) { $src = [string]$cmd.Path }
        if (-not $src) { continue }
        if ($src -like '*\WindowsApps\*' -or $src -like '*\AnthropicClaude\*') { continue }
        if (-not $candidates.Contains($src)) { $null = $candidates.Add($src) }
    }
    foreach ($path in $candidates) {
        try {
            $out = (& $path --version 2>$null | Out-String).Trim()
            $ver = ConvertTo-CpaVersion $out
            if ($ver) { return @{ Path = $path; Version = $ver; Raw = $out } }
        } catch { $null = $_ }
    }
    return $null
}

# Installs or updates the official Claude Code CLI (`claude.exe`, used in terminal
# and by Orca). Never fails the whole run: on any error it warns and carries on.
function Install-CpaClaudeCodeCli {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) {
        Write-CpaWarn 'Claude Code CLI требует 64-разрядную Windows и PowerShell; установка CLI пропущена.'
        return
    }
    $installed = Get-CpaClaudeCodeCli
    if ($installed -and $script:Opt.NoUpdate) {
        Write-CpaLog ("Claude Code CLI $($installed.Version) установлен; обновление отключено.")
        Add-CpaLocalBinPath
        return
    }
    $releasesBase = $script:CpaConst.ClaudeCodeReleasesUrl
    $rVer = Invoke-CpaHttp -Url ($releasesBase + '/latest') -TimeoutSec 20
    $latestText = ([string]$rVer.Body).Trim()
    $latestVer = ConvertTo-CpaVersion $latestText
    if ($rVer.Status -ne 200 -or $latestText -notmatch '^\d+\.\d+\.\d+(-[^\s]+)?$' -or -not $latestVer) {
        if ($installed) {
            Write-CpaWarn ("Не удалось проверить обновление Claude Code CLI; оставляю установленную версию $($installed.Version).")
            Add-CpaLocalBinPath
        } else {
            Write-CpaWarn 'Не удалось получить версию Claude Code CLI; пропускаю установку команды claude (в Orca её можно поставить кнопкой Install).'
        }
        return
    }
    if ($installed -and -not ($latestVer -gt $installed.Version)) {
        Write-CpaLog ("Claude Code CLI $($installed.Version) установлен — обновление не требуется.")
        Add-CpaLocalBinPath
        return
    }

    $platform = 'win32-x64'
    if ((Get-CpaArch) -eq 'arm64') { $platform = 'win32-arm64' }
    $rMan = Invoke-CpaHttp -Url ($releasesBase + '/' + $latestText + '/manifest.json') -TimeoutSec 30
    $expectedSha = ''
    if ($rMan.Status -eq 200) {
        try {
            $man = $rMan.Body | ConvertFrom-Json
            $platObj = $man.platforms.$platform
            if ($platObj -and $platObj.checksum) { $expectedSha = ([string]$platObj.checksum).ToLowerInvariant() }
        } catch { $expectedSha = '' }
    }
    if ($expectedSha -notmatch '^[0-9a-f]{64}$') {
        Write-CpaWarn ("В манифесте Claude Code CLI $latestText нет контрольной суммы для $platform; установка CLI пропущена.")
        return
    }

    if ($installed) { Write-CpaLog ("Обновляю Claude Code CLI: $($installed.Version) -> $latestText...") }
    else { Write-CpaLog ("Устанавливаю Claude Code CLI $latestText...") }

    $tmp = New-CpaTempDir
    try {
        $bin = Join-Path $tmp ('claude-' + $latestText + '-' + $platform + '.exe')
        $oldPref = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri ($releasesBase + '/' + $latestText + '/' + $platform + '/claude.exe') -OutFile $bin -UseBasicParsing -TimeoutSec 900
        } finally { $ProgressPreference = $oldPref }

        $actualSha = (Get-FileHash -LiteralPath $bin -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualSha -ne $expectedSha) {
            Write-CpaWarn 'Контрольная сумма Claude Code CLI не совпала; установка CLI отменена.'
            return
        }
        $sig = Get-AuthenticodeSignature -LiteralPath $bin
        if ([string]$sig.Status -in @('NotSigned', 'HashMismatch', 'NotTrusted')) {
            Write-CpaWarn ("Цифровая подпись Claude Code CLI не прошла проверку ($($sig.Status)); установка CLI отменена.")
            return
        }
        if ([string]$sig.Status -eq 'Valid' -and ([string]$sig.SignerCertificate.Subject -notmatch 'Anthropic')) {
            Write-CpaWarn ("Claude Code CLI подписан не Anthropic ($($sig.SignerCertificate.Subject)); установка CLI отменена.")
            return
        }

        $cliOut = (& $bin install latest 2>&1 | Out-String).Trim()
        $installCode = $LASTEXITCODE
        Start-Sleep -Seconds 1
        if ($installCode -ne 0) {
            $detail = ''
            if ($cliOut) { $detail = ': ' + $cliOut }
            Write-CpaWarn ("Установщик Claude Code CLI завершился с кодом $installCode$detail")
            return
        }
        Add-CpaLocalBinPath
        $after = Get-CpaClaudeCodeCli
        if ($after) { Write-CpaLog ("Claude Code CLI установлен: $($after.Version) ($($after.Path)).") }
        else { Write-CpaLog ("Claude Code CLI $latestText установлен.") }
    } catch {
        Write-CpaWarn ('Не удалось установить Claude Code CLI: ' + $_.Exception.Message)
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- running app ---------------------------------------------------------------

function Get-CpaAppProcess {
    $legacyRoot = Join-Path $env:LOCALAPPDATA 'AnthropicClaude'
    $familySuffix = '__' + $script:CpaConst.PublisherId
    return @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch { $path = $null }
        $path -and (($path -like ('*\WindowsApps\Claude_*' + $familySuffix + '\*')) -or ($path -like ($legacyRoot + '\*')))
    })
}

function Stop-CpaApp {
    $procs = Get-CpaAppProcess
    if ($procs.Count -eq 0) { return }
    Write-CpaLog 'Закрываю Claude...'
    foreach ($p in $procs) {
        if ($p.MainWindowHandle -ne [IntPtr]::Zero) { $null = $p.CloseMainWindow() }
    }
    for ($i = 0; $i -lt 20; $i++) {
        if ((Get-CpaAppProcess).Count -eq 0) { return }
        Start-Sleep -Milliseconds 500
    }
    Get-CpaAppProcess | Stop-Process -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20; $i++) {
        if ((Get-CpaAppProcess).Count -eq 0) { return }
        Start-Sleep -Milliseconds 500
    }
    Stop-Cpa 'Не удалось закрыть Claude. Закройте его вручную (в том числе значок у часов) и запустите скрипт снова.'
}

function Start-CpaApp {
    Write-CpaLog 'Запускаю Claude...'
    $app = Get-CpaInstalledApp
    if ($app -and $app.Kind -eq 'legacy') {
        Start-Process -FilePath $app.Path
    } else {
        $appId = $null
        try {
            $manifest = Get-AppxPackageManifest -Package $app.Package.PackageFullName -ErrorAction Stop
            $appId = @($manifest.Package.Applications.Application)[0].Id
        } catch { $appId = $null }
        if ($appId) { Start-Process ('shell:AppsFolder\{0}!{1}' -f $script:CpaConst.PackageFamily, $appId) }
        else { Start-Process 'claude://' }
    }
    for ($i = 0; $i -lt 40; $i++) {
        if ((Get-CpaAppProcess).Count -gt 0) { break }
        Start-Sleep -Milliseconds 500
    }
    if ((Get-CpaAppProcess).Count -eq 0) {
        Write-CpaWarn 'Claude не запустился сам. Откройте его из меню «Пуск».'
        return
    }
    Write-CpaLog 'Claude запущен. Жду, пока он подключится к CPA...'
    $log = Join-Path (Get-CpaSupportDir) 'Logs\main.log'
    for ($i = 0; $i -lt 45; $i++) {
        if ((Test-Path -LiteralPath $log) -and (Get-Content -LiteralPath $log -Tail 200 -ErrorAction SilentlyContinue | Select-String -SimpleMatch "provider: 'gateway'" -Quiet)) {
            Write-CpaLog 'Подключение к CPA активно.'
            return
        }
        Start-Sleep -Seconds 1
    }
    Write-CpaWarn 'Claude запущен, но подтверждения подключения пока нет. Первый запуск может докачивать компоненты; откройте вкладку Code.'
}

function Get-CpaVmPlatformState {
    try {
        $feature = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'" -ErrorAction Stop
        if ($feature) {
            if ($feature.InstallState -eq 1) { return 'enabled' }
            return 'disabled'
        }
    } catch {
        $null = $_   # the class is missing on some editions: fall back to the service below
    }
    # The Host Compute Service (vmcompute) exists once the feature is on and the PC restarted.
    try {
        if (Get-Service -Name 'vmcompute' -ErrorAction SilentlyContinue) { return 'enabled' }
        return 'disabled'
    } catch { return 'unknown' }
}

# May the installer turn the component on? Only after a person says yes: the change needs
# administrator rights and a restart. -Yes does not count, so that unattended runs (CI,
# scripts) never change Windows features; they get the manual steps instead.
function Confirm-CpaVmPlatformEnable {
    if ($script:Opt.Yes) { return $false }
    if (-not (Test-CpaInteractive)) { return $false }
    $answer = Read-Host 'Включить его сейчас? Windows попросит разрешение администратора, потом нужна перезагрузка. [Y/n]'
    return ($answer -notmatch '^\s*(n|no|н|нет)\s*$')
}

# Turns the Windows component on through DISM in an elevated window. Returns $true when
# DISM reports success (0) or success with a restart pending (3010).
function Enable-CpaVmPlatform {
    $system = Join-Path $env:SystemRoot 'System32'
    if (-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem) {
        $system = Join-Path $env:SystemRoot 'Sysnative'   # 32-bit PowerShell would reach the 32-bit DISM
    }
    $dism = Join-Path $system 'dism.exe'
    try {
        $run = Start-Process -FilePath $dism -ArgumentList @('/online', '/enable-feature', '/featurename:VirtualMachinePlatform', '/all', '/norestart') -Verb RunAs -Wait -PassThru -ErrorAction Stop
    } catch {
        Write-CpaWarn ('Включить компонент не удалось: ' + $_.Exception.Message)
        return $false
    }
    return ($run.ExitCode -eq 0 -or $run.ExitCode -eq 3010)
}

function Show-CpaVmPlatformHint {
    if ((Get-CpaVmPlatformState) -ne 'disabled') { return }
    Write-CpaWarn 'Компонент Windows «Платформа виртуальной машины» выключен. Без него не работают просмотр файлов (таблицы, документы) и Cowork.'
    if (Confirm-CpaVmPlatformEnable) {
        Write-CpaLog 'Включаю компонент...'
        if (Enable-CpaVmPlatform) {
            $script:CpaRebootNeeded = $true
            Write-CpaWarn 'Компонент включён. Перезагрузите компьютер: до этого просмотр файлов и Cowork не заработают.'
            return
        }
        Write-CpaWarn 'Скрипт не смог включить компонент.'
    }
    Write-CpaWarn 'Включить вручную: «Пуск» → «Включение или отключение компонентов Windows» → «Платформа виртуальной машины», затем перезагрузить компьютер.'
    Write-CpaWarn 'Если после перезагрузки ничего не изменилось, включите виртуализацию (Intel VT-x или AMD SVM) в BIOS. На рабочем компьютере может понадобиться администратор.'
}

# --- keys ---------------------------------------------------------------------------

function Get-CpaKeyFromProfile {
    param([string]$WantHost)
    $support = Get-CpaSupportDir
    $meta = Read-CpaJson (Join-Path $support 'configLibrary\_meta.json')
    if (-not $meta -or -not $meta.appliedId) { return '' }
    $profileData = Read-CpaJson (Join-Path $support ('configLibrary\' + $meta.appliedId + '.json'))
    if (-not $profileData) { return '' }
    if ((Get-CpaUrlHost ([string]$profileData.inferenceGatewayBaseUrl)) -ne $WantHost) { return '' }
    $value = [string]$profileData.inferenceGatewayApiKey
    # After the first launch the app encrypts the key (DPAPI) and stores a
    # long opaque value instead. Only short/direct keys can be validated.
    if ($value.Trim() -and $value.Trim().Length -le 100) { return $value.Trim() }
    return ''
}

function Get-CpaKeyFromClaudeSetting {
    param([string]$WantHost)
    $settings = Read-CpaJson (Join-Path $env:USERPROFILE '.claude\settings.json')
    if (-not $settings -or -not $settings.env) { return '' }
    $envBlock = $settings.env
    if ((Get-CpaUrlHost ([string]$envBlock.ANTHROPIC_BASE_URL)) -ne $WantHost) { return '' }
    foreach ($name in @('ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY')) {
        $value = [string]$envBlock.$name
        if ($value.Trim()) { return $value.Trim() }
    }
    return ''
}

# Line-based reader: a key is taken only from a provider whose base_url points
# at the CPA host; [model_providers.X.http_headers] belongs to provider X.
function Get-CpaKeyFromCodex {
    param([string]$WantHost)
    $path = Join-Path $env:USERPROFILE '.codex\config.toml'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return '' }
    $lines = Get-Content -LiteralPath $path -Encoding UTF8
    $groups = [ordered]@{}
    $group = ''
    $keyPatterns = @(
        '^\s*experimental_bearer_token\s*=\s*"([^"]+)"',
        '(?i)"?X-Api-Key"?\s*=\s*"([^"]+)"',
        '^\s*api_key\s*=\s*"([^"]+)"'
    )
    foreach ($line in $lines) {
        if ($line -match '^\s*\[+\s*([^\]]+?)\s*\]+\s*$') {
            $parts = @($Matches[1].Split('.') | ForEach-Object { $_.Trim().Trim('"') })
            if ($parts[0] -eq 'model_providers') { $group = ($parts | Select-Object -First 2) -join '.' }
            else { $group = $parts -join '.' }
            continue
        }
        if (-not $groups.Contains($group)) { $groups[$group] = @{ Base = $null; Keys = New-Object System.Collections.ArrayList } }
        if ($line -match '^\s*base_url\s*=\s*"([^"]+)"') { $groups[$group].Base = $Matches[1]; continue }
        foreach ($pattern in $keyPatterns) {
            if ($line -match $pattern) { $null = $groups[$group].Keys.Add($Matches[1].Trim()); break }
        }
    }
    foreach ($g in $groups.Values) {
        if ($g.Base -and (Get-CpaUrlHost $g.Base) -eq $WantHost -and $g.Keys.Count -gt 0) { return [string]$g.Keys[0] }
    }
    return ''
}

# Removes what a paste can add around a key: terminal escape sequences, other
# control characters and surrounding whitespace. The inside of the key is kept.
function ConvertTo-CpaCleanKey {
    param([string]$Value)
    if (-not $Value) { return '' }
    $clean = [regex]::Replace($Value, '\x1b\[[0-9;]*[A-Za-z~]', '')
    $clean = [regex]::Replace($clean, '[\x00-\x08\x0B-\x1F\x7F]', '')
    return $clean.Trim()
}

# Says what was actually received, without showing the key. A typo, a lost
# character or an invisible or lookalike character shows up when the length and
# fingerprint are compared with the issued key.
function Write-CpaKeyDiagnostic {
    param([string]$ApiKey)
    $bytes = [System.Text.Encoding]::UTF8.GetByteCount($ApiKey)
    Write-CpaWarn ('Введено символов: {0}, отпечаток: {1}. Сверьте с выданным ключом.' -f $bytes, (Get-CpaFingerprint $ApiKey))
    if ($ApiKey -match '[^\x20-\x7E]') {
        Write-CpaWarn 'В ключе есть невидимые знаки или символы не из латиницы (например, русская «с» вместо латинской c). Скопируйте ключ ещё раз.'
    } elseif ($ApiKey -match '\s') {
        Write-CpaWarn 'В середине ключа есть пробел. Скопируйте ключ целиком, без переносов.'
    }
}

# Which model to use for the key check: Haiku, Sonnet or Opus if the key holds one,
# else a Claude Code alias, else the first model in the list. $null when the list is empty.
function Select-CpaPingModel {
    param([string[]]$Ids)
    $Ids = @($Ids | Where-Object { $_ })
    foreach ($name in @($script:CpaConst.ModelHaiku, $script:CpaConst.ModelSonnet, $script:CpaConst.ModelOpus)) {
        if ($Ids -contains $name) { return $name }
    }
    foreach ($id in $Ids) {
        if ($id.EndsWith('-claude-code')) { return $id }
    }
    if ($Ids.Count -gt 0) { return $Ids[0] }
    return $null
}

function Test-CpaKey {
    param([string]$ApiKey)
    $base = $script:Opt.BaseUrl
    $headers = @{ 'x-api-key' = $ApiKey }
    $models = Invoke-CpaHttp -Url ($base + '/v1/models') -Headers $headers -TimeoutSec 25
    if ($models.Status -ne 200) {
        Write-CpaWarn ("CPA /v1/models вернул HTTP $($models.Status) — ключ не принят.")
        if (@(400, 401, 403) -contains $models.Status) { Write-CpaKeyDiagnostic $ApiKey }
        return $false
    }
    $ids = @()
    try {
        $ids = @((($models.Body | ConvertFrom-Json).data) | ForEach-Object { $_.id } | Where-Object { $_ })
        $summary = ($script:CpaConst.Models | ForEach-Object { '{0}={1}' -f $_.name, $(if ($ids -contains $_.name) { 'yes' } else { 'no' }) }) -join '; '
        Write-CpaLog ("  models=$($ids.Count); $summary")
    } catch { Write-Verbose 'Model list is not JSON.' }

    # Ping a model the key really holds. CPA answers 401 both for a wrong key and for a
    # model that was not granted, so pinging Haiku would call a valid key without Haiku wrong.
    $pingModel = Select-CpaPingModel -Ids $ids
    if (-not $pingModel) {
        Write-CpaWarn 'Ключ принят, но ни одной модели ему не выдано. Попросите администратора CPA выдать модели.'
        return $false
    }
    $body = '{"model":"' + $pingModel + '","max_tokens":8,"messages":[{"role":"user","content":"ping"}]}'
    $headers['anthropic-version'] = '2023-06-01'
    $msg = Invoke-CpaHttp -Method 'POST' -Url ($base + '/v1/messages') -Headers $headers -Body $body -TimeoutSec 40
    if ($msg.Status -eq 200) {
        try {
            if ((($msg.Body | ConvertFrom-Json).type) -eq 'message') {
                Write-CpaLog ("  Проверочный запрос к модели ${pingModel}: OK")
                return $true
            }
        } catch { Write-Verbose 'Message response is not JSON.' }
        Write-CpaWarn 'Ответ /v1/messages не похож на ответ Claude.'
        return $false
    }
    if ($msg.Status -eq 429 -or ($msg.Status -ge 500 -and $msg.Status -lt 600)) {
        Write-CpaWarn ("Claude-модель вернула HTTP $($msg.Status) (временная ошибка или лимит); настройку можно записать, но проверьте позже.")
        return $true
    }
    Write-CpaWarn ("Ключ принят для /v1/models, но Claude-модель вернула HTTP $($msg.Status).")
    Write-CpaWarn 'Проверьте, что для этого ключа в CPA включён доступ к моделям Claude.'
    return $false
}

function Read-CpaKeyInteractive {
    if (-not (Test-CpaInteractive)) { Stop-Cpa 'Нет окна для ввода ключа. Передайте ключ через переменную CPA_API_KEY.' }
    for ($i = 0; $i -lt 3; $i++) {
        $candidate = Read-CpaSecret 'CPA API key (символы не отображаются)'
        if (-not $candidate) { continue }
        $candidate = ConvertTo-CpaCleanKey $candidate
        if (Test-CpaKey $candidate) {
            $script:CpaKey = $candidate
            $script:CpaKeySource = 'interactive'
            Write-CpaLog ("Использую CPA-ключ (fingerprint $(Get-CpaFingerprint $candidate)).")
            return
        }
        Write-CpaWarn 'Ключ не прошёл проверку. Попробуйте ещё раз.'
    }
    Stop-Cpa 'Не удалось получить рабочий CPA-ключ.'
}

# Sets $script:CpaKey / $script:CpaKeySource. Returns $true on success; in
# -Check / -DryRun returns $false instead of failing.
function Resolve-CpaKey {
    $readOnly = ($script:Opt.Check -or $script:Opt.DryRun)

    # An explicitly supplied key is authoritative.
    # A key copied from a chat or an email often carries an extra space, a line
    # break or terminal escape codes, so it is cleaned first.
    $optKey = ConvertTo-CpaCleanKey $script:Opt.Key
    $envKey = ConvertTo-CpaCleanKey $env:CPA_API_KEY
    $explicit = @()
    if ($optKey) { $explicit += , @('-Key', $optKey) }
    elseif ($envKey) { $explicit += , @('CPA_API_KEY', $envKey) }
    if ($explicit.Count -gt 0) {
        $source = $explicit[0][0]; $value = $explicit[0][1]
        Write-CpaLog ("Проверяю ключ из $source...")
        if (Test-CpaKey $value) {
            $script:CpaKey = $value; $script:CpaKeySource = $source
            Write-CpaLog ("Использую CPA-ключ из $source (fingerprint $(Get-CpaFingerprint $value)).")
            return $true
        }
        if ($readOnly) { Write-CpaWarn ("Ключ из $source не прошёл проверку."); return $false }
        if (-not $script:Opt.Force) { Stop-Cpa ("Ключ из $source не прошёл проверку.") }
        $script:CpaKey = $value; $script:CpaKeySource = $source
        Write-CpaWarn ("Записываю настройку с ключом из $source несмотря на ошибку проверки (-Force).")
        return $true
    }

    if ($script:Opt.AskKey -and -not $readOnly) {
        if ($script:Opt.Yes) { Stop-Cpa '-AskKey требует ввода ключа, а -Yes запрещает вопросы.' }
        Write-CpaLog 'Введите новый CPA-ключ.'
        Read-CpaKeyInteractive
        return $true
    }

    $wantHost = Get-CpaUrlHost $script:Opt.BaseUrl
    $candidates = New-Object System.Collections.ArrayList
    foreach ($pair in @(
            @('Claude-3p profile', (Get-CpaKeyFromProfile $wantHost)),
            @('Claude CLI settings', (Get-CpaKeyFromClaudeSetting $wantHost)),
            @('Codex config', (Get-CpaKeyFromCodex $wantHost)))) {
        if ($pair[1] -and -not (@($candidates | ForEach-Object { $_[1] }) -contains $pair[1])) { $null = $candidates.Add($pair) }
    }

    if ($candidates.Count -eq 0) {
        if ($readOnly) { Write-CpaWarn 'CPA-ключ не найден.'; return $false }
        if ($script:Opt.Yes) { Stop-Cpa 'CPA-ключ не найден, а -Yes запрещает вопросы. Передайте ключ через CPA_API_KEY.' }
        Read-CpaKeyInteractive
        return $true
    }

    foreach ($pair in $candidates) {
        Write-CpaLog ("Проверяю ключ из $($pair[0])...")
        if (Test-CpaKey $pair[1]) {
            $script:CpaKey = $pair[1]; $script:CpaKeySource = $pair[0]
            Write-CpaLog ("Использую CPA-ключ из $($pair[0]) (fingerprint $(Get-CpaFingerprint $pair[1])).")
            return $true
        }
    }

    if ($readOnly) { Write-CpaWarn 'Ни один найденный ключ не прошёл проверку.'; return $false }

    # A stored key that no longer works was most likely revoked or replaced.
    if (-not $script:Opt.Yes -and (Test-CpaInteractive)) {
        Write-CpaWarn 'Сохранённый CPA-ключ не подошёл (возможно, его заменили или отозвали).'
        Read-CpaKeyInteractive
        return $true
    }
    if (-not $script:Opt.Force) {
        Stop-Cpa 'Ни один CPA-ключ не прошёл проверку. Передайте новый ключ через CPA_API_KEY или запустите скрипт в PowerShell с -AskKey.'
    }
    $script:CpaKey = $candidates[0][1]; $script:CpaKeySource = $candidates[0][0]
    Write-CpaWarn ("Записываю настройку с ключом из $($script:CpaKeySource) несмотря на ошибку проверки (-Force).")
    return $true
}

# --- models --------------------------------------------------------------------------

# Extra models are stored outside the 3P profile, because the profile is
# rewritten on every run. Only model IDs and labels live here; keys never do.
function Get-CpaModelFile {
    return (Join-Path $env:LOCALAPPDATA 'claude-desktop-cpa\models.json')
}

function Get-CpaModelTier {
    param([string]$Name)
    $low = $Name.ToLowerInvariant()
    foreach ($tier in $script:CpaConst.ModelTiers) {
        if ($low.Contains($tier)) { return $tier }
    }
    return 'sonnet'
}

# Returns the saved extra models as ordered hashtables with known keys only.
function Read-CpaModelFile {
    $result = New-Object System.Collections.ArrayList
    foreach ($entry in @(Read-CpaJson (Get-CpaModelFile))) {
        if ($null -eq $entry) { continue }
        $name = $entry.PSObject.Properties['name']
        if (-not $name -or $name.Value -isnot [string] -or -not $name.Value.Trim()) { continue }
        $item = [ordered]@{}
        foreach ($key in $script:CpaConst.ModelKeys) {
            $prop = $entry.PSObject.Properties[$key]
            if ($prop) { $item[$key] = $prop.Value }
        }
        $null = $result.Add($item)
    }
    return $result.ToArray()
}

function Get-CpaModelSummary {
    return ((@(Read-CpaModelFile) | ForEach-Object { $_['name'] }) -join ', ')
}

# Adds or removes models in the saved list. A spec is ID, ID=Label or
# ID=Label=ClaudeModel (the Claude model whose limits and effort levels apply).
function Update-CpaModelFile {
    param(
        [ValidateSet('add', 'remove')][string]$Mode,
        [string[]]$Spec
    )
    if (-not $Spec -or $Spec.Count -eq 0) { return }
    $path = Get-CpaModelFile
    $data = New-Object System.Collections.ArrayList
    foreach ($item in @(Read-CpaModelFile)) { $null = $data.Add($item) }

    if ($Mode -eq 'add') {
        foreach ($raw in $Spec) {
            $parts = $raw.Split([char[]]'=', 3)
            $name = $parts[0].Trim()
            $label = ''
            if ($parts.Count -gt 1) { $label = $parts[1].Trim() }
            $behaves = ''
            if ($parts.Count -gt 2) { $behaves = $parts[2].Trim() }
            if (-not $name) { Stop-Cpa 'пустой ID модели' }
            $bad = $script:CpaConst.NonAnthropicRegex.Match($name)
            if ($bad.Success) {
                Stop-Cpa ('Claude Desktop отбросит «{0}»: в имени есть «{1}». Опубликуйте модель в CPA под alias с «claude-» или названием семейства (sonnet, haiku) в имени, например sonnet-sol-6-2-claude-code, и добавьте этот alias.' -f $name, $bad.Value)
            }
            if (-not $label) { $label = $name }
            $tierSource = $name
            if ($behaves) { $tierSource = $behaves }
            $entry = [ordered]@{
                name                = $name
                supports1m          = $false
                labelOverride       = $label
                anthropicFamilyTier = (Get-CpaModelTier $tierSource)
            }
            # Lets Claude Desktop apply Claude's limits and effort levels to an
            # alias it cannot identify, such as a DeepSeek gateway ID.
            if ($behaves) { $entry['behavesAs'] = $behaves }
            $index = -1
            for ($i = 0; $i -lt $data.Count; $i++) {
                if ($data[$i]['name'] -ceq $name) { $index = $i; break }
            }
            if ($index -ge 0) { $data[$index] = $entry } else { $null = $data.Add($entry) }
            Write-CpaLog ('добавлена модель: ' + $name)
        }
    } else {
        $removing = @($Spec | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $before = $data.Count
        for ($i = $data.Count - 1; $i -ge 0; $i--) {
            if ($removing -ccontains $data[$i]['name']) { $data.RemoveAt($i) }
        }
        Write-CpaLog ('удалено моделей: ' + ($before - $data.Count))
    }

    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    Write-CpaJsonFile $path ([object[]]$data.ToArray())
}

# Drops the legacy aliases from models.json (quiet when there is nothing to drop).
function Remove-CpaLegacyModel {
    if (-not (Test-Path -LiteralPath (Get-CpaModelFile))) { return }
    $before = @(Read-CpaModelFile).Count
    Update-CpaModelFile -Mode remove -Spec ([string[]]$script:CpaConst.LegacyAliases) 6>$null
    if (@(Read-CpaModelFile).Count -lt $before) { Write-CpaLog 'Убрал устаревшие alias, которых больше нет на сервере CPA.' }
}

# One cheap request to see whether the current CPA key can use an alias.
function Test-CpaModelAccess {
    param([string]$Model, [switch]$Strict, [switch]$DenyOnly)
    $headers = @{ 'x-api-key' = $script:CpaKey; 'anthropic-version' = '2023-06-01' }
    $body = ConvertTo-Json -Compress -InputObject ([ordered]@{
            model      = $Model
            max_tokens = 16
            messages   = @(, [ordered]@{ role = 'user'; content = 'ping' })
        })
    $r = Invoke-CpaHttp -Method 'POST' -Url ($script:Opt.BaseUrl + '/v1/messages') -Headers $headers -Body $body -TimeoutSec 45
    # -DenyOnly: only a definite refusal (401/403/404) says no, so a network blip or a
    # server error never removes a model.
    if ($DenyOnly) { return (-not (@(401, 403, 404) -contains $r.Status)) }
    if ($r.Status -eq 200) {
        try { return ((($r.Body | ConvertFrom-Json).type) -eq 'message') } catch { return $false }
    }
    if ($r.Status -eq 429) { return $true }
    # A server error does not prove access; only the lenient mode accepts it.
    if (-not $Strict -and $r.Status -ge 500 -and $r.Status -lt 600) { return $true }
    return $false
}

# Keeps only the Claude models the key can use, so the picker never offers one
# that fails with an error. If every probe is refused, the key itself is the
# problem: keep the full list and let the normal key checks report it.
function Resolve-CpaClaudeModel {
    $names = @($script:CpaConst.ModelSonnet, $script:CpaConst.ModelOpus, $script:CpaConst.ModelHaiku)
    $script:CpaClaudeOk = @{}
    foreach ($n in $names) { $script:CpaClaudeOk[$n] = [bool](Test-CpaModelAccess $n -DenyOnly) }
    if (-not ($names | Where-Object { $script:CpaClaudeOk[$_] })) {
        Write-CpaWarn 'Ключ не открыл ни одну базовую модель Claude; список моделей не меняю.'
        foreach ($n in $names) { $script:CpaClaudeOk[$n] = $true }
        return
    }
    foreach ($n in $names) {
        if (-not $script:CpaClaudeOk[$n]) { Write-CpaWarn ('Модель ' + $n + ' этому ключу недоступна - в список не добавляю.') }
    }
}

# Checks whether the key can use claude-fable-5-2; the profile and the Claude
# Code settings list it only when it can.
function Resolve-CpaFable {
    $fable = $script:CpaConst.FableModel
    $script:CpaFableOk = $false
    if (Test-CpaModelAccess $fable.name -Strict) {
        $script:CpaFableOk = $true
        Write-CpaLog ('Модель ' + $fable.name + ': OK')
    } else {
        Write-CpaWarn ('Модель ' + $fable.name + ' этому ключу недоступна - в список не добавляю.')
    }
}

# The main non-Claude aliases (GPT, Gemini, DeepSeek). Claude Desktop gets them through Add-CpaMainModel;
# Claude Code and Orca through the modelPicker rows written by Write-CpaClaudeCodeConfig.
function Get-CpaGoogleModel {
    return @($script:CpaConst.MainModels)
}

function Get-CpaPickerDescription {
    param([string]$Label)
    if ($Label -like 'GPT*') { return 'OpenAI через CPA' }
    if ($Label -like 'Gemini*') { return 'Google через CPA' }
    if ($Label -like 'DeepSeek*') { return 'DeepSeek через CPA' }
    return 'Через CPA'
}

# Checks which main CPA aliases the key can use; Write-CpaClaudeCodeConfig adds those to
# the Claude Code / Orca model picker and removes the ones the key lost.
function Resolve-CpaGoogleModel {
    $script:CpaGoogleOk = @{}
    $script:CpaGoogleAdded = @()
    $script:CpaGoogleSkipped = @()
    Write-CpaLog 'Проверяю основные модели CPA для Claude Code...'
    foreach ($g in (Get-CpaGoogleModel)) {
        $ok = $false
        if ($script:CpaMainProbedOk.ContainsKey($g.name) -and $script:CpaMainProbedOk[$g.name]) {
            $ok = $true
        } else {
            $ok = [bool](Test-CpaModelAccess $g.name -DenyOnly)
        }
        $script:CpaGoogleOk[$g.name] = $ok
        if ($ok) {
            $script:CpaGoogleAdded += $g.label
            Write-CpaLog ('  ' + $g.name + ': OK')
        } else {
            $script:CpaGoogleSkipped += $g.label
        }
    }
}

# The model behind a main-model alias (what the key may hold under its own name).
function Get-CpaMainModelSource {
    param([string]$Alias)
    switch ($Alias) {
        'opus-astra-6-3-claude-code'   { return 'gpt-6.3-astra' }
        'opus-astra-6-2-claude-code'   { return 'gpt-6.2-astra' }
        'sonnet-sol-6-2-claude-code'   { return 'gpt-6.2-sol' }
        'sonnet-terra-6-1-claude-code' { return 'gpt-6.1-terra' }
        'haiku-luna-6-claude-code'     { return 'gpt-6-luna' }
        'sonnet-neon-4-claude-code'    { return 'gemini-4-neon' }
        'sonnet-carbon-4-claude-code'  { return 'gemini-4-carbon' }
        'haiku-helium-4-claude-code'   { return 'gemini-4-helium' }
        'haiku-flash-4-1-claude-code'  { return 'opencode-go/deepseek-v4.1-flash' }
        default                        { return '' }
    }
}

# Explains why GPT models are missing: Claude Desktop drops names with "gpt" in
# them, so the key needs the alias, not the plain model name.
function Write-CpaSkippedMainModelHelp {
    param([string[]]$Alias)
    $ids = @()
    $r = Invoke-CpaHttp -Url ($script:Opt.BaseUrl + '/v1/models') -Headers @{ 'x-api-key' = $script:CpaKey } -TimeoutSec 30
    if ($r.Status -eq 200) {
        try { $ids = @((($r.Body | ConvertFrom-Json).data) | ForEach-Object { $_.id }) } catch { $ids = @() }
    }
    Write-CpaWarn 'Не все основные модели (GPT, Gemini, DeepSeek) добавлены: у ключа нет доступа к их alias.'
    foreach ($a in $Alias) {
        $src = Get-CpaMainModelSource $a
        if ($src -and ($ids -contains $src)) {
            Write-CpaWarn ('  ' + $a + ': у ключа есть ' + $src + ', но Claude Desktop такие имена не принимает.')
        }
    }
    Write-CpaWarn 'Попросите администратора CPA выдать ключу alias (scripts/sync-cpa-main-models.py)'
    Write-CpaWarn 'и запустите установку ещё раз. Claude-модели при этом уже работают.'
}

# Adds only the main models that the configured CPA key can actually use.
function Add-CpaMainModel {
    $good = New-Object System.Collections.ArrayList
    $skipped = New-Object System.Collections.ArrayList
    Write-CpaLog 'Проверяю основные модели CPA...'
    $script:CpaMainAdded = @()
    $script:CpaMainSkipped = @()
    $script:CpaMainProbedOk = @{}
    foreach ($spec in $script:CpaConst.MainModels) {
        if (Test-CpaModelAccess $spec.name) {
            $null = $good.Add(('{0}={1}={2}' -f $spec.name, $spec.label, $spec.behavesAs))
            $script:CpaMainAdded += $spec.label
            $script:CpaMainProbedOk[$spec.name] = $true
            Write-CpaLog ('  ' + $spec.name + ': OK')
        } else {
            $null = $skipped.Add($spec.name)
            $script:CpaMainSkipped += $spec.label
        }
    }
    if ($good.Count -eq 0) {
        Write-CpaWarn 'Основные модели CPA недоступны этому ключу; добавляю только Claude.'
        Write-CpaSkippedMainModelHelp ([string[]]$skipped)
        Write-CpaWarn 'Если нужны только Claude-модели, используйте -ClaudeOnly.'
        return
    }
    if ($skipped.Count -gt 0) {
        Write-CpaWarn ('Пропущены модели без доступа: ' + ($skipped -join ' '))
        Write-CpaSkippedMainModelHelp ([string[]]$skipped)
    }
    Update-CpaModelFile -Mode add -Spec ([string[]]$good)
}

function Show-CpaModelList {
    if (-not (Resolve-CpaKey)) { Stop-Cpa 'Не удалось получить рабочий CPA-ключ.' }
    $r = Invoke-CpaHttp -Url ($script:Opt.BaseUrl + '/v1/models') -Headers @{ 'x-api-key' = $script:CpaKey } -TimeoutSec 30
    if ($r.Status -ne 200) { Stop-Cpa ('CPA /v1/models вернул HTTP ' + $r.Status) }
    try {
        $ids = @((($r.Body | ConvertFrom-Json).data) | ForEach-Object { $_.id } | Where-Object { $_ } | Sort-Object -Unique)
    } catch {
        Stop-Cpa 'не удалось разобрать ответ /v1/models'
    }
    $claude = @($ids | Where-Object { $_.ToLowerInvariant().StartsWith('claude') })
    $other = @($ids | Where-Object { $claude -notcontains $_ })
    Write-CpaLog 'Модели Claude, доступные ключу CPA:'
    foreach ($id in $claude) { Write-CpaLog ('  ' + $id) }
    Write-CpaLog ''
    Write-CpaLog ('Прочие модели: {0}. Через CPA они возможны, но в Claude Desktop' -f $other.Count)
    Write-CpaLog 'не тестировались: приложение отправляет Anthropic-формат запросов.'
    Write-CpaLog ''
    Write-CpaLog 'Пример: -AddModel ''claude-opus-4-8=Opus 4.8'' -ConfigureOnly'
}

# --- configuration ---------------------------------------------------------------------

function Write-CpaConfig {
    if (-not $script:CpaKey) { Stop-Cpa 'Пустой CPA-ключ.' }
    $support = Get-CpaSupportDir
    $library = Join-Path $support 'configLibrary'
    $null = New-Item -ItemType Directory -Path $library -Force

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupRoot = Join-Path $support '.cpa-backups'
    $backupDir = Join-Path $backupRoot $stamp
    $n = 1
    while (Test-Path -LiteralPath $backupDir) { $backupDir = Join-Path $backupRoot ($stamp + '-' + $n); $n++ }
    $null = New-Item -ItemType Directory -Path $backupDir -Force

    $metaPath = Join-Path $library '_meta.json'
    $desktopPath = Join-Path $support 'claude_desktop_config.json'
    foreach ($p in @($metaPath, $desktopPath)) {
        if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $backupDir }
    }

    $meta = Read-CpaJson $metaPath
    if (-not $meta) { $meta = [pscustomobject]@{} }
    $entries = @()
    if ($meta.PSObject.Properties['entries'] -and $meta.entries) { $entries = @($meta.entries) }

    $base = $script:Opt.BaseUrl.TrimEnd('/')
    $wantHost = Get-CpaUrlHost $base
    $chosen = $entries | Where-Object { $_.name -eq $script:CpaConst.ProfileName -and $_.id } | Select-Object -First 1
    if (-not $chosen) {
        foreach ($e in $entries) {
            if (-not $e.id) { continue }
            $p = Read-CpaJson (Join-Path $library ($e.id + '.json'))
            if ($p -and (Get-CpaUrlHost ([string]$p.inferenceGatewayBaseUrl)) -eq $wantHost) {
                $chosen = $e
                if (-not $e.name) { Set-CpaProp $e 'name' $script:CpaConst.ProfileName }
                break
            }
        }
    }
    if (-not $chosen) {
        $chosen = [pscustomobject]@{ id = [guid]::NewGuid().ToString(); name = $script:CpaConst.ProfileName }
        $entries += $chosen
    }

    $profilePath = Join-Path $library ($chosen.id + '.json')
    if (Test-Path -LiteralPath $profilePath) { Copy-Item -LiteralPath $profilePath -Destination $backupDir }
    $profileData = Read-CpaJson $profilePath
    if (-not $profileData) { $profileData = [pscustomobject]@{} }

    # Only the Claude models the key can use; Sonnet stays first when it is there.
    $models = @($script:CpaConst.Models | Where-Object { $script:CpaClaudeOk[$_.name] } | ForEach-Object {
        [pscustomobject][ordered]@{ name = $_.name; supports1m = $false; labelOverride = $_.label; anthropicFamilyTier = $_.tier }
    })
    # Fable 5.2 is added only when the key can use it (checked before this runs).
    if ($script:CpaFableOk) {
        $fable = $script:CpaConst.FableModel
        $models += [pscustomobject][ordered]@{ name = $fable.name; supports1m = $false; labelOverride = $fable.label; anthropicFamilyTier = $fable.tier }
    }
    # Extra models (-AddModel and the main CPA models). Built-ins stay first, so
    # Sonnet 5.6 remains the default; extras follow in the order they were added.
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($m in $models) { $null = $seen.Add([string]$m.name) }
    foreach ($entry in @(Read-CpaModelFile)) {
        $name = [string]$entry['name']
        if (-not $seen.Add($name)) { continue }
        $item = [ordered]@{}
        foreach ($key in $script:CpaConst.ModelKeys) {
            if ($entry.Contains($key)) { $item[$key] = $entry[$key] }
        }
        $item['name'] = $name
        if (-not $item.Contains('supports1m')) { $item['supports1m'] = $false }
        if ($script:CpaConst.ModelTiers -cnotcontains [string]$item['anthropicFamilyTier']) {
            $item['anthropicFamilyTier'] = Get-CpaModelTier $name
        }
        $models += [pscustomobject]$item
    }
    Set-CpaProp $profileData 'coworkEgressAllowedHosts' @('*')
    Set-CpaProp $profileData 'inferenceProvider' 'gateway'
    Set-CpaProp $profileData 'inferenceGatewayBaseUrl' $base
    Set-CpaProp $profileData 'inferenceGatewayApiKey' $script:CpaKey
    Set-CpaProp $profileData 'inferenceGatewayAuthScheme' 'x-api-key'
    Set-CpaProp $profileData 'inferenceModels' $models
    Set-CpaProp $profileData 'disableDeploymentModeChooser' $true
    Set-CpaProp $profileData 'modelDiscoveryEnabled' $true
    Set-CpaProp $profileData 'inferenceStreamIdleTimeoutSec' 1800
    # Same as the author's profile: a static key, Claude Code in gateway mode,
    # and scanning of skills.
    Set-CpaProp $profileData 'inferenceCredentialKind' 'static'
    Set-CpaProp $profileData 'inferenceGatewayManagedClaudeCode' $true
    Set-CpaProp $profileData 'skillScanningEnabled' $true
    # The built-in browser pane and 1M context where a model has it.
    Set-CpaProp $profileData 'builtinBrowserEnabled' $true
    Set-CpaProp $profileData 'modelPrefer1mContext' $true
    # The first model in the list is the default; every new session starts on
    # it, with "high" effort.
    Set-CpaProp $profileData 'defaultModelEffort' 'high'
    Set-CpaProp $profileData 'alwaysStartWithDefaultModel' $true
    $homeMode = 'standard'
    if ($script:Opt.CodeOnly) { $homeMode = 'off' }
    Set-CpaProp $profileData 'desktopHome' $homeMode

    # chatTabEnabled and its siblings are deprecated in favour of desktopHome and
    # stop being accepted on 2026-12-17: remove them so the profile stays valid.
    foreach ($oldKey in @('chatTabEnabled', 'coworkTabEnabled', 'chatAdvancedFileAnalysisEnabled')) {
        if ($profileData.PSObject.Properties[$oldKey]) { $null = $profileData.PSObject.Properties.Remove($oldKey) }
    }

    if (-not $script:Opt.CodeOnly) {
        foreach ($flag in @('artifactsEnabled', 'artifactsDesignEnabled', 'artifactsSlidesEnabled')) {
            Set-CpaProp $profileData $flag $true
        }
        # Newer keys: an older app does not know them and warns "not a recognized
        # configuration key", so they are written only for an app that has them.
        $newerKeys = [ordered]@{ artifactsDesignSystemsEnabled = '19.9903.1'; projectCoordinatorEnabled = '18.57950.1' }
        foreach ($newKey in $newerKeys.Keys) {
            if (Test-CpaAppHasVersion $newerKeys[$newKey]) {
                Set-CpaProp $profileData $newKey $true
            } elseif ($profileData.PSObject.Properties[$newKey]) {
                $null = $profileData.PSObject.Properties.Remove($newKey)   # left by an earlier run
            }
        }
    }
    if ($script:Opt.WithExtensions) { Set-CpaProp $profileData 'isDesktopExtensionEnabled' $true }
    if (-not $script:Opt.KeepTelemetry) {
        foreach ($flag in @('disableEssentialTelemetry', 'disableNonessentialTelemetry', 'disableNonessentialServices')) {
            Set-CpaProp $profileData $flag $true
        }
    }

    Set-CpaProp $meta 'appliedId' $chosen.id
    Set-CpaProp $meta 'entries' ([object[]]$entries)

    Write-CpaJsonFile $profilePath $profileData
    Write-CpaJsonFile $metaPath $meta

    $desktop = Read-CpaJson $desktopPath
    if (-not $desktop) { $desktop = [pscustomobject]@{} }
    Set-CpaProp $desktop 'deploymentMode' '3p'
    $prefs = $null
    if ($desktop.PSObject.Properties['preferences']) { $prefs = $desktop.preferences }
    if (-not $prefs -or $prefs -isnot [System.Management.Automation.PSCustomObject]) { $prefs = [pscustomobject]@{} }
    # Keep the app's current Code UI choice; only seed a value when it has none.
    $mode = $null
    if ($prefs.PSObject.Properties['sidebarMode']) { $mode = $prefs.sidebarMode }
    if (@('code', 'epitaxy') -notcontains $mode) { Set-CpaProp $prefs 'sidebarMode' 'code' }
    Set-CpaProp $desktop 'preferences' $prefs
    Write-CpaJsonFile $desktopPath $desktop

    # Keep only the newest 5 backups (they can contain old API keys).
    Get-ChildItem -LiteralPath $backupRoot -Directory | Sort-Object Name -Descending |
        Select-Object -Skip 5 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    Write-CpaLog ('profile: ' + $profilePath)
    Write-CpaLog ('applied_id: ' + $chosen.id)
    Write-CpaLog ('models: ' + (($models | ForEach-Object { $_.name }) -join ', '))
    Write-CpaLog ('desktopHome: ' + $homeMode)
    Write-CpaLog ('backup: ' + $backupDir)
}

# Returns the property as an object, or a new empty object when it is missing
# or is not a JSON object (a string, a list, null).
function Get-CpaObjectProp {
    param($Object, [string]$Name)
    $prop = $Object.PSObject.Properties[$Name]
    if ($prop -and $prop.Value -is [System.Management.Automation.PSCustomObject]) { return $prop.Value }
    return [pscustomobject]@{}
}

# Sets the property only when it does not exist yet (the user's value wins).
function Set-CpaPropDefault {
    param($Object, [string]$Name, $Value)
    if (-not $Object.PSObject.Properties[$Name]) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

# Claude Code in the terminal reads %USERPROFILE%\.claude\settings.json. The CPA
# address, the key and the default models are always written; everything else
# is set only when the user has not chosen a value yet, so personal settings
# survive. (The status line that install.sh sets up is not ported: it needs
# bash and jq.)
function Write-CpaClaudeCodeConfig {
    if (-not $script:CpaKey) { Stop-Cpa 'Пустой CPA-ключ.' }
    $key = $script:CpaKey.Trim()
    $base = $script:Opt.BaseUrl.TrimEnd('/')
    $dir = Join-Path $env:USERPROFILE '.claude'
    $path = Join-Path $dir 'settings.json'
    $null = New-Item -ItemType Directory -Path $dir -Force

    $data = [pscustomobject]@{}
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        # ReadAllText also strips a BOM; an empty file counts as an empty object.
        $text = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding $false))
        if ($text.Trim()) {
            $parsed = $null
            $readable = $true
            try { $parsed = ConvertFrom-Json -InputObject $text -ErrorAction Stop } catch { $readable = $false }
            if (-not $readable) {
                Stop-Cpa '%USERPROFILE%\.claude\settings.json не читается как JSON; исправьте файл и запустите установку снова. Настройки Claude Code не изменены.'
            }
            if (-not $text.TrimStart().StartsWith('{') -or $parsed -isnot [System.Management.Automation.PSCustomObject]) {
                Stop-Cpa '%USERPROFILE%\.claude\settings.json должен быть JSON-объектом. Настройки Claude Code не изменены.'
            }
            $data = $parsed
        }

        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup = $path + '.bak-cpa-' + $stamp
        $n = 1
        while (Test-Path -LiteralPath $backup) { $backup = $path + '.bak-cpa-' + $stamp + '-' + $n; $n++ }
        Copy-Item -LiteralPath $path -Destination $backup
        # Backups can hold old keys: keep only the newest three.
        $backups = @(Get-ChildItem -LiteralPath $dir -File -Filter 'settings.json.bak-cpa-*' | Sort-Object Name)
        $extra = $backups.Count - $script:CpaConst.ClaudeCodeBackupsKept
        if ($extra -gt 0) {
            $backups | Select-Object -First $extra | Remove-Item -Force -ErrorAction SilentlyContinue
        }
    }

    $envObj = Get-CpaObjectProp $data 'env'
    $notes = New-Object System.Collections.ArrayList
    # A key for another service must never be sent to CPA. -cne: keys are case-sensitive.
    $otherProp = $envObj.PSObject.Properties['ANTHROPIC_API_KEY']
    if ($otherProp -and $otherProp.Value -is [string] -and $otherProp.Value -and $otherProp.Value -cne $key) {
        $null = $envObj.PSObject.Properties.Remove('ANTHROPIC_API_KEY')
        $null = $notes.Add('убран ANTHROPIC_API_KEY (ключ другого сервиса; он остался в копии settings.json.bak-cpa-*)')
    }
    $pinned = $envObj.PSObject.Properties['ANTHROPIC_MODEL']
    if ($pinned -and $pinned.Value) {
        $null = $notes.Add('в env задан ANTHROPIC_MODEL: он главнее модели по умолчанию и закрепляет одну модель')
    }

    $fable = $script:CpaConst.FableModel
    Set-CpaProp $envObj 'ANTHROPIC_BASE_URL' $base
    Set-CpaProp $envObj 'ANTHROPIC_AUTH_TOKEN' $key
    Set-CpaProp $envObj 'ANTHROPIC_DEFAULT_OPUS_MODEL' $script:CpaConst.ModelOpus
    Set-CpaProp $envObj 'ANTHROPIC_DEFAULT_SONNET_MODEL' $script:CpaConst.ModelSonnet
    Set-CpaProp $envObj 'ANTHROPIC_DEFAULT_HAIKU_MODEL' $script:CpaConst.ModelHaiku
    Set-CpaProp $envObj 'ANTHROPIC_SMALL_FAST_MODEL' $script:CpaConst.ModelHaiku
    if ($script:CpaFableOk) { Set-CpaProp $envObj 'ANTHROPIC_DEFAULT_FABLE_MODEL' $fable.name }
    elseif ($envObj.PSObject.Properties['ANTHROPIC_DEFAULT_FABLE_MODEL']) { $null = $envObj.PSObject.Properties.Remove('ANTHROPIC_DEFAULT_FABLE_MODEL') }
    Set-CpaPropDefault $envObj 'API_TIMEOUT_MS' '600000'
    if (-not $script:Opt.KeepTelemetry) { Set-CpaPropDefault $envObj 'DISABLE_TELEMETRY' '1' }
    Set-CpaProp $data 'env' $envObj

    # Default model and fallbacks only name models the key can use.
    $opusOk = [bool]$script:CpaClaudeOk[$script:CpaConst.ModelOpus]
    $fallback = @()
    if ($opusOk) { $fallback += $script:CpaConst.ModelOpus }
    if ($script:CpaFableOk) { $fallback += $fable.name }
    $defaultAlias = 'haiku'
    if ($script:CpaClaudeOk[$script:CpaConst.ModelSonnet]) { $defaultAlias = 'sonnet' } elseif ($opusOk) { $defaultAlias = 'opus' }
    Set-CpaPropDefault $data 'model' $defaultAlias
    if ($fallback.Count -gt 0) { Set-CpaPropDefault $data 'fallbackModel' $fallback }
    # Without Fable access a fallback to it would fail: drop it from the list.
    $lost = @()
    if (-not $opusOk) { $lost += $script:CpaConst.ModelOpus }
    if (-not $script:CpaFableOk) { $lost += $fable.name }
    if ($lost.Count -gt 0) {
        $fbProp = $data.PSObject.Properties['fallbackModel']
        if ($fbProp -and ($fbProp.Value -is [array]) -and (@($fbProp.Value | Where-Object { $lost -contains $_ }).Count -gt 0)) {
            $kept = @($fbProp.Value | Where-Object { $lost -notcontains $_ })
            if ($kept.Count -gt 0) { Set-CpaProp $data 'fallbackModel' $kept } else { $null = $data.PSObject.Properties.Remove('fallbackModel') }
        }
    }
    foreach ($flag in @('alwaysThinkingEnabled', 'showThinkingSummaries', 'skipWebFetchPreflight')) {
        Set-CpaPropDefault $data $flag $true
    }

    # The top-level effortLevel is ignored for the 5.x models; effort has to be
    # set per model under modelSettings.
    $modelSettings = Get-CpaObjectProp $data 'modelSettings'
    $efforts = New-Object System.Collections.ArrayList
    if ($opusOk) { $null = $efforts.Add(@($script:CpaConst.ModelOpus, 'xhigh')) }
    $null = $efforts.Add(@($script:CpaConst.ModelSonnet, 'high'))
    if ($script:CpaFableOk) { $null = $efforts.Add(@($fable.name, 'xhigh')) }
    foreach ($pair in $efforts) {
        $entry = Get-CpaObjectProp $modelSettings $pair[0]
        Set-CpaPropDefault $entry 'effortLevel' $pair[1]
        Set-CpaProp $modelSettings $pair[0] $entry
    }
    if (-not $script:CpaFableOk) {
        # Remove only the entry the installer itself wrote (effort and nothing else).
        $fableEntry = $modelSettings.PSObject.Properties[$fable.name]
        if ($fableEntry -and @($fableEntry.Value.PSObject.Properties).Count -eq 1 -and $fableEntry.Value.effortLevel -eq 'xhigh') {
            $null = $modelSettings.PSObject.Properties.Remove($fable.name)
        }
    }
    if (-not $opusOk) {
        $opusEntry = $modelSettings.PSObject.Properties[$script:CpaConst.ModelOpus]
        if ($opusEntry -and @($opusEntry.Value.PSObject.Properties).Count -eq 1 -and $opusEntry.Value.effortLevel -eq 'xhigh') {
            $null = $modelSettings.PSObject.Properties.Remove($script:CpaConst.ModelOpus)
        }
    }
    Set-CpaProp $data 'modelSettings' $modelSettings

    # Main CPA models (GPT, Gemini, DeepSeek): modelPicker (Claude Code 2.1.242+ and Orca).
    # The user's own rows stay; legacy and revoked rows for our model ids are removed.
    if ($script:CpaGoogleOk.Count -gt 0) {
        $pickerProp = $data.PSObject.Properties['modelPicker']
        $picker = [pscustomobject]@{}
        if ($pickerProp) { $picker = $pickerProp.Value }
        $optionsProp = $null
        if ($picker -is [System.Management.Automation.PSCustomObject]) { $optionsProp = $picker.PSObject.Properties['options'] }
        if ($picker -isnot [System.Management.Automation.PSCustomObject] -or ($optionsProp -and $optionsProp.Value -isnot [array])) {
            $null = $notes.Add('modelPicker в settings.json имеет другой вид: основные модели CPA не добавлены')
        } else {
            $drop = @(@(Get-CpaGoogleModel | ForEach-Object { $_.name }) + @($script:CpaConst.LegacyAliases))
            $options = @()
            if ($optionsProp) { $options = @($optionsProp.Value | Where-Object { $drop -notcontains $_.model }) }
            foreach ($g in (Get-CpaGoogleModel)) {
                if ($script:CpaGoogleOk[$g.name]) {
                    $options += [pscustomobject][ordered]@{ model = $g.name; label = $g.label; description = (Get-CpaPickerDescription $g.label) }
                }
            }
            if ($options.Count -gt 0) {
                Set-CpaProp $picker 'options' $options
                Set-CpaProp $data 'modelPicker' $picker
            } else {
                if ($optionsProp) { $null = $picker.PSObject.Properties.Remove('options') }
                if (@($picker.PSObject.Properties).Count -gt 0) { Set-CpaProp $data 'modelPicker' $picker }
                elseif ($pickerProp) { $null = $data.PSObject.Properties.Remove('modelPicker') }
            }
        }
    }

    Write-CpaJsonFile $path $data

    $fbProp = $data.PSObject.Properties['fallbackModel']
    $fallbackText = '—'
    if ($null -ne $fbProp -and $null -ne $fbProp.Value) {
        if ($fbProp.Value -is [array]) { $fallbackText = ($fbProp.Value -join ', ') } else { $fallbackText = [string]$fbProp.Value }
    }
    Write-CpaLog ('claude_code_settings: ' + $path)
    Write-CpaLog ('model: ' + [string]$data.model + ' | fallback: ' + $fallbackText)
    foreach ($note in $notes) { Write-CpaLog ('заметка: ' + $note) }
}

# Returns a hashtable describing the applied 3P configuration.
function Get-CpaConfigState {
    $support = Get-CpaSupportDir
    $state = [ordered]@{ support_dir = $support; applied_id = '(none)'; provider = '(none)'; base_url = '(none)'; base_matches = 'no'; key_kind = 'none'; models = '(none)'; auth_scheme = '(none)'; desktop_home = '(none)'; default_effort = '(none)'; deploymentMode = '(none)' }
    $meta = Read-CpaJson (Join-Path $support 'configLibrary\_meta.json')
    if ($meta -and $meta.appliedId) {
        $state.applied_id = [string]$meta.appliedId
        $p = Read-CpaJson (Join-Path $support ('configLibrary\' + $meta.appliedId + '.json'))
        if ($p) {
            if ($p.inferenceProvider) { $state.provider = [string]$p.inferenceProvider }
            if ($p.inferenceGatewayBaseUrl) { $state.base_url = [string]$p.inferenceGatewayBaseUrl }
            if (([string]$p.inferenceGatewayBaseUrl).TrimEnd('/') -eq $script:Opt.BaseUrl.TrimEnd('/')) { $state.base_matches = 'yes' }
            $k = [string]$p.inferenceGatewayApiKey
            if ($k) { if ($k.Length -le 100) { $state.key_kind = 'direct' } else { $state.key_kind = 'encrypted' } }
            $names = @($p.inferenceModels | ForEach-Object { $_.name } | Where-Object { $_ })
            if ($names.Count -gt 0) { $state.models = $names -join ', ' }
            if ($p.inferenceGatewayAuthScheme) { $state.auth_scheme = [string]$p.inferenceGatewayAuthScheme }
            if ($p.desktopHome) { $state.desktop_home = [string]$p.desktopHome }
            if ($p.defaultModelEffort) { $state.default_effort = [string]$p.defaultModelEffort }
            if ($p.PSObject.Properties['chatTabEnabled']) {
                $state['deprecated_key'] = 'chatTabEnabled (запустите установку ещё раз, чтобы заменить его на desktopHome)'
            }
        }
    }
    $desktop = Read-CpaJson (Join-Path $support 'claude_desktop_config.json')
    if ($desktop -and $desktop.deploymentMode) { $state.deploymentMode = [string]$desktop.deploymentMode }
    return $state
}

# --- model list auto-sync -------------------------------------------------------

# Claude Desktop shows only the models in inferenceModels once that list exists,
# so a model added to CPA later never appears on its own. The sync compares the
# list with /v1/models and adds or removes only aliases that follow the naming
# convention (opus|sonnet|haiku-<name>-claude-code). Everything else in the
# profile stays as it is.
function Get-CpaSyncDir { return (Join-Path $env:LOCALAPPDATA 'claude-desktop-cpa\sync') }
function Get-CpaSyncRunner { return (Join-Path (Get-CpaSyncDir) 'install.ps1') }
function Get-CpaSyncLog { return (Join-Path $env:LOCALAPPDATA 'claude-desktop-cpa\sync.log') }

# A scheduled run has no window, so what changed is also written to a log file.
function Write-CpaSyncLog {
    param([string]$Message)
    $path = Get-CpaSyncLog
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Length -gt 100000)) {
        Remove-Item -LiteralPath $path -Force
    }
    Add-Content -LiteralPath $path -Encoding UTF8 -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm') + ' ' + $Message)
}

# The applied gateway profile, or $null when Claude Desktop is not set up for CPA.
function Get-CpaSyncProfile {
    $support = Get-CpaSupportDir
    $meta = Read-CpaJson (Join-Path $support 'configLibrary\_meta.json')
    if (-not $meta -or -not $meta.appliedId) { return $null }
    $path = Join-Path $support ('configLibrary\' + $meta.appliedId + '.json')
    $data = Read-CpaJson $path
    if (-not $data -or [string]$data.inferenceProvider -ne 'gateway') { return $null }
    $base = ([string]$data.inferenceGatewayBaseUrl).TrimEnd('/')
    if ($base -notmatch '^https?://') { return $null }
    return @{ Path = $path; Base = $base; Support = $support }
}

# "opus-astra-6-3-claude-code" -> "opus-astra-6-3-claude-code=Astra 6.3=claude-opus-5-6"
function Get-CpaDerivedModelSpec {
    param([string]$Name)
    $behaves = @{ opus = 'claude-opus-5-6'; sonnet = 'claude-sonnet-5'; haiku = 'claude-haiku-5-5' }
    $tier = $Name.Split('-')[0]
    $suffix = '-claude-code'
    $middle = $Name.Substring($tier.Length + 1, $Name.Length - $tier.Length - 1 - $suffix.Length).Split('-')
    $words = @()
    $nums = @()
    foreach ($part in $middle) {
        if ($part -match '^\d+$') { $nums += $part }
        else { $words += ($part.Substring(0, 1).ToUpperInvariant() + $part.Substring(1)) }
    }
    $pieces = @($words)
    if ($nums.Count -gt 0) { $pieces += ($nums -join '.') }
    $label = $pieces -join ' '
    if (-not $label) { $label = $Name }
    return ('{0}={1}={2}' -f $Name, $label, $behaves[$tier])
}

# Compares /v1/models with models.json. PlanCode: 0 = plan made (it may be
# empty), 3 = the key was refused, CPA is unreachable or the answer has no models
# (nothing is ever removed then). The key goes only to the profile's address.
function Get-CpaSyncPlan {
    param($Context, [string]$ApiKey)
    $result = @{ PlanCode = 0; PlanAdd = @(); PlanRemove = @(); LiveIds = @() }
    $answer = Invoke-CpaHttp -Url ($Context.Base + '/v1/models') -Headers @{ 'x-api-key' = $ApiKey } -TimeoutSec 25
    if ($answer.Status -ne 200) { $result.PlanCode = 3; return $result }
    $ids = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    try {
        $parsed = $answer.Body | ConvertFrom-Json
        foreach ($item in @($parsed.data)) {
            if ($item -and $item.id -is [string] -and $item.id) { $null = $ids.Add($item.id) }
        }
    } catch { $result.PlanCode = 3; return $result }
    if ($ids.Count -eq 0) { $result.PlanCode = 3; return $result }

    $known = @{}
    foreach ($main in $script:CpaConst.MainModels) {
        $known[$main.name] = ('{0}={1}={2}' -f $main.name, $main.label, $main.behavesAs)
    }
    $have = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($entry in @(Read-CpaModelFile)) { $null = $have.Add([string]$entry['name']) }
    $convention = '^(opus|sonnet|haiku)-[a-z0-9]+(-[a-z0-9]+)*-claude-code$'
    $add = New-Object System.Collections.ArrayList
    if ($script:Opt.MainModels) {
        foreach ($id in $ids) {
            if (($id -cmatch $convention) -and -not $have.Contains($id)) {
                if ($known.ContainsKey($id)) { $null = $add.Add($known[$id]) }
                else { $null = $add.Add((Get-CpaDerivedModelSpec $id)) }
            }
        }
    }
    $remove = New-Object System.Collections.ArrayList
    foreach ($name in $have) {
        if (($name -cmatch $convention) -and -not $ids.Contains($name)) { $null = $remove.Add($name) }
    }
    $result.PlanAdd = $add.ToArray()
    $result.PlanRemove = $remove.ToArray()
    $result.LiveIds = @($ids | Where-Object { $_ -cmatch $convention })
    return $result
}

# Updates modelPicker.options in %USERPROFILE%\.claude\settings.json when that file
# exists and points at the same CPA host. Keeps the user's own non-CPA rows,
# preserves every other setting, and returns $false without writing when unchanged.
function Update-CpaClaudeCodePicker {
    param([string]$HostName, [string[]]$LiveIds)
    $dir = Join-Path $env:USERPROFILE '.claude'
    $path = Join-Path $dir 'settings.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $text = ''
    try { $text = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding $false)) } catch { return $false }
    if (-not $text -or -not $text.Trim() -or -not $text.TrimStart().StartsWith('{')) { return $false }
    $data = $null
    try { $data = ConvertFrom-Json -InputObject $text -ErrorAction Stop } catch { return $false }
    if ($data -isnot [System.Management.Automation.PSCustomObject]) { return $false }
    $envProp = $data.PSObject.Properties['env']
    if (-not $envProp -or $envProp.Value -isnot [System.Management.Automation.PSCustomObject]) { return $false }
    $ccBase = [string]$envProp.Value.ANTHROPIC_BASE_URL
    if ((Get-CpaUrlHost $ccBase) -ne $HostName.ToLowerInvariant()) { return $false }

    $pickerProp = $data.PSObject.Properties['modelPicker']
    $oldPicker = $null
    if ($pickerProp) { $oldPicker = $pickerProp.Value }
    $optionsProp = $null
    if ($null -ne $oldPicker) {
        if ($oldPicker -isnot [System.Management.Automation.PSCustomObject]) { return $false }
        $optionsProp = $oldPicker.PSObject.Properties['options']
        if ($optionsProp -and $optionsProp.Value -isnot [array]) { return $false }
    }

    $convention = '^(opus|sonnet|haiku)-[a-z0-9]+(-[a-z0-9]+)*-claude-code$'
    $legacy = @($script:CpaConst.LegacyAliases)
    $liveSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($id in @($LiveIds)) { if ($id) { $null = $liveSet.Add($id) } }

    $knownOrder = @{}
    $knownLabels = @{}
    for ($idx = 0; $idx -lt $script:CpaConst.MainModels.Count; $idx++) {
        $mm = $script:CpaConst.MainModels[$idx]
        $knownOrder[$mm.name] = $idx
        $knownLabels[$mm.name] = $mm.label
    }

    $storedLabels = @{}
    foreach ($entry in @(Read-CpaModelFile)) {
        $n = [string]$entry['name']
        if ($n) {
            $lbl = [string]$entry['labelOverride']
            if (-not $lbl) { $lbl = $n }
            $storedLabels[$n] = $lbl
        }
    }

    $existingOpts = @()
    if ($optionsProp) { $existingOpts = @($optionsProp.Value) }
    $existingCpa = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $keptUser = New-Object System.Collections.ArrayList
    foreach ($opt in $existingOpts) {
        $m = ''
        if ($opt -is [System.Management.Automation.PSCustomObject] -and $opt.PSObject.Properties['model']) {
            $m = [string]$opt.model
        }
        if ($m -and ($m -cmatch $convention)) {
            $null = $existingCpa.Add($m)
        } elseif (-not ($m -and ($legacy -ccontains $m))) {
            $null = $keptUser.Add($opt)
        }
    }

    $targets = @($storedLabels.Keys | Where-Object { ($_ -cmatch $convention) -and $liveSet.Contains($_) })
    if (-not $script:Opt.MainModels) {
        $targets = @($targets | Where-Object { $existingCpa.Contains($_) })
    }
    $targets = @($targets | Sort-Object @{ Expression = { if ($knownOrder.ContainsKey($_)) { $knownOrder[$_] } else { 9999 } } }, @{ Expression = { $_ } })

    $newOpts = New-Object System.Collections.ArrayList
    foreach ($u in $keptUser) { $null = $newOpts.Add($u) }
    foreach ($mid in $targets) {
        $lbl = $mid
        if ($knownLabels.ContainsKey($mid)) { $lbl = $knownLabels[$mid] }
        elseif ($storedLabels.ContainsKey($mid)) { $lbl = $storedLabels[$mid] }
        $null = $newOpts.Add([pscustomobject][ordered]@{
            model       = $mid
            label       = $lbl
            description = (Get-CpaPickerDescription $lbl)
        })
    }

    $newPicker = [pscustomobject]@{}
    if ($oldPicker) {
        foreach ($prop in $oldPicker.PSObject.Properties) {
            if ($prop.Name -ne 'options') { Set-CpaProp $newPicker $prop.Name $prop.Value }
        }
    }
    $hasNewPicker = $false
    if ($newOpts.Count -gt 0) {
        Set-CpaProp $newPicker 'options' ([object[]]$newOpts.ToArray())
        $hasNewPicker = $true
    } elseif (@($newPicker.PSObject.Properties).Count -gt 0) {
        $hasNewPicker = $true
    }

    $oldJson = ''
    if ($pickerProp -and $null -ne $oldPicker) { $oldJson = ConvertTo-Json -Compress -Depth 10 -InputObject $oldPicker }
    $newJson = ''
    if ($hasNewPicker) { $newJson = ConvertTo-Json -Compress -Depth 10 -InputObject $newPicker }
    if ($oldJson -ceq $newJson) { return $false }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = $path + '.bak-cpa-' + $stamp
    $bn = 1
    while (Test-Path -LiteralPath $backup) { $backup = $path + '.bak-cpa-' + $stamp + '-' + $bn; $bn++ }
    Copy-Item -LiteralPath $path -Destination $backup
    $backups = @(Get-ChildItem -LiteralPath $dir -File -Filter 'settings.json.bak-cpa-*' | Sort-Object Name)
    $extra = $backups.Count - $script:CpaConst.ClaudeCodeBackupsKept
    if ($extra -gt 0) {
        $backups | Select-Object -First $extra | Remove-Item -Force -ErrorAction SilentlyContinue
    }

    if ($hasNewPicker) { Set-CpaProp $data 'modelPicker' $newPicker }
    elseif ($pickerProp) { $null = $data.PSObject.Properties.Remove('modelPicker') }
    Write-CpaJsonFile $path $data
    return $true
}

# Rebuilds inferenceModels only: the models already there stay, those in
# Touched are dropped, then the extras from models.json are appended the same
# way Write-CpaConfig does it. Every other profile key is kept as it is.
function Set-CpaSyncProfileModelList {
    param($Context, [string[]]$Touched)
    $data = Read-CpaJson $Context.Path
    if (-not $data) { Stop-Cpa 'Профиль Claude Desktop не читается.' }
    $models = New-Object System.Collections.ArrayList
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($model in @($data.inferenceModels)) {
        if ($null -eq $model) { continue }
        $nameProp = $model.PSObject.Properties['name']
        $name = ''
        if ($nameProp -and $nameProp.Value -is [string]) { $name = $nameProp.Value }
        if ($name -and ($Touched -ccontains $name)) { continue }
        $null = $models.Add($model)
        if ($name) { $null = $seen.Add($name) }
    }
    foreach ($entry in @(Read-CpaModelFile)) {
        $name = [string]$entry['name']
        if (-not $seen.Add($name)) { continue }
        $item = [ordered]@{}
        foreach ($key in $script:CpaConst.ModelKeys) {
            if ($entry.Contains($key)) { $item[$key] = $entry[$key] }
        }
        $item['name'] = $name
        if (-not $item.Contains('supports1m')) { $item['supports1m'] = $false }
        if ($script:CpaConst.ModelTiers -cnotcontains [string]$item['anthropicFamilyTier']) {
            $item['anthropicFamilyTier'] = Get-CpaModelTier $name
        }
        $null = $models.Add([pscustomobject]$item)
    }
    $backups = Join-Path $Context.Support '.cpa-backups'
    $null = New-Item -ItemType Directory -Path $backups -Force
    Copy-Item -LiteralPath $Context.Path -Destination (Join-Path $backups ('sync-' + (Split-Path -Leaf $Context.Path))) -Force
    Set-CpaProp $data 'inferenceModels' ([object[]]$models.ToArray())
    Write-CpaJsonFile $Context.Path $data
}

# The scheduled run and -SyncModels. Quiet unless the list changed or a person
# started it. Never removes anything when CPA does not answer properly.
function Invoke-CpaModelSync {
    $say = Test-CpaInteractive
    if (-not (Get-CpaInstalledApp)) { return 0 }
    if ((Get-CpaAppProcess).Count -gt 0) {
        if ($say) { Write-CpaLog 'Claude запущен: список моделей не меняю, попробую позже.' }
        return 0
    }
    $context = Get-CpaSyncProfile
    if (-not $context) {
        if ($say) { Write-CpaLog 'Claude Desktop ещё не настроен на CPA: запустите установку.' }
        return 0
    }
    $hostName = Get-CpaUrlHost $context.Base
    # The key in the profile is encrypted by the app after its first start, so
    # the keys of Claude Code and Codex for the same address are tried too.
    $candidates = New-Object System.Collections.ArrayList
    foreach ($found in @((Get-CpaKeyFromProfile $hostName), (Get-CpaKeyFromClaudeSetting $hostName), (Get-CpaKeyFromCodex $hostName))) {
        if ($found -and -not $candidates.Contains($found)) { $null = $candidates.Add($found) }
    }
    if ($candidates.Count -eq 0) {
        if ($say) { Write-CpaWarn 'Не нашёл ключ CPA, который можно использовать (профиль зашифрован, в Claude Code и Codex его нет): список моделей не менял.' }
        return 0
    }
    $plan = $null
    foreach ($candidate in $candidates) {
        $plan = Get-CpaSyncPlan -Context $context -ApiKey $candidate
        if ($plan.PlanCode -ne 3) { break }
    }
    if ($plan.PlanCode -ne 0) {
        if ($say) { Write-CpaWarn 'CPA недоступен или ключ не принят: список моделей не менял.' }
        return 0
    }
    if ($plan.PlanAdd.Count -eq 0 -and $plan.PlanRemove.Count -eq 0) {
        if (Update-CpaClaudeCodePicker -HostName $hostName -LiveIds $plan.LiveIds) {
            $ccMsg = 'Список моделей Claude Code обновлён.'
            Write-CpaSyncLog $ccMsg
            if ($say) { Write-CpaLog $ccMsg }
        } elseif ($say) {
            Write-CpaLog 'Список моделей уже актуален.'
        }
        return 0
    }
    $removed = @($plan.PlanRemove)
    $added = New-Object System.Collections.ArrayList
    if ($removed.Count -gt 0) { Update-CpaModelFile -Mode remove -Spec ([string[]]$removed) 6>$null }
    foreach ($spec in $plan.PlanAdd) {
        $name = $spec.Split('=')[0]
        try {
            Update-CpaModelFile -Mode add -Spec @($spec) 6>$null
            $null = $added.Add($name)
        } catch {
            if ($say) { Write-CpaWarn ('Не добавил ' + $name + ': Claude Desktop не принимает такое имя.') }
        }
    }
    if ($removed.Count -eq 0 -and $added.Count -eq 0) {
        if (Update-CpaClaudeCodePicker -HostName $hostName -LiveIds $plan.LiveIds) {
            $ccMsg = 'Список моделей Claude Code обновлён.'
            Write-CpaSyncLog $ccMsg
            if ($say) { Write-CpaLog $ccMsg }
        }
        return 0
    }
    Set-CpaSyncProfileModelList -Context $context -Touched ([string[]](@($removed) + @($added)))
    $null = Update-CpaClaudeCodePicker -HostName $hostName -LiveIds $plan.LiveIds
    $message = 'Список моделей обновлён. Добавлено: ' + ($added -join ', ') + '; убрано: ' + ($removed -join ', ') + '. Перезапустите Claude, чтобы увидеть.'
    Write-CpaSyncLog $message
    if ($say) { Write-CpaLog $message }
    return 0
}

# --- auto-sync (Task Scheduler) ---------------------------------------------------

function Test-CpaAutoSyncOn {
    try {
        $task = Get-ScheduledTask -TaskName $script:CpaSyncConst.TaskName -ErrorAction SilentlyContinue
        return [bool]($task -and (Test-Path -LiteralPath (Get-CpaSyncRunner)))
    } catch { return $false }
}

# Puts the runner (a copy of this installer) in place. A file run directly is
# copied; `irm | iex` has no file, so the release copy is downloaded and checked
# against SHA256SUMS of the same release.
function Install-CpaSyncRunner {
    param([string]$SourcePath = $PSCommandPath)
    $marker = 'function Invoke-CpaModelSync'
    $dir = Get-CpaSyncDir
    $null = New-Item -ItemType Directory -Path $dir -Force
    $target = Get-CpaSyncRunner
    $tmp = $target + '.new'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $text = $null
    if ($SourcePath -and (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        $own = Get-Content -Raw -Encoding UTF8 -LiteralPath $SourcePath
        if ($own -and $own.Contains($marker)) { $text = $own }
    }
    if (-not $text) {
        $sums = $target + '.sums'
        try {
            Invoke-WebRequest -UseBasicParsing -Uri ($script:CpaSyncConst.ReleaseBase + '/install.ps1') -OutFile $tmp
            Invoke-WebRequest -UseBasicParsing -Uri ($script:CpaSyncConst.ReleaseBase + '/SHA256SUMS') -OutFile $sums
            $want = ''
            foreach ($line in @(Get-Content -LiteralPath $sums)) {
                if ($line -match '^([0-9a-fA-F]{64})\s+\*?install\.ps1\s*$') { $want = $Matches[1].ToLowerInvariant(); break }
            }
            $got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
            if (-not $want -or $want -ne $got) { throw 'Контрольная сумма install.ps1 из выпуска не совпала.' }
            $text = Get-Content -Raw -Encoding UTF8 -LiteralPath $tmp
        } finally {
            Remove-Item -LiteralPath $sums -Force -ErrorAction SilentlyContinue
        }
        if (-not $text -or -not $text.Contains($marker)) { throw 'В последнем выпуске ещё нет режима -SyncModels.' }
    }
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) { throw 'Копия установщика не прошла проверку синтаксиса.' }
    [System.IO.File]::WriteAllText($tmp, $text, $utf8)
    Move-Item -LiteralPath $tmp -Destination $target -Force
}

function Register-CpaSyncTask {
    $runner = (Get-CpaSyncRunner).Replace("'", "''")
    $inner = "& ([scriptblock]::Create((Get-Content -Raw -Encoding UTF8 -LiteralPath '" + $runner + "'))) -SyncModels"
    # -ClaudeOnly is remembered: the sync then never adds the GPT models.
    if (-not $script:Opt.MainModels) { $inner += ' -ClaudeOnly' }
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -Command "' + $inner + '"')
    $atLogon = New-ScheduledTaskTrigger -AtLogOn -User $user
    $hourly = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Hours 1) -RepetitionDuration (New-TimeSpan -Days 3650)
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $null = Register-ScheduledTask -TaskName $script:CpaSyncConst.TaskName -Action $action -Trigger @($atLogon, $hourly) -Settings $settings -Principal $principal -Description 'Обновляет список моделей Claude Desktop из CPA' -Force
}

function Remove-CpaAutoSync {
    Unregister-ScheduledTask -TaskName $script:CpaSyncConst.TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Get-CpaSyncDir) -Recurse -Force -ErrorAction SilentlyContinue
}

# Never fails the installer: a problem here only means no auto-update.
function Enable-CpaAutoSync {
    try {
        if (-not $script:Opt.AutoSync) {
            if ((Test-CpaAutoSyncOn) -or (Test-Path -LiteralPath (Get-CpaSyncDir))) {
                Remove-CpaAutoSync
                Write-CpaLog 'Автообновление списка моделей выключено.'
            }
            return
        }
        Install-CpaSyncRunner
        Register-CpaSyncTask
        Write-CpaLog 'Автообновление списка моделей включено (раз в час и при входе; выключить: -NoAutoSync).'
    } catch {
        Write-CpaWarn ('Автообновление списка моделей не включено: ' + $_.Exception.Message + ' Новые модели появятся при следующем запуске установки.')
    }
}

# --- modes -----------------------------------------------------------------------------

function Invoke-CpaCheck {
    $ok = $true
    Write-CpaLog '== Claude Desktop =='
    $app = Get-CpaInstalledApp
    if ($app) {
        Write-CpaLog ('kind: ' + $app.Kind)
        Write-CpaLog ('version: ' + $app.Version)
        Write-CpaLog ('path: ' + $app.Path)
        if ($app.Kind -eq 'msix') { Write-CpaLog ('publisher: Anthropic (' + $script:CpaConst.PackageFamily + ')') }
        Write-CpaLog ('running: ' + $(if ((Get-CpaAppProcess).Count -gt 0) { 'yes' } else { 'no' }))
    } else {
        Write-CpaWarn 'Claude Desktop не установлен.'
        $ok = $false
    }
    $latest = Get-CpaLatestArtifact
    Write-CpaLog ('latest: ' + $(if ($latest.Version) { $latest.Version } else { 'unknown' }) + ' (' + $latest.Source + ')')
    Write-CpaLog ('vm_platform: ' + (Get-CpaVmPlatformState))

    Write-CpaLog ''
    Write-CpaLog '== CPA / 3P config =='
    $state = Get-CpaConfigState
    foreach ($name in $state.Keys) { Write-CpaLog ('{0}: {1}' -f $name, $state[$name]) }
    if ($state.provider -ne 'gateway' -or $state.base_matches -ne 'yes' -or $state.deploymentMode -ne '3p' -or $state.models -notmatch 'claude-sonnet-5-6') { $ok = $false }
    if ($state.Contains('deprecated_key')) {
        Write-CpaWarn 'В профиле остался устаревший ключ chatTabEnabled: запустите установку ещё раз.'
        $ok = $false
    }

    Write-CpaLog ''
    Write-CpaLog '== Claude Code (%USERPROFILE%\.claude\settings.json) =='
    $cliInfo = Get-CpaClaudeCodeCli
    if ($cliInfo) { Write-CpaLog ("cli: $($cliInfo.Version) ($($cliInfo.Path))") }
    else { Write-CpaLog 'cli: not installed' }
    $claudeCode = Read-CpaJson (Join-Path $env:USERPROFILE '.claude\settings.json')
    if ($null -eq $claudeCode) {
        Write-CpaLog 'settings.json не найден или не читается (Claude Code в терминале не настроен)'
    } else {
        $ccEnv = $claudeCode.env
        $ccBase = ([string]$ccEnv.ANTHROPIC_BASE_URL).TrimEnd('/')
        Write-CpaLog ('base_url_matches: ' + $(if ($ccBase -eq $script:Opt.BaseUrl.TrimEnd('/')) { 'yes' } else { 'no' }))
        Write-CpaLog ('token_present: ' + $(if ($ccEnv.ANTHROPIC_AUTH_TOKEN) { 'yes' } else { 'no' }))
        $ccModel = [string]$claudeCode.model
        if (-not $ccModel) { $ccModel = '(none)' }
        Write-CpaLog ('model: ' + $ccModel)
    }

    Write-CpaLog ''
    Write-CpaLog '== Автообновление списка моделей =='
    if (Test-CpaAutoSyncOn) { Write-CpaLog ('auto_sync: on (' + $script:CpaSyncConst.TaskName + ')') }
    else { Write-CpaLog 'auto_sync: off (включится при следующей настройке; выключить насовсем: -NoAutoSync)' }

    Write-CpaLog ''
    Write-CpaLog '== Key validation =='
    if (Resolve-CpaKey) {
        Write-CpaLog ('key_source: ' + $script:CpaKeySource)
        if ($state.key_kind -eq 'encrypted') {
            Write-CpaLog 'Ключ в профиле зашифрован приложением (DPAPI); приложение использует его само.'
        } elseif ($script:CpaKeySource -ne 'Claude-3p profile') {
            Write-CpaWarn 'В профиле записан другой ключ, а рабочий найден в другом месте. Запустите скрипт без -Check, чтобы обновить профиль.'
            $ok = $false
        }
    } elseif ($state.key_kind -eq 'encrypted') {
        $log = Join-Path $state.support_dir 'Logs\main.log'
        if ((Test-Path -LiteralPath $log) -and (Get-Content -LiteralPath $log -Tail 200 | Select-String -Pattern 'ConfigHealth.*healthy' -Quiet)) {
            Write-CpaLog 'Журнал приложения подтверждает подключение к CPA.'
        } else {
            Write-CpaWarn 'Ключ зашифрован приложением; подтверждения подключения в журнале нет.'
            $ok = $false
        }
    } else {
        Write-CpaWarn 'Рабочий CPA-ключ не найден.'
        $ok = $false
    }

    Write-CpaLog ''
    if ($ok) {
        Write-CpaLog 'OK: Claude Desktop настроен на CPA. Для работы используйте вкладку Code.'
        return 0
    }
    Write-CpaWarn 'Настройка неполная или ключ не прошёл проверку.'
    return 1
}

function Invoke-CpaDryRun {
    Write-CpaLog 'DRY-RUN: изменения не применяются.'
    $app = Get-CpaInstalledApp
    if ($app) { Write-CpaLog ("app: $($app.Kind) $($app.Version)") } else { Write-CpaLog 'app: not installed' }
    $latest = Get-CpaLatestArtifact
    Write-CpaLog ('latest: ' + $(if ($latest.Version) { $latest.Version } else { 'unknown' }) + ' ' + $latest.Url + ' (' + $latest.Source + ')')
    Write-CpaLog ('3P config: ' + (Get-CpaSupportDir))
    Write-CpaLog ('models: ' + (($script:CpaConst.Models | ForEach-Object { $_.name }) -join ', ') + ', ' + $script:CpaConst.FableModel.name + ' (если ключ его открывает)')
    $dryHome = 'standard'
    if ($script:Opt.CodeOnly) { $dryHome = 'off' }
    Write-CpaLog ('desktopHome: ' + $dryHome)
    if (-not $script:Opt.NoClaudeCode) {
        $dryCli = Get-CpaClaudeCodeCli
        if ($dryCli) { Write-CpaLog ("Claude Code CLI: $($dryCli.Version) ($($dryCli.Path))") }
        else { Write-CpaLog ('Claude Code CLI: был бы установлен (' + (Join-Path $env:USERPROFILE '.local\bin\claude.exe') + ').') }
        Write-CpaLog ('Claude Code: был бы обновлён ' + (Join-Path $env:USERPROFILE '.claude\settings.json') + ' (с копией).')
    }
    if ($script:Opt.MainModels) {
        Write-CpaLog 'main models:'
        foreach ($m in $script:CpaConst.MainModels) { Write-CpaLog ('  ' + $m.name) }
    }
    $extra = Get-CpaModelSummary
    if ($extra) { Write-CpaLog ('extra models: ' + $extra) }
    $null = Resolve-CpaKey
    $vmState = Get-CpaVmPlatformState
    Write-CpaLog ('vm_platform: ' + $vmState)
    if ($vmState -eq 'disabled') { Write-CpaLog 'Было бы предложено включить компонент «Платформа виртуальной машины» (нужна перезагрузка).' }
    Write-CpaLog 'Были бы записаны профиль CPA, _meta.json и deploymentMode=3p.'
    Write-CpaLog ('Автообновление списка моделей: ' + $(if ($script:Opt.AutoSync) { 'было бы включено (планировщик, раз в час)' } else { 'было бы выключено' }) + '.')
    Write-CpaLog ('Claude был бы перезапущен: ' + $(if ($script:Opt.NoRestart) { 'no' } else { 'yes' }) + '.')
}

function Invoke-CpaVerifyDownload {
    $latest = Get-CpaLatestArtifact
    Write-CpaLog ('source: ' + $latest.Source)
    Write-CpaLog ('version: ' + $latest.Version)
    $tmp = New-CpaTempDir
    try {
        $file = Save-CpaArtifact -Url $latest.Url -Directory $tmp
        $identity = Test-CpaArtifact -Path $file -Sha256 $latest.Sha256
        $signature = Get-AuthenticodeSignature -LiteralPath $file
        Write-CpaLog ('package: ' + $identity.Name + ' ' + $identity.Version + ' ' + $identity.Architecture)
        Write-CpaLog ('publisher_id: ' + (Get-CpaPublisherId $identity.Publisher))
        Write-CpaLog ('signature_status: ' + $signature.Status)
        if ($signature.SignerCertificate) { Write-CpaLog ('signature_subject: ' + $signature.SignerCertificate.Subject) }
        Write-CpaLog 'OK: установщик подлинный.'
        return 0
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-CpaMain {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    try {
        if ($script:Opt.Help) { Show-CpaUsage; return 0 }
        Test-CpaPlatform
        Initialize-CpaNetwork
        $script:Opt.BaseUrl = $script:Opt.BaseUrl.TrimEnd('/')
        if ($script:Opt.BaseUrl -notmatch '^https?://') { Stop-Cpa ('Некорректный -BaseUrl: ' + $script:Opt.BaseUrl) }

        if ($script:Opt.VerifyDownload) { return (Invoke-CpaVerifyDownload) }
        if ($script:Opt.SyncModels) { return (Invoke-CpaModelSync) }
        if ($script:Opt.ListModels) { Show-CpaModelList; return 0 }
        if (-not $script:Opt.Check -and -not $script:Opt.DryRun) {
            if ($script:Opt.AddModel.Count -gt 0) { Update-CpaModelFile -Mode add -Spec $script:Opt.AddModel }
            if ($script:Opt.RemoveModel.Count -gt 0) { Update-CpaModelFile -Mode remove -Spec $script:Opt.RemoveModel }
        }
        if ($script:Opt.Check) { return (Invoke-CpaCheck) }
        if ($script:Opt.DryRun) { Invoke-CpaDryRun; return 0 }

        if (-not $script:Opt.ConfigureOnly) {
            Install-CpaApp
            if (-not $script:Opt.NoClaudeCode) { Install-CpaClaudeCodeCli }
        }
        if (-not (Get-CpaInstalledApp)) {
            Stop-Cpa 'Claude Desktop не установлен. Запустите скрипт без -ConfigureOnly или установите приложение.'
        }

        $null = Resolve-CpaKey
        Remove-CpaLegacyModel
        Resolve-CpaClaudeModel
        Resolve-CpaFable
        if ($script:Opt.MainModels) {
            Add-CpaMainModel
            if (-not $script:Opt.NoClaudeCode) { Resolve-CpaGoogleModel }
        }
        Stop-CpaApp
        Write-CpaConfig
        # A problem here must not leave Claude Desktop closed and half configured:
        # warn and carry on.
        $claudeCodeOk = $false
        if (-not $script:Opt.NoClaudeCode) {
            try {
                Write-CpaClaudeCodeConfig
                $claudeCodeOk = $true
            } catch {
                Write-CpaWarn ($_.Exception.Message)
                Write-CpaWarn 'Настройки Claude Code в терминале не записаны. Claude Desktop настроен.'
            }
        }
        if ($script:Opt.NoRestart) { Write-CpaLog 'Настройка записана. Claude не запускался (-NoRestart).' }
        else { Start-CpaApp }
        Enable-CpaAutoSync
        Show-CpaVmPlatformHint

        $app = Get-CpaInstalledApp
        Write-CpaLog ''
        Write-CpaLog 'Готово.'
        Write-CpaLog ('Claude Desktop: ' + $app.Version)
        Write-CpaLog ('3P профиль: ' + (Join-Path (Get-CpaSupportDir) 'configLibrary'))
        $claudeInList = @($script:CpaConst.ModelSonnet, $script:CpaConst.ModelOpus, $script:CpaConst.ModelHaiku | Where-Object { $script:CpaClaudeOk[$_] })
        Write-CpaLog ('Модели Claude: ' + ($claudeInList -join ' '))
        if ($script:Opt.MainModels) {
            if ($script:CpaMainAdded.Count -gt 0) { Write-CpaLog ('Основные модели (GPT, Gemini, DeepSeek) в списке: ' + ($script:CpaMainAdded -join ', ')) }
            if ($script:CpaMainSkipped.Count -gt 0) {
                Write-CpaWarn ('Основные модели (GPT, Gemini, DeepSeek), которых нет в списке (ключу не выданы): ' + ($script:CpaMainSkipped -join ', '))
                Write-CpaWarn 'Передайте это администратору CPA и запустите установку ещё раз.'
            }
        }
        if (-not $script:Opt.NoClaudeCode -and $script:Opt.MainModels) {
            if ($script:CpaGoogleAdded.Count -gt 0) { Write-CpaLog ('Основные модели (GPT, Gemini, DeepSeek) в Claude Code и Orca (/model): ' + ($script:CpaGoogleAdded -join ', ')) }
            if ($script:CpaGoogleSkipped.Count -gt 0) {
                Write-CpaWarn ('Основные модели, которых нет в Claude Code и Orca (ключу не выданы): ' + ($script:CpaGoogleSkipped -join ', '))
                Write-CpaWarn 'Если они нужны, попросите администратора CPA выдать их ключу и запустите установку ещё раз.'
            }
        }
        Write-CpaLog 'Откройте вкладку Code. Если Chat просит войти в claude.ai, работайте во вкладке Code.'
        if ($claudeCodeOk) { Write-CpaLog 'Claude Code в терминале тоже настроен: команда claude.' }
        Write-CpaLog 'Первый запуск Code может докачивать компоненты — это не вход в аккаунт.'
        if ($script:CpaRebootNeeded) { Write-CpaWarn 'Не забудьте перезагрузить компьютер: платформа виртуальной машины заработает только после этого.' }
        return 0
    } catch {
        Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
        return 1
    }
}

# Tests dot-source this file with CPA_INSTALL_SOURCE_ONLY=1 to reach the
# helpers without running the installer. `irm | iex` never sets it.
if ($env:CPA_INSTALL_SOURCE_ONLY -ne '1') {
    $cpaExitCode = Invoke-CpaMain
    # Always report the result through $LASTEXITCODE, which works for every
    # way of starting the script. Only a script file may also call `exit`:
    # under `irm | iex` an `exit` would close the user's PowerShell window.
    $global:LASTEXITCODE = $cpaExitCode
    if ($PSCommandPath -and $MyInvocation.InvocationName -ne '.') { exit $cpaExitCode }
}
