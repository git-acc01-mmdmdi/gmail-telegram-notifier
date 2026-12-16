# Gmail Telegram Notifier

A Bash-only service that polls multiple Gmail inboxes over IMAP and manages accounts through a Telegram bot. Runtime logic does not require Python.

By default, the notifier checks both `INBOX` and Gmail Spam (`[Gmail]/Spam`). Each mailbox has a separate state file because Gmail UIDs are mailbox-specific.

To configure mailboxes, set a comma-separated list in `.env`:

```bash
IMAP_MAILBOXES=INBOX,[Gmail]/Spam
```

## Telegram commands

After installation, send these commands to the bot from the chat ID configured in `.env`:

```text
/add email@gmail.com app-password
/list
/remove email@gmail.com
```

`/add` creates or replaces the account in `accounts.conf`. The notifier service reads the account list on each polling cycle, so the new account is picked up automatically.

Security note: `/add` sends the App Password through Telegram. Use a private chat, never share the bot, and delete the command message afterward. Use a separate Google App Password for each account; never use the normal Gmail password.

Only the `TELEGRAM_CHAT_ID` configured in `.env` can use the management commands.

## Install

```bash
git clone https://github.com/git-acc01-mmdmdi/gmail-telegram-notifier.git
cd gmail-telegram-notifier
chmod +x install.sh notifier.sh telegram_bot.sh
sudo ./install.sh
sudo nano /opt/gmail-telegram-notifier/.env
sudo systemctl start gmail-telegram-notifier gmail-telegram-bot
```

The installer installs `jq` and `curl` when supported by the package manager. Both services are enabled to start automatically after reboot. View logs with:

```bash
journalctl -u gmail-telegram-bot -f
journalctl -u gmail-telegram-notifier -f
```

## Manual account format

```text
account-name|gmail-address|google-app-password|state-file
```

The bot automatically creates a separate state file for each account and includes the account name in notifications.
