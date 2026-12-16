#!/usr/bin/env bash
set -Eeuo pipefail

INSTALL_DIR="${1:-/opt/gmail-telegram-notifier}"
SERVICE_USER="gmailnotify"
DEFAULT_INSTALL_DIR="/opt/gmail-telegram-notifier"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root: sudo ./install.sh" >&2
  exit 1
fi

if [[ "$INSTALL_DIR" != /* || "$INSTALL_DIR" == "/" ]]; then
  echo "INSTALL_DIR must be an absolute path other than /." >&2
  exit 1
fi

if ! id "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --home-dir "$INSTALL_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
fi

missing=()
for command in curl jq sed tr mktemp grep awk head date; do
  command -v "$command" >/dev/null 2>&1 || missing+=("$command")
done

if ((${#missing[@]})); then
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    apt-get install -y curl jq coreutils gawk grep sed
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y curl jq coreutils gawk grep sed
  elif command -v yum >/dev/null 2>&1; then
    yum install -y curl jq coreutils gawk grep sed
  else
    printf 'Install these commands before running the installer: %s\n' "${missing[*]}" >&2
    exit 1
  fi
fi

mkdir -p "$INSTALL_DIR"
cp notifier.sh telegram_bot.sh .env.example accounts.example "$INSTALL_DIR/"
sed "s#${DEFAULT_INSTALL_DIR}#${INSTALL_DIR}#g" gmail-telegram-notifier.service \
  > /etc/systemd/system/gmail-telegram-notifier.service
sed "s#${DEFAULT_INSTALL_DIR}#${INSTALL_DIR}#g" gmail-telegram-bot.service \
  > /etc/systemd/system/gmail-telegram-bot.service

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
