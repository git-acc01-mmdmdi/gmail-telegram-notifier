#!/usr/bin/env bash
set -Eeuo pipefail

INSTALL_DIR="${1:-/opt/gmail-telegram-notifier}"
SERVICE_USER="gmailnotify"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo ./install.sh" >&2
  exit 1
fi

if ! id "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --home-dir "$INSTALL_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
fi

if ! command -v jq >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    apt-get install -y jq curl
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y jq curl
  elif command -v yum >/dev/null 2>&1; then
    yum install -y jq curl
  else
    echo "Install jq and curl before running this installer." >&2
    exit 1
  fi
fi

mkdir -p "$INSTALL_DIR"
cp notifier.sh telegram_bot.sh .env.example accounts.example "$INSTALL_DIR/"
cp gmail-telegram-notifier.service gmail-telegram-bot.service /etc/systemd/system/

if [[ ! -f "$INSTALL_DIR/.env" ]]; then
  cp .env.example "$INSTALL_DIR/.env"
  chmod 600 "$INSTALL_DIR/.env"
  echo "Created $INSTALL_DIR/.env; edit it before starting the services."
fi

if [[ ! -f "$INSTALL_DIR/accounts.conf" ]]; then
  cp accounts.example "$INSTALL_DIR/accounts.conf"
  chmod 600 "$INSTALL_DIR/accounts.conf"
  echo "Created $INSTALL_DIR/accounts.conf; add accounts with /add or edit it manually."
fi

chmod 750 "$INSTALL_DIR/notifier.sh" "$INSTALL_DIR/telegram_bot.sh"
chown -R "$SERVICE_USER:$SERVICE_USER" "$INSTALL_DIR"
systemctl daemon-reload
systemctl enable gmail-telegram-notifier.service gmail-telegram-bot.service

echo "Installation complete."
echo "1) Edit: $INSTALL_DIR/.env"
echo "2) Test: sudo -u $SERVICE_USER $INSTALL_DIR/notifier.sh --once"
echo "3) Start: systemctl start gmail-telegram-notifier gmail-telegram-bot"
