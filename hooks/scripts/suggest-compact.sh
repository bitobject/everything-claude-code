#!/usr/bin/env bash
# PostToolUse (Edit|Write|MultiEdit), the strategic-compact skill: count the edits of each session and,
# at ECC_COMPACT_THRESHOLD edits (default 50) and every 25 after it, suggest to the user (a
# systemMessage; only the user can run /compact) compacting at the next phase boundary rather than
# letting auto-compaction cut in mid-task. ECC_COMPACT_THRESHOLD=0 turns it off. Only in repositories
# with the marker.
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0

threshold=${ECC_COMPACT_THRESHOLD:-50}
[[ "$threshold" =~ ^[0-9]+$ ]] && ((threshold > 0)) || exit 0
sid=$(json_get '.session_id')
[[ "$sid" =~ ^[A-Za-z0-9._-]+$ ]] || exit 0
file=$(json_get '.tool_input.file_path')
ecc_enabled "${file:+$(dirname -- "$file")}" || exit 0

# One counter per session, outside the repository (the plugin's data directory when Claude Code
# provides it). The old version keyed it on $$, a new PID on every run, so it never got past 1.
dir="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}/ecc-plugin-data}/compact"
mkdir -p -- "$dir" 2>/dev/null || exit 0
find "$dir" -type f -mtime +7 -delete 2>/dev/null
count=$(($(cat -- "$dir/$sid" 2>/dev/null || echo 0) + 1))
printf '%s\n' "$count" >"$dir/$sid"

if ((count == threshold || (count > threshold && (count - threshold) % 25 == 0))); then
	emit_system_message "ecc: в этой сессии уже $count правок. Если этап закончился (разведка → реализация, шаг плана готов, отладка завершена), сейчас удачный момент для /compact: план и решения в файлах переживут сжатие. Посреди правок лучше не сжимать."
fi
exit 0
