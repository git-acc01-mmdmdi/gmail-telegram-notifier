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

: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required}"
: "${TELEGRAM_CHAT_ID:?TELEGRAM_CHAT_ID is required}"

IMAP_HOST="${IMAP_HOST:-imap.gmail.com}"
IMAP_PORT="${IMAP_PORT:-993}"
IMAP_MAILBOX="${IMAP_MAILBOX:-INBOX}"
ACCOUNTS_FILE="${ACCOUNTS_FILE:-$SCRIPT_DIR/accounts.conf}"
POLL_SECONDS="${POLL_SECONDS:-60}"
SEND_BODY="${SEND_BODY:-false}"
MARK_AS_READ="${MARK_AS_READ:-false}"
MAX_BODY_CHARS="${MAX_BODY_CHARS:-1000}"

if [[ ! -f "$ACCOUNTS_FILE" ]]; then
  echo "Missing $ACCOUNTS_FILE. Copy accounts.example to accounts.conf and fill it in." >&2
  exit 1
fi

imap_request() {
  local username="$1" password="$2" request="$3"
  curl --silent --show-error --fail \
    --url "imaps://${IMAP_HOST}:${IMAP_PORT}/${IMAP_MAILBOX}" \
    --user "${username}:${password}" \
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
  local account_name="$1" username="$2" password="$3" sequence_number="$4" raw from subject date body message

  raw="$(imap_request "$username" "$password" "FETCH ${sequence_number} BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)]")"
  from="$(clean_header_value "$(extract_header FROM "$raw")")"
  subject="$(clean_header_value "$(extract_header SUBJECT "$raw")")"
  date="$(clean_header_value "$(extract_header DATE "$raw")")"

  [[ -n "$from" ]] || from="(نامشخص)"
  [[ -n "$subject" ]] || subject="(بدون موضوع)"
  [[ -n "$date" ]] || date="(بدون تاریخ)"

  message="ایمیل جدید\n\nحساب: ${account_name}\nفرستنده: ${from}\nموضوع: ${subject}\nتاریخ: ${date}"

  if [[ "$SEND_BODY" == "true" ]]; then
    body="$(imap_request "$username" "$password" "FETCH ${sequence_number} BODY.PEEK[TEXT]" \
      | sed -n '/^\* [0-9][0-9]* FETCH/,/^)/p' \
      | sed '1d;$d' \
      | tr -d '\r' \
      | head -c "$MAX_BODY_CHARS")"
    [[ -n "$body" ]] && message+="\n\nمتن:\n${body}"
  fi

  telegram_send "$message"

  if [[ "$MARK_AS_READ" == "true" ]]; then
    imap_request "$username" "$password" "STORE ${sequence_number} +FLAGS (\\Seen)" >/dev/null
  fi
}

check_account_once() {
  local account_name="$1" username="$2" password="$3" state_file="$4"
  local search_result sequence_number last_sequence

  mkdir -p "$(dirname -- "$state_file")"
  touch "$state_file"
  chmod 600 "$state_file" 2>/dev/null || true

  last_sequence="$(cat "$state_file" 2>/dev/null || printf '0')"
  [[ "$last_sequence" =~ ^[0-9]+$ ]] || last_sequence=0

  # Gmail returns message sequence numbers for this SEARCH command.
  search_result="$(imap_request "$username" "$password" "SEARCH UNSEEN")"
  while read -r sequence_number; do
    [[ "$sequence_number" =~ ^[0-9]+$ ]] || continue
    (( sequence_number > last_sequence )) || continue

    if notify_message "$account_name" "$username" "$password" "$sequence_number"; then
      printf '%s\n' "$sequence_number" > "$state_file"
      last_sequence="$sequence_number"
    fi
  done < <(
    printf '%s\n' "$search_result" \
      | grep -Eo '\* SEARCH( [0-9]+)+' \
      | grep -Eo '[0-9]+' || true
  )
}

check_all_accounts() {
  local line account_name username password state_file
  while IFS='|' read -r account_name username password state_file; do
    [[ -z "$account_name" || "$account_name" == \#* ]] && continue
    if [[ -z "$username" || -z "$password" ]]; then
      echo "Invalid account entry: ${account_name}" >&2
      continue
    fi
    state_file="${state_file:-$SCRIPT_DIR/.state-${account_name}}"
    if ! check_account_once "$account_name" "$username" "$password" "$state_file"; then
      echo "[$(date -Is)] Account failed: ${account_name}" >&2
    fi
  done < "$ACCOUNTS_FILE"
}

if [[ "${1:-}" == "--once" ]]; then
  check_all_accounts
  exit 0
fi

echo "Watching accounts from ${ACCOUNTS_FILE}; interval=${POLL_SECONDS}s" >&2
while true; do
  check_all_accounts
  sleep "$POLL_SECONDS"
done
