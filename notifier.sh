#!/usr/bin/env bash
set -Eeuo pipefail

# Gmail IMAP -> Telegram notifier
# Requires: bash, curl, sed, grep, tr, awk, head, date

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
# Comma-separated IMAP mailboxes. IMAP_MAILBOX is kept as a backward-compatible fallback.
IMAP_MAILBOXES="${IMAP_MAILBOXES:-${IMAP_MAILBOX:-INBOX}}"
ACCOUNTS_FILE="${ACCOUNTS_FILE:-$SCRIPT_DIR/accounts.conf}"
POLL_SECONDS="${POLL_SECONDS:-60}"
SEND_BODY="${SEND_BODY:-false}"
MARK_AS_READ="${MARK_AS_READ:-false}"
MAX_BODY_CHARS="${MAX_BODY_CHARS:-1000}"

if [[ ! -f "$ACCOUNTS_FILE" ]]; then
  echo "Missing $ACCOUNTS_FILE. Copy .env.example to .env and fill it in." >&2
  exit 1
fi

imap_request() {
  local mailbox="$1" username="$2" password="$3" request="$4"
  curl --silent --show-error --fail --max-time 60 \
    --url "imaps://${IMAP_HOST}:${IMAP_PORT}/${mailbox}" \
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
    | awk -v wanted="$name" 'tolower($0) ~ "^" tolower(wanted) ":" {sub(/^[^:]*:[[:space:]]*/, ""); print; exit}' \
    | tr '\r\n' '  ' \
    | sed -E 's/[[:space:]]+/ /g; s/^ | $//g'
}

notify_message() {
  local account_name="$1" mailbox="$2" username="$3" password="$4" uid="$5" raw from subject date body message

  raw="$(imap_request "$mailbox" "$username" "$password" "UID FETCH ${uid} BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)]")"
  from="$(clean_header_value "$(extract_header FROM "$raw")")"
  subject="$(clean_header_value "$(extract_header SUBJECT "$raw")")"
  date="$(clean_header_value "$(extract_header DATE "$raw")")"

  [[ -n "$from" ]] || from="(نامشخص)"
  [[ -n "$subject" ]] || subject="(بدون موضوع)"
  [[ -n "$date" ]] || date="(بدون تاریخ)"

  message="ایمیل جدید\n\nحساب: ${account_name}\nپوشه: ${mailbox}\nفرستنده: ${from}\nموضوع: ${subject}\nتاریخ: ${date}"

  if [[ "$SEND_BODY" == "true" ]]; then
    body="$(imap_request "$mailbox" "$username" "$password" "UID FETCH ${uid} BODY.PEEK[TEXT]" \
      | sed -n '/^\* [0-9][0-9]* FETCH/,/^)/p' \
      | sed '1d;$d' \
      | tr -d '\r' \
      | head -c "$MAX_BODY_CHARS")"
    [[ -n "$body" ]] && message+="\n\nمتن:\n${body}"
  fi

  telegram_send "$message"

  if [[ "$MARK_AS_READ" == "true" ]]; then
    imap_request "$mailbox" "$username" "$password" "UID STORE ${uid} +FLAGS (\\Seen)" >/dev/null
  fi
}

check_account_mailbox_once() {
  local account_name="$1" mailbox="$2" username="$3" password="$4" state_file="$5"
  local search_result uid last_uid max_uid=0

  mkdir -p "$(dirname -- "$state_file")"
  touch "$state_file"
  chmod 600 "$state_file" 2>/dev/null || true

  last_uid="$(head -n 1 "$state_file" 2>/dev/null || printf '0')"
  [[ "$last_uid" =~ ^[0-9]+$ ]] || last_uid=0

  search_result="$(imap_request "$mailbox" "$username" "$password" "UID SEARCH UNSEEN")"
  while read -r uid; do
    [[ "$uid" =~ ^[0-9]+$ ]] || continue
    (( uid > max_uid )) && max_uid="$uid"
    (( uid > last_uid )) || continue

    if ! notify_message "$account_name" "$mailbox" "$username" "$password" "$uid"; then
      echo "Notification failed for ${account_name}, mailbox ${mailbox}, UID ${uid}" >&2
      return 1
    fi
  done < <(
    printf '%s\n' "$search_result" \
      | grep -Eo '\* SEARCH( [0-9]+)+' \
      | grep -Eo '[0-9]+' || true
  )

  if (( max_uid > last_uid )); then
    printf '%s\n' "$max_uid" > "$state_file"
  fi
}

mailbox_state_file() {
  local base_state="$1" mailbox="$2" suffix
  suffix="$(printf '%s' "$mailbox" | sed -E 's/[^a-zA-Z0-9_-]+/_/g; s/^_+|_+$//g')"
  printf '%s.%s\n' "$base_state" "${suffix:-mailbox}"
}

check_all_accounts() {
  local account_name username password state_file mailbox mailbox_state
  while IFS='|' read -r account_name username password state_file; do
    [[ -z "$account_name" || "$account_name" == \#* ]] && continue
    if [[ -z "$username" || -z "$password" ]]; then
      echo "Invalid account entry: ${account_name}" >&2
      continue
    fi
    state_file="${state_file:-$SCRIPT_DIR/.state-${account_name}}"

    while IFS= read -r mailbox; do
      mailbox="$(printf '%s' "$mailbox" | sed -E 's/^ +| +$//g')"
      [[ -n "$mailbox" ]] || continue
      mailbox_state="$(mailbox_state_file "$state_file" "$mailbox")"
      if ! check_account_mailbox_once "$account_name" "$mailbox" "$username" "$password" "$mailbox_state"; then
        echo "[$(date -Is)] Account/mailbox failed: ${account_name}/${mailbox}" >&2
      fi
    done < <(printf '%s' "$IMAP_MAILBOXES" | tr ',' '\n')
  done < "$ACCOUNTS_FILE"
}

if [[ "${1:-}" == "--once" ]]; then
  check_all_accounts
  exit 0
fi

echo "Watching accounts from ${ACCOUNTS_FILE}; mailboxes=${IMAP_MAILBOXES}; interval=${POLL_SECONDS}s" >&2
while true; do
  check_all_accounts
  sleep "$POLL_SECONDS"
done
