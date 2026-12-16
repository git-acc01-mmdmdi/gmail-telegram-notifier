#!/usr/bin/env bash
set -Eeuo pipefail

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${ENV_FILE:-$BASE_DIR/.env}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing $ENV_FILE" >&2
  exit 1
fi
# shellcheck disable=SC1090
source "$ENV_FILE"

: "${TELEGRAM_BOT_TOKEN:?TELEGRAM_BOT_TOKEN is required}"
: "${TELEGRAM_CHAT_ID:?TELEGRAM_CHAT_ID is required}"

ACCOUNTS_FILE="${ACCOUNTS_FILE:-$BASE_DIR/accounts.conf}"
API="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}"
EMAIL_RE='^[^@|[:space:]]+@[^@|[:space:]]+\.[^@|[:space:]]+$'

require_commands() {
  local command
  for command in curl jq sed tr mktemp grep; do
    command -v "$command" >/dev/null 2>&1 || {
      echo "Required command is missing: $command" >&2
      exit 1
    }
  done
}

api() {
  local method="$1"
  shift
  local curl_args=()
  local parameter

  while (($#)); do
    parameter="$1"
    curl_args+=(--data-urlencode "$parameter")
    shift
  done

  curl --silent --show-error --fail --max-time 60 \
    "${curl_args[@]}" \
    "$API/$method"
}

send_message() {
  local text="$1"
  api sendMessage \
    "chat_id=${TELEGRAM_CHAT_ID}" \
    "text=${text}" \
    "disable_web_page_preview=true" >/dev/null
}

read_accounts() {
  [[ -f "$ACCOUNTS_FILE" ]] || return 0
  while IFS='|' read -r name email password state; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    printf '%s|%s|%s|%s\n' "$name" "$email" "$password" "$state"
  done < "$ACCOUNTS_FILE"
}

write_accounts() {
  local temp
  temp="$(mktemp "${ACCOUNTS_FILE}.tmp.XXXXXX")"
  {
    printf '%s\n' '# account-name|gmail-address|google-app-password|state-file'
    cat
  } > "$temp"
  chmod 600 "$temp"
  mkdir -p "$(dirname -- "$ACCOUNTS_FILE")"
  mv -f -- "$temp" "$ACCOUNTS_FILE"
  chmod 600 "$ACCOUNTS_FILE"
}

account_name() {
  local email="$1" name
  name="${email%@*}"
  name="$(printf '%s' "$name" | sed -E 's/[^a-zA-Z0-9_-]+/-/g; s/^-+//; s/-+$//')"
  printf '%s\n' "${name:-gmail-account}"
}

authorized() {
  local chat_id="$1"
  [[ "$chat_id" == "$TELEGRAM_CHAT_ID" ]]
}

handle_message() {
  local message="$1" chat_id text command arg1 arg2 email password
  chat_id="$(jq -r '.chat.id // empty' <<< "$message")"
  authorized "$chat_id" || return 0

  text="$(jq -r '.text // empty' <<< "$message")"
  [[ -n "$text" ]] || return 0
  read -r command arg1 arg2 _ <<< "$text"
  command="${command%%@*}"
  command="${command,,}"

  case "$command" in
    /start|/help)
      send_message $'دستورات:\n/add email app-password\n/list\n/remove email\n\nبرای هر Gmail از Google App Password استفاده کن، نه رمز اصلی.'
      ;;
    /list)
      local output=''
      while IFS='|' read -r name email _ state; do
        [[ -n "$name" ]] || continue
        output+="- ${name}: ${email}"$'\n'
      done < <(read_accounts)
      if [[ -z "$output" ]]; then
        send_message 'هیچ حساب Gmail ثبت نشده است.'
      else
        send_message "حساب‌های ثبت‌شده:"$'\n'"${output%$'\n'}"
      fi
      ;;
    /remove)
      email="${arg1:-}"
      if [[ ! "$email" =~ $EMAIL_RE ]]; then
        send_message $'فرمت صحیح:\n/remove email@gmail.com'
        return 0
      fi
      email="${email,,}"
      local found=false
      local kept
      local marker="${TMPDIR:-/tmp}/gmail-bot-found.$$"
      kept="$(read_accounts | while IFS='|' read -r name current_email current_password state; do
        if [[ "${current_email,,}" == "$email" ]]; then
          found=true
        else
          printf '%s|%s|%s|%s\n' "$name" "$current_email" "$current_password" "$state"
        fi
      done; printf '%s' "$found" >&2)" 2>"$marker"
      found="$(cat "$marker")"
      rm -f "$marker"
      if [[ "$found" != true ]]; then
        send_message 'این حساب پیدا نشد.'
      else
        printf '%s\n' "$kept" | write_accounts
        send_message "حساب ${email} حذف شد و از چرخه بررسی خارج شد."
      fi
      ;;
    /add)
      email="${arg1:-}"
      password="${arg2:-}"
      if [[ ! "$email" =~ $EMAIL_RE || -z "$password" || "$password" == *'|'* ]]; then
        send_message $'ایمیل یا App Password نامعتبر است. رمز نباید شامل | باشد.'
        return 0
      fi
      email="${email,,}"
      local old_name='' old_state='' name state existing
      while IFS='|' read -r existing_name existing_email existing_password existing_state; do
        if [[ "${existing_email,,}" == "$email" ]]; then
          old_name="$existing_name"
          old_state="$existing_state"
          continue
        fi
        printf '%s|%s|%s|%s\n' "$existing_name" "$existing_email" "$existing_password" "$existing_state"
      done < <(read_accounts) > "${ACCOUNTS_FILE}.new"
      name="$old_name"
      if [[ -z "$name" ]]; then
        name="$(account_name "$email")"
        while grep -Fq "^${name}|" "${ACCOUNTS_FILE}.new" 2>/dev/null; do
          name="${name}-2"
        done
      fi
      state="$old_state"
      [[ -n "$state" ]] || state="$(dirname -- "$ACCOUNTS_FILE")/.state-${name}"
      printf '%s|%s|%s|%s\n' "$name" "$email" "$password" "$state" >> "${ACCOUNTS_FILE}.new"
      cat "${ACCOUNTS_FILE}.new" | write_accounts
      rm -f "${ACCOUNTS_FILE}.new"
      send_message "حساب ${email} ثبت شد. از همین حالا وارد چرخه بررسی می‌شود."
      ;;
    *)
      send_message 'دستور ناشناخته است. /help را بزن.'
      ;;
  esac
}

main() {
  local offset=0 response update
  require_commands
  while true; do
    if ! response="$(api getUpdates "timeout=50" "offset=${offset}")"; then
      echo "Telegram bot request failed" >&2
      sleep 10
      continue
    fi
    while IFS= read -r update; do
      offset="$(jq -r '.update_id + 1' <<< "$update")"
      if jq -e '.message' >/dev/null 2>&1 <<< "$update"; then
        handle_message "$(jq -c '.message' <<< "$update")"
      fi
    done < <(jq -c '.result[]?' <<< "$response")
  done
}

main "$@"
