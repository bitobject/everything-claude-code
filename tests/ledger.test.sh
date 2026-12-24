#!/usr/bin/env bash
# Tests for the ledger of verified trees: the fingerprint in hooks/scripts/lib.sh, bin/ecc-verify,
# the gate in hooks/scripts/verify-gate.sh and bin/ecc-statusline (docs/plans/deterministic-guardrails.md,
# AC15–AC18, AC27). Run: bash tests/ledger.test.sh
# Throwaway repositories with a fake Makefile; no model calls, no network.
set -u
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
H="$ROOT/hooks/scripts"
TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT
pass=0 fail=0
unset CLAUDE_PROJECT_DIR ECC_STOP_GATE TEST_DATABASE_URL
export CLAUDE_PLUGIN_ROOT=$ROOT

check() { # check <name> <condition-exit-code> [details]
	if [[ "$2" == 0 ]]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "FAIL $1${3:+: $3}"; fi
}
HOOK_INPUT='{}'
# shellcheck source=../hooks/scripts/lib.sh
. "$H/lib.sh"

R="$TMP/proj"
mkdir -p "$R/.claude" "$R/backend/internal/x" "$R/docs"
printf '{"plugin": "ecc"}\n' >"$R/.claude/ecc.json"
printf 'module example.com/m\n\ngo 1.27\n' >"$R/backend/go.mod"
printf 'package x\n\nfunc F() int { return 1 }\n' >"$R/backend/internal/x/x.go"
printf 'bin/\n' >"$R/.gitignore"
# A fake gate: `make check` runs fmt and test; test fails when the file FAIL exists.
cat >"$R/Makefile" <<'EOF'
.PHONY: check fmt test
fmt:
	@echo fmt ok
test:
	@if [ -f FAIL ]; then echo "--- FAIL: TestF"; exit 1; fi; echo "ok example.com/m/internal/x"
check: fmt test
EOF
git -C "$R" init -q && git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m base
SD="$R/.git/ecc"
verify() { (cd "$R" && "$ROOT/bin/ecc-verify" "$@"); }
gate() { # gate <json> -> verify-gate output
	printf '%s' "$1" | "$H/verify-gate.sh"
}
stop() { # stop <session> <last message> [extra json fields]
	gate "{\"hook_event_name\":\"Stop\",\"session_id\":\"$1\",\"cwd\":\"$R\",\"last_assistant_message\":$(json_string "$2")${3:+,$3}}"
}
ctx() { python3 -I -c 'import json, sys; print(json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"])' "$1" 2>/dev/null; }
status() { printf '{"workspace":{"current_dir":"%s"}}' "${1:-$R}" | NO_COLOR=1 "$ROOT/bin/ecc-statusline"; }

# --- the fingerprint (AC15) ----------------------------------------------------------------------
t0=$(ecc_tree "$R")
[[ "$t0" == "$(ecc_head_tree "$R")" ]]; check "tree: a clean working copy has HEAD's tree" $?
idx=$(cksum <"$R/.git/index")
sed -i 's/return 1/return 2/' "$R/backend/internal/x/x.go"
t1=$(ecc_tree "$R")
[[ "$t1" != "$t0" ]]; check "tree: an edit made with sed -i changes it" $?
[[ "$(cksum <"$R/.git/index")" == "$idx" ]]; check "tree: the user's index is untouched" $?
printf 'package x\n' >"$R/backend/internal/x/new.go"
t2=$(ecc_tree "$R")
[[ "$t2" != "$t1" ]]; check "tree: a new untracked file changes it" $?
mkdir -p "$R/bin" && printf 'x' >"$R/bin/tool"
[[ "$(ecc_tree "$R")" == "$t2" ]]; check "tree: an ignored file doesn't" $?
printf '# notes\n' >"$R/docs/notes.md" && printf 'r\n' >"$R/README.md"
t3=$(ecc_tree "$R")
[[ -z "$(ecc_code_changes "$R" "$t2" "$t3")" ]]; check "tree: documents only are not code changes" $?
[[ "$(ecc_code_changes "$R" "$t0" "$t3")" == $'backend/internal/x/new.go\nbackend/internal/x/x.go' ]]
check "tree: code changes list the code paths" $? "$(ecc_code_changes "$R" "$t0" "$t3")"
[[ "$(ecc_code_changes "$R" 0123456789012345678901234567890123456789 "$t3")" == "(unknown changes)" ]]
check "tree: a tree git no longer has counts as changed" $?
git -C "$R" checkout -q -- . && rm -f "$R/backend/internal/x/new.go" "$R/docs/notes.md" "$R/README.md"

# --- ecc-verify (AC27) ---------------------------------------------------------------------------
out=$(verify full); rc=$?
[[ $rc == 0 ]] && grep -q 'VERIFICATION (full): PASS' <<<"$out" && grep -q 'fmt ✓  test ✓' <<<"$out"
check "verify: runs the targets of make check one by one; PASS exits 0" $? "$out"
grep -q '^verified_tree=' "$SD/state"; check "verify: a full pass marks the tree verified" $?
touch "$R/FAIL"
out=$(verify full); rc=$?
[[ $rc == 1 ]] && grep -q 'VERIFICATION (full): FAIL' <<<"$out" && grep -q -- '--- FAIL: TestF' <<<"$out"
check "verify: a failing target → FAIL, exit 1, with the failing output" $? "$out"
[[ "$(tail -n 1 "$SD/ledger.tsv" | cut -f3,4,8)" == $'full\tfail\ttest' ]]; check "verify: the ledger records mode, result and the failed check" $? "$(tail -n 1 "$SD/ledger.tsv")"
rm -f "$R/FAIL"
mkdir -p "$R/backend/internal/x/repository" && printf 'package repository\n' >"$R/backend/internal/x/repository/r.go"
out=$(verify full); rc=$?
[[ $rc == 3 ]] && grep -q 'PARTIAL: -short' <<<"$out"
check "verify: database code changed without TEST_DATABASE_URL → PARTIAL, exit 3" $? "$out"
out=$(TEST_DATABASE_URL=postgres://localhost/x verify full); rc=$?
[[ $rc == 0 ]] && grep -q 'Go tests: with PostgreSQL' <<<"$out"; check "verify: with TEST_DATABASE_URL the same change passes" $? "$out"
v=$(sed -n 's/^verified_tree=//p' "$SD/state")
out=$(verify quick); rc=$?
[[ $rc == 0 && "$(sed -n 's/^verified_tree=//p' "$SD/state")" == "$v" ]] && grep -q 'VERIFICATION (quick): PASS' <<<"$out"
check "verify: a quick pass never marks the tree verified" $? "$out"
printf 'SECRET=x\n' >"$R/.env"
out=$(verify full); rc=$?
[[ $rc == 1 ]] && grep -q 'hygiene' <<<"$out" && grep -q '\.env' <<<"$out"; check "verify: a .env in the change fails hygiene" $? "$out"
rm -f "$R/.env"
cat >>"$R/Makefile" <<'EOF'
touch:
	@echo touched > backend/internal/x/touched.go
EOF
sed -i 's/^check: fmt test$/check: fmt touch test/' "$R/Makefile"
out=$(verify full); rc=$?
[[ $rc == 3 ]] && grep -q 'tree changed during the run' <<<"$out"; check "verify: the tree changed while it ran → PARTIAL" $? "$out"
rm -f "$R/backend/internal/x/touched.go" && git -C "$R" checkout -q -- Makefile
out=$(cd "$TMP" && "$ROOT/bin/ecc-verify" 2>&1); rc=$?
[[ $rc == 2 ]]; check "verify: outside git → exit 2" $? "$out"
out=$(verify bogus 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'quick|full|pre-pr' <<<"$out"; check "verify: unknown mode → usage, exit 2" $? "$out"

# --- ecc-verify: review findings (M1, M2, m2, m4, m12) --------------------------------------------
# M1: code committed during the work is checked too; full runs every half, not only what differs from HEAD.
touch "${R:?}/FAIL" && git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m "breaks the test"
mkdir -p "$R/web" && printf '{"name":"web","scripts":{"check":"echo web-ok"}}\n' >"$R/web/package.json"
out=$(verify full); rc=$?
[[ $rc == 1 ]] && grep -q 'test ✗' <<<"$out"; check "verify: a committed break is checked although only web/ changed (M1)" $? "$out"
if (cd "$R/web" && node -e 1 >/dev/null 2>&1); then
	grep -q 'web      check ✓' <<<"$out"; check "verify: web/ runs in the same full run" $? "$out"
	printf '{"name":"web","scripts":{"check":"x",}}\n' >"$R/web/package.json"
	out=$(verify full); rc=$?
	[[ $rc == 1 ]] && grep -q "package.json can't be read" <<<"$out"; check "verify: an unreadable package.json fails, not PASS (M2)" $? "$out"
else
	# node is on PATH but can't run here (an asdf shim without a version): the web half failed to run
	grep -q 'package.json ✗' <<<"$out" && grep -q "package.json can't be read" <<<"$out"
	check "verify: web/ that can't be read (node can't run) fails, not PASS (M2)" $? "$out"
fi
rm -f -- "${R:?}/web/package.json" "${R:?}/FAIL" && rmdir -- "${R:?}/web"
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m "fixed again" >/dev/null
out=$(verify full); rc=$?
[[ $rc == 0 ]]; check "verify: back to green" $? "$out"
# m2: a later failure on the same code takes "verified" back.
sed -i 's/^\t@if \[ -f FAIL \]/\t@if [ -f FAIL ] || [ -n "$${FLAKY:-}" ]/' "$R/Makefile"
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m flaky >/dev/null
verify full >/dev/null
FLAKY=1 verify full >/dev/null
[[ -z "$(sed -n 's/^verified_tree=//p' "$SD/state")" && "$(status)" == "ecc ✗ "* ]]
check "verify: a failure on the verified code takes the verification back (m2)" $? "$(status)"
# m4: check with a recipe of its own runs as one step.
cp "$R/Makefile" "$TMP/Makefile.keep"
printf '\t@echo own-recipe-fails; exit 1\n' >>"$R/Makefile"
out=$(verify full); rc=$?
[[ $rc == 1 ]] && grep -q 'backend  check ✗' <<<"$out"; check "verify: check's own recipe runs (make check as one step) (m4)" $? "$out"
grep -q 'files –' <<<"$out"; check "verify: hygiene says it didn't run after a failure (m12)" $? "$out"
cp "$TMP/Makefile.keep" "$R/Makefile"
mkdir -p "$TMP/empty" && git -C "$TMP/empty" init -q
out=$(cd "$TMP/empty" && "$ROOT/bin/ecc-verify" 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'nothing to verify' <<<"$out"; check "verify: no Makefile, go.mod or package.json → exit 2, never PASS (M2)" $? "$out"
printf 'package x\n\nconst token = "sk_live_abcdef123456"\n' >"$R/backend/internal/x/keys.go"
out=$(verify full)
grep -q 'possible secrets' <<<"$out" && grep -q 'keys.go' <<<"$out"; check "verify: secrets in a new untracked file are reported (m12)" $? "$out"
rm -f -- "${R:?}/backend/internal/x/keys.go"
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m "makefile back" >/dev/null

# --- ecc-verify status (docs/plans/ecc-review-flow.md, AC1–AC3) -----------------------------------
# A repository of its own, so "before any full run" means it.
S="$TMP/st"
mkdir -p "$S/backend/internal/x" "$S/docs"
cp "$R/backend/go.mod" "$S/backend/go.mod" && cp "$R/.gitignore" "$S/.gitignore"
printf 'package x\n\nfunc F() int { return 1 }\n' >"$S/backend/internal/x/x.go"
sed 's/ || \[ -n "$${FLAKY:-}" \]//' "$R/Makefile" >"$S/Makefile" && printf 'ci: fmt test\n' >>"$S/Makefile"
git -C "$S" init -q && git -C "$S" add -A && git -C "$S" -c user.email=t@t -c user.name=t commit -q -m base
SSD="$S/.git/ecc"
sv() { (cd "$S" && "$ROOT/bin/ecc-verify" "$@" 2>&1); }
table() { grep -E '^(backend|web|hygiene)  |^ +Go tests: ' <<<"$1"; } # the report table of a run's output
out=$(sv status); rc=$?
# it hashes the tree into the state directory's objects, as the Stop gate does, and writes nothing else
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*"no full or pre-pr run"* && "$(ls -A "$SSD")" == objects ]]
check "status: before any full run → NOT VERIFIED, exit 1" $? "$rc $out; $(ls -A "$SSD")"
touch "$S/FAIL"; sv full >/dev/null
printf 'package x\n' >"$S/backend/internal/x/n.go"
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*"no pass since"* ]] && grep -q 'backend/internal/x/n.go' <<<"$out"
check "status: no pass yet, the code changed after a failed full run → NOT VERIFIED names the path" $? "$rc $out"
rm -f -- "$S/FAIL" "$S/backend/internal/x/n.go"
run=$(sv full)
at=$(sed -n 's/^verified_at=//p' "$SSD/state") && vlog="$SSD/logs/$at-full.log"
out=$(sv status); rc=$?
[[ $rc == 0 && "$(head -n 1 <<<"$out")" =~ ^VERIFIED\ \(full\)\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[^\ ]+\ tree\ [0-9a-f]{12}$ ]] &&
	grep -qF "$vlog" <<<"$out" && [[ -n "$(table "$run")" && "$(table "$out")" == "$(table "$run")" ]]
check "status: after a full pass → VERIFIED, the log path and the table of that run, exit 0" $? "$rc $out"
printf '# n\n' >"$S/docs/notes.md" && printf 'r\n' >"$S/README.md"
out=$(sv status); rc=$?
[[ $rc == 0 && "$(head -n 1 <<<"$out")" == "VERIFIED (full) "* ]]; check "status: documents changed → still VERIFIED" $? "$rc $out"
printf 'package x\n' >"$S/backend/internal/x/y.go"
mkdir -p "$S/backend/internal/x/z" && for i in 1 2 3 4 5 6 7 8 9; do printf 'package z\n' >"$S/backend/internal/x/z/f$i.go"; done
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "* ]] && grep -q 'backend/internal/x/y.go' <<<"$out" &&
	! grep -q 'z/f8.go' <<<"$out" && grep -q '2 more' <<<"$out"
check "status: code changed → NOT VERIFIED names the path (at most 8)" $? "$rc $out"
rm -rf -- "${S:?}/backend/internal/x/z"
sv quick >/dev/null
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*quick*PASS* ]]; check "status: the last run was quick → NOT VERIFIED (a quick pass doesn't count)" $? "$rc $out"
touch "$S/FAIL" && sv full >/dev/null
out=$(sv status); rc=$?
flog="$SSD/logs/$(sed -n 's/^last_at=//p' "$SSD/state")-full.log"
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*full*FAIL*test* && -f "$flog" ]] && grep -qF "$flog" <<<"$out" &&
	! grep -q 'removed' <<<"$out"
check "status: the last run failed → NOT VERIFIED with its summary and log" $? "$rc $out"
printf 'package x\n' >"$S/backend/internal/x/c.go" && sv quick >/dev/null
rm -f -- "$S/backend/internal/x/c.go"
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*full*FAIL*test* ]] && grep -qF "$flog" <<<"$out"
check "status: a failed full run on this tree, then a quick run on other code → NOT VERIFIED names the full failure and its log" $? "$rc $out"
sv quick >/dev/null
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*full*FAIL*test* && "$(head -n 1 <<<"$out")" != *quick* ]] && grep -qF "$flog" <<<"$out"
check "status: a quick pass after a failed full run on the same tree → NOT VERIFIED names the full failure" $? "$rc $out"
rm -f "$S/FAIL"
mkdir -p "$S/backend/internal/x/repository" && printf 'package repository\n' >"$S/backend/internal/x/repository/r.go"
sv full >/dev/null
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*full*PARTIAL*-short* ]]; check "status: the last run was partial → NOT VERIFIED with its summary" $? "$rc $out"
sv quick >/dev/null
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*full*PARTIAL*-short* ]]
check "status: a quick pass after a partial full run on the same tree → NOT VERIFIED names the partial run" $? "$rc $out"
rm -rf -- "${S:?}/backend/internal/x/repository" "${S:?}/backend/internal/x/y.go"
sv full >/dev/null
at=$(sed -n 's/^verified_at=//p' "$SSD/state") && vlog="$SSD/logs/$at-full.log"
# a log from before the report was written to it: step output only
printf '\n### backend fmt (in %s): make fmt\nfmt ok\n### exit 0\n' "$S" >"$vlog"
out=$(sv status); rc=$?
[[ $rc == 0 && -z "$(table "$out")" ]] && grep -q 'not recorded' <<<"$out"; check "status: a run from before the report was logged → says the table is not recorded" $? "$rc $out"
# runs nothing: make, node and the package managers leave a mark if called
mkdir -p "$TMP/spy" && for c in make node npm pnpm; do printf '#!/bin/sh\ntouch "%s/ran-%s"\n' "$TMP" "$c" >"$TMP/spy/$c" && chmod +x "$TMP/spy/$c"; done
snap() { cksum "$SSD/ledger.tsv" "$SSD/state" && ls -la --time-style=full-iso "$SSD/logs"; }
before=$(snap)
(cd "$S" && PATH="$TMP/spy:$PATH" "$ROOT/bin/ecc-verify" status >/dev/null 2>&1); rc=$?
printf 'package x\n' >"$S/backend/internal/x/w.go"
(cd "$S" && PATH="$TMP/spy:$PATH" "$ROOT/bin/ecc-verify" status >/dev/null 2>&1); rc+=$?
rm -f "$S/backend/internal/x/w.go"
[[ $rc == 01 && "$(snap)" == "$before" ]] && ! compgen -G "$TMP/ran-*" >/dev/null
check "status: runs nothing and leaves ledger.tsv, state and logs/ unchanged" $? "exit codes $rc; $(ls "$TMP"/ran-* 2>/dev/null)"
rm -f -- "$vlog"
out=$(sv status); rc=$?
[[ $rc == 0 && "$(head -n 1 <<<"$out")" == "VERIFIED (full) "* ]] && grep -qF "$vlog" <<<"$out" && grep -q 'removed' <<<"$out"
check "status: the log is gone → VERIFIED, says so" $? "$rc $out"
run=$(sv pre-pr)
at=$(sed -n 's/^verified_at=//p' "$SSD/state") && plog="$SSD/logs/$at-pre-pr.log"
out=$(sv status); rc=$?
[[ $rc == 0 && "$(head -n 1 <<<"$out")" == "VERIFIED (pre-pr) "* && -f "$plog" ]] && grep -qF "$plog" <<<"$out" &&
	[[ -n "$(table "$run")" && "$(table "$out")" == "$(table "$run")" ]]
check "status: a pre-pr pass → VERIFIED (pre-pr) with its log and table" $? "$rc $out"
touch "$S/FAIL"; sv pre-pr >/dev/null
plog="$SSD/logs/$(sed -n 's/^last_at=//p' "$SSD/state")-pre-pr.log"
sv quick >/dev/null
out=$(sv status); rc=$?
[[ $rc == 1 && "$(head -n 1 <<<"$out")" == "NOT VERIFIED: "*pre-pr*FAIL* ]] && grep -qF "$plog" <<<"$out"
check "status: a quick pass after a failed pre-pr run on the same tree → NOT VERIFIED names the pre-pr failure" $? "$rc $out"
rm -f "$S/FAIL"
out=$(cd "$TMP" && "$ROOT/bin/ecc-verify" status 2>&1); rc=$?
[[ $rc == 2 ]] && grep -q 'not inside a git repository' <<<"$out"; check "status: outside git → exit 2" $? "$rc $out"
out=$(sv bogus); rc=$?
[[ $rc == 2 ]] && grep -qE '^ecc-verify \[[a-z|-]*\|status\]' <<<"$out" && grep -qE '^ +status ' <<<"$out"
check "verify: unknown mode → usage names status" $? "$rc $out"

# --- ecc-verify: a rerun after a failure keeps the steps that passed --------------------------------
# A repository of its own. Every target and web script notes its call outside the tree, so a test sees
# what really ran; go, node and pnpm are shims whose versions the test sets.
P="$TMP/resume" CALLS="$TMP/calls" SHIM="$TMP/shim"
mkdir -p "$P/backend/internal/x" "$P/docs" "$SHIM"
cp "$R/backend/go.mod" "$P/backend/go.mod"
printf 'package x\n\nfunc F() int { return 1 }\n' >"$P/backend/internal/x/x.go"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "go ${FAKE_GO:-1.27.0}"\n' >"$SHIM/go"
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$1" in -v | --version) echo "v${FAKE_NODE:-24.0.0}" ;; *) echo check ;; esac\n' >"$SHIM/node"
printf '#!/bin/sh\necho web >>"%s"\n[ ! -f "%s/fail-web" ]\n' "$CALLS" "$TMP" >"$SHIM/pnpm"
chmod +x "$SHIM"/*
cat >"$P/Makefile" <<EOF
.PHONY: check ci fmt lint test vuln
fmt lint test vuln:
	@echo \$@ >>$CALLS
	@if [ -n "\$\$TOUCH" ]; then echo x >backend/internal/x/touched.go; fi
	@if [ -f $TMP/fail-\$@ ]; then echo "\$@ broke"; exit 1; fi
check: fmt lint test vuln
# without a database: -short
ci: check
EOF
git -C "$P" init -q && git -C "$P" add -A && git -C "$P" -c user.email=t@t -c user.name=t commit -q -m base
PSD="$P/.git/ecc"
pv() { : >"$CALLS" && (cd "$P" && PATH="$SHIM:$PATH" "$ROOT/bin/ecc-verify" "$@" 2>&1); }
calls() { paste -sd' ' "$CALLS"; }
fails() { # fails <step> <args...> : a run in which that step fails
	touch "$TMP/fail-$1"
	pv "${@:2}" >/dev/null
	rm -f -- "${TMP:?}/fail-$1"
}
last_log() { printf '%s/logs/%s-%s.log' "$PSD" "$(sed -n 's/^last_at=//p' "$PSD/state")" "$(sed -n 's/^last_mode=//p' "$PSD/state")"; }

fails test full
out=$(pv full); rc=$?
[[ $rc == 0 && "$(calls)" == "test vuln" ]] && grep -q 'fmt ✓ (earlier)  lint ✓ (earlier)  test ✓  vuln ✓ ' <<<"$out"
check "resume: after a failure the passed steps are kept, the failed one and the rest run" $? "$(calls); $out"
grep -qE '^kept backend lint \(passed at [0-9]{4}-[0-9-]+T[0-9:]+[^ ]*, not run again\)$' <<<"$out" && ! grep -q '^ok   backend lint' <<<"$out"
check "resume: a kept step is printed with the time it passed, not as run" $? "$out"
[[ "$(grep -cE '^### exit 0 \([0-9]+s\)$' "$(last_log)")" == 2 ]] && grep -q '^### backend lint: kept, passed at ' "$(last_log)"
check "verify: the log has each step's duration, and says which steps were kept" $? "$(cat "$(last_log)")"
out=$(cd "$P" && "$ROOT/bin/ecc-verify" status); rc=$?
[[ $rc == 0 ]] && grep -q 'lint ✓ (earlier)' <<<"$out"; check "resume: status shows which steps were kept" $? "$out"
out=$(pv full)
[[ "$(calls)" == "fmt lint test vuln" ]] && ! grep -q 'earlier' <<<"$out"; check "resume: after a PASS a rerun runs everything" $? "$(calls)"

fails vuln full; fails vuln full
[[ "$(calls)" == vuln ]]; check "resume: a step that failed runs again, also after a second failure" $? "$(calls)"
printf '# n\n' >"$P/docs/n.md"
pv full >/dev/null; [[ "$(calls)" == vuln ]]; check "resume: a change of documents only keeps the passed steps" $? "$(calls)"
fails vuln full
printf 'package x\n' >"$P/backend/internal/x/y.go"
fails fmt full; [[ "$(calls)" == fmt ]]; c=$?
rm -f -- "$P/backend/internal/x/y.go"
pv full >/dev/null; [[ $c == 0 && "$(calls)" == "fmt lint test vuln" ]]
check "resume: a code change → everything runs; the old records are dropped, also when the old code comes back" $? "$c $(calls)"

fails vuln full
TEST_DATABASE_URL='postgres://u:hunter2pw@localhost/x' fails vuln full; c=$(calls)
[[ "$c" == "fmt lint test vuln" ]] && ! grep -rq hunter2pw "$PSD"
check "resume: steps passed without TEST_DATABASE_URL don't count with it; its value is never stored" $? "$c"
pv full >/dev/null; [[ "$(calls)" == "fmt lint test vuln" ]]; check "resume: nor the other way round" $? "$(calls)"
for v in LINT_FLAGS=--fast TEST_FLAGS=-short FAKE_GO=1.27.1 FAKE_NODE=24.1.0; do
	fails vuln full
	(export "${v?}" && pv full >/dev/null); [[ "$(calls)" == "fmt lint test vuln" ]]
	check "resume: another ${v%%=*} → everything runs" $? "$(calls)"
done
fails vuln full
GOMEMLIMIT=600MiB pv full >/dev/null; [[ "$(calls)" == vuln ]]; check "resume: a retry with less memory (GOMEMLIMIT) keeps the passed steps" $? "$(calls)"

age() { # age <seconds> : make the records that much older
	awk -F'\t' -v OFS='\t' -v s="$1" '{ $1 -= s } 1' "$PSD/steps.tsv" >"$TMP/steps" && cp -- "$TMP/steps" "$PSD/steps.tsv"
}
fails vuln full; age 39600 # 11 hours
fails vuln full; [[ "$(calls)" == vuln ]]; check "resume: a step passed 11 hours ago is kept" $? "$(calls)"
age 7200 # 13 hours since it ran: being kept in between doesn't make it younger
pv full >/dev/null; [[ "$(calls)" == "fmt lint test vuln" ]]; check "resume: a step passed over 12 hours ago runs again" $? "$(calls)"

fails vuln full; fails lint full --fresh
[[ "$(calls)" == "fmt lint" ]]; check "resume: --fresh runs everything" $? "$(calls)"
pv full >/dev/null; [[ "$(calls)" == "lint test vuln" ]]; check "resume: --fresh forgets the older records; its own failure can be resumed" $? "$(calls)"
for a in 'full --bogus' 'full quick' 'status --fresh' 'quick --fresh'; do
	# shellcheck disable=SC2086
	out=$(pv $a); rc=$?
	[[ $rc == 2 && -z "$(calls)" ]] && grep -q -- '--fresh' <<<"$out"; check "verify: $a → usage, exit 2" $? "$rc $out"
done
fails vuln full; pv pre-pr >/dev/null
[[ "$(calls)" == "fmt lint test vuln" ]]; check "resume: pre-pr doesn't take the steps of full" $? "$(calls)"

TOUCH=1 fails vuln full
rm -f -- "$P/backend/internal/x/touched.go"
pv full >/dev/null; [[ "$(calls)" == "fmt lint test vuln" ]]; check "resume: a failed run during which the tree changed leaves nothing to keep" $? "$(calls)"

mkdir -p "$P/backend/internal/x/repository" && printf 'package repository\n' >"$P/backend/internal/x/repository/r.go"
fails vuln full
out=$(pv full); rc=$?
[[ $rc == 3 && "$(calls)" == vuln ]] && grep -q 'PARTIAL: -short' <<<"$out" && grep -q 'Go tests: -short.*(the earlier run)' <<<"$out"
check "resume: kept -short tests with database code changed are still PARTIAL" $? "$rc $(calls) $out"
pv full >/dev/null; [[ "$(calls)" == "fmt lint test vuln" ]]; check "resume: PARTIAL is not a failure: the next run runs everything" $? "$(calls)"
rm -rf -- "${P:?}/backend/internal/x/repository"

# Everything passed but the hygiene check: a dump over 10 MiB is outside the fingerprint, so removing it
# leaves the same tree and nothing is left to run.
printf '\t@echo own >>%s\n' "$CALLS" >"$TMP/recipe" && sed -i "/^check:/r $TMP/recipe" "$P/Makefile"
mkdir -p "$P/web" && printf '{"scripts":{"check":"x"}}\n' >"$P/web/package.json"
fails web full; [[ "$(calls)" == "fmt lint test vuln own web" ]]; c=$?
truncate -s 11M "$P/big.dump"
out=$(pv full); rc=$?
[[ $c == 0 && $rc == 1 && "$(calls)" == web ]] && grep -q 'backend  check ✓ (earlier)' <<<"$out" && grep -q 'files ✗' <<<"$out"
check "resume: make check as one step is kept when web/ failed" $? "$c $rc $(calls) $out"
rm -f -- "$P/big.dump"
out=$(pv full); rc=$?
[[ $rc == 0 && -z "$(calls)" ]] && grep -q 'backend  check ✓ (earlier)' <<<"$out" && grep -q 'web      check ✓ (earlier)' <<<"$out" &&
	grep -q 'files ✓' <<<"$out" && grep -q 'Go tests: ' <<<"$out"
check "resume: every step kept and hygiene clean → PASS, not \"nothing ran\"" $? "$rc $(calls) $out"

# A target listed twice that passed and then failed: its pass doesn't count.
rm -rf -- "${P:?}/web"
printf 'fmt:\n\t@! grep -q fmt %s && echo fmt >>%s\nlint:\n\t@echo lint >>%s\ncheck: fmt lint fmt\n' "$CALLS" "$CALLS" "$CALLS" >"$P/Makefile"
pv full >/dev/null; c=$(calls); pv full >/dev/null
[[ "$c" == "fmt lint" && "$(calls)" == fmt ]]; check "resume: a target listed twice that failed the second time runs again" $? "$c; $(calls)"

# --- the Stop gate (AC16) ------------------------------------------------------------------------
rm -rf "$R/backend/internal/x/repository" && git -C "$R" checkout -q -- . && rm -rf "$SD"
gate "{\"hook_event_name\":\"SessionStart\",\"source\":\"startup\",\"session_id\":\"s1\",\"cwd\":\"$R\"}" >/dev/null
[[ -f "$SD/sessions/s1" ]]; check "gate: SessionStart remembers the session's tree" $?
out=$(stop s1 'Done.'); [[ -z "$out" ]]; check "gate: nothing changed → may stop" $? "$out"
printf 'package x\n\nfunc G() {}\n' >"$R/backend/internal/x/g.go"
out=$(stop s1 'All done, tests pass.'); c=$(ctx "$out")
[[ "$c" == *"ecc verification gate"* && "$c" == *"backend/internal/x/g.go"* && "$c" == *"$ROOT/bin/ecc-verify"* && "$c" == *"NOT VERIFIED"* ]]
check "gate: unverified code + a success claim → continue, naming the files and the command" $? "$out"
out=$(stop s1 'Fixed login for users whose email is not verified. All tests pass, ready to merge.')
[[ -n "$out" ]]; check "gate: 'not verified' inside a sentence is not the admission" $? "$out"
out=$(stop s1 $'Готово.\n\n**НЕ ПРОВЕРЕНО:** PostgreSQL недоступен.'); [[ -z "$out" ]]; check "gate: a line starting with НЕ ПРОВЕРЕНО → may stop" $? "$out"
out=$(stop s1 'Done.'); [[ -z "$out" ]]; check "gate: that state is accepted; the next stop is quiet" $? "$out"
printf 'package x\n\nfunc H() {}\n' >"$R/backend/internal/x/h.go"
n=0
for i in 1 2 3; do [[ -n "$(stop s1 'Done.')" ]] && n=$((n + 1)); done
[[ $n == 2 ]]; check "gate: at most two reminders, then the status line shows it" $? "$n"
n="" # three stops with a new edit before each: reminded, reminded, released
for i in 1 2 3; do
	printf 'package x\n\nfunc H%s() {}\n' "$i" >"$R/backend/internal/x/h$i.go"
	if [[ -n "$(stop s1 'Fixed.')" ]]; then n+="r"; else n+="-"; fi
done
[[ "$n" == "rr-" ]]; check "gate: editing between reminders doesn't restart the count" $? "$n"
printf 'package x\n\nfunc I() {}\n' >"$R/backend/internal/x/i.go"
out=$(stop s1 'Done.' '"background_tasks":[{"type":"shell","status":"running","command":"ecc-verify full"}]'); [[ -z "$out" ]]
check "gate: a verification running in the background → may stop" $? "$out"
bg() { printf '"background_tasks":[{"type":"shell","status":"running","command":%s}]' "$(json_string "$1")"; }
for c in 'ecc-verify' '/opt/ecc/bin/ecc-verify full 2>&1 | tail -n 40' 'GOMEMLIMIT=600MiB ecc-verify quick' 'ecc-verify pre-pr' \
	'ecc-verify status && ecc-verify full'; do
	out=$(stop s1 'Done.' "$(bg "$c")"); [[ -z "$out" ]]
	check "stop gate: a background $c still is a running check" $? "$out"
done
for c in 'ecc-verify status' '/opt/ecc/bin/ecc-verify status 2>&1 | head -n 5'; do
	rm -f "$SD/sessions/s1.blocked"
	out=$(stop s1 'Done.' "$(bg "$c")"); [[ "$(ctx "$out")" == *"ecc verification gate"* ]]
	check "stop gate: a background $c is not a running check" $? "$out"
done
rm -f "$SD/sessions/s1.blocked"
verify full >/dev/null
out=$(stop s1 'Done.'); [[ -z "$out" ]]; check "gate: a full pass on this tree → may stop" $? "$out"
printf '# doc\n' >"$R/docs/after.md"
out=$(stop s1 'Done.'); [[ -z "$out" ]]; check "gate: documents changed after the pass → still verified" $? "$out"
# One name with a newline in it stays one path (D21): x.md⏎docs/evil.go is Go code, not two documents.
evil="$R/x.md"$'\n'"docs"
mkdir -p "$evil" && printf 'package docs\n' >"$evil/evil.go"
out=$(stop s1 'Done.'); c=$(ctx "$out")
[[ "$c" == *"ecc verification gate"* && "$c" == *"evil.go"* ]]
check "stop gate: a file named x.md<NL>docs/evil.go is code, not a document" $? "$out"
rm -rf -- "$evil" "$SD/sessions/s1.blocked"
printf 'package x\n\nfunc J() {}\n' >"$R/backend/internal/x/j.go"
touch "$R/FAIL" && verify full >/dev/null
out=$(stop s1 'Done.'); c=$(ctx "$out")
[[ "$c" == *"The last ecc-verify on this tree failed: test."* ]]; check "gate: says that the last run on this tree failed" $? "$out"
rm -f "$R/FAIL"
out=$(ECC_STOP_GATE=0 stop s1 'Done.'); [[ -z "$out" ]]; check "gate: ECC_STOP_GATE=0 turns it off" $? "$out"
out=$(stop s9 'Done.'); [[ -n "$out" ]]; check "gate: a session without a start record compares with HEAD" $? "$out"

# --- subagents (AC17) ----------------------------------------------------------------------------
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m more && rm -f "$R/FAIL"
sub() { # sub <event> <agent_id> <agent_type> [extra json]
	gate "{\"hook_event_name\":\"$1\",\"session_id\":\"s1\",\"agent_id\":\"$2\",\"agent_type\":\"$3\",\"cwd\":\"$R\"${4:+,$4}}"
}
sub SubagentStart a1 ecc:tdd-guide >/dev/null
out=$(sub SubagentStop a1 ecc:tdd-guide '"last_assistant_message":"Nothing to change."'); [[ -z "$out" ]]
check "subagent: changed nothing → may stop" $? "$out"
sub SubagentStart a2 ecc:tdd-guide >/dev/null
printf 'package x\n\nfunc K() {}\n' >"$R/backend/internal/x/k.go"
out=$(sub SubagentStop a2 ecc:tdd-guide '"last_assistant_message":"Implemented, all green."')
[[ "$(ctx "$out")" == *"during your run"* && "$out" == *'"SubagentStop"'* ]]; check "subagent: unverified change + success claim → keeps working" $? "$out"
out=$(sub SubagentStop a2 ecc:tdd-guide '"last_assistant_message":"Implemented.\nNOT VERIFIED: no database."'); [[ -z "$out" ]]
check "subagent: NOT VERIFIED in the report → may stop" $? "$out"
sub SubagentStart a3 ecc:go-reviewer >/dev/null
printf 'package x\n\nfunc L() {}\n' >"$R/backend/internal/x/l.go"
out=$(sub SubagentStop a3 ecc:go-reviewer '"last_assistant_message":"Review: APPROVE"'); [[ -z "$out" ]]
check "subagent: a reviewer is never gated (changes may be a parallel agent's)" $? "$out"
sub SubagentStart a4 '' >/dev/null
printf 'package x\n\nfunc Z() {}\n' >"$R/backend/internal/x/z.go"
[[ -f "$SD/agents/a4" ]]; check "subagent: a start record exists for the internal agent (so the next case means something)" $?
out=$(sub SubagentStop a4 '' '"last_assistant_message":"suggestion"'); [[ -z "$out" ]]
check "subagent: Claude Code's internal agents (empty agent_type) are skipped" $? "$out"
sub SubagentStart a5 general-purpose >/dev/null
printf 'package x\n\nfunc M() {}\n' >"$R/backend/internal/x/m.go"
hb() { sub PreToolUse a5 general-purpose "\"tool_name\":\"SubagentHandback\",\"tool_input\":{\"message\":$(json_string "$1")}"; }
out=$(hb 'Done, everything works.')
[[ "$out" == *'"permissionDecision":"deny"'* ]]; check "handback: unverified report → denied once" $? "$out"
out=$(hb 'Done, everything works.'); [[ -z "$out" ]]; check "handback: never denied twice (the report must not be lost)" $? "$out"
out=$(sub SubagentStop a5 general-purpose '"last_assistant_message":"bye"'); [[ -z "$out" ]]
check "handback: after a delivered report, SubagentStop doesn't gate again" $? "$out"

# --- the status line (AC18) ----------------------------------------------------------------------
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -q -m more2
verify full >/dev/null
[[ "$(status)" == "ecc ✓ "* ]]; check "status: ✓ after a full pass" $? "$(status)"
printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$R/backend/internal/x/x.go" | ECC_GO_VET=0 "$H/post-edit.sh" >/dev/null
[[ "$(status)" == "ecc ● не проверено" ]]; check "status: ● right after an edit of code" $? "$(status)"
touch "$R/FAIL" && verify full >/dev/null
[[ "$(status)" == "ecc ✗ test "* ]]; check "status: ✗ with the failed check" $? "$(status)"
rm -f "$R/FAIL"
[[ "$(status)" == "ecc ✗ test "* ]]; check "status: reads state only (no hashing between hooks)" $? "$(status)"
printf 'package x\n\nfunc N() {}\n' >"$R/backend/internal/x/n.go" && verify quick >/dev/null
[[ "$(status)" == "ecc ◐ quick "* ]]; check "status: ◐ after only a quick run" $? "$(status)"
mkdir -p "$TMP/other" && git -C "$TMP/other" init -q
[[ -z "$(status "$TMP/other")" ]]; check "status: nothing outside an ecc repository" $?
mine="$TMP/mine.sh" && printf '#!/usr/bin/env bash\ncat >/dev/null; printf "my line"\n' >"$mine" && chmod +x "$mine"
out=$(printf '{"cwd":"%s"}' "$R" | NO_COLOR=1 "$ROOT/bin/ecc-statusline" "$mine")
[[ "$out" == "my line  ecc ◐ quick "* ]]; check "status: appends to your own status line" $? "$out"
t0=$(date +%s%N); for i in 1 2 3 4 5; do status >/dev/null; done; ms=$((($(date +%s%N) - t0) / 5000000))
((ms < 200)); check "status: fast (${ms} ms per call)" $?

echo "--- $pass passed, $fail failed"
[[ $fail == 0 ]]
