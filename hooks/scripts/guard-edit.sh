#!/usr/bin/env bash
# PreToolUse (Edit|Write|MultiEdit): in a repository with the ecc marker, stop edits that get around
# a check instead of passing it.
#   deny  a generated file: change the source and regenerate;
#   deny  the ledger in .git/ecc/: only ecc-verify writes it;
#   deny  what runs a check: installed git hooks (.git/hooks/), pinned tool binaries (backend/bin/);
#   deny  ecc:planner outside docs/plans/, ecc:architect outside docs/adr/, docs/architecture/ and
#         CLAUDE.md files;
#   deny  a migration that is on the main branch of the remote (it may be applied: add a new one);
#         ask when only a local main has it;
#   deny  the lead's budget: the main session (no agent_id) changes at most ECC_LEAD_EDIT_LINES
#         (default 20, 0 for no limit) lines of code and tests per commit itself; *.md, *.log,
#         docs/, git-ignored files and files outside the repository are free (other files under
#         .claude/ count). The budget is per commit: it starts again only on a new commit on top
#         once the files charged to it are committed, so amend, reset, switching branches and an
#         agent's commit merged on top don't renew it. Only the newest pending call per file counts. A call is checked unless a deny
#         above stops it, and before the asks below; it is charged by post-edit.sh after it ran
#         (pending until then, for 10 minutes), once per call, one call after another where flock
#         exists. A count that can't finish in about 6 s is a deny, not a hook timeout;
#   ask   a change to what defines a check (lint and architecture rules, tool pins, CI, test and
#         type-check configuration, archtest, .gitignore and .git/info/exclude) or to go.mod /
#         package.json (dependencies);
#   ask   an edit of an existing test that removes or rewrites an assertion line or a table
#         expectation (want: …, expected = …).
# Each ask stays silent when the user names its case in ECC_ALLOW (lib.sh): migrations,
# check-config, deps (go.mod, package.json), tests. No deny is let through.
# In an ecc session, for everyone and wherever the file is:
#   deny  a session transcript (*.jsonl under the directory of transcript_path): guard-agent.sh
#         reads the heavy model's limit errors from it, and only Claude Code writes it;
#   deny  a settings file (.claude/settings*.json, the user's settings*.json) whose resulting JSON
#         adds or changes a switch towards off: env ECC_GUARDS, ECC_LEAD_EDIT_LINES (0 or looser),
#         ECC_STOP_GATE, a name added to ECC_ALLOW, disableAllHooks, or this plugin's
#         enabledPlugins entry (not true); a text check with \uXXXX escapes decoded when the result
#         isn't JSON;
#   deny  the installed plugin (CLAUDE_PLUGIN_ROOT, or two levels above this script), Claude Code's
#         plugin store (${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/) and the managed settings
#         (/etc/claude-code/): after installation only the user changes them (memory files and
#         other copies of the plugin stay writable).
# "ask" goes to the user's permission prompt, labelled [plugin:ecc]. ECC_GUARDS=0 turns this off.
# Internal errors never block the edit silently: the user sees a message that it went unchecked (also
# when the lead's lines can't be counted).
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0
[[ "${ECC_GUARDS:-1}" == 0 ]] && exit 0
T0=$SECONDS
# The input is parsed in full once: python3 takes it apart into $SPLIT (see ECC_INPUT_PY: the key,
# the slim input, a Write's content, the edits), and the small fields come from the slim copy, so a
# Write of megabytes stays within the hook's time. Without python3 jq makes the slim copy of a large
# input, and the text is read from HOOK_FULL where it is needed.
HOOK_FULL=$HOOK_INPUT
SPLIT=""
# with_full <command...> : run a function on the full input. HOOK_INPUT is swapped inside this shell,
# never passed as VAR=value in front of the call: that would put megabytes into the environment of
# the function's child processes (jq), which then can't start ("argument list too long").
with_full() {
	local saved=$HOOK_INPUT rc
	HOOK_INPUT=$HOOK_FULL
	"$@"
	rc=$?
	HOOK_INPUT=$saved
	return $rc
}
if command -v python3 >/dev/null 2>&1 && SPLIT=$(mktemp -d "${TMPDIR:-/tmp}/ecc-input.XXXXXX"); then
	if python3 -I -c "$ECC_INPUT_PY" split "$SPLIT" <<<"$HOOK_INPUT" 2>/dev/null; then
		HOOK_INPUT=$(<"$SPLIT/slim.json")
	else
		rm -rf -- "$SPLIT"
		SPLIT=""
	fi
elif ((${#HOOK_INPUT} > 65536)) && command -v jq >/dev/null 2>&1; then
	slim=$(jq -c 'del(.tool_input.content, .tool_input.old_string, .tool_input.new_string, .tool_input.edits)' <<<"$HOOK_INPUT" 2>/dev/null) &&
		[[ -n "$slim" ]] && HOOK_INPUT=$slim
fi

# Assertion calls in Go and TS tests (compared as whole lines) and the expectations of table-driven
# tests (want: 5, wantErr: true, want := …, expected = …; compared as the key and its value only, so
# adding a field to a table row doesn't count as changing its expectation).
ASSERT_CALLS='\bt\.(Error|Errorf|Fatal|Fatalf|Fail|FailNow)\(|\bcmp\.Diff\(|\bexpect\(|\bassert[A-Za-z]*[.(]|\brequire\.[A-Z]'
EXPECT_PAIR='\b(want|expected)[A-Za-z0-9_]*[[:space:]]*(:=|:|=)[[:space:]]*[^=,}[:space:]][^,}]*'

# assertion_lines <text> : the assertions and expectations of a piece of code, trimmed, one per
# line (-a: a test file that isn't UTF-8 is still read as text).
assertion_lines() {
	{
		grep -aE -- "$ASSERT_CALLS" <<<"$1"
		grep -aoE -- "$EXPECT_PAIR" <<<"$1"
	} | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sort -u
}

# json_raw <key>... : the value at that path of $HOOK_INPUT exactly as it is (a string without a
# newline added, true for a true boolean; nothing when it is missing, null or false). A key that is
# a number indexes an array.
json_raw() {
	if command -v jq >/dev/null 2>&1; then
		local k p=""
		for k in "$@"; do
			if [[ "$k" =~ ^[0-9]+$ ]]; then p+="$k,"; else p+="\"$k\","; fi
		done
		jq -j "getpath([${p%,}]) // empty" <<<"$HOOK_FULL" 2>/dev/null
	else
		python3 -I -c '
import json, sys
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace") or "{}")
for k in sys.argv[1:]:
    if isinstance(d, list) and k.isdigit() and int(k) < len(d):
        d = d[int(k)]
    else:
        d = d.get(k) if isinstance(d, dict) else None
if d is not None and d is not False:
    sys.stdout.buffer.write((d if isinstance(d, str) else "true" if d is True else json.dumps(d)).encode("utf-8"))
' "$@" <<<"$HOOK_FULL" 2>/dev/null
	fi
}

# numstat <seconds> <a> <b> : "<name> <lines>" for each file that differs between a and b (two
# files, or two directories compared file by file in one git call); lines is the larger of removed
# and added, identical lines around them don't count. Exit 124 when it runs out of time.
numstat() {
	local out rc
	(($1 > 0)) || return 124 # no time left (and timeout 0 would mean no limit)
	out=$(with_timeout "$1" git diff --no-index --no-renames --no-ext-diff --no-textconv --text --numstat -- "$2" "$3" 2>/dev/null)
	rc=$?
	((rc == 124)) && return 124
	((rc <= 1)) || return 1
	awk -F '\t' 'NF >= 3 { n = $1 > $2 ? $1 : $2; k = $3; sub(/.*\//, "", k); print k, n + 0 }' <<<"$out"
}

# left <seconds> : the seconds left of the ~6 s the count may take (the hook's limit is 10).
left() {
	printf '%s\n' "$((6 - (SECONDS - T0)))"
}

# occurrences <file> <pattern-file> : how often the text of pattern-file occurs in file, at least 1:
# leftmost first and without overlaps, as ${text//pat/} would count them. awk reads the file once
# and keeps only a window as long as the pattern (bash's substitution takes seconds on a few MB);
# the file's last line ends with a newline only when the file does.
occurrences() {
	local pat="" eol=1 n
	[[ -f "$1" && -s "$2" ]] || { printf '1\n'; return 0; }
	IFS= read -r -d '' pat <"$2"
	[[ -n "$(tail -c 1 -- "$1")" ]] && eol=0
	n=$(ECC_PATTERN=$pat LC_ALL=C awk -v eol="$eol" '
		function scan(   i) {
			while ((i = index(buf, p)) > 0) { n++; buf = substr(buf, i + length(p)) }
			if (length(buf) >= length(p)) buf = substr(buf, length(buf) - length(p) + 2)
		}
		BEGIN { p = ENVIRON["ECC_PATTERN"]; n = 0 }
		{ buf = buf (NR > 1 ? "\n" : "") $0; scan() }
		END { if (NR > 0 && eol) { buf = buf "\n"; scan() } print n }
	' "$1") || return 1
	printf '%s\n' "$((n > 0 ? n : 1))"
}

# extract_edits <tmp-dir> : without python3 (which takes the input apart into $SPLIT), jq writes
# old_string and new_string of every edit (Edit: one, MultiEdit: all) to <tmp>/a/<i> and
# <tmp>/b/<i>, and the indexes of the edits with replace_all to <tmp>/all, in one pass.
extract_edits() {
	local i o n a
	mkdir -p "$1/a" "$1/b" && : >"$1/all" || return 1
	jq -r '(if .tool_name == "MultiEdit" then (.tool_input.edits // []) else [.tool_input] end) | to_entries[] |
		[(.key | tostring), ((.value.old_string // "") | @base64), ((.value.new_string // "") | @base64), (.value.replace_all == true | tostring)] | @tsv' <<<"$HOOK_FULL" |
		while IFS=$'\t' read -r i o n a; do
			base64 -d <<<"$o" >"$1/a/$i" && base64 -d <<<"$n" >"$1/b/$i" || exit 1
			[[ "$a" == true ]] && printf '%s\n' "$i" >>"$1/all"
		done
}

# call_lines <tool> <file> <room> : the lines of code this call changes, or "<n>+" (at least n) once
# a lower bound already exceeds room (the lines left of the budget). Edit and MultiEdit: per edit,
# old_string against new_string, times the occurrences of old_string in the file under replace_all.
# Write: the lines that differ from the file on disk (every line of a new file). Exit 124 when the
# count can't finish within ~6 s.
call_lines() {
	local tool=$1 file=$2 room=$3 t n=0 rc=0 k v per occ lo old
	t=$(mktemp -d "${TMPDIR:-/tmp}/ecc-lead.XXXXXX") || return 1
	if [[ "$tool" == Write ]]; then
		mkdir -p "$t/b" || rc=1
		if [[ -n "$SPLIT" ]]; then
			mv -- "$SPLIT/content" "$t/b/0" || rc=1
		else
			json_raw tool_input content >"$t/b/0" || rc=1
		fi
		old=$t/empty
		: >"$old"
		[[ -e "$file" ]] && old=$file
		if ((rc == 0)); then
			lo=$(($(wc -l <"$t/b/0") - $(wc -l <"$old")))
			lo=${lo#-}
			if ((lo > room)); then
				n="$lo+"
			else
				v=$(numstat "$(left)" "$old" "$t/b/0")
				rc=$?
				((rc == 0)) && n=$(awk '{ s += $2 } END { print s + 0 }' <<<"$v")
			fi
		fi
	else
		if [[ -n "$SPLIT" ]]; then
			mv -- "$SPLIT/a" "$t/a" && mv -- "$SPLIT/b" "$t/b" && mv -- "$SPLIT/all" "$t/all" || rc=1
		else
			extract_edits "$t" || rc=1
		fi
		if ((rc == 0)); then
			per=$(numstat "$(left)" "$t/a" "$t/b")
			rc=$?
		fi
		if ((rc == 0)); then
			n=$(awk '{ s += $2 } END { print s + 0 }' <<<"$per")
			while IFS= read -r k; do
				[[ -n "$k" ]] || continue
				((n > room)) && break
				(($(left) > 0)) || {
					rc=124
					break
				}
				occ=$(occurrences "$file" "$t/a/$k") || {
					rc=1
					break
				}
				v=$(awk -v k="$k" '$1 == k { print $2 }' <<<"$per")
				n=$((n + ${v:-0} * (occ - 1)))
			done <"$t/all"
			((rc == 0 && n > room)) && n="$n+"
		fi
	fi
	rm -rf -- "$t"
	((rc == 0)) && printf '%s\n' "$n"
	return $rc
}

# lead_budget <root> <rel> <file> : the lead's budget. Returns 0 to go on (the call doesn't count,
# or it fits and is now pending), 3 after printing a deny, 1 when it can't be counted or recorded.
# The count lives in <git dir>/ecc/lead-edits ("<commit> <lines used>" and the charged paths, see
# ecc_lead_used); this call waits in lead-pending/<key> ("<lines> <path>") until post-edit.sh charges
# it after the call ran.
lead_budget() {
	local root=$1 rel=$2 file=$3 limit n sd hu used pend key out rc least=""
	ecc_is_lead || return 0
	limit=$(ecc_lead_limit)
	((limit > 0)) || return 0
	git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || return 0 # no repository, nothing to count
	ecc_lead_counts "$root" "$rel"
	case $? in 0) ;; 1) return 0 ;; *)
		echo "git check-ignore failed on $rel" >&2
		return 1
		;;
	esac
	sd=$(ecc_state_dir "$root") || { echo "no state directory for the lead's budget" >&2; return 1; }
	if [[ -n "$SPLIT" ]]; then
		key=$(<"$SPLIT/key")
	else
		key=$(with_full ecc_call_key)
	fi
	[[ -n "$key" ]] || { echo "can't key this call" >&2; return 1; }
	# a first look, without the lock, tells the count when it may stop
	hu=$(ecc_lead_used "$root" "$sd")
	read -r _ used <<<"${hu%%$'\n'*}"
	pend=$(ecc_lead_pending "$sd" "$key" "$rel")
	out=$(call_lines "$(json_get '.tool_name')" "$file" "$((limit - used - pend))")
	rc=$?
	case $rc in
	0) ;;
	124)
		emit_deny "Lead edit budget: this edit is too large to count within the hook's time, so it can't be checked against the lead's budget of $limit lines of code and tests per commit. Hand the change to the implementing agent (ecc:tdd-guide for a plan step) with the exact list of fixes, or split it into small edits."
		return 3
		;;
	*)
		echo "can't count the lines of this edit" >&2
		return 1
		;;
	esac
	[[ "$out" == *+ ]] && least="at least "
	n=${out%+}
	((n > 0)) || return 0
	ecc_lead_lock "$sd"
	hu=$(ecc_lead_used "$root" "$sd" store)
	read -r _ used <<<"${hu%%$'\n'*}"
	pend=$(ecc_lead_pending "$sd" "$key" "$rel")
	if ((used + pend + n > limit)); then
		ecc_lead_unlock
		local running=""
		((pend > 0)) && running=", $pend more allowed in the last 10 minutes and not charged yet (a proposal the user rejected stays here up to 10 minutes)"
		emit_deny "Lead edit budget: the lead session changes at most $limit lines of code and tests per commit itself; this commit has $used$running, and this edit changes $least$n. The budget is per commit: it renews with the next commit on top, once the files charged to it are committed; amending, resetting or switching branches doesn't renew it. Hand the change to the implementing agent (ecc:tdd-guide for a plan step) with the exact list of fixes. *.md files (plans, ADRs), docs/ and logs are not counted. Only the user lifts the limit (ECC_LEAD_EDIT_LINES)."
		return 3
	fi
	mkdir -p "$sd/lead-pending" && printf '%s %s\n' "$n" "$rel" >"$sd/lead-pending/$key" || {
		ecc_lead_unlock
		echo "can't record the lead's budget" >&2
		return 1
	}
	ecc_lead_unlock
	return 0
}

# ECC_SETTINGS_PY <file> <plugin root> : python3 that decides a settings change on the resulting file:
# the current file with the Edit or MultiEdit applied, or the Write content, parsed as JSON. Exit 1
# (printing what) when a switch is added or changed towards off: env.ECC_GUARDS or env.ECC_STOP_GATE
# to 0, env.ECC_LEAD_EDIT_LINES to 0 or above the current limit, disableAllHooks on, or this plugin's
# enabledPlugins entry ("<name>@<marketplace>") set to anything but true or removed; exit 2 when the
# result isn't a JSON object; exit 0 otherwise.
read -r -d '' ECC_SETTINGS_PY <<'PY' || true
import json, os, sys
path, root = sys.argv[1], sys.argv[2]
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace") or "{}")
t = d.get("tool_input") if isinstance(d.get("tool_input"), dict) else {}
try:
    name = json.load(open(os.path.join(root, ".claude-plugin", "plugin.json"))).get("name") or "ecc"
except Exception:
    name = "ecc"
try:
    cur = open(path, encoding="utf-8").read()
except OSError:
    cur = ""
if d.get("tool_name") == "Write":
    new = t.get("content") if isinstance(t.get("content"), str) else ""
else:
    new = cur
    for e in (t.get("edits") if d.get("tool_name") == "MultiEdit" else [t]) or []:
        e = e if isinstance(e, dict) else {}
        o, n = e.get("old_string") or "", e.get("new_string") or ""
        if not o:
            new = n if not new else new
        elif e.get("replace_all") is True:
            new = new.replace(o, n)
        else:
            new = new.replace(o, n, 1)
def load(text):
    return json.loads(text) if text.strip() else {}
try:
    b = load(new)
except ValueError:
    sys.exit(2)
if not isinstance(b, dict):
    sys.exit(2)
try:
    a = load(cur)
except ValueError:
    a = {}
a = a if isinstance(a, dict) else {}
ea = a.get("env") if isinstance(a.get("env"), dict) else {}
eb = b.get("env") if isinstance(b.get("env"), dict) else {}
off = lambda e, k: k in e and str(e[k]).strip() == "0"
on = lambda v: v is True or str(v).strip().lower() == "true"
def limit(e):
    v = str(e.get("ECC_LEAD_EDIT_LINES", "")).strip()
    return int(v) if v.isdigit() else 20
bad = [k for k in ("ECC_GUARDS", "ECC_STOP_GATE") if off(eb, k) and not off(ea, k)]
la, lb = limit(ea), limit(eb)
if la != 0 and (lb == 0 or lb > la):
    bad.append("ECC_LEAD_EDIT_LINES")
allow = lambda e: set(str(e.get("ECC_ALLOW", "")).replace(",", " ").lower().split())
if allow(eb) - allow(ea):
    bad.append("ECC_ALLOW")
if on(b.get("disableAllHooks")) and not on(a.get("disableAllHooks")):
    bad.append("disableAllHooks")
pa = a.get("enabledPlugins") if isinstance(a.get("enabledPlugins"), dict) else {}
pb = b.get("enabledPlugins") if isinstance(b.get("enabledPlugins"), dict) else {}
for k in set(pa) | set(pb):
    if k.split("@")[0].lower() != name.lower():
        continue
    if (k in pb and pb[k] is not True and pa.get(k) != pb[k]) or (k not in pb and pa.get(k) is True):
        bad.append("enabledPlugins " + k)
if bad:
    print(", ".join(bad))
    sys.exit(1)
PY

# switch_change <file> : true when the call switches the guards, all hooks or the plugin off in a
# settings file (SWITCHED says which): ECC_SETTINGS_PY, or the text check (adds_switch) when the
# result isn't JSON or there is no python3.
switch_change() {
	local rc
	SWITCHED=""
	if command -v python3 >/dev/null 2>&1; then
		SWITCHED=$(python3 -I -c "$ECC_SETTINGS_PY" "$1" "$(ecc_plugin_root)" <<<"$HOOK_FULL" 2>/dev/null)
		rc=$?
		case $rc in 0) return 1 ;; 1) return 0 ;; esac
	fi
	SWITCHED="a switch, read as text"
	adds_switch "$1"
}

# adds_switch <file> : true when the call writes a line with a switch (ECC_SWITCHES) that the text
# it replaces doesn't have (removing or keeping one is fine), \uXXXX escapes decoded. Edit and
# MultiEdit compare new_string with old_string, Write the content with the file on disk.
adds_switch() {
	local old new
	case "$(json_get '.tool_name')" in
	Write)
		old=$(cat -- "$1" 2>/dev/null)
		new=$(json_raw tool_input content)
		;;
	MultiEdit)
		old=$(with_full json_each '.tool_input.edits' old_string)
		new=$(with_full json_each '.tool_input.edits' new_string)
		;;
	*)
		old=$(json_raw tool_input old_string)
		new=$(json_raw tool_input new_string)
		;;
	esac
	old=$(printf '%b' "$old") new=$(printf '%b' "$new")
	[[ -n "$(comm -13 <(grep -E -- "$ECC_SWITCHES" <<<"$old" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sort -u) \
		<(grep -E -- "$ECC_SWITCHES" <<<"$new" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sort -u))" ]]
}

main() {
	local file dir root rel gd base agent new old removed ask=""
	file=$(json_get '.tool_input.file_path')
	[[ -n "$file" ]] || return 0
	file=${file//\\//}
	dir=$(dirname -- "$file")
	[[ "$file" == */.git/* ]] && dir=${file%%/.git/*} # git can't find the work tree from inside .git
	dir=$(ecc_existing_dir "$dir") || return 0
	# In an ecc session, wherever the file is (the user's settings and the transcripts are outside the
	# repository): what switches the guards off or forges their evidence.
	if ecc_enabled; then
		local pfile pd rfile prot
		pd=$(cd -P -- "$dir" 2>/dev/null && pwd) || pd=$dir
		pfile="$pd${file#"$dir"}"
		rfile=$(ecc_realpath "$file")
		prot=$(ecc_protected_dirs)
		if ecc_under "$file" "$prot" || ecc_under "$pfile" "$prot" || ecc_under "$rfile" "$prot"; then
			emit_deny "$file belongs to the installed plugin, to Claude Code's plugin store or to the managed settings. After installation only the user changes these: prepare the change in a copy of the plugin and hand it to the user."
			return 0
		fi
		if ecc_is_transcript "$file" || ecc_is_transcript "$pfile" || ecc_is_transcript "$rfile"; then
			emit_deny "$file is a Claude Code session transcript. Only Claude Code writes it: guard-agent.sh reads the heavy model's limit errors from it."
			return 0
		fi
		if { ecc_is_settings "$file" || ecc_is_settings "$pfile"; } && switch_change "$file"; then
			emit_deny "This change switches the guards, all hooks or the plugin off in $file ($SWITCHED). Only the user sets these, by hand."
			return 0
		fi
	fi
	ecc_enabled "$dir" || return 0
	# The physical path: git reports the root with symlinks resolved, so a path through a symlink
	# would otherwise never be inside it.
	local phys
	phys=$(cd -P -- "$dir" 2>/dev/null && pwd) && file="$phys${file#"$dir"}" && dir=$phys
	root=$(ecc_root "$dir")
	rel=${file#"$root"/}

	if is_generated "$file"; then
		local hint="change the source and regenerate"
		case "$file" in
		*/gen/openapi/* | */lib/api/*) hint="edit api/openapi.yaml, then regenerate (Go: go generate ./... in backend/; web: the openapi-typescript script)" ;;
		*/sqlcgen/*) hint="edit the module's queries/*.sql or the migration, then run sqlc generate" ;;
		esac
		emit_deny "$file is generated (it has a generator header). Don't edit it: $hint."
		return 0
	fi

	gd=$(git -C "$root" rev-parse --absolute-git-dir 2>/dev/null) || gd=""
	if [[ -n "$gd" && "$file" == "$gd/ecc/"* ]] || [[ "$file" == */.git/ecc/* || "$file" == */.git/worktrees/*/ecc/* ]]; then
		emit_deny "$file is the ecc ledger. Only ecc-verify records results there; run it instead of writing the ledger."
		return 0
	fi

	if ecc_is_check_runner "$rel" || ecc_is_check_runner "$file"; then
		emit_deny "$rel runs a check (an installed git hook or a pinned tool binary). Only the hook manager and \`make tools\` write these; fix what the check reports instead."
		return 0
	fi

	agent=$(json_get '.agent_type')
	case "$agent" in
	ecc:planner)
		case "$rel" in docs/plans/*) ;; *)
			emit_deny "ecc:planner writes only plans (docs/plans/<slug>.md), not $rel. Put the change into the plan's steps instead."
			return 0
			;;
		esac
		;;
	ecc:architect)
		case "$rel" in docs/adr/* | docs/architecture/* | CLAUDE.md | */CLAUDE.md) ;; *)
			emit_deny "ecc:architect writes only design documents (docs/adr/, docs/architecture/, CLAUDE.md files), not $rel. Code is written from the approved plan."
			return 0
			;;
		esac
		;;
	esac

	case "$rel" in
	migrations/*.sql | */migrations/*.sql)
		# whether the file is on disk or not: deleting it first and writing it again is editing it too
		for base in origin/HEAD origin/main origin/master; do
			if git -C "$root" cat-file -e "$base:$rel" 2>/dev/null; then
				emit_deny "$rel is already on $base, so it may have been applied somewhere. Never edit an applied migration: add a new one (make migration name=<module>_<what>) that changes the schema forward."
				return 0
			fi
		done
		for base in main master; do
			if git -C "$root" cat-file -e "$base:$rel" 2>/dev/null; then
				ecc_allowed migrations && break
				ask="ecc: миграция $rel уже есть в локальной ветке $base. Если её где-то применили, правка разойдётся с базой — нужна новая миграция. Разрешить правку?"
				break
			fi
		done
		;;
	esac

	lead_budget "$root" "$rel" "$file"
	case $? in 0) ;; 3) return 0 ;; *) return 1 ;; esac

	if [[ -n "$ask" ]]; then
		emit_ask "$ask"
		return 0
	fi

	if ecc_is_check_config "$rel" && ! ecc_allowed "$(ecc_config_case "$rel")"; then
		emit_ask "ecc: $rel задаёт проверки или зависимости проекта. Изменение меняет то, что считается «прошло». Разрешить эту правку?"
		return 0
	fi

	case "$rel" in
	*_test.go | *.test.ts | *.test.tsx | *.test.js | *.test.jsx | *.test.mts | *.spec.ts | *.spec.tsx | *.spec.js | *.spec.mts)
		[[ -f "$file" ]] || return 0
		ecc_allowed tests && return 0
		case "$(json_get '.tool_name')" in
		Write)
			old=$(cat -- "$file" 2>/dev/null)
			new=$(with_full json_get '.tool_input.content')
			;;
		MultiEdit)
			old=$(with_full json_each '.tool_input.edits' old_string)
			new=$(with_full json_each '.tool_input.edits' new_string)
			;;
		*)
			old=$(with_full json_get '.tool_input.old_string')
			new=$(with_full json_get '.tool_input.new_string')
			;;
		esac
		removed=$(comm -23 <(assertion_lines "$old") <(assertion_lines "$new"))
		if [[ -n "$removed" ]]; then
			emit_ask "ecc: правка $rel убирает или меняет проверки в существующем тесте:
$(head -n 5 <<<"$removed")
Ожидания теста меняются, только когда меняется требование. Разрешить?"
			return 0
		fi
		;;
	esac
	return 0
}

errf=$(mktemp "${TMPDIR:-/tmp}/ecc-guard.XXXXXX" 2>/dev/null) || errf=/dev/null
out=$(main 2>"$errf")
rc=$?
if ((rc != 0)); then
	emit_system_message "ecc guard-edit.sh failed (exit $rc: $(head -n 1 "$errf" 2>/dev/null)); this edit went through unchecked."
else
	[[ -n "$out" ]] && printf '%s\n' "$out"
fi
[[ "$errf" != /dev/null ]] && rm -f -- "$errf"
[[ -n "$SPLIT" ]] && rm -rf -- "$SPLIT"
exit 0
