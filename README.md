# Gmail Telegram Notifier

A small Bash service that polls a Gmail inbox over IMAP and sends new-email notifications to a Telegram bot.

## Requirements

- Linux
- Bash 4+
- curl
- A Gmail App Password (or another IMAP credential supported by your account)
- A Telegram bot token and chat ID

The Roundcube settings are not used by the notifier itself. Roundcube is only the webmail client; this service connects directly to Gmail:

- IMAP: `imap.gmail.com:993` over SSL/TLS
- SMTP settings are not needed because the service only reads mail and sends Telegram API requests.

## Gmail setup

1. Enable 2-Step Verification on the Google account.
2. Create an App Password at (https://myaccount.google.com/apppasswords).
3. Use the generated 16-character password as `IMAP_PASSWORD`.
4. For Google Workspace, an administrator may need to allow IMAP and App Passwords; OAuth2 is preferred where App Passwords are not allowed.

## Telegram setup

1. Create a bot with BotFather.
2. Start a chat with the bot.
3. Set `TELEGRAM_BOT_TOKEN`.
4. Set `TELEGRAM_CHAT_ID` to your private chat ID. Do not publish the token.

## Local test

```bash
cp .env.example .env
chmod 600 .env
nano .env
./notifier.sh --once
```

The script searches for unseen messages. It stores the last notified message number in `.state`. Keep `MARK_AS_READ=false` if you do not want the script to change Gmail read status.

## Install as a systemd service

```bash
sudo ./install.sh
sudo nano /opt/gmail-telegram-notifier/.env
sudo -u gmailnotify /opt/gmail-telegram-notifier/notifier.sh --once
sudo systemctl start gmail-telegram-notifier
sudo systemctl status gmail-telegram-notifier
journalctl -u gmail-telegram-notifier -f
```

## Important limitations

- This is a polling notifier; the default interval is 60 seconds.
- Gmail search results use IMAP message sequence numbers. For a long-running production setup, a UID-based state implementation is preferable if messages are frequently deleted or moved.
- The script sends sender, subject, and date by default. Body previews are disabled by default.
- Keep `.env` out of Git; `.gitignore` already excludes it.
