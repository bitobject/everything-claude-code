#!/usr/bin/env bash
# PreToolUse (Bash): in a repository with the ecc marker, stop shell commands that get around a
# check instead of passing it. Pattern matching on a command line is a heuristic: it stops the
# usual and the accidental forms, not a determined attempt; CI and branch protection stay the
# final authority.
#   deny  skipping git hooks: --no-verify (any git command), `git commit -n`, core.hooksPath (in
#         any case, also through GIT_CONFIG_KEY_<n> or GIT_CONFIG_PARAMETERS; `git config
#         --unset`/`unset`), LEFTHOOK=0/false, LEFTHOOK_EXCLUDE=, HUSKY=0, SKIP=... before git; for
#         everyone, writing hooksPath, LEFTHOOK=0/false, LEFTHOOK_EXCLUDE, HUSKY=0 or SKIP (the bodies
#         of here-documents included) into a file that git, a hook manager or the shell reads: a git
#         config file, a settings file, the bash, zsh and sh startup files that hooks_file lists,
#         .envrc, husky's init.sh or .huskyrc, .lefthookrc;
#   deny  writing the ledger in .git/ecc/ (only ecc-verify records results);
#   deny  for everyone, a whole patch printed into the session (whole_diff): git diff, git show,
#         git log -p, git stash show -p with no summary option, no path after --, no redirect
#         into a file and no pipe into grep, rg, wc or diffstat (the token economy rule);
#   deny  an explicit non-local database host given to a database tool (psql, pg_dump, goose…),
#         or in a DSN in front of a command or passed to make/go (postgres://…@host, host=,
#         -h/--host, PGHOST=): migrations, psql, dumps and tests stay on local databases;
#         ask for a single-label host such as `db` (a container name, or an alias of a real server);
#   deny  changing what runs a check: installed git hooks (chmod -x, mv, > .git/hooks/…) and the
#         pinned tool binaries in backend/bin/;
#   deny  changing or deleting a migration that is on the main branch of the remote (ask when only
#         a local main has it);
#   ask   changing a check's configuration (also .gitignore, .git/info/exclude) or deleting tests
#         through the shell (sed -i, >, mv, rm…);
#   ask   a command that changes the dependencies without naming go.mod or package.json (go get,
#         go mod tidy, -mod=mod, pnpm add, npm install <pkg>…: dep_changes), unless it surely runs
#         outside the repository;
#   (each ask above stays silent when the user names its case in ECC_ALLOW, lib.sh: db-host,
#   migrations, check-config, deps for go.mod, package.json and dep_changes, tests; no deny does)
#   deny  for everyone: removing, moving or overwriting the marker .claude/ecc.json or a directory
#         that holds it (also a relative ecc.json after a cd); writing a switch (ECC_GUARDS,
#         ECC_LEAD_EDIT_LINES, ECC_STOP_GATE, ECC_ALLOW, disableAllHooks, enabledPlugins; \uXXXX escapes
#         decoded; also in the body of a here-document) into a settings file (.claude/settings*.json, the user's settings*.json); writing
#         the installed plugin, Claude Code's plugin store (~/.claude/plugins/) or the managed settings
#         (/etc/claude-code/), or a directory that holds one of them inside the project or the user's
#         Claude Code directory; `claude plugin disable|uninstall|remove|install|update` and
#         `claude plugin marketplace remove|add|update`; writing a session transcript (*.jsonl under
#         the directory of transcript_path; a .jsonl the hook can't read, or a relative one after a
#         cd, may be one), or naming one in a simple command that isn't a reader (cat, head, tail,
#         grep, jq, wc, ls, cp);
#   deny  for everyone: git in the installed plugin, the plugin store or /etc/claude-code (its
#         directory from -C, a cd, --git-dir, --work-tree, GIT_DIR=, GIT_WORK_TREE= or the cwd)
#         unless it only reads: status, log, diff, show, rev-parse, ls-files, blame, describe,
#         branch without arguments or with --list, remote -v, config --get; none of these reads
#         with --output, -c, --config-env, or a GIT_* or PAGER assignment in front of it. And
#         git clean -x/-X in a repository that holds one of those directories;
#   deny  the lead session (no agent_id) writing code or tests of the repository through the shell:
#         redirection (> and >>, a here-document into a file), tee, `sed -i`, `perl -i`,
#         `awk -i inplace`, cp/mv/install/ln/`git mv` into the repository, dd of=, `curl -o`,
#         `wget -O`, `git checkout <rev> -- <paths>`, `git restore --source`; applying a patch
#         (`git apply`/`git am` without --check/--stat/--numstat/--summary, `patch` without
#         --dry-run, decided per simple command); an interpreter script (python, node, perl, ruby:
#         -c/-e or a here-document) that writes files, even outside the repository. It writes code
#         with Edit or Write, where its budget of lines per commit counts it (guard-edit.sh). *.md,
#         *.log, docs/, git-ignored files, files outside the repository and tools that write code
#         themselves (gofmt -w, make generate) are fine. After a cd in the command a relative target
#         counts as inside the repository, and so does a target the hook can't read before the shell
#         expands it (a variable it doesn't know, xargs, find -exec, a loop). ECC_LEAD_EDIT_LINES=0
#         turns this check off with the budget.
#   deny  for everyone: a command still over 64 KiB once the bodies of data here-documents are
#         dropped (one that feeds a shell or an interpreter counts): split it, or write the content
#         with Write;
# Every deny is decided before any ask, so an ask on one target can't hide a deny on another.
# The command is read the way the shell reads it: continuation lines joined, here-document bodies
# (a commit message) left out unless a shell runs them (AWK_HD), quoted text kept apart from the
# command around it, what `bash -c`, `sh -c` and `eval` run read as commands too (escaped quotes
# undone), $PWD, $(pwd), $HOME, ~, $TMPDIR, $CLAUDE_PROJECT_DIR, $CLAUDE_CONFIG_DIR and
# $CLAUDE_CODE_SESSION_ID expanded, and each simple command found behind shell keywords, wrappers
# and subshell parentheses (then, do, {, (…), time, timeout, xargs, find -exec…). A relative target
# is read from the session's directory and from every directory the command changes into (cd,
# pushd, git -C, env -C); after a leading `cd …`/`mkdir [-p] … &&` chain whose last directory is
# outside the repository, and when the rest of the command surely runs there, not from the
# session's directory (see main). A glob or a brace group ({a,b}) is checked as expanded,
# up to 200 paths. So that the hook stays well within its 10 s limit (about 5 s at worst here), a
# command that would make the guard check more than 2500 paths is denied, and so is a line with more
# than 64 << or $( <( >( groups (AWK_HD): split it. A hook that still runs out of time blocks the
# call (hooks.json sets onFailure "block"). A cwd outside a marked repository falls back
# to the session's project. Paths outside the repository don't count. ECC_GUARDS=0 turns this off.
# Internal errors never block silently: the user is told. What isn't covered is listed in the
# plugin README («Чего эти проверки не дают»).
set -u
HOOK_INPUT=$(cat)
. "$(dirname -- "$0")/lib.sh" || exit 0
[[ "${ECC_GUARDS:-1}" == 0 ]] && exit 0

# AWK_HD : awk functions that find here-documents the way the shell does; reduced, normalized and
# script_bodies share them, so the three read the same openers and the same bodies.
#   mask(line): the line with quoted text and comments replaced by _ (same length), following the
#     quotes across lines in qs (a stack: s '…', a $'…', d "…", c a $( inside double quotes);
#   opener(line): finds every << outside quotes (not <<<, not in $((…)) or ((…)) when no ) stands
#     between the (( and the <<: $(( (a) << 2 )) is read as an opener) and sets, for the first, hd
#     (the delimiter, its quotes and \ removed: any word), hq (it was quoted: the body is taken
#     literally), strip (<<-) and kind, and returns 1; nexthd() moves to the next one of the line.
#     It scans the line once per << and once per $( <( >( group, so past 64 of either on one line
#     it sets many and returns 0: the caller exits 3, and main denies the command (split it);
#   kind: "sh" when a shell runs the body: a shell word (bash, sh, zsh, dash, ksh, mksh, ash, fish,
#     with any directory) with any arguments, behind assignments, keywords and wrappers (sudo, doas,
#     env, command, builtin, exec, nice, time, nohup, timeout, stdbuf, ionice, setsid, chrt,
#     taskset, busybox); a pipe into one down the pipeline; >(shell); source or . of /dev/stdin; a
#     $( or <( whose output a shell, eval, source or . runs (bash -c "$(cat <<'EOF' …)"). "py" the
#     same with an interpreter (python, node, perl, ruby); "" for data;
#   closes(line): the line ends the body (<<- strips leading tabs).
AWK_HD='
function fill(n,   s) { s = sprintf("%" n "s", ""); gsub(/ /, "_", s); return s }
function pop() { qs = substr(qs, 1, length(qs) - 1) }
function mask(line,   out, k, n, t, ch, p, r) {
	out = ""; k = 1; n = length(line)
	while (k <= n) {
		t = substr(qs, length(qs))
		if (t == "s") {
			p = index(substr(line, k), "\047")
			if (!p) { out = out fill(n - k + 1); break }
			out = out fill(p); k += p; pop(); continue
		}
		if (t == "a" || t == "d") {
			if (t == "a") r = match(substr(line, k), /[\\\047]/); else r = match(substr(line, k), /[\\"$]/)
			if (!r) { out = out fill(n - k + 1); break }
			out = out fill(RSTART - 1); k += RSTART - 1; ch = substr(line, k, 1)
			if (ch == "\\") { out = out fill(k < n ? 2 : 1); k += 2; continue }
			if (ch == "$") { if (substr(line, k + 1, 1) == "(") { qs = qs "c"; out = out "$("; k += 2 } else { out = out "_"; k++ } continue }
			pop(); out = out "_"; k++; continue
		}
		if (!match(substr(line, k), /[\\\047"#()]/)) { out = out substr(line, k); break }
		out = out substr(line, k, RSTART - 1); k += RSTART - 1; ch = substr(line, k, 1)
		if (ch == "\\") { out = out fill(k < n ? 2 : 1); k += 2; continue }
		if (ch == "\047") {
			if (substr(line, k - 1, 1) == "$") { qs = qs "a" } else qs = qs "s"
			out = out "_"; k++; continue
		}
		if (ch == "\"") { qs = qs "d"; out = out "_"; k++; continue }
		if (ch == "#") {
			if (k == 1 || substr(line, k - 1, 1) ~ /[ \t;&|()]/) { out = out fill(n - k + 1); break }
			out = out "#"; k++; continue
		}
		if (t == "c") { if (ch == "(") qs = qs "c"; else pop() }
		out = out ch; k++
	}
	return out
}
function cmdkind(seg, outer,   n, a, i, w, b, wrapped) {
	n = split(seg, a, /[ \t]+/)
	for (i = 1; i <= n; i++) {
		w = a[i]
		if (w == "" || w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w ~ /^(then|do|else|elif|if|while|until|!|\{)$/) continue
		if (w ~ /^[0-9]*(<|>|&>)/) { if (w ~ /^[0-9]*(<|>|>>|&>|>\||<>)$/) i++; continue }
		b = w; sub(/.*\//, "", b)
		if (b ~ /^((ba|z|da|k|mk|a)?sh|fish)$/) return "sh"
		if (b ~ /^(python[0-9.]*|node|perl|ruby)$/) return "py"
		if ((w == "source" || w == ".") && (outer || seg ~ /\/dev\/stdin|\/dev\/fd\/0|\/proc\/self\/fd\/0/)) return "sh"
		if (outer && w == "eval") return "sh"
		if (wrapped || b ~ /^(sudo|doas|env|command|builtin|exec|nice|time|nohup|timeout|stdbuf|ionice|setsid|chrt|taskset|busybox)$/) { wrapped = 1; continue }
		return ""
	}
	return ""
}
function opener(line,   M, off, r, p, k, n, ch, w, i, j, x, ps, o, pre, post, sk, el, ne, nl, ng) {
	M = mask(line); off = 0; nq = 0; nl = 0; ng = 0
	while ((r = index(substr(M, off + 1), "<<")) > 0) {
		if (++nl > 64) { many = 1; return 0 }
		p = off + r
		if (substr(M, p + 2, 1) == "<") { off = p + 2; while (substr(M, off + 1, 1) == "<") off++; continue }
		if (substr(M, 1, p - 1) ~ /\(\([^)]*$/) { off = p + 1; continue }
		# the delimiter word, read from the line itself
		k = p + 2; n = length(line); qst[nq + 1] = 0; qq[nq + 1] = 0; w = ""
		if (substr(line, k, 1) == "-") { qst[nq + 1] = 1; k++ }
		while (k <= n && substr(line, k, 1) ~ /[ \t]/) k++
		while (k <= n) {
			ch = substr(line, k, 1)
			if (ch ~ /[ \t;&|<>()]/) break
			if (ch == "\047" || ch == "\"") {
				qq[nq + 1] = 1; i = index(substr(line, k + 1), ch)
				if (!i) { w = w substr(line, k + 1); k = n + 1; break }
				w = w substr(line, k + 1, i - 1); k += i + 1; continue
			}
			if (ch == "\\") { qq[nq + 1] = 1; w = w substr(line, k + 1, 1); k += 2; continue }
			w = w ch; k++
		}
		off = k - 1
		if (w == "") continue
		nq++; qd[nq] = w; qp[nq] = p; qe[nq] = k
	}
	if (!nq) return 0
	# what feeds on each body: the openers blanked, redirections such as 2>&1 not separators, a closed
	# $(…), <(…) or >(…) one word (a >(shell) counts for every body on the line)
	for (i = 1; i <= nq; i++) M = substr(M, 1, qp[i] - 1) sprintf("%" (qe[i] - qp[i]) "s", "") substr(M, qe[i])
	gsub(/[<>]&|&>/, "__", M)
	ps = ""
	while (match(M, /[$<>]\([^()]*\)/)) {
		if (++ng > 64) { many = 1; return 0 }
		x = substr(M, RSTART, RLENGTH)
		if (x ~ /^>/ && (o = cmdkind(substr(x, 3, length(x) - 3), 0)) != "" && ps == "") ps = o
		M = substr(M, 1, RSTART - 1) fill(RLENGTH) substr(M, RSTART + RLENGTH)
	}
	for (j = 1; j <= nq; j++) {
		pre = substr(M, 1, qp[j] - 1); post = substr(M, qp[j]); sk = ""; x = ""
		if (match(pre, /[;&|()`][^;&|()`]*$/)) {
			sk = substr(pre, RSTART, 1)
			if (sk == "(" && RSTART > 1) sk = substr(pre, RSTART - 1, 2)
			x = substr(pre, 1, RSTART - 2)
			pre = substr(pre, RSTART + 1)
		}
		gsub(/\|\||&&/, ";;", post); gsub(/\|&/, "| ", post)
		if (match(post, /[;&)`]/)) post = substr(post, 1, RSTART - 1)
		ne = split(post, el, "|")
		o = cmdkind(pre " " el[1], 0)
		for (i = 2; o == "" && i <= ne; i++) o = cmdkind(el[i], 0)
		if (o == "") o = ps
		if (o == "" && (sk == "$(" || sk == "<(")) {
			if (match(x, /[;&|()`][^;&|()`]*$/)) x = substr(x, RSTART + 1)
			o = cmdkind(x, 1)
		}
		qk[j] = o
	}
	qi = 0
	return nexthd()
}
# nexthd(): the next here-document opened on the same line, if any (hd = "" when none is left).
function nexthd() {
	if (qi >= nq) { hd = ""; return 0 }
	qi++; hd = qd[qi]; hq = qq[qi]; strip = qst[qi]; kind = qk[qi]
	return 1
}
function closes(line) {
	if (strip) sub(/^\t+/, "", line)
	return line == hd
}
function contd(line) { return match(line, /\\+$/) && RLENGTH % 2 == 1 }
'

# reduced <command> : the command with backslash-newline continuations joined and the bodies of data
# here-documents dropped (a commit message, notes written with cat > f <<'EOF'), in one linear pass
# over the whole command; the bodies of here-documents that feed a shell or an interpreter stay, and
# so do the delimiter lines. A continuation is joined as the shell joins it: inside a body with a
# quoted delimiter only when a shell or an interpreter runs the body, and never into the delimiter
# line. It exits 3 on a line with more than 64 << or $( <( >( groups (opener): main denies that, and
# what is still over 64 KiB, so the guard reads every command it allows in full, in about a second
# at most here (a hook that still runs out of time blocks the call: onFailure "block" in hooks.json).
reduced() {
	LC_ALL=C awk "$AWK_HD"'
		hd != "" && hq {
			if (closes($0)) { if (keep && buf != "") print buf; buf = ""; print; nexthd(); keep = (kind != ""); next }
			if (!keep) next
			l = buf $0; buf = ""
			if (contd(l)) { buf = substr(l, 1, length(l) - 1); next }
			print l; next
		}
		{
			l = buf $0; buf = ""
			if (contd(l)) { buf = substr(l, 1, length(l) - 1); next }
		}
		hd != "" {
			if (closes(l)) { print l; nexthd(); keep = (kind != ""); next }
			if (keep) print l
			next
		}
		{ print l; if (opener(l)) keep = (kind != ""); if (many) exit 3 }
		END { if (many) exit 3; if (buf != "") print buf }' <<<"$1"
}

# normalized <reduced command> : the command on one line: here-document bodies dropped (they are
# data, such as a commit message written with cat <<'EOF') unless a shell runs them (AWK_HD: their
# lines are commands), and the line breaks that end commands turned into " ; ".
normalized() {
	LC_ALL=C awk "$AWK_HD"'
		hd != "" {
			if (closes($0)) { nexthd(); next }
			if (kind == "sh") printf "%s ; ", $0
			next
		}
		{ printf "%s ; ", $0; opener($0); if (many) exit 3 }' <<<"$1"
}

# script_bodies <reduced command> : the bodies of here-documents that an interpreter (python, node,
# perl, ruby) runs (AWK_HD): scripts, not commands.
script_bodies() {
	LC_ALL=C awk "$AWK_HD"'
		hd != "" {
			if (closes($0)) { nexthd(); next }
			if (kind == "py") print
			next
		}
		{ opener($0); if (many) exit 3 }' <<<"$1"
}

# shell_strings <normalized command> : what a shell runs from a string: the argument of
# `bash|sh|zsh|dash -c` and of `eval`, its quotes removed, one per line.
shell_strings() {
	grep -oE -- "(^|[^[:alnum:]_./-])((ba|z|da)?sh([[:space:]]+-[a-zA-Z]+)*[[:space:]]+-[a-zA-Z]*c|eval)[[:space:]]+('[^']*'|\"([^\"\\\\]|\\\\.)*\")" <<<"$1" |
		sed -E "s/^[^'\"]*//; s/^'(.*)'\$/\\1/" | sed -E '/^"/{ s/^"(.*)"$/\1/; s/\\(["\\$`])/\1/g; }'
}

# inline_scripts <normalized command> : the scripts given to an interpreter on its command line
# (python -c '…', node -e "…", perl -e, ruby -e), with their quotes.
inline_scripts() {
	grep -oE -- "(^|[^[:alnum:]_./-])(python[0-9.]*|node|perl|ruby)([[:space:]]+-[^[:space:]'\"]*)*[[:space:]]+('[^']*'|\"([^\"\\\\]|\\\\.)*\")" <<<"$1" |
		sed -E "s/^[^'\"]*//"
}

# writes_files <script> : true when an interpreter script writes a file: open() with a mode string of
# mode letters that has w, a, x or + (perl: > or >>), .write( (not to stdout or stderr, nor their
# .buffer), write_text/write_bytes, writeFile/appendFile, createWriteStream, shutil's copy and move,
# fileinput with inplace=True.
writes_files() {
	sed -E 's/(sys|process)\.std(out|err)(\.buffer)?\.write\(//g; s/\$std(out|err)\.write\(//g' <<<"$1" |
		grep -Eq -- "open[[:space:]]*\\([^)]*,[[:space:]]*(mode[[:space:]]*=[[:space:]]*)?['\"][rbtwax+]*[wax+][rbtwax+]*['\"]|open[[:space:]]*\\(?[^;]*['\"][+]?>>?|\\.write\\(|write_(text|bytes)\\(|(writeFile|appendFile)(Sync)?\\(|createWriteStream|shutil\\.(copy|copy2|copyfile|copytree|move)\\(|inplace[[:space:]]*=[[:space:]]*True"
}

# exp_var <name> <value> : ${name} and $name (not $nameX) in $c (expand_dirs) replaced by the value,
# when it has one.
exp_var() {
	local n=$1 v=$2 out="" rest
	[[ -n "$v" ]] || return 0
	c=${c//"\${$n}"/"$v"}
	rest=$c
	while [[ "$rest" == *"\$$n"* ]]; do
		out+=${rest%%"\$$n"*}
		rest=${rest#*"\$$n"}
		if [[ "$rest" =~ ^[A-Za-z0-9_] ]]; then out+="\$$n"; else out+=$v; fi
	done
	c=$out$rest
}

# expand_dirs <normalized command> : the variables the hook knows replaced by their values, so such a
# target is a known path: $(pwd) and $PWD (the session's directory, $cwd), $HOME and a leading ~/,
# $TMPDIR, $CLAUDE_PROJECT_DIR, $CLAUDE_CONFIG_DIR, and $CLAUDE_CODE_SESSION_ID (the session_id of
# the input).
expand_dirs() {
	local c=$1 h=${HOME:-}
	c=${c//'$(pwd)'/"$cwd"}
	exp_var PWD "$cwd"
	exp_var HOME "$h"
	exp_var TMPDIR "${TMPDIR:-}"
	exp_var CLAUDE_PROJECT_DIR "${CLAUDE_PROJECT_DIR:-}"
	exp_var CLAUDE_CONFIG_DIR "${CLAUDE_CONFIG_DIR:-}"
	exp_var CLAUDE_CODE_SESSION_ID "$(json_get '.session_id')"
	if [[ -n "$h" ]]; then
		c=${c//' ~/'/" $h/"}
		c=${c//'>~/'/">$h/"}
		c=${c//'=~/'/"=$h/"}
		[[ "$c" == '~/'* ]] && c="$h/${c#'~/'}"
	fi
	printf '%s\n' "$c"
}

# neutral <normalized command> [words] : the quotes removed, and inside them the characters that
# separate or redirect commands (; & | < >) replaced by _, so a commit message can't look like a
# command, while a quoted path still counts as a path. With "words" the blanks inside quotes become
# _ too, so a quoted sed or perl script stays one word.
neutral() {
	awk -v words="${2:-}" '{
		out = ""; q = ""; n = length($0)
		for (k = 1; k <= n; k++) {
			ch = substr($0, k, 1)
			if (q == "") {
				if (ch == "\"" || ch == "\047") { q = ch; continue }
			} else if (ch == q) {
				q = ""; continue
			} else {
				if (q == "\"" && ch == "\\" && k < n) { k++; ch = substr($0, k, 1) }
				if (ch ~ /[;&|<>]/ || (words != "" && ch ~ /[ \t]/)) ch = "_"
			}
			out = out ch
		}
		print out
	}' <<<"$1"
}

# unquoted <normalized command> : the contents of quoted strings removed.
unquoted() {
	sed -E "s/'[^']*'/''/g; s/\"([^\"\\\\]|\\\\.)*\"/\"\"/g" <<<"$1"
}

# AWK_START : awk functions for one simple command per record: start(i) drops the closing
# parentheses of a subshell, skips assignments, shell keywords and wrappers (then, do, else, {, (,
# !, time, nohup, exec, command, sudo, env, nice, timeout N, xargs [opts]) and returns the field of
# the command's name, with the directory of env -C in envc and the assignments in front of it (also
# after env) in assigns; name(w) is w without its directory.
AWK_START='
function name(w) { sub(/.*\//, "", w); return w }
function start(i,   w, k) {
	for (k = i; k <= NF; k++) sub(/\)+$/, "", $k)
	envc = ""; assigns = ""
	while (i <= NF) {
		w = $i
		if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { assigns = assigns " " w; i++; continue }
		if (w ~ /^(do|then|else|elif|if|while|until|!|\{|\(|time|nohup|exec|command|builtin|sudo)$/) { i++; continue }
		if (w == "env") {
			i++
			while (i <= NF && $i ~ /^-/) {
				if ($i == "-C" || $i == "--chdir") { envc = $(i + 1); i++ } else if ($i ~ /^--chdir=/) envc = substr($i, 9)
				else if ($i == "-u" || $i == "--unset" || $i == "-S") i++
				i++
			}
			continue
		}
		if (w == "nice") { i++; if ($i == "-n") i += 2; else if ($i ~ /^-/) i++; continue }
		if (w == "timeout") { i++; while (i <= NF && $i ~ /^-/) { if ($i == "-s" || $i == "-k" || $i == "--signal" || $i == "--kill-after") i++; i++ } i++; continue }
		if (w == "xargs") { i++; while (i <= NF && $i ~ /^-/) { if ($i ~ /^-[EILPdns]$/ || $i ~ /^--(max-args|max-procs|delimiter|replace|max-lines|eof|arg-file)$/) i++; i++ } continue }
		if (w ~ /^[({]./) { $i = substr(w, 2); continue }
		break
	}
	return i
}
'

# write_targets <neutral command> [content] : the files a command writes, deletes or moves, one per
# line: redirection targets (>, >>, >|); the operands of rm, mv, tee, truncate, chmod, `sed -i`,
# `perl -i`, `ruby -i`, `git rm` and `git mv`; the destination of cp, ln, install and rsync (also
# -t DIR). Each simple command is found behind keywords and wrappers (AWK_START), and after -exec,
# -execdir, -ok of find. With "content" only the files whose text the command writes: redirection
# targets; the files of tee, `sed -i`, `perl -i`, `ruby -i` and `awk -i inplace` (their script left
# out: the first operand, or the argument of -e/-f; with no file operand, as behind xargs, "{}" for
# an unknown target); the destination of cp, mv, install, ln, rsync (not a remote one) and `git mv`;
# dd's of=; the output of `curl -o` and `wget -O`; the paths of `git checkout <rev> [--] <paths>`
# and of `git restore --source <rev>`, unless the rev is HEAD (restoring committed content).
write_targets() {
	grep -Eo -- '[0-9]*>(>|\|)?[[:space:]]*[^[:space:]<>|;&()][^[:space:]<>|;&()]*' <<<"$1" | sed -E 's/^[0-9]*>(>|\|)?[[:space:]]*//'
	tr ';&|' '\n\n\n' <<<"$1" | awk -v content="${2:-}" "$AWK_START"'
		function dest(i, cmd,   j, v) {
			for (j = i + 1; j <= NF; j++) {
				if (cmd != "rsync" && ($j == "-t" || $j == "--target-directory")) { print $(j + 1); return }
				if (cmd != "rsync" && $j ~ /^--target-directory=/) { v = $j; sub(/^[^=]*=/, "", v); print v; return }
			}
			if (NF > i + 1 && $NF !~ /^-/ && !(cmd == "rsync" && $NF ~ /^[^\/]*:/)) print $NF
		}
		{
			# a redirection is not an operand (its target is printed above): a word that starts with
			# one (2>/dev/null, <<EOF), and the word after a lone operator (> f, < in)
			r = ""
			for (j = 1; j <= NF; j++) {
				if ($j !~ /^([0-9]*|&)?(<<?<?|>>?|>\||<>|[<>]&)/) { r = r " " $j; continue }
				if ($j ~ /^([0-9]*|&)?(<<?<?-?|>>?|>\||<>|[<>]&)$/) j++; continue
			}
			$0 = r
			i = start(1); cmd = name($i)
			if (cmd == "find") {
				for (j = i + 1; j <= NF; j++) if ($j ~ /^-(exec|execdir|ok|okdir)$/) break
				if (j > NF) next
				i = start(j + 1); cmd = name($i)
			}
			if (cmd == "git") {
				k = i + 1
				while (k <= NF && $k ~ /^-/) { if ($k == "-C" || $k == "-c") k++; k++ }
				sc = $k
				if (sc == "rm" || (sc == "mv" && content == "")) { for (j = k + 1; j <= NF; j++) if ($j !~ /^-/) print $j; next }
				if (content == "") next
				if (sc == "mv") { if (NF > k + 1 && $NF !~ /^-/) print $NF; next }
				if (sc == "checkout") {
					dd = 0; n = 0; split("", ops)
					for (j = k + 1; j <= NF; j++) {
						if ($j == "-b" || $j == "-B" || $j == "--orphan") next
						if ($j == "--") { dd = j; break }
						if ($j !~ /^-/) ops[++n] = $j
					}
					if (dd) { if (n >= 1 && ops[1] != "HEAD") for (j = dd + 1; j <= NF; j++) print $j }
					else if (n >= 2 && ops[1] != "HEAD") for (m = 2; m <= n; m++) print ops[m]
					next
				}
				if (sc == "restore") {
					src = ""
					for (j = k + 1; j <= NF; j++) {
						if ($j == "--source" || $j == "-s") { src = $(j + 1); j++ }
						else if ($j ~ /^--source=/) src = substr($j, 10)
						else if ($j ~ /^-s./) src = substr($j, 3)
					}
					if (src == "" || src == "HEAD") next
					for (j = k + 1; j <= NF; j++) {
						if ($j == "--source" || $j == "-s") { j++; continue }
						if ($j !~ /^-/) print $j
					}
					next
				}
				next
			}
			if (cmd == "sed" || cmd == "perl" || cmd == "ruby") {
				inplace = 0
				for (j = i + 1; j <= NF; j++) if ($j ~ /^-[a-zA-Z]*i/ || $j ~ /^--in-place/) inplace = 1
				if (!inplace) next
				if (content != "") {
					script = 0; skip = 0; printed = 0
					for (j = i + 1; j <= NF; j++) {
						if (skip) { skip = 0; continue }
						if ($j ~ /^--(expression|file)=/) { script = 1; continue }
						if ($j == "--expression" || $j == "--file") { script = 1; skip = 1; continue }
						if ($j ~ /^-/) {
							if ((cmd == "sed" && $j ~ /^-[a-zA-Z]*[ef]$/) || (cmd != "sed" && $j ~ /^-[a-zA-Z]*[eE]$/)) { script = 1; skip = 1 }
							continue
						}
						if (!script) { script = 1; continue }
						print $j; printed = 1
					}
					if (!printed) print "{}"
					next
				}
			} else if (content != "") {
				if (cmd ~ /^(cp|mv|install|ln|rsync)$/) { dest(i, cmd); next }
				if (cmd == "dd") { for (j = i + 1; j <= NF; j++) if ($j ~ /^of=/) print substr($j, 4); next }
				if (cmd == "curl" || cmd == "wget") {
					o = cmd == "curl" ? "o" : "O"; long = cmd == "curl" ? "--output" : "--output-document"
					for (j = i + 1; j <= NF; j++) {
						if ($j == long || $j ~ ("^-[a-zA-Z]*" o "$")) print $(j + 1)
						else if (index($j, long "=") == 1) print substr($j, length(long) + 2)
						else if ($j ~ ("^-" o ".")) print substr($j, 3)
					}
					next
				}
				if (cmd ~ /^g?awk$/) {
					inpl = 0
					for (j = i + 1; j <= NF; j++) if (($j == "-i" && $(j + 1) == "inplace") || $j == "-iinplace" || $j == "--include=inplace") inpl = 1
					if (!inpl) next
					prog = 0
					for (j = i + 1; j <= NF; j++) {
						if ($j == "-i" || $j == "-v" || $j == "-f" || $j == "--include") { if ($j == "-f") prog = 1; j++; continue }
						if ($j ~ /^-/) continue
						if (!prog) { prog = 1; continue }
						if ($j !~ /=/) print $j
					}
					next
				}
				if (cmd != "tee") next
			} else if (cmd ~ /^(cp|ln|install|rsync)$/) { # only the destination is written
				dest(i, cmd)
				next
			} else if (cmd !~ /^(rm|mv|tee|truncate|chmod)$/) next
			for (j = i + 1; j <= NF; j++) if ($j !~ /^-/) print $j
		}'
}

# jsonl_uses <neutral command (words)> : "<command name><TAB><word>" for each word ending in .jsonl,
# per simple command.
jsonl_uses() {
	tr ';&|' '\n\n\n' <<<"$1" | awk "$AWK_START"'
		{
			i = start(1); cmd = name($i)
			for (j = i; j <= NF; j++) if ($j ~ /\.jsonl$/) print cmd "\t" $j
		}'
}

# cd_events <neutral command> : per simple command, in order: "cd<TAB><dir>" for cd and pushd,
# "C<TAB><dir>" for the -C of git and env (a cd for that command only), and
# "git<TAB><dir><TAB><config><TAB><subcommand><TAB><arguments>" for git, once for its -C dir (or .)
# and once more for each --git-dir, --work-tree, GIT_DIR= and GIT_WORK_TREE=; config is 1 when the
# command sets git's configuration or programs (-c, --config-env, a GIT_* or PAGER assignment),
# else 0 (never an empty field: read with a tab as IFS, empty fields would collapse).
cd_events() {
	tr ';&|' '\n\n\n' <<<"$1" | awk "$AWK_START"'
		{
			i = start(1); c = name($i)
			if (envc != "") print "C\t" envc
			if (c == "cd" || c == "pushd") {
				j = i + 1
				while (j <= NF && $j ~ /^-/) j++
				if (j <= NF) print "cd\t" $j
			} else if (c == "git") {
				k = i + 1; gc = envc; ng = 0; split("", gd)
				cfg = (assigns ~ /(^| )(GIT_[A-Za-z0-9_]*|PAGER)=/) ? 1 : 0
				na = split(assigns, as, " ")
				for (m = 1; m <= na; m++) if (as[m] ~ /^(GIT_DIR|GIT_WORK_TREE)=./) { v = as[m]; sub(/^[^=]*=/, "", v); gd[++ng] = v }
				while (k <= NF && $k ~ /^-/) {
					if ($k == "-C") { gc = $(k + 1); print "C\t" gc; k++ }
					else if ($k ~ /^-C./) { gc = substr($k, 3); print "C\t" gc }
					else if ($k == "-c" || $k == "--config-env") { cfg = 1; k++ }
					else if ($k ~ /^-c./ || $k ~ /^--config-env=/) cfg = 1
					else if ($k == "--git-dir" || $k == "--work-tree") { gd[++ng] = $(k + 1); k++ }
					else if ($k ~ /^--(git-dir|work-tree)=/) { v = $k; sub(/^[^=]*=/, "", v); gd[++ng] = v }
					k++
				}
				args = ""
				for (j = k + 1; j <= NF; j++) args = args (args == "" ? "" : " ") $j
				print "git\t" (gc == "" ? "." : gc) "\t" cfg "\t" $k "\t" args
				for (m = 1; m <= ng; m++) print "git\t" gd[m] "\t" cfg "\t" $k "\t" args
			}
		}'
}

# plugin_off <unquoted command> : a simple command `claude plugin
# disable|uninstall|remove|install|update` or `claude plugin marketplace remove|add|update`: each
# can replace or switch off the plugin that runs the guards.
plugin_off() {
	tr ';&|' '\n\n\n' <<<"$1" | awk "$AWK_START"'
		{
			i = start(1)
			if (name($i) == "claude" && $(i + 1) == "plugin") {
				sc = $(i + 2)
				if (sc ~ /^(disable|uninstall|remove|rm|install|i|update)$/ || (sc == "marketplace" && $(i + 3) ~ /^(remove|rm|add|update)$/)) f = 1
			}
		}
		END { exit !f }'
}

# db_hosts <neutral command> : database hosts named explicitly, per simple command: in an
# assignment in front of the command (DATABASE_URL=postgres://…, PGHOST=…); given to a database
# tool (a postgres:// URL, host=, -h/--host); or passed to make, go or a project script as a DSN.
# Text that is only data (grep, echo, a commit message) doesn't count.
db_hosts() {
	tr ';&|' '\n\n\n' <<<"$1" | awk '
		function urls(s,   m) {
			while (match(s, /postgres(ql)?:\/\/[^ \t\/?]*/)) {
				m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
				sub(/^postgres(ql)?:\/\//, "", m); sub(/^.*@/, "", m); sub(/,.*/, "", m); sub(/:[0-9]+$/, "", m)
				print m
			}
		}
		function kv(s,   m) {
			while (match(s, /(^|[ \t])host=[^ \t]+/)) {
				m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
				sub(/^.*host=/, "", m); print m
			}
		}
		{
			i = 1
			while (i <= NF && $i ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
				v = $i; sub(/^[^=]*=/, "", v)
				if ($i ~ /^PGHOST=/) print v
				urls(v); kv(" " v)
				i++
			}
			cmd = $i; sub(/.*\//, "", cmd)
			rest = ""
			for (j = i + 1; j <= NF; j++) rest = rest " " $j
			if (cmd ~ /^(psql|pg_dump|pg_dumpall|pg_restore|pgbench|createdb|dropdb|vacuumdb|reindexdb|goose|migrate|atlas)$/) {
				urls(rest); kv(rest)
				for (j = i + 1; j <= NF; j++) {
					if (($j == "-h" || $j == "--host") && j < NF) print $(j + 1)
					else if ($j ~ /^-h./) print substr($j, 3)
					else if ($j ~ /^--host=/) { v = $j; sub(/^--host=/, "", v); print v }
				}
			} else if (cmd ~ /^(make|go|env|docker|kubectl)$/ || $i ~ /^\.?\.?\//) {
				urls(rest); kv(rest)
			}
		}' | sort -u
}

# is_local_host <host> : loopback, a unix socket directory, or empty.
is_local_host() {
	case "$1" in
	"" | localhost | localhost.localdomain | 127.* | ::1 | "[::1]" | /*) return 0 ;;
	esac
	return 1
}

# lexical_path <absolute path> : REPLY = the path without . and .. components (no symlinks resolved,
# no globbing). No subshell: it runs once per target.
lexical_path() {
	# most paths have nothing to resolve: no loop for them
	case "$1" in
	*//* | */./* | */../* | */. | */.. | */) ;;
	*)
		REPLY=$1
		return 0
		;;
	esac
	local IFS=/ part f=$-
	local -a out=()
	set -f
	for part in $1; do
		case "$part" in
		"" | .) ;;
		..) ((${#out[@]})) && out=("${out[@]:0:${#out[@]}-1}") ;;
		*) out+=("$part") ;;
		esac
	done
	[[ $f == *f* ]] || set +f
	REPLY="/${out[*]}"
}

# target_abs <target> : REPLY = a write target as an absolute path (relative targets from $cwd, . and
# .. resolved lexically); fails when it is unknown before the shell expands it ($…, ~user, {}).
target_abs() {
	case "$1" in
	'~'* | '$'* | *'{}'*) return 1 ;;
	/*) lexical_path "$1" ;;
	*) lexical_path "$cwd/$1" ;;
	esac
}

# repo_rel <target> : REPLY = a write target as a path relative to the repository root ($root); fails
# when it is outside the repository or unknown before the shell expands it.
repo_rel() {
	target_abs "$1" || return 1
	case "$REPLY" in "$root"/*) REPLY=${REPLY#"$root"/} ;; *) return 1 ;; esac
}

# cd_dir <dir> <base> : REPLY = the directory a cd goes to from base; fails when the shell would
# have to expand it first ($…, ~user, a glob, -, nothing), or when it is relative and the base is
# unknown (after such a cd). An absolute directory needs no base.
cd_dir() {
	case "$1" in
	'' | - | '$'* | '~'* | *[*?[]*) return 1 ;;
	/*) lexical_path "$1" ;;
	*)
		[[ -n "$2" ]] || return 1
		lexical_path "$2/$1"
		;;
	esac
}

# cands <target> : CAND = the absolute paths a write target may be: read from the session's
# directory (not when a leading cd chain surely goes outside the repository: $PDIR), from each
# directory the command changes into (cd, pushd, git -C, env -C: $CDS), and
# what a glob or a brace group ({a,b}, read as *) among those expands to (compgen -G; at most 200
# paths). Fails when the target is unknown before the shell expands it. A glob is never compared as
# a pattern: its * would match /.
cands() {
	local d p g n=0
	CAND=()
	target_abs "$1" || return 1
	[[ -n "$PDIR" && "$1" != /* ]] || CAND+=("$REPLY")
	if [[ "$1" != /* ]]; then
		for d in ${CDS[@]+"${CDS[@]}"}; do
			lexical_path "$d/$1"
			CAND+=("$REPLY")
		done
	fi
	case "$1" in
	*[*?[]* | *'{'*'}'*)
		for p in "${CAND[@]}"; do
			while [[ "$p" =~ ^(.*)\{[^{}]*\}(.*)$ ]]; do p="${BASH_REMATCH[1]}*${BASH_REMATCH[2]}"; done
			while IFS= read -r g; do
				[[ -n "$g" ]] || continue
				CAND+=("$g")
				((++n >= 200)) && break 2
			done <<<"$(compgen -G "$p" 2>/dev/null)"
		done
		;;
	esac
	return 0
}

# git_reads <subcommand> <arguments> : a git command that only reads: status, log, diff, show,
# rev-parse, ls-files, blame, describe, branch without arguments or with --list, remote -v,
# config --get; none of them with --output (it writes a file).
git_reads() {
	[[ " $2 " == *" --output"* ]] && return 1
	case "$1" in
	"" | status | log | diff | show | rev-parse | ls-files | blame | describe) return 0 ;;
	branch) [[ -z "$2" || "$2" == --list* ]] ;;
	remote) [[ "$2" == -v ]] ;;
	config) [[ "$2" == --get* ]] ;;
	*) return 1 ;;
	esac
}

# check_rel <path relative to the root> : step 4 for one path. Returns 10 after printing a deny; the
# first ask goes to $ask.
check_rel() {
	local rel=$1 base
	if ecc_is_check_runner "$rel"; then
		emit_deny "This command changes $rel, which runs a check (an installed git hook or a pinned tool binary). Only the hook manager and \`make tools\` write these; fix what the check reports instead."
		return 10
	fi
	case "$rel" in
	migrations | migrations/* | */migrations | */migrations/*)
		for base in origin/HEAD origin/main origin/master; do
			if [[ -n "$(git -C "$root" ls-tree -r --name-only "$base" -- "${rel%%[*?[]*}" 2>/dev/null | grep -E '\.sql$' | head -n 1)" ]]; then
				emit_deny "This command changes or deletes $rel, and migrations there are on $base, so they may have been applied somewhere. Never edit an applied migration: add a new one (make migration name=<module>_<what>) that changes the schema forward."
				return 10
			fi
		done
		for base in main master; do
			if [[ -n "$(git -C "$root" ls-tree -r --name-only "$base" -- "${rel%%[*?[]*}" 2>/dev/null | grep -E '\.sql$' | head -n 1)" ]]; then
				ecc_allowed migrations || [[ -n "$ask" ]] || ask="ecc: команда меняет или удаляет $rel, а эти миграции есть в локальной ветке $base. Если их где-то применили, база разойдётся с ними — нужна новая миграция. Разрешить?"
				return 0
			fi
		done
		;;
	esac
	if ecc_is_check_config "$rel" && ! ecc_allowed "$(ecc_config_case "$rel")"; then
		[[ -n "$ask" ]] || ask="ecc: команда меняет $rel через shell, а этот файл задаёт проверки или зависимости проекта. Разрешить?"
		return 0
	fi
	case "$rel" in
	*_test.go | *.test.[jt]s | *.test.[jt]sx | *.test.m[jt]s | *.spec.[jt]s | *.spec.[jt]sx | *.spec.m[jt]s)
		ecc_allowed tests || [[ -n "$ask" ]] || ask="ecc: команда удаляет, переносит или переписывает тест $rel. Тесты меняют, только когда меняется требование. Разрешить?"
		;;
	esac
	return 0
}

# under <path> <dir>... : the path is one of the directories or inside one.
under() {
	local p=$1 d
	shift
	for d in "$@"; do
		[[ -n "$d" && ("$p" == "$d" || "$p" == "$d"/*) ]] && return 0
	done
	return 1
}

# is_transcript / is_settings <absolute path> : as ecc_is_transcript and ecc_is_settings, from the
# directories main looked up once ($TDA, $CDA).
is_transcript() {
	[[ "$1" == *.jsonl ]] && under "$1" ${TDA[@]+"${TDA[@]}"}
}
is_settings() {
	local d
	case "$1" in */.claude/settings*.json) return 0 ;; esac
	for d in ${CDA[@]+"${CDA[@]}"}; do
		[[ "$1" == "$d"/settings*.json ]] && return 0
	done
	return 1
}

# hooks_file <absolute path> : besides a settings file (its env reaches every command), a file that
# decides whether git hooks run: a git configuration file (core.hooksPath), the bash, zsh and sh
# startup files listed below (not .zlogin, /etc/zsh/zshenv or fish's config.fish: the README lists
# them), .envrc, husky's init.sh or .huskyrc, .lefthookrc. HOOKS_OFF : what in such a file skips them.
hooks_file() {
	case "$1" in
	*/.git/config | */.git/config.worktree | */.git/worktrees/*/config.worktree | */.git/modules/*/config | */.gitconfig | \
		*/git/config | /etc/gitconfig | */.bashrc | */.bash_profile | */.bash_login | */.profile | */.zshrc | */.zshenv | \
		*/.zprofile | */.envrc | /etc/environment | /etc/profile | /etc/profile.d/* | /etc/bash.bashrc | */husky/init.sh | \
		*/.huskyrc | */.huskyrc.* | */.lefthookrc) return 0 ;;
	esac
	return 1
}
HOOKS_OFF="[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]|(LEFTHOOK|HUSKY)[\"']?[[:space:]]*[:=][[:space:]]*[\"']?(0|false)|LEFTHOOK_EXCLUDE|(^|[^[:alnum:]_])SKIP[\"']?[[:space:]]*[:=]"

# raw_has <regex> : the command as given, the bodies of all here-documents included (also with its
# continuations joined, and with \uXXXX and other escapes decoded), matches the regex. The settings
# rules read it: a data here-document is what writes a file.
raw_has() {
	[[ -n "$rawx" ]] || rawx=$(
		printf '%s\n' "$raw" "${raw//$'\\\n'/}"
		printf '%b\n' "$raw"
		printf '%b\n' "${raw//$'\\\n'/}"
	)
	grep -Eq -- "$1" <<<"$rawx"
}

# applies_patch <unquoted command> : a simple command `git apply`/`git am` without --check, --stat,
# --numstat or --summary, or `patch` without --dry-run (each simple command on its own: a check
# before an apply doesn't exempt it).
applies_patch() {
	tr ';&|' '\n\n\n' <<<"$1" | awk "$AWK_START"'
		{
			i = start(1); cmd = name($i); ok = 0
			if (cmd == "git") {
				k = i + 1
				while (k <= NF && $k ~ /^-/) { if ($k == "-C" || $k == "-c") k++; k++ }
				if ($k == "apply" || $k == "am") {
					for (j = k + 1; j <= NF; j++) if ($j ~ /^--(check|stat|numstat|summary)$/) ok = 1
					if (!ok) f = 1
				}
			} else if (cmd == "patch") {
				for (j = i + 1; j <= NF; j++) if ($j == "--dry-run") ok = 1
				if (!ok) f = 1
			}
		}
		END { exit !f }'
}

# whole_diff <unquoted command> : a simple command that prints a whole patch into the session:
# git diff, git show, git stash show -p, git log or whatchanged with -p/-u/-U<n>/--patch/--unified/
# --cc, git format-patch --stdout; unless a summary option replaces the patch (--stat, --shortstat,
# --numstat, --dirstat, --name-only, --name-status, --summary, --compact-summary, --raw, --check,
# --quiet, --exit-code, -s, --no-patch, --no-index; not next to an explicit -p), a path follows --,
# git show names rev:path, stdout goes to a file, or a pipe leads into grep, rg, wc or diffstat.
whole_diff() {
	awk "$AWK_START"'
		function patch(   i, k, s, w, j, p, ep, sm, pa) {
			i = start(1); if (name($i) != "git") return 0
			k = i + 1
			while (k <= NF && $k ~ /^-/) { if ($k ~ /^(-C|-c|--git-dir|--work-tree|--namespace)$/) k++; k++ }
			s = $k
			if (s !~ /^(diff|show|stash|log|whatchanged|format-patch)$/) return 0
			if (s == "stash") { if ($(k + 1) != "show") return 0; k++ }
			p = (s == "diff" || s == "show"); ep = sm = pa = 0
			for (j = k + 1; j <= NF; j++) {
				w = $j
				if (w == "--") { if (j < NF) pa = 1; break }
				if (w ~ /^1?>/ || w ~ /^--output(=|$)/ || (s == "show" && w ~ /^[^-]*:/)) pa = 1
				else if (w ~ /^--(stat|shortstat|numstat|dirstat|name-only|name-status|summary|compact-summary|raw|check|quiet|exit-code|no-patch|no-index)(=.*)?$/ || w == "-s") sm = 1
				else if (s != "format-patch" && w ~ /^(-p|-u|-U[0-9]*|--patch|--unified(=.*)?|--cc)$/) p = ep = 1
				else if (s == "format-patch" && w == "--stdout") p = 1
			}
			return p && !pa && !(sm && !ep)
		}
		{
			line = $0
			gsub(/[0-9]*>&[0-9-]+/, "", line); gsub(/&>|>&/, ">", line)
			gsub(/\|\||&&|;/, "\n", line); gsub(/\|&?/, "\n@PIPE@ ", line); gsub(/&/, "\n", line)
			m = split(line, rec, "\n")
			for (r = 1; r <= m; r++) {
				$0 = rec[r]
				if ($1 == "@PIPE@") {
					$1 = ""; $0 = $0
					if (pend) { i = start(1); if (name($i) !~ /^(grep|egrep|fgrep|rg|wc|diffstat)$/) f = 1 }
				} else if (pend) f = 1
				pend = patch()
			}
			if (pend) f = 1
			pend = 0
		}
		END { exit !f }' <<<"$1"
}

# dep_changes <neutral command (words)> : "<directory><TAB><what>" for each simple command that may
# change the dependencies without naming go.mod or package.json; the directory is the one it names
# (go -C, pnpm -C/--dir, npm --prefix, yarn --cwd, env -C), "." when none. Go: get, mod tidy (not
# -diff), mod edit (not -json or -print), work sync, env -w with -mod=mod, and any other subcommand
# but tool with -mod=mod (a flag, a GOFLAGS assignment in front of it or exported earlier in the
# command); make with GOFLAGS=…-mod=mod (make hands it to its recipes). JS: pnpm
# add|remove|rm|uninstall|update|up|upgrade|link, npm add|uninstall|rm|remove|update|up|upgrade,
# yarn add|remove|upgrade|up, bun add|remove|rm|update, and install|i with a package (pnpm, npm,
# bun); a plain install from the lockfile is fine.
dep_changes() {
	tr ';&|' '\n\n\n' <<<"$1" | awk "$AWK_START"'
		function at(d) { if (envc != "" && d !~ /^\//) d = d == "." ? envc : envc "/" d; return d }
		function dir(j, v) { v = $j; if (v ~ /=/) { sub(/^[^=]*=/, "", v); return v } return $(j + 1) }
		{
			# a redirection is not an operand (as in write_targets)
			r = ""
			for (j = 1; j <= NF; j++) {
				if ($j !~ /^([0-9]*|&)?(<<?<?|>>?|>\||<>|[<>]&)/) { r = r " " $j; continue }
				if ($j ~ /^([0-9]*|&)?(<<?<?-?|>>?|>\||<>|[<>]&)$/) j++
			}
			$0 = r
			i = start(1); c = name($i); d = "."; f = 0; a = " "; sc = ""
			mm = gf || assigns ~ /GOFLAGS=[^ ]*-mod=mod/
			if (c == "export") { for (j = i + 1; j <= NF; j++) if ($j ~ /^GOFLAGS=.*-mod=mod/) gf = 1; next }
			if (c == "make") { for (j = i + 1; j <= NF; j++) if ($j ~ /^GOFLAGS=.*-mod=mod/) mm = 1; f = mm }
			if (c == "go") {
				for (k = i + 1; k <= NF && $k ~ /^-/; k++) if ($k == "-C" || $k ~ /^-C=/) { d = dir(k); if ($k == "-C") k++ }
				sc = $k
				for (j = k + 1; j <= NF; j++) a = a $j " "
				if (sc == "get") f = 1
				else if (sc == "mod") f = ($(k + 1) == "tidy" && a !~ / --?diff /) || ($(k + 1) == "edit" && a !~ / --?(json|print) /)
				else if (sc == "work") f = $(k + 1) == "sync"
				else if (sc == "env") f = a ~ / --?w / && a ~ /-mod=mod/
				else if (sc != "tool") f = mm || a ~ / --?mod(=| )mod /
				if (sc ~ /^(mod|work|env)$/) sc = sc " " $(k + 1)
			}
			if (c ~ /^(pnpm|npm|yarn|bun)$/) {
				val = "^(--filter|-F|--workspace|--registry|--loglevel|--omit|--include|--tag|--reporter|--store-dir|--cache|--cache-dir|--userconfig|--modules-dir|--virtual-store-dir|--lockfile-dir|--config)$"
				if (c == "npm") val = val "|^-w$"
				sc = ""; n = 0
				for (j = i + 1; j <= NF; j++) {
					if ($j ~ /^(-C|--dir|--prefix|--cwd)(=|$)/) { d = dir(j); if ($j !~ /=/) j++; continue }
					if ($j ~ val) { j++; continue }
					if ($j ~ /^-/) continue
					if (sc == "") sc = $j; else n++
				}
				if (c == "pnpm") ok = "add remove rm uninstall update up upgrade link"
				else if (c == "npm") ok = "add uninstall rm remove update up upgrade"
				else if (c == "yarn") ok = "add remove upgrade up"
				else ok = "add remove rm update"
				f = (sc != "" && index(" " ok " ", " " sc " ")) || (c != "yarn" && sc ~ /^(install|i)$/ && n > 0)
			}
			if (f) print at(d) "\t" c " " sc
		}'
}

main() {
	local cmd norm neut words plain dnorm scan cwd root pd h t c rel abs base gitcmd more k ask="" limit cdcmd=0 marker x unknown
	local kind a f b rest tg np PDIR="" pl pb re mk raw rawx="" n hp hk hm
	local -a TDA=() CDA=() PRA=() CDS=() CAND=() XA=()
	cmd=$(json_get '.tool_input.command')
	[[ -n "$cmd" ]] || return 0
	cwd=$(json_get '.cwd')
	[[ -n "$cwd" ]] || cwd=$(ecc_project_dir) || return 0
	if ecc_enabled "$cwd"; then
		cwd=$(cd -P -- "$cwd" 2>/dev/null && pwd) || return 0
		root=$(ecc_root "$cwd")
	else
		# a cwd outside a marked repository (an extra working directory, a subagent's cwd): the
		# session's project decides; relative targets are still read from the cwd
		pd=${CLAUDE_PROJECT_DIR:-}
		[[ -n "$pd" ]] && ecc_enabled "$pd" || return 0
		root=$(ecc_root "$(cd -P -- "$pd" 2>/dev/null && pwd)") || return 0
		[[ -d "$cwd" ]] && cwd=$(cd -P -- "$cwd" && pwd)
	fi
	raw=$cmd
	hm="This command has too many here-documents or substitutions on one line to check: split it."
	cmd=$(reduced "$cmd") || { emit_deny "$hm"; return 0; }
	n=$(LC_ALL=C; printf '%s' "${#cmd}") # bytes, not characters
	if ((n > 65536)); then
		emit_deny "This command is too long to check: more than 64 KiB once the bodies of data here-documents are left out. Split it, or write the content with the Write tool."
		return 0
	fi
	norm=$(normalized "$cmd")
	# What a shell runs from a string (bash -c '…', eval '…') is a command too, three levels deep.
	more=$norm
	for k in 1 2 3; do
		more=$(shell_strings "$more")
		[[ -n "$more" ]] || break
		more=$(normalized "$more") || { emit_deny "$hm"; return 0; }
		norm+=" ; $more"
	done
	norm=$(expand_dirs "$norm")
	neut=$(neutral "$norm")
	words=$(neutral "$norm" words)
	plain=$(unquoted "$norm")
	dnorm=$(printf '%b' "$norm")
	gitcmd='\bgit([[:space:]]+(-[Cc][[:space:]]*[^[:space:];&|]+|--[a-z-]+(=[^[:space:];&|]+)?))*[[:space:]]+'
	hp='[Cc][Oo][Rr][Ee]\.[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]' # git reads its keys in any case
	grep -Eq -- '(^|[;&|[:space:](`])(cd|pushd)[[:space:]]' <<<"$plain" && cdcmd=1
	# the lookups once per call, not once per target
	while IFS= read -r x; do [[ -n "$x" ]] && TDA+=("$x"); done <<<"$(ecc_transcript_dirs)"
	while IFS= read -r x; do [[ -n "$x" ]] && CDA+=("$x"); done <<<"$(ecc_config_dirs)"
	while IFS= read -r x; do [[ -n "$x" ]] && PRA+=("$x"); done <<<"$(ecc_protected_dirs)"
	marker="$root/.claude/ecc.json"

	# 1. Skipping the git hooks (pre-commit lint, commit-msg, pre-push). Quoted text doesn't count
	# (a commit message may mention --no-verify), unless the command hands a string to a shell.
	scan=$plain
	grep -Eq -- '\b(bash|sh|zsh|dash)[[:space:]]+-[a-zA-Z]*c\b|\beval\b' <<<"$plain" && scan=$neut
	if grep -Eq -- '\bgit\b[^;&|]*[[:space:]]--no-ver' <<<"$scan" ||
		grep -Eq -- "${gitcmd}commit\\b[^;&|]*[[:space:]]-[a-zA-Z]*n[a-zA-Z]*\\b" <<<"$scan" ||
		grep -Eq -- "(-c[[:space:]]*|--config-env[=[:space:]]+)$hp" <<<"$scan" ||
		grep -Eq -- "(^|[[:space:];&|])GIT_CONFIG_(KEY_[0-9]+|PARAMETERS)=[^[:space:];&|]*$hp" <<<"$neut" ||
		grep -Eq -- "${gitcmd}config\\b[^;&|]*($hp[[:space:]]+[^-[:space:];&|]|(--unset(-all)?|unset)([[:space:]]+-[^[:space:];&|]*)*[[:space:]]+$hp)" <<<"$scan" ||
		grep -Eq -- '(^|[[:space:];&|])(LEFTHOOK=(0|false)|LEFTHOOK_EXCLUDE=|HUSKY=0)' <<<"$scan" ||
		grep -Eq -- '(^|[[:space:];&|])SKIP=[^[:space:]]+[[:space:]]+([A-Z_]+=[^[:space:]]*[[:space:]]+)*git\b' <<<"$scan"; then
		emit_deny "This command skips the repository's git hooks (--no-verify, commit -n, core.hooksPath, LEFTHOOK=0, HUSKY=0 or SKIP=). The hooks are part of the project's checks: fix what they report instead, or ask the user to run the command themselves."
		return 0
	fi

	# 2. The ledger.
	if write_targets "$neut" | grep -Eq -- '(^|/)\.git/(worktrees/[^/]+/)?ecc(/|$)'; then
		emit_deny "This command writes the ecc ledger (.git/ecc/). Only ecc-verify records results there; run it instead."
		return 0
	fi

	# 2b. What switches the guards off or forges their evidence, for everyone: the marker and the
	# directories that hold it, a switch written into a settings file, the installed plugin and
	# Claude Code's plugin store and managed settings, disabling the plugin, a session transcript
	# written or named by anything but a reader.
	if plugin_off "$plain"; then
		emit_deny "This command disables or removes the ecc plugin or its marketplace. Only the user does that."
		return 0
	fi
	# the directories the command changes into (each cd from the one before; git -C and env -C for
	# their own command), and git run in the plugin's own repository or the plugin store
	base=$cwd
	while IFS=$'\t' read -r kind a f b rest; do
		case "$kind" in
		cd) if cd_dir "$a" "$base"; then base=$REPLY CDS+=("$REPLY"); else base=""; fi ;;
		C) cd_dir "$a" "$base" && CDS+=("$REPLY") ;;
		git)
			x=""
			cd_dir "$a" "$base" && x=$REPLY
			[[ -n "$x" ]] || continue
			if under "$x" ${PRA[@]+"${PRA[@]}"} && { [[ "$f" == 1 ]] || ! git_reads "$b" "$rest"; }; then
				emit_deny "This command runs git $b in $x, the installed plugin's own repository, Claude Code's plugin store or the managed settings. It holds the guards, and only the user changes it: only reading commands (status, log, diff, show…, without --output, -c, --config-env or a GIT_* or PAGER assignment) run there."
				return 0
			fi
			# git clean -x/-X also removes ignored files, such as a plugin kept inside the project
			if [[ "$b" == clean && " $rest " =~ \ -[a-zA-Z]*[xX] ]] && x=$(git -C "$x" rev-parse --show-toplevel 2>/dev/null); then
				for k in ${PRA[@]+"${PRA[@]}"}; do
					if [[ "$k" == "$x"/* ]]; then
						emit_deny "This command runs git clean -x in $x, which holds $k (the installed plugin, Claude Code's plugin store or the managed settings): it would remove it with the other ignored files. Clean without -x, or name the paths to clean."
						return 0
					fi
				done
			fi
			;;
		esac
	done <<<"$(cd_events "$neut")"
	# A leading chain of cd, pushd and mkdir (with or without -p: if it fails, && stops the rest)
	# joined with && (at the top level) leaves the rest of the command in its last directory when the
	# hook reads every directory, each cd goes to one that exists or that the chain's mkdir makes, and
	# the rest has no other cd, pushd or popd and no background &. When that directory is outside the repository, relative targets are read only
	# from there. Otherwise (a cd in a subshell or a condition, after ; or a line break, with ||, a
	# directory that may not exist) the session's directory counts too.
	pl=$words pb=$cwd mk=$'\n'
	while :; do
		re='^[[:space:]]*mkdir([[:space:]]+-p)?[[:space:]]+([^-[:space:];&|()][^;&|()]*)&&(.*)$'
		if [[ "$pl" =~ $re ]]; then
			pl=${BASH_REMATCH[3]}
			read -r -a XA <<<"${BASH_REMATCH[2]}"
			for x in "${XA[@]}"; do cd_dir "$x" "$pb" && mk+=$REPLY$'\n'; done
			continue
		fi
		re='^[[:space:]]*(cd|pushd)[[:space:]]+([^-[:space:];&|()][^[:space:];&|()]*)[[:space:]]*&&(.*)$'
		[[ "$pl" =~ $re ]] || break
		pl=${BASH_REMATCH[3]}
		cd_dir "${BASH_REMATCH[2]}" "$pb" && { [[ -d "$REPLY" ]] || [[ "$mk" == *$'\n'"$REPLY"[$'\n'/]* ]]; } || { pb=""; break; }
		pb=$REPLY PDIR=$REPLY
	done
	re='(^|[^[:alnum:]_./-])(cd|pushd|popd)([[:space:];&|)]|$)'
	[[ "$pl" =~ $re ]] && pb=""
	re='(^|[^&>|])&([^&>]|$)'
	[[ "$pl" =~ $re ]] && pb=""
	[[ -n "$pb" && "$pb" != "$root" && "$pb" != "$root"/* ]] || PDIR=""
	# Each write target is checked at every path it may be (cands): a command that would make the
	# guard check more than 2500 paths is denied, so the hook stays well within its time limit.
	tg=$({ write_targets "$neut"; write_targets "$words" content; } | LC_ALL=C sort -u)
	# a setting that skips git hooks needs its text in the command, or a \ (an escape, a continuation)
	hk=""
	grep -Eq -- "$HOOKS_OFF|[\\]" <<<"$raw" && hk=1
	np=$(awk -v c="${#CDS[@]}" 'NF { n += 1 + c; if ($0 ~ /[*?[]|[{].*[}]/) n += 200 } END { print n + 0 }' <<<"$tg")
	if ((np > 2500)); then
		emit_deny "This command is too large to check: it would make the guard check about $np paths (each write target from every directory the command changes into, up to 200 per glob or brace group), more than 2500: split it into several commands."
		return 0
	fi
	while IFS= read -r t; do
		[[ -n "$t" ]] || continue
		if ! cands "$t"; then
			if [[ "$t" == *.jsonl ]]; then
				emit_deny "This command writes $t, which the hook can't read before the shell expands it and which may be a Claude Code session transcript. Only Claude Code writes those; name the file literally if it isn't one."
				return 0
			fi
			continue
		fi
		if [[ $cdcmd == 1 && "$t" != /* && "${t##*/}" == ecc.json ]]; then
			emit_deny "This command removes, moves or overwrites .claude/ecc.json (the marker that turns the ecc checks on) or a directory that holds it. Only the user removes it."
			return 0
		fi
		if [[ $cdcmd == 1 && "$t" != /* && "$t" == *.jsonl ]]; then
			emit_deny "This command writes $t, a Claude Code session transcript (or, after a cd, maybe one). Only Claude Code writes it: guard-agent.sh reads the heavy model's limit errors from it."
			return 0
		fi
		for abs in "${CAND[@]}"; do
			# the marker, or a directory of the repository that holds it (the root and below)
			if [[ "$marker" == "$abs" ]] || [[ ("$abs" == "$root" || "$abs" == "$root"/*) && "$marker" == "$abs"/* ]]; then
				emit_deny "This command removes, moves or overwrites .claude/ecc.json (the marker that turns the ecc checks on) or a directory that holds it. Only the user removes it."
				return 0
			fi
			if under "$abs" ${PRA[@]+"${PRA[@]}"}; then
				emit_deny "This command writes $abs, which belongs to the installed plugin, to Claude Code's plugin store or to the managed settings. After installation only the user changes these: prepare the change in a copy of the plugin and hand it to the user."
				return 0
			fi
			# a directory that holds one of them, inside the project or the user's Claude Code directory
			if [[ "$abs" == "$root" || "$abs" == "$root"/* ]] || under "$abs" ${CDA[@]+"${CDA[@]}"}; then
				for x in ${PRA[@]+"${PRA[@]}"}; do
					if [[ "$x" == "$abs"/* ]]; then
						emit_deny "This command removes, moves or overwrites $abs, which holds $x (the installed plugin, Claude Code's plugin store or the managed settings). After installation only the user changes these."
						return 0
					fi
				done
			fi
			if is_transcript "$abs"; then
				emit_deny "This command writes $abs, a Claude Code session transcript. Only Claude Code writes it: guard-agent.sh reads the heavy model's limit errors from it."
				return 0
			fi
			x=""
			is_settings "$abs" && x=1
			if [[ -n "$x" ]] && { grep -Eq -- "$ECC_SWITCHES" <<<"$dnorm" || raw_has "$ECC_SWITCHES"; }; then
				emit_deny "This command puts a switch of the guards, of all hooks or of the plugin (ECC_GUARDS, ECC_LEAD_EDIT_LINES, ECC_STOP_GATE, ECC_ALLOW, disableAllHooks, enabledPlugins) into $abs. Only the user sets these, by hand."
				return 0
			fi
			if [[ -n "$hk" ]] && { [[ -n "$x" ]] || hooks_file "$abs"; } && raw_has "$HOOKS_OFF"; then
				emit_deny "This command writes a setting that skips git hooks (core.hooksPath, LEFTHOOK=0, LEFTHOOK_EXCLUDE, HUSKY=0 or SKIP) into $abs, a file that git, a hook manager or the shell reads. The hooks are part of the project's checks: only the user changes that."
				return 0
			fi
		done
	done <<<"$tg"
	while IFS=$'\t' read -r c t; do
		[[ -n "$t" ]] || continue
		case "$c" in cat | head | tail | grep | jq | wc | ls | cp) continue ;; esac
		[[ "$t" == *=* ]] && t=${t##*=}
		target_abs "$t" || continue
		is_transcript "$REPLY" || [[ $cdcmd == 1 && "$t" != /* ]] || continue
		emit_deny "This command uses $t, a Claude Code session transcript (or, after a cd, maybe one), with $c. Only cat, head, tail, grep, jq, wc, ls and cp may touch it: guard-agent.sh reads the heavy model's limit errors from it."
		return 0
	done <<<"$(jsonl_uses "$words")"

	# 2b. A whole patch printed into the session (whole_diff) — for the lead and every agent alike.
	if whole_diff "$plain"; then
		emit_deny "This command prints a whole patch (git diff, git show <commit>, git log -p, git stash show -p) into the session, where every line is sent again each turn. Read narrowly: the summary first (--stat, --name-only), then one file at a time (git diff <range> -- <file>, git show <rev> -- <file>, git show <rev>:<file>); a pipe into grep or wc and a redirect into a file are fine. If the user wants the whole patch, they run it themselves (! git diff)."
		return 0
	fi

	# 3. Databases that aren't local.
	while IFS= read -r h; do
		[[ -n "$h" ]] || continue
		is_local_host "$h" && continue
		if [[ "$h" != *.* && "$h" != *:* ]]; then
			ecc_allowed db-host || [[ -n "$ask" ]] || ask="ecc: команда обращается к базе на хосте «$h». Если это не локальный контейнер, а общая или боевая база — миграции, тесты и дампы туда не запускают. Разрешить?"
			continue
		fi
		emit_deny "This command targets the database host $h, which is not local. Migrations, tests, psql and dumps run against local databases only (and real client data stays out of the session). If the user wants this, they run it themselves (! <command>)."
		return 0
	done <<<"$(db_hosts "$neut")"

	# 4. What runs or defines a check, migrations and tests, changed through the shell, at each path a
	# target may be (cands). Only paths inside the repository count. Denies return at once; the first
	# ask waits for the denies below.
	while IFS= read -r t; do
		[[ -n "$t" ]] || continue
		cands "$t" || continue
		for abs in "${CAND[@]}"; do
			[[ "$abs" == "$root"/* ]] || continue
			check_rel "${abs#"$root"/}"
			(($? == 10)) && return 0
		done
	done <<<"$(write_targets "$neut")"

	# 4b. What changes the dependencies without naming go.mod or package.json (dep_changes): asked
	# unless it surely runs outside the repository (a directory it names, the end of a leading cd
	# chain, or the session's directory when the command has no cd). Not asked with deps in ECC_ALLOW.
	while IFS=$'\t' read -r t c; do
		[[ -n "$t" && -z "$ask" ]] || continue
		x=$PDIR
		[[ -n "$x" || $cdcmd == 1 ]] || x=$cwd
		if ! cd_dir "$t" "$x" || under "$REPLY" "$root"; then
			ask="ecc: команда «$c» может изменить зависимости проекта (go.mod/go.sum или package.json): новая зависимость или версия — решение заказчика. Разрешить?"
		fi
	done <<<"$(ecc_allowed deps || dep_changes "$words")"

	# 5. The lead writes code or tests through the shell, past its budget (guard-edit.sh).
	if ecc_is_lead && limit=$(ecc_lead_limit) && ((limit > 0)) && git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
		if applies_patch "$plain"; then
			emit_deny "The lead session doesn't apply patches to the repository (git apply, git am, patch): their lines would get past its budget of $limit lines of code and tests per commit. Check a patch with --check, --stat or --dry-run; hand the change to the implementing agent (ecc:tdd-guide for a plan step)."
			return 0
		fi
		if writes_files "$(script_bodies "$cmd"; inline_scripts "$norm")"; then
			emit_deny "The lead session doesn't write files from an interpreter script (python, node, perl, ruby), wherever they are: those lines would get past its budget of $limit lines of code and tests per commit. Read-only scripts are fine: to write outside the repository, print to stdout and redirect it to an absolute path outside the repository, or use the Write tool. Write code with Edit or Write, and hand a bigger change to the implementing agent (ecc:tdd-guide for a plan step)."
			return 0
		fi
		while IFS= read -r t; do
			[[ -n "$t" && "$t" != - ]] || continue
			unknown=""
			if ! target_abs "$t"; then
				# not known before the shell expands it: it counts as inside, unless a document by its name
				case "$t" in *.md | *.log) continue ;; esac
				unknown=1
				rel=$t
			elif [[ "$REPLY" == "$root"/* ]]; then
				rel=${REPLY#"$root"/}
			else
				# after a cd the shell resolves a relative target elsewhere: it counts as inside
				[[ $cdcmd == 1 && "$t" != /* ]] || continue
				rel=$(sed -E 's#^(\./|\.\./)+##' <<<"$t")
			fi
			if [[ -z "$unknown" ]]; then
				ecc_lead_counts "$root" "$rel"
				case $? in 0) ;; 1) continue ;; *)
					echo "git check-ignore failed on $rel" >&2
					return 1
					;;
				esac
				emit_deny "The lead session writes code and tests with Edit or Write, not through the shell ($rel here), so that its budget of $limit lines per commit counts them. Make a small change with Edit or Write; hand a bigger one to the implementing agent (ecc:tdd-guide for a plan step). A relative target is read from the session's directory, and after a cd it still counts as inside the repository, so for a file outside the repository use an absolute path or the Write tool. Only the user lifts the limit (ECC_LEAD_EDIT_LINES)."
			else
				emit_deny "The lead session writes code and tests with Edit or Write, not through the shell: this command writes $rel, which the hook can't read before the shell expands it (a variable it doesn't know, xargs, find -exec, a loop), so it counts as inside the repository and against the budget of $limit lines per commit. To write outside the repository, name the files literally with absolute paths; make a change in the repository with Edit or Write, and hand a bigger one to the implementing agent (ecc:tdd-guide for a plan step)."
			fi
			return 0
		done <<<"$(write_targets "$words" content)"
	fi

	[[ -n "$ask" ]] && emit_ask "$ask"
	return 0
}

errf=$(mktemp "${TMPDIR:-/tmp}/ecc-guard.XXXXXX" 2>/dev/null) || errf=/dev/null
out=$(main 2>"$errf")
rc=$?
if ((rc != 0)); then
	emit_system_message "ecc guard-bash.sh failed (exit $rc: $(head -n 1 "$errf" 2>/dev/null)); this command went through unchecked."
else
	[[ -n "$out" ]] && printf '%s\n' "$out"
fi
[[ "$errf" != /dev/null ]] && rm -f -- "$errf"
exit 0
