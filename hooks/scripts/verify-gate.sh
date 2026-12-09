#!/usr/bin/env bash
# The verification gate. In a repository with the ecc marker, Claude can't finish with changed code
# that no full ecc-verify passed on, unless its report says so. The ledger (lib.sh) knows which tree
# the last full pass ran on; the tree is a hash of the working copy, so it sees every change,
# whatever made it.
#   SessionStart   remember the tree the session starts from (its accepted state); prune the
#                  ledger's old objects
#   SubagentStart  remember the tree a subagent starts from
#   Stop           code changed since the accepted state, the tree isn't verified, and the last
#                  answer has no line starting with NOT VERIFIED / НЕ ПРОВЕРЕНО: keep Claude working,
#                  with what changed and what to run. At most twice until the gate accepts a state
#                  again, so a model that keeps editing instead of verifying isn't held forever; the
#                  status line then shows the state to the user.
#   SubagentStop and PreToolUse(SubagentHandback, the auto-mode report tool): the same for a
#                  subagent's own changes. Read-only agents are left alone.
# The repositories checked are those of the hook's cwd and of CLAUDE_PROJECT_DIR (the session can
# sit in another directory added with --add-dir). The gate never runs a check itself; it only
# compares trees (decision D2 in docs/plans/deterministic-guardrails.md). ECC_STOP_GATE=0 turns it off.
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0
[[ "${ECC_STOP_GATE:-1}" == 0 ]] && exit 0

event=$(json_get '.hook_event_name')
sid=$(json_get '.session_id')
aid=$(json_get '.agent_id')
atype=$(json_get '.agent_type')
safe() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]; } # ids become file names

# Agents that only read (or write documents only): never gated, so a reviewer running next to an
# implementer isn't blamed for its changes.
read_only() {
	case "$1" in
	ecc:code-reviewer | ecc:go-reviewer | ecc:database-reviewer | ecc:typescript-reviewer | \
		ecc:security-reviewer | ecc:seo-specialist | ecc:planner | ecc:architect | \
		Explore | Plan | claude-code-guide | statusline-setup | web-fetch) return 0 ;;
	esac
	return 1
}

# Leave before hashing anything when the event can't need the gate.
case "$event" in
SessionStart) safe "$sid" || exit 0 ;;
Stop) safe "$sid" || exit 0 ;;
SubagentStart | SubagentStop) safe "$aid" || exit 0 ;;
PreToolUse)
	[[ "$(json_get '.tool_name')" == SubagentHandback ]] && safe "$aid" || exit 0
	{ [[ -z "$atype" ]] || read_only "$atype"; } && exit 0
	;;
*) exit 0 ;;
esac
if [[ "$event" == SubagentStop ]] && { [[ -z "$atype" ]] || read_only "$atype"; }; then
	for d in "$(json_get '.cwd')" "${CLAUDE_PROJECT_DIR:-}"; do
		[[ -n "$d" ]] && ecc_enabled "$d" && sd=$(ecc_state_dir "$(ecc_root "$d")") && rm -f -- "$sd/agents/$aid" "$sd/agents/$aid".*
	done
	exit 0
fi

# verdict <baseline tree> <report text> <counter file> <max reminders> : print the gate's message
# when Claude must go on, nothing when it may stop. Uses root, sd and tree.
verdict() {
	local base=$1 text=$2 counter=$3 max=$4 changed n more verified last_result count=0
	changed=$(ecc_code_changes "$root" "$base" "$tree")
	[[ -n "$changed" ]] || return 0
	verified=$(ecc_state_get "$sd" verified_tree)
	ecc_same_code "$root" "$verified" "$tree" && return 0 # verified; documents may have changed since
	ecc_says_unverified "$text" && return 0
	[[ -f "$counter" ]] && read -r count <"$counter"
	[[ "$count" =~ ^[0-9]+$ ]] || count=0
	((count >= max)) && return 0
	printf '%s\n' "$((count + 1))" >"$counter"

	n=$(wc -l <<<"$changed")
	more=""
	((n > 8)) && more=" (+$((n - 8)) more)"
	last_result=""
	if ecc_same_code "$root" "$(ecc_state_get "$sd" last_tree)" "$tree"; then
		case "$(ecc_state_get "$sd" last_result)" in
		fail) last_result=" The last ecc-verify on this tree failed: $(ecc_state_get "$sd" last_summary)." ;;
		partial) last_result=" The last ecc-verify on this tree was partial: $(ecc_state_get "$sd" last_summary)." ;;
		esac
	fi
	printf '%s\n' "ecc verification gate ($root): code changed and no full ecc-verify has passed on the current working tree.$last_result Changed: $(head -n 8 <<<"$changed" | paste -sd ' ' -)$more. The project's definition of done is a passing \`${CLAUDE_PLUGIN_ROOT:-<plugin>}/bin/ecc-verify full\` on this tree, run with a long Bash timeout or in the background. When it can't run, fails, or the work stops before it, the report has a line that starts with NOT VERIFIED: (or НЕ ПРОВЕРЕНО:) and gives the reason. Without that line or a passing run on this tree, the gate asks again (twice in a row at most)."
}

# gate <dir> : handle the event for the repository of dir; prints the gate's message, if any.
gate() {
	local accepted base msg
	root=$(ecc_root "$1")
	sd=$(ecc_state_dir "$root") || return 0
	mkdir -p -- "$sd/sessions" "$sd/agents" 2>/dev/null || return 0
	if ! tree=$(ecc_tree "$root"); then
		# Say it once per session: without a tree hash the gate can't see changes.
		if safe "$sid" && [[ ! -f "$sd/sessions/$sid.treeerr" ]]; then
			: >"$sd/sessions/$sid.treeerr"
			printf 'SYSTEM:%s\n' "ecc: the working tree of $root can't be hashed (git add on a temporary index failed), so the verification gate is off in this session. Run ecc-verify to see git's error."
		fi
		return 0
	fi
	case "$event" in
	SessionStart)
		find "$sd/sessions" "$sd/agents" -type f -mtime +7 -delete 2>/dev/null
		find "$sd/objects" -type f -mtime +30 -delete 2>/dev/null
		[[ -f "$sd/sessions/$sid" ]] || printf '%s\n' "$tree" >"$sd/sessions/$sid"
		ecc_status_refresh "$root" "$sd" "$tree" >/dev/null
		;;
	SubagentStart)
		printf '%s\n' "$tree" >"$sd/agents/$aid" && rm -f -- "$sd/agents/$aid".*
		;;
	Stop)
		accepted=$(cat -- "$sd/sessions/$sid" 2>/dev/null) || accepted=""
		[[ -n "$accepted" ]] || accepted=$(ecc_head_tree "$root") # the plugin came in mid-session
		ecc_status_refresh "$root" "$sd" "$tree" >/dev/null
		[[ "$tree" == "$accepted" ]] && return 0
		# a verification running in the background will wake Claude up when it ends (ecc-verify status
		# only reads the ledger, so it doesn't count)
		if json_each '.background_tasks' command | sed -E 's/ecc-verify[[:space:]]+status([^[:alnum:]_-]|$)/\1/g' |
			grep -Eq 'ecc-verify|make( -C [^ ]+)? (check|ci)\b'; then
			return 0
		fi
		msg=$(verdict "$accepted" "$(json_get '.last_assistant_message')" "$sd/sessions/$sid.blocked" 2)
		if [[ -n "$msg" ]]; then
			printf '%s\n' "$msg"
		else
			printf '%s\n' "$tree" >"$sd/sessions/$sid"
			rm -f -- "$sd/sessions/$sid.blocked"
		fi
		;;
	SubagentStop)
		[[ -f "$sd/agents/$aid.handed" ]] && { rm -f -- "$sd/agents/$aid" "$sd/agents/$aid".*; return 0; }
		base=$(cat -- "$sd/agents/$aid" 2>/dev/null) || return 0
		msg=$(verdict "$base" "$(json_get '.last_assistant_message')" "$sd/agents/$aid.blocked" 2)
		if [[ -n "$msg" ]]; then
			printf '%s\n' "${msg/code changed/code changed during your run (by you or an agent working in parallel)}"
		else
			rm -f -- "$sd/agents/$aid" "$sd/agents/$aid".*
		fi
		;;
	PreToolUse)
		base=$(cat -- "$sd/agents/$aid" 2>/dev/null) || return 0
		# Deny once at most: after three denials Claude Code drops the report, which helps nobody.
		msg=$(verdict "$base" "$(json_get '.tool_input.message')" "$sd/agents/$aid.denied" 1)
		if [[ -n "$msg" ]]; then
			printf '%s\n' "${msg/code changed/code changed during your run (by you or an agent working in parallel)} Add that line to the report, or verify, and hand it back again."
		else
			: >"$sd/agents/$aid.handed"
		fi
		;;
	esac
}

# The repositories: the hook's cwd and the session's project, each once, only with the marker.
roots=() msgs="" system=""
for d in "$(json_get '.cwd')" "${CLAUDE_PROJECT_DIR:-}"; do
	[[ -n "$d" ]] && ecc_enabled "$d" || continue
	r=$(ecc_root "$(ecc_existing_dir "$d")")
	[[ " ${roots[*]-} " == *" $r "* ]] && continue
	roots+=("$r")
	out=$(gate "$r")
	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		if [[ "$line" == SYSTEM:* ]]; then system+="${system:+ }${line#SYSTEM:}"; else msgs+="${msgs:+ }$line"; fi
	done <<<"$out"
done

if [[ -n "$msgs" ]]; then
	case "$event" in
	Stop) emit_continue Stop "$msgs" ;;
	SubagentStop) emit_continue SubagentStop "$msgs" ;;
	PreToolUse) emit_deny "$msgs" ;;
	esac
elif [[ -n "$system" ]]; then
	emit_system_message "$system"
fi
exit 0
