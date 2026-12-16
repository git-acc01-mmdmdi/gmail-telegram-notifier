#!/usr/bin/env python3
import json
import os
import re
import time
import urllib.parse
import urllib.request

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
ENV_FILE = os.environ.get("ENV_FILE", os.path.join(BASE_DIR, ".env"))


def load_env(path):
    values = {}
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = value.strip().strip('"').strip("'")
    return values


ENV = load_env(ENV_FILE)
TOKEN = os.environ.get("TELEGRAM_BOT_TOKEN", ENV.get("TELEGRAM_BOT_TOKEN", ""))
CHAT_ID = os.environ.get("TELEGRAM_CHAT_ID", ENV.get("TELEGRAM_CHAT_ID", ""))
ACCOUNTS_FILE = os.environ.get(
    "ACCOUNTS_FILE", ENV.get("ACCOUNTS_FILE", os.path.join(BASE_DIR, "accounts.conf"))
)
API = f"https://api.telegram.org/bot{TOKEN}"
EMAIL_RE = re.compile(r"^[^@|\s]+@[^@|\s]+\.[^@|\s]+$")

if not TOKEN or not CHAT_ID:
    raise SystemExit("TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID are required")


def api(method, data=None):
    encoded = urllib.parse.urlencode(data or {}).encode()
    request = urllib.request.Request(f"{API}/{method}", data=encoded)
    with urllib.request.urlopen(request, timeout=55) as response:
        result = json.loads(response.read().decode())
    if not result.get("ok"):
        raise RuntimeError(result.get("description", "Telegram API error"))
    return result.get("result")


def send(text):
    api("sendMessage", {"chat_id": CHAT_ID, "text": text})


def read_accounts():
    accounts = []
    if not os.path.exists(ACCOUNTS_FILE):
        return accounts
    with open(ACCOUNTS_FILE, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split("|", 3)
            if len(parts) == 4:
                accounts.append(parts)
    return accounts


def write_accounts(accounts):
    directory = os.path.dirname(ACCOUNTS_FILE) or "."
    os.makedirs(directory, exist_ok=True)
    temp = ACCOUNTS_FILE + ".tmp"
    with open(temp, "w", encoding="utf-8") as fh:
        fh.write("# account-name|gmail-address|google-app-password|state-file\n")
        for name, email, password, state in accounts:
            fh.write(f"{name}|{email}|{password}|{state}\n")
    os.chmod(temp, 0o600)
    os.replace(temp, ACCOUNTS_FILE)
    os.chmod(ACCOUNTS_FILE, 0o600)


def account_name(email):
    name = re.sub(r"[^a-zA-Z0-9_-]+", "-", email.split("@", 1)[0]).strip("-")
    return name or "gmail-account"


def authorized(message):
    return str(message.get("chat", {}).get("id")) == str(CHAT_ID)


def parse_command(text):
    parts = text.split(maxsplit=2)
    command = parts[0].split("@", 1)[0].lower()
    return command, parts[1:]


def handle(message):
    if not authorized(message):
        return
    text = (message.get("text") or "").strip()
    if not text:
        return
    command, args = parse_command(text)

    if command in ("/start", "/help"):
        send("دستورات:\n/add email app-password\n/list\n/remove email\n\nبرای هر Gmail از Google App Password استفاده کن، نه رمز اصلی.")
        return

    if command == "/list" and not args:
        accounts = read_accounts()
        if not accounts:
            send("هیچ حساب Gmail ثبت نشده است.")
        else:
            send("حساب‌های ثبت‌شده:\n" + "\n".join(f"- {a[0]}: {a[1]}" for a in accounts))
        return

    if command == "/remove":
        if len(args) != 1 or "@" not in args[0]:
            send("فرمت صحیح:\n/remove email@gmail.com")
            return
        email = args[0].strip().lower()
        accounts = read_accounts()
        kept = [a for a in accounts if a[1].lower() != email]
        if len(kept) == len(accounts):
            send("این حساب پیدا نشد.")
        else:
            write_accounts(kept)
            send(f"حساب {email} حذف شد و از چرخه بررسی خارج شد.")
        return

    if command == "/add":
        if len(args) != 2:
            send("فرمت صحیح:\n/add email@gmail.com app-password\n\nهشدار: App Password در پیام تلگرام ارسال می‌شود؛ بعد از ثبت، پیام را حذف کن.")
            return
        email, password = args[0].strip().lower(), args[1].strip()
        if not EMAIL_RE.match(email) or not password or "|" in password:
            send("ایمیل یا App Password نامعتبر است. رمز نباید شامل | باشد.")
            return
        accounts = read_accounts()
        old = next((a for a in accounts if a[1].lower() == email), None)
        if old:
            accounts = [a for a in accounts if a[1].lower() != email]
            name = old[0]
            state = old[3]
        else:
            name = account_name(email)
            existing_names = {a[0] for a in accounts}
            base = name
            index = 2
            while name in existing_names:
                name = f"{base}-{index}"
                index += 1
            state = os.path.join(os.path.dirname(ACCOUNTS_FILE) or BASE_DIR, f".state-{name}")
        accounts.append([name, email, password, state])
        write_accounts(accounts)
        send(f"حساب {email} ثبت شد. از همین حالا وارد چرخه بررسی می‌شود.")
        return

    send("دستور ناشناخته است. /help را بزن.")


def main():
    offset = 0
    while True:
        try:
            updates = api("getUpdates", {"timeout": 50, "offset": offset})
            for update in updates:
                offset = update["update_id"] + 1
                if "message" in update:
                    handle(update["message"])
        except Exception as exc:
            print(f"Telegram bot error: {exc}", flush=True)
            time.sleep(10)


if __name__ == "__main__":
    main()
