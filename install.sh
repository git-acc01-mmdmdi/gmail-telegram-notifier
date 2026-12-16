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

mkdir -p "$INSTALL_DIR"
cp notifier.sh .env.example accounts.example "$INSTALL_DIR/"
cp gmail-telegram-notifier.service /etc/systemd/system/

if [[ ! -f "$INSTALL_DIR/.env" ]]; then
  cp .env.example "$INSTALL_DIR/.env"
  chmod 600 "$INSTALL_DIR/.env"
  echo "Created $INSTALL_DIR/.env; edit it before starting the service."
fi

if [[ ! -f "$INSTALL_DIR/accounts.conf" ]]; then
  cp accounts.example "$INSTALL_DIR/accounts.conf"
  chmod 600 "$INSTALL_DIR/accounts.conf"
  echo "Created $INSTALL_DIR/accounts.conf; add your Gmail accounts before starting the service."
fi

chmod 750 "$INSTALL_DIR/notifier.sh"
chown -R "$SERVICE_USER:$SERVICE_USER" "$INSTALL_DIR"
systemctl daemon-reload
systemctl enable gmail-telegram-notifier.service

echo "Installation complete."
echo "1) Edit: $INSTALL_DIR/.env"
echo "2) Edit: $INSTALL_DIR/accounts.conf"
echo "3) Test: sudo -u $SERVICE_USER $INSTALL_DIR/notifier.sh --once"
echo "4) Start: systemctl start gmail-telegram-notifier"
