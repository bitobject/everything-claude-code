#!/usr/bin/env bash
# PreToolUse (Agent|Task|Workflow): in a repository with the ecc marker, keep every agent on the
# model the user chose for its role: design and every review on opus with effort max (the user's
# decision of 2026-12-13; before it, the heavy model fable), implementation on opus with effort
# high, mechanics on sonnet. The table lives in the plugin's agents/*.md (model:, effort:). Agent
# types are compared trimmed and in any case; the plugin's prefix (ecc) comes from
# .claude-plugin/plugin.json. The same rules hold for a subagent that starts an agent.
#   deny  an agent of this plugin, <prefix>:<name>, or the bare <name> when neither the project
#         (.claude/agents/) nor the user (${CLAUDE_CONFIG_DIR:-~/.claude}/agents/) defines an agent
#         of that name, with a definition (agents/<name>.md) called with `model` or `effort`,
#         whatever the value: it runs on the model and effort of its definition. One exception, the
#         fallback of an agent whose definition is on the heavy model (none in the shipped table,
#         but the user may put a role back on it): it may be called with exactly `model: opus` and
#         `effort: max` while the session transcript shows the heavy model out of its usage limit
#         (heavy_unavailable below); when that can't be checked (no python3, an unreadable
#         transcript, a scan out of time) the deny says so and the user is told;
#   deny  a fork (subagent_type fork): it runs on the session's model;
#   deny  any other agent (a built-in type, another plugin's agent, no type, a name without a
#         definition) called without `model` (it would run on the session's model), on the heavy
#         model (fable or mythos: no caller puts an agent on it; design and review go through the
#         ecc agents, on the models of their definitions), on a model of no known family (inherit,
#         default, an unknown id), and a lookup agent (Explore, claude-code-guide, web-fetch,
#         statusline-setup) on anything but sonnet or haiku;
#   ask   a Workflow script: it starts agents itself, and their models aren't checked here
#         (silent with workflow in ECC_ALLOW, lib.sh).
# `effort` is free for those other agents. The lead session's own model is the user's choice
# (/model) and isn't checked here. ECC_GUARDS=0 turns this off. Internal errors never block
# silently: the user is told.
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0
[[ "${ECC_GUARDS:-1}" == 0 ]] && exit 0

# input_has <key> : true when the call passes tool_input.<key> (any value but null).
input_has() {
	if command -v jq >/dev/null 2>&1; then
		jq -e --arg k "$1" '(.tool_input | type) == "object" and .tool_input[$k] != null' <<<"$HOOK_INPUT" >/dev/null 2>&1
	else
		python3 -I -c '
import json, sys
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace") or "{}").get("tool_input")
sys.exit(0 if isinstance(d, dict) and d.get(sys.argv[1]) is not None else 1)
' "$1" <<<"$HOOK_INPUT" 2>/dev/null
	fi
}

# The fallback of an agent defined on the heavy model while that model's usage limit holds: this
# pair, exactly.
FALLBACK_MODEL=opus FALLBACK_EFFORT=max

# heavy_unavailable : 0 while the session transcript (transcript_path) holds a limit error of the
# heavy model (fable, mythos) that hasn't reset, 1 when it holds none (or there is no transcript),
# 2 when it couldn't be checked ($CHECK_FAILED says why: no python3, an unreadable transcript, a
# scan out of time). Only records Claude Code writes itself count:
#   (A) the lead's API error: type assistant, isApiErrorMessage true, error rate_limit or
#       apiErrorStatus 429, its text "hit your Fable|Mythos limit"; valid until resetsAt
#       (apiErrorParams.rate_limit_info or quotaLimits), else until the reset in its text;
#   (B) a subagent's failure: type user, origin.kind task-notification, a string content whose
#       first <status> (Claude Code's own) is failed, followed by <summary>Agent " (an agent run in the
#       background: a foreground agent's failure goes into the tool result, which isn't trusted); the
#       summary ends at the last </summary>, after which only an optional <note>…</note> and
#       </task-notification> may come, and, when the record has exactly one <summary> and one
#       </summary>, also <result>, <usage> and <worktree> blocks (the agent's own text then comes
#       after Claude Code's single </summary>). The error is the text after the last "API error: "
#       inside the summary (Claude Code appends it after the caller's description): it
#       has rate_limit or HTTP 429 and ends with "model sent to the API: claude-fable…)"; valid
#       until the reset in that error: "resets Nov 22, 4am (Asia/Yerevan)" (the record's year, the
#       next one when that is over a day before the record) or "resets 4am (Asia/Yerevan)" (the
#       first such time after the record).
#   (C) the same failure recorded as type attachment (Claude Code 2.1.340): attachment.type
#       queued_command, attachment.commandMode task-notification, attachment.origin.kind
#       task-notification and origin.producer session-task; attachment.prompt (a string) passes the
#       checks of (B) and gives the reset. When origin.failure is there, it must agree: an object
#       whose "message (details)" has rate_limit or HTTP 429 and ends with "model sent to the API:
#       claude-fable…)". Copies of the text (queue-operation, api-request-blob, rendered) don't count.
# Without a readable reset a record is valid for 1 hour after its timestamp, and never longer than 7
# days; without a timestamp, or with one more than 5 minutes ahead of now, it is no evidence. Lines
# are prefiltered by plain substring tests, so only candidates are parsed.
heavy_unavailable() {
	local tr rc
	CHECK_FAILED=""
	tr=$(json_get '.transcript_path')
	[[ -n "$tr" ]] || return 1
	command -v python3 >/dev/null 2>&1 || {
		CHECK_FAILED="python3 is not installed"
		return 2
	}
	[[ -f "$tr" && -r "$tr" ]] || {
		CHECK_FAILED="the session transcript can't be read"
		return 2
	}
	with_timeout 7 python3 -I -c '
import json, re, sys, time
from datetime import datetime, timedelta
try:
    from zoneinfo import ZoneInfo
except ImportError:
    sys.exit(4)
HEAVY = re.compile(r"hit your (fable|mythos) limit", re.I)
HEAVY_MODEL = re.compile(r"model sent to the API: claude-(fable|mythos)[^)\s]*\)\s*$", re.I)
STATUS = re.compile(r"<status>([^<]*)</status>")
SUMMARY = re.compile(r"\s*<summary>Agent \"")
TAIL = re.compile(r"\s*(<note>[^<]*</note>\s*)?(</task-notification>\s*)?")
TAIL_RICH = re.compile(r"\s*(<note>[^<]*</note>\s*)?((<result>.*?</result>|<usage>.*?</usage>|<worktree>.*?</worktree>)\s*)*(</task-notification>\s*)?", re.S)
RESET = re.compile(r"resets (?:(?P<mon>[A-Za-z]{3}) (?P<day>\d{1,2}), )?(?P<h>\d{1,2})(?::(?P<mi>\d{2}))?(?P<ap>am|pm) \((?P<tz>[A-Za-z_]+(?:/[A-Za-z0-9_+-]+)*)\)")
MONTHS = "jan feb mar apr may jun jul aug sep oct nov dec".split()
now = time.time()
def stamp(rec):
    try:
        d = datetime.fromisoformat(rec["timestamp"].replace("Z", "+00:00"))
    except Exception:
        return None
    return d if d.tzinfo else None
def reset_in(text, at):
    m = RESET.search(text)
    if not m:
        return None
    try:
        tz = ZoneInfo(m["tz"])
        h, mi = int(m["h"]) % 12 + (12 if m["ap"] == "pm" else 0), int(m["mi"] or 0)
        local = at.astimezone(tz)
        if m["mon"]:
            d = datetime(local.year, MONTHS.index(m["mon"].lower()) + 1, int(m["day"]), h, mi, tzinfo=tz)
            if d < at - timedelta(days=1):
                d = d.replace(year=d.year + 1)
        else:
            d = local.replace(hour=h, minute=mi, second=0, microsecond=0)
            if d <= at:
                d = (d.replace(tzinfo=None) + timedelta(days=1)).replace(tzinfo=tz)
        return d.timestamp()
    except Exception:
        return None
def limit_error(text):  # an API error text that says the heavy model hit its rate limit
    return ("rate_limit" in text or "HTTP 429" in text) and HEAVY_MODEL.search(text) is not None
def agent_limit_error(text):  # the limit error of a failed background agent in its notification, or None
    m = STATUS.search(text)
    sm = SUMMARY.match(text, m.end()) if m else None
    if not m or m.group(1) != "failed" or not sm:
        return None
    close = text.rfind("</summary>")
    single = text.count("<summary>") == 1 and text.count("</summary>") == 1
    if close < 0 or not (TAIL_RICH if single else TAIL).fullmatch(text, close + len("</summary>")):
        return None
    start = text.rfind("API error: ", sm.end(), close)
    if start < 0:
        return None
    text = text[start + len("API error: "):close]
    return text if limit_error(text) else None
def until(rec):  # when the limit of the heavy model this record proves ends, or None
    at = stamp(rec)
    if at is None or at.timestamp() > now + 300:
        return None
    end = None
    if rec.get("type") == "assistant":
        if rec.get("isApiErrorMessage") is not True or (rec.get("error") != "rate_limit" and rec.get("apiErrorStatus") != 429):
            return None
        content = (rec.get("message") or {}).get("content")
        text = "\n".join(c["text"] for c in content if isinstance(c, dict) and isinstance(c.get("text"), str)) if isinstance(content, list) else ""
        if not HEAVY.search(text):
            return None
        for src in (((rec.get("apiErrorParams") or {}).get("rate_limit_info")), rec.get("quotaLimits")):
            r = src.get("resetsAt") if isinstance(src, dict) else None
            if end is None and isinstance(r, (int, float)) and not isinstance(r, bool):
                end = r
    elif rec.get("type") == "user":
        origin, text = rec.get("origin"), (rec.get("message") or {}).get("content")
        if not isinstance(origin, dict) or origin.get("kind") != "task-notification" or not isinstance(text, str):
            return None
        text = agent_limit_error(text)
        if text is None:
            return None
    elif rec.get("type") == "attachment":
        att = rec.get("attachment")
        if not isinstance(att, dict) or att.get("type") != "queued_command" or att.get("commandMode") != "task-notification":
            return None
        origin, text = att.get("origin"), att.get("prompt")
        if not isinstance(origin, dict) or origin.get("kind") != "task-notification" or origin.get("producer") != "session-task" or not isinstance(text, str):
            return None
        text = agent_limit_error(text)
        if text is None:
            return None
        if "failure" in origin:
            f = origin["failure"]
            if not isinstance(f, dict) or not isinstance(f.get("message"), str) or not isinstance(f.get("details"), str):
                return None
            if not limit_error("%s (%s)" % (f["message"], f["details"])):
                return None
    else:
        return None
    if end is None:
        end = reset_in(text, at)
    if end is None:
        end = at.timestamp() + 3600
    return min(end, at.timestamp() + 7 * 86400)
try:
    f = open(sys.argv[1], "rb")
except OSError:
    sys.exit(3)
with f:
    for raw in f:
        if b"rate_limit" not in raw and b"429" not in raw:
            continue
        low = raw.lower()
        if b"fable" not in low and b"mythos" not in low:
            continue
        try:
            rec = json.loads(raw)
        except ValueError:
            continue
        end = until(rec) if isinstance(rec, dict) else None
        if end is not None and end > now:
            sys.exit(0)
sys.exit(1)
' "$tr" 2>/dev/null
	rc=$?
	case $rc in
	0 | 1) return $rc ;;
	124) CHECK_FAILED="the scan of the session transcript ran out of time" ;;
	3) CHECK_FAILED="the session transcript can't be read" ;;
	4) CHECK_FAILED="python3 has no zoneinfo module" ;;
	*) CHECK_FAILED="the scan of the session transcript failed (exit $rc)" ;;
	esac
	return 2
}

# plugin_prefix : the plugin's name from .claude-plugin/plugin.json (the prefix of its agents), in
# lower case; ecc when it can't be read.
plugin_prefix() {
	local f="$1/.claude-plugin/plugin.json" n=""
	if command -v jq >/dev/null 2>&1; then
		n=$(jq -r '.name // empty' "$f" 2>/dev/null)
	elif command -v python3 >/dev/null 2>&1; then
		n=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("name") or "")' "$f" 2>/dev/null)
	fi
	tr '[:upper:]' '[:lower:]' <<<"${n:-ecc}"
}

# defined_elsewhere <name> : the project (.claude/agents/) or the user (${CLAUDE_CONFIG_DIR:-~/.claude}/agents/)
# defines an agent of this name, so the bare name isn't the plugin's.
defined_elsewhere() {
	local p u=${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}
	p=$(ecc_project_dir)
	[[ -n "$p" && -f "$p/.claude/agents/$1.md" ]] || [[ -n "$u" && -f "$u/agents/$1.md" ]]
}

# definition <file> <key> : a key of an agent definition's frontmatter, quotes removed.
definition() {
	awk -v k="$2" '
		NR == 1 { if ($0 != "---") exit; next }
		/^---$/ { exit }
		index($0, k ":") == 1 { v = substr($0, length(k) + 2); gsub(/^[ \t"\047]+|[ \t"\047]+$/, "", v); print v; exit }
	' "$1" 2>/dev/null
}

# family <model> : heavy (fable, mythos), opus, sonnet, haiku or unknown, for an alias or a full id
# in any case.
family() {
	case "$(tr '[:upper:]' '[:lower:]' <<<"$1")" in
	*fable* | *mythos*) echo heavy ;;
	*opus*) echo opus ;;
	*sonnet*) echo sonnet ;;
	*haiku*) echo haiku ;;
	*) echo unknown ;;
	esac
}

main() {
	local plugin type lc prefix name="" def model who dm de extra="" reason rc
	case "$(json_get '.tool_name')" in Agent | Task | Workflow) ;; *) return 0 ;; esac
	ecc_enabled || return 0
	if [[ "$(json_get '.tool_name')" == Workflow ]]; then
		ecc_allowed workflow && return 0
		emit_ask "ecc: скрипт Workflow сам запускает агентов, и хуки не сверяют их модели и effort с таблицей моделей плагина. Разрешить этот запуск?"
		return 0
	fi
	plugin=$(cd -- "$(dirname -- "$0")/../.." && pwd) || return 1
	type=$(json_get '.tool_input.subagent_type' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
	lc=$(tr '[:upper:]' '[:lower:]' <<<"$type")
	model=$(json_get '.tool_input.model')
	prefix=$(plugin_prefix "$plugin")

	case "$lc" in
	"$prefix":*) name=${lc#"$prefix:"} ;;
	*:* | "") ;;
	*) [[ "$lc" =~ ^[a-z0-9_-]+$ ]] && ! defined_elsewhere "$lc" && name=$lc ;;
	esac
	def="$plugin/agents/$name.md"
	if [[ "$name" =~ ^[a-z0-9_-]+$ && -f "$def" ]]; then # <prefix>:<name>, or the bare <name>
		if input_has model || input_has effort; then
			dm=$(definition "$def" model) de=$(definition "$def" effort)
			if [[ "$(family "$dm")" == heavy ]]; then
				if [[ "$model" == "$FALLBACK_MODEL" && "$(json_get '.tool_input.effort')" == "$FALLBACK_EFFORT" ]]; then
					heavy_unavailable
					rc=$?
					((rc == 0)) && return 0
					reason="$type runs on its definition (model $dm, effort $de in the plugin's agents/$name.md). The fallback \`model: $FALLBACK_MODEL\` with \`effort: $FALLBACK_EFFORT\` is allowed only after a limit error of the heavy model in this session (the session's own API error, or the failure notification of an agent run in the background), until its reset"
					if ((rc == 2)); then
						emit_deny_told "$reason, and this time it couldn't be checked: $CHECK_FAILED. Call it again without \`model\` and \`effort\`." \
							"ecc: guard-agent.sh couldn't check the heavy model's limit ($CHECK_FAILED), so the opus/max fallback of $type was refused."
					else
						emit_deny "$reason, and this session shows none in force. Call it again without \`model\` and \`effort\`."
					fi
					return 0
				fi
				extra=" The one allowed override is \`model: $FALLBACK_MODEL\` with \`effort: $FALLBACK_EFFORT\`, and only after a limit error of the heavy model in this session, until its reset."
			fi
			emit_deny "$type runs on the model and effort of its definition (model $dm, effort $de in the plugin's agents/$name.md); a caller doesn't change them. Call it again without \`model\` and \`effort\`: only the user changes the model table.$extra"
		fi
		return 0
	fi

	if [[ "$lc" == fork ]]; then
		emit_deny "A fork runs on the session's model, so this project doesn't use forks. Start a typed agent with a brief instead: an ecc:* agent, or a built-in one with an explicit \`model\`."
		return 0
	fi

	who="the ${type:-general-purpose} agent"
	if [[ -z "$model" ]]; then
		emit_deny "Without \`model\`, $who would run on the session's model. Call it again with an explicit \`model\`: \`sonnet\` or \`haiku\` for search and documentation lookups, \`opus\` for work that changes code."
		return 0
	fi
	case "$(family "$model")" in
	heavy)
		emit_deny "The heavy model ($model) is not a model a caller puts an agent on: design and review go through the ecc agents (ecc:architect, ecc:planner, the ecc:*-reviewer agents), each on the model and effort of its definition, not through $who. Use the ecc agent for that role, or call $who with \`sonnet\` or \`haiku\` for lookups, \`opus\` for work that changes code."
		return 0
		;;
	esac
	case "$lc" in
	explore | claude-code-guide | web-fetch | statusline-setup)
		case "$(family "$model")" in sonnet | haiku) ;; *)
			emit_deny "$who does lookups, and lookups run on \`sonnet\` or \`haiku\`, not on $model. Call it again with \`model: sonnet\` or \`model: haiku\`."
			return 0
			;;
		esac
		;;
	esac
	if [[ "$(family "$model")" == unknown ]]; then
		emit_deny "\`$model\` is not a model this project runs agents on. Call $who again with \`sonnet\` or \`haiku\` for lookups, \`opus\` for work that changes code."
		return 0
	fi
	return 0
}

errf=$(mktemp "${TMPDIR:-/tmp}/ecc-guard.XXXXXX" 2>/dev/null) || errf=/dev/null
out=$(main 2>"$errf")
rc=$?
if ((rc != 0)); then
	emit_system_message "ecc guard-agent.sh failed (exit $rc: $(head -n 1 "$errf" 2>/dev/null)); this agent call went through unchecked."
else
	[[ -n "$out" ]] && printf '%s\n' "$out"
fi
[[ "$errf" != /dev/null ]] && rm -f -- "$errf"
exit 0
