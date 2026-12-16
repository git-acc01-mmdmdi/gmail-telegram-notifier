#!/usr/bin/env bash
# Deprecated compatibility wrapper. The bot is implemented in telegram_bot.sh.
exec "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/telegram_bot.sh" "$@"
