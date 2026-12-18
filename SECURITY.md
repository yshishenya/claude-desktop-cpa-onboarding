# Безопасность

Этот скрипт работает с ключами доступа и устанавливает программу на Mac,
поэтому к сообщениям о проблемах безопасности мы относимся серьёзно.

## Как сообщить об уязвимости

**Не создавайте открытое обращение (issue)** — его видят все.

1. Откройте вкладку [Security](https://github.com/yshishenya/claude-desktop-cpa-onboarding/security)
   этого репозитория.
2. Нажмите **Report a vulnerability** и опишите, что вы нашли и как это
   повторить.

Мы постараемся ответить в течение нескольких рабочих дней.

## Если ключ CPA случайно попал в открытый доступ

Например, в обращение, комментарий, чат или на снимок экрана:

1. Сразу попросите администратора CPA отозвать этот ключ и выдать новый.
2. Удалите сообщение с ключом, если это возможно.
3. Запустите перенастройку и введите новый ключ, когда скрипт попросит.
   Параметр `--ask-key` (на Windows — `-AskKey`) не даёт скрипту взять
   старый ключ из сохранённых настроек:

   На Mac (Терминал):

   ```bash
   curl -fsSL https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.sh | bash -s -- --configure-only --ask-key
   ```

   На Windows (PowerShell):

   ```powershell
   & ([scriptblock]::Create(([Text.Encoding]::UTF8.GetString((New-Object Net.WebClient).DownloadData('https://github.com/yshishenya/claude-desktop-cpa-onboarding/releases/latest/download/install.ps1'))))) -ConfigureOnly -AskKey
   ```

4. Если старый ключ записан также в настройках Claude Code
   (`~/.claude/settings.json`) или Codex (`~/.codex/config.toml`), замените
   его и там. На Windows эти файлы лежат в папке `%USERPROFILE%`.

## Что считается проблемой безопасности

- скрипт передаёт ключ куда-то, кроме адреса CPA;
- скрипт печатает ключ на экран или в журналы;
- скрипт может установить приложение, которое не подписано Anthropic;
- файлы с ключом доступны другим пользователям компьютера.

## Поддерживаемые версии

Исправления выходят только для последней версии в ветке `main`.
