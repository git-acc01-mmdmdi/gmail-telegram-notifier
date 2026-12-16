# Gmail Telegram Notifier

A small Bash service that polls multiple Gmail inboxes over IMAP and sends new-email notifications to a Telegram bot.

## Requirements

- Linux
- Bash 4+
- curl
- A Gmail App Password for each account
- A Telegram bot token and chat ID

The Roundcube settings are not used by the notifier itself. Roundcube is only the webmail client; this service connects directly to Gmail:

- IMAP: `imap.gmail.com:993` over SSL/TLS
- SMTP settings are not needed because the service only reads mail and sends Telegram API requests.

## Gmail setup

For every Gmail account:

1. Enable 2-Step Verification.
2. Create an App Password at (https://myaccount.google.com/apppasswords).
3. Put that App Password in `accounts.conf`.
4. Use a separate App Password for each Gmail account.

For Google Workspace, an administrator may need to allow IMAP and App Passwords; OAuth2 is preferred where App Passwords are not allowed.

## Telegram setup

1. Create a bot with BotFather.
2. Start a chat with the bot.
3. Set `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` in `.env`.

## Configuration

Copy both examples:

```bash
cp .env.example .env
cp accounts.example accounts.conf
chmod 600 .env accounts.conf
nano .env
nano accounts.conf
```

Each non-comment line in `accounts.conf` uses this format:

```text
account-name|gmail-address|google-app-password|state-file
```

Example:

```text
work|work@gmail.com|app-password-1|/opt/gmail-telegram-notifier/.state-work
personal|personal@gmail.com|app-password-2|/opt/gmail-telegram-notifier/.state-personal
```

The account name is included in every Telegram notification. Each account has its own state file, so messages are tracked independently.

## Local test

```bash
./notifier.sh --once
```

The script searches for unseen messages. Keep `MARK_AS_READ=false` if you do not want it to change Gmail read status.

## Install as a systemd service

```bash
sudo ./install.sh
sudo nano /opt/gmail-telegram-notifier/.env
sudo nano /opt/gmail-telegram-notifier/accounts.conf
sudo -u gmailnotify /opt/gmail-telegram-notifier/notifier.sh --once
sudo systemctl start gmail-telegram-notifier
sudo systemctl enable gmail-telegram-notifier
sudo systemctl status gmail-telegram-notifier
journalctl -u gmail-telegram-notifier -f
```

The installer copies `accounts.example` to `/opt/gmail-telegram-notifier/accounts.conf` if the file does not exist.

## Important limitations

- This is a polling notifier; the default interval is 60 seconds.
- Gmail search results use IMAP message sequence numbers. For a long-running production setup, a UID-based state implementation is preferable if messages are frequently deleted or moved.
- The script sends sender, subject, date, and account name by default. Body previews are disabled by default.
- Keep `.env` and `accounts.conf` out of Git; `.gitignore` excludes them.
