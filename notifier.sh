#!/usr/bin/env bash
set -Eeuo pipefail

# Gmail IMAP -> Telegram notifier
# Requires: bash, curl, sed, grep, tr, awk

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/.env}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing $ENV_FILE. Copy .env.example to .env and fill it in." >&2
  exit 1
fi
# shellcheck disable=SC1090
source "$ENV_FILE"

: "${IMAP_USERNAME:?IMAP_USERNAME is required}"
: "${IMAP_PASSWORD:?IMAP_PASSWORD is required}"
: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required}"
: "${TELEGRAM_CHAT_ID:?TELEGRAM_CHAT_ID is required}"

IMAP_HOST="${IMAP_HOST:-imap.gmail.com}"
IMAP_PORT="${IMAP_PORT:-993}"
IMAP_MAILBOX="${IMAP_MAILBOX:-INBOX}"
STATE_FILE="${STATE_FILE:-$SCRIPT_DIR/.state}"
POLL_SECONDS="${POLL_SECONDS:-60}"
SEND_BODY="${SEND_BODY:-false}"
MARK_AS_READ="${MARK_AS_READ:-false}"
MAX_BODY_CHARS="${MAX_BODY_CHARS:-1000}"

mkdir -p "$(dirname -- "$STATE_FILE")"
touch "$STATE_FILE"
chmod 600 "$STATE_FILE" 2>/dev/null || true

imap_request() {
  local request="$1"
  curl --silent --show-error --fail \
    --url "imaps://${IMAP_HOST}:${IMAP_PORT}/${IMAP_MAILBOX}" \
    --user "${IMAP_USERNAME}:${IMAP_PASSWORD}" \
    --request "$request"
}

telegram_send() {
  local text="$1"
  curl --silent --show-error --fail --max-time 30 \
    --request POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "text=${text}" \
    --data-urlencode "disable_web_page_preview=true" >/dev/null
}

clean_header_value() {
  printf '%s' "$1" | tr '\r\n' '  ' | sed -E 's/[[:space:]]+/ /g; s/^ | $//g'
}

extract_header() {
  local name="$1" data="$2"
  printf '%s\n' "$data" \
    | awk -v wanted="$name" 'BEGIN{IGNORECASE=1} $0 ~ "^" wanted ":" {sub(/^[^:]*:[[:space:]]*/, ""); print; exit}' \
    | tr '\r\n' '  ' \
    | sed -E 's/[[:space:]]+/ /g; s/^ | $//g'
}

notify_message() {
  local sequence_number="$1" raw from subject date body message

  raw="$(imap_request "FETCH ${sequence_number} BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)]")"
  from="$(clean_header_value "$(extract_header FROM "$raw")")"
  subject="$(clean_header_value "$(extract_header SUBJECT "$raw")")"
  date="$(clean_header_value "$(extract_header DATE "$raw")")"

  [[ -n "$from" ]] || from="(نامشخص)"
  [[ -n "$subject" ]] || subject="(بدون موضوع)"
  [[ -n "$date" ]] || date="(بدون تاریخ)"

  message="ایمیل جدید\n\nفرستنده: ${from}\nموضوع: ${subject}\nتاریخ: ${date}"

  if [[ "$SEND_BODY" == "true" ]]; then
    body="$(imap_request "FETCH ${sequence_number} BODY.PEEK[TEXT]" \
      | sed -n '/^\* [0-9][0-9]* FETCH/,/^)/p' \
      | sed '1d;$d' \
      | tr -d '\r' \
      | head -c "$MAX_BODY_CHARS")"
    [[ -n "$body" ]] && message+="\n\nمتن:\n${body}"
  fi

  telegram_send "$message"

  if [[ "$MARK_AS_READ" == "true" ]]; then
    imap_request "STORE ${sequence_number} +FLAGS (\\Seen)" >/dev/null
  fi
}

check_once() {
  local search_result sequence_number last_sequence
  last_sequence="$(cat "$STATE_FILE" 2>/dev/null || printf '0')"
  [[ "$last_sequence" =~ ^[0-9]+$ ]] || last_sequence=0

  # Gmail returns message sequence numbers for this SEARCH command.
  search_result="$(imap_request "SEARCH UNSEEN")"
  while read -r sequence_number; do
    [[ "$sequence_number" =~ ^[0-9]+$ ]] || continue
    (( sequence_number > last_sequence )) || continue

    if notify_message "$sequence_number"; then
      printf '%s\n' "$sequence_number" > "$STATE_FILE"
      last_sequence="$sequence_number"
    fi
  done < <(
    printf '%s\n' "$search_result" \
      | grep -Eo '\* SEARCH( [0-9]+)+' \
      | grep -Eo '[0-9]+' || true
  )
}

if [[ "${1:-}" == "--once" ]]; then
  check_once
  exit 0
fi

echo "Watching ${IMAP_USERNAME}/${IMAP_MAILBOX}; interval=${POLL_SECONDS}s" >&2
while true; do
  if ! check_once; then
    echo "[$(date -Is)] IMAP check failed; retrying in ${POLL_SECONDS}s" >&2
  fi
  sleep "$POLL_SECONDS"
done
