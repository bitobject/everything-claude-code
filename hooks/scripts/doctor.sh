#!/usr/bin/env bash
# SessionStart (startup, resume, clear): in a repository with the ecc marker, check what the hooks
# and ecc-verify need and tell the user, once per session start, which checks are off because
# something is missing. Hooks fail open: without this message a missing tool would silently switch
# a protection off. Silent when everything is in place.
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0

case "$(json_get '.source')" in
startup | resume | clear | "") ;;
*) exit 0 ;; # after /compact the session is the same; once is enough
esac
dir=$(ecc_project_dir) || exit 0
ecc_enabled "$dir" || exit 0
root=$(ecc_root "$dir")

missing=()
have() { command -v "$1" >/dev/null 2>&1; }

if ! have jq && ! have python3; then
	missing+=("jq и python3: хуки не читают свой ввод, поэтому не работают защита в PreToolUse, журнал проверок и проверки после правок (поставьте jq)")
fi
if ! have python3; then
	missing+=("python3: guard-agent.sh не читает транскрипт сессии, поэтому запасная пара opus/max для тяжёлых ролей никогда не разрешается")
fi
if ! have flock; then
	missing+=("flock: одновременные правки ведущей сессии считаются без блокировки и вместе могут превысить её бюджет")
fi
if ! have git; then
	missing+=("git: журнал проверок и блок при остановке не работают")
fi
if ! have timeout; then
	missing+=("timeout (coreutils): go vet и tsc после правки идут без ограничения времени")
fi

backend=""
[[ -f "$root/backend/go.mod" ]] && backend="$root/backend"
[[ -z "$backend" && -f "$root/go.mod" ]] && backend=$root
if [[ -n "$backend" ]]; then
	if ! have go; then
		missing+=("go: после правки .go нет go vet, а make check и тесты Go в ecc-verify не пройдут")
	fi
	if ! have goimports && ! have gofmt; then
		missing+=("goimports и gofmt: после правки .go нет форматирования")
	fi
	if [[ -f "$root/tools/tools.lock" && ! -d "$backend/bin" ]]; then
		missing+=("закреплённые инструменты ($backend/bin): make check упадёт на tools-check, пока не выполнен make tools")
	fi
fi

if [[ -f "$root/web/package.json" ]]; then
	have node || missing+=("node: в web/ нет форматирования и проверки типов после правок")
	if have node; then
		[[ -x "$root/web/node_modules/.bin/prettier" ]] || missing+=("web/node_modules/.bin/prettier: после правок в web/ нет форматирования (pnpm install)")
		[[ -x "$root/web/node_modules/.bin/tsc" ]] || missing+=("web/node_modules/.bin/tsc: после правок .ts нет проверки типов (pnpm install)")
	fi
fi

((${#missing[@]})) || exit 0
msg="ecc: часть проверок выключена, потому что не хватает:"
for m in "${missing[@]}"; do msg+=$'\n'"- $m"; done
emit_system_message "$msg"
exit 0
