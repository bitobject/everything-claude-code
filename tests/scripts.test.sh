#!/usr/bin/env bash
# Tests for the scripts in bin/. Run: bash tests/scripts.test.sh
# No model calls, no network: throwaway plans, git repositories and Go modules in a temporary
# directory; ecc-checkpoint's quick check runs a fake ecc-verify from a temporary copy of bin/.
set -u
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
B="$ROOT/bin"
TMP=$(cd -- "$(mktemp -d)" && pwd -P)
trap 'rm -rf -- "$TMP"' EXIT
pass=0 fail=0
unset CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT
# No user or system git config: the scripts must not depend on an identity or on settings.
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
: >"$GIT_CONFIG_GLOBAL"

check() { # check <name> <condition-exit-code> [details]
	if [[ "$2" == 0 ]]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "FAIL $1${3:+: $3}"; fi
}
run() { # run <command...> : stdout and stderr in $out, the exit code in $rc
	out=$("$@" 2>&1)
	rc=$?
}
gitc() { git -c user.name=t -c user.email=t@t "$@"; }

# --- ecc-plan ----------------------------------------------------------------------------------
P="$TMP/plans"
mkdir -p "$P"
# A plan in the template's shape. The line numbers matter: the variants below edit single lines.
cat >"$P/good.md" <<'EOF'
<!-- An HTML comment doesn't count: ## Steps
- [ ] 7. not a step -->
# Plan: assign a lead

Status: draft
Request: assign a new lead to a lawyer
Touches: leads (entity, usecase, storage), the cabinet · ADRs: none

## Goal
A lawyer can take a new lead.

## Acceptance criteria
Assigning:
- AC1. A new lead can be assigned. Test: usecase + httpapi.
- AC2. Assigning a lead that isn't new is a conflict;
  nothing changes. Test: entity + httpapi.
- AC3. The assignment is stored. Test: repository.
- AC4. The cabinet shows the lawyer. Test: web.

## Scope
- In: assigning a new lead.
- Out: reassigning (a later plan).

## Open questions
- [ ] 1. A checklist item outside Steps is not a step.

## Decisions
- D1. Only a new lead can be assigned. — the user, 2026-11-14.

## Steps
- [ ] 1. Entity + use case — Lead.Assign, AssignLead. Test: lead_test.go and the use case on
  the fake store (`go test ./internal/leads/...`).
  Covers: AC1, AC2 (rules).
- [ ] 2. Storage — UpdateLead. Test: the store contract suite on PostgreSQL. Covers: AC1–AC3.
  Note: AC4 comes last.
- [x] 3. Web — the cabinet action. Test: Vitest.
Covers: AC4.

```text
- [ ] 9. a code block is not a step
## Risks
```

## Risks
- R1. None known.
EOF
variant() { # variant <name> <sed args...> : a copy of good.md with the edits, path on stdout
	local n=$1
	shift
	sed "$@" "$P/good.md" >"$P/$n.md"
	printf '%s\n' "$P/$n.md"
}
problem() { # problem <file> <line> <text> : check fails (exit 1) and reports the text at that line
	run "$B/ecc-plan" check "$1"
	[[ $rc == 1 ]] && grep -qF -- "$1:$2: $3" <<<"$out"
}
passes() { # passes <file> : check exits 0
	run "$B/ecc-plan" check "$1"
	[[ $rc == 0 && "$out" == *"is well-formed"* ]]
}

passes "$P/good.md"; check "plan check: a plan in the template's shape passes (comments and code blocks don't count)" $? "$out"
[[ "$out" == *"Status: draft; 4 criteria; 3 steps, 1 ticked"* ]]; check "plan check: reports status and counts" $? "$out"

# The template itself, with its placeholder step 2 completed, passes; every section it has is required.
T="$ROOT/examples/docs/plans/TEMPLATE.md"
sed 's/^- \[ \] 2\. <…>$/- [ ] 2. <…> Test: <…>. Covers: AC2./' "$T" >"$P/template.md"
passes "$P/template.md"; check "plan check: TEMPLATE.md (step 2 filled in) passes" $? "$out"
run "$B/ecc-plan" check "$T"
[[ $rc == 1 && $(grep -c "^$T:" <<<"$out") == 3 && "$out" == *"step 2 has no 'Test:'"*"step 2 has no 'Covers:'"* && "$out" == *"AC2 is not covered"* ]]
check "plan check: TEMPLATE.md as is fails only on its placeholder step 2" $? "$out"
passes "$P/template.md" && [[ "$out" == *", 1 marked for a full review)"* ]] &&
	(($(sed -n '/^## Steps/,/^## Risks/p' "$T" | grep -c 'Review: full —') >= 2))
check "plan check: TEMPLATE.md describes the full-review mark and its sample step carries a well-formed one" $? "$out"
sections=$(sed -n 's/^## //p' "$T")
[[ $(wc -l <<<"$sections") == 7 ]]; check "plan check: TEMPLATE.md has the 7 sections the checker knows" $? "$sections"
while IFS= read -r s; do
	grep -vxF "## $s" "$P/good.md" >"$P/no-section.md"
	problem "$P/no-section.md" 1 "no section '## $s'"; check "plan check: requires the template's section '## $s'" $? "$out"
done <<<"$sections"
f=$(variant twice -e '20a ## Scope')
problem "$f" 21 "section '## Scope' appears twice (first at line 20)"; check "plan check: a section twice" $? "$out"

# Title and header lines.
f=$(variant notitle -e 3d)
problem "$f" 1 "no title"; check "plan check: no title" $? "$out"
f=$(variant badtitle -e '3s/.*/# Assign a lead/')
problem "$f" 3 "the title must be '# Plan: <what changes>'"; check "plan check: a title without 'Plan:'" $? "$out"
f=$(variant norequest -e 6d)
problem "$f" 1 "no 'Request:' line"; check "plan check: no Request line" $? "$out"
f=$(variant notouches -e 7d)
problem "$f" 1 "no 'Touches:' line"; check "plan check: no Touches line" $? "$out"

# The Status line and its lifecycle.
f=$(variant nostatus -e 5d)
problem "$f" 1 "no 'Status:' line"; check "plan check: no Status line" $? "$out"
f=$(variant twostatus -e '5a Status: draft')
problem "$f" 6 "a second 'Status:' line (the first is at line 5)"; check "plan check: two Status lines" $? "$out"
f=$(variant unknown -e '5s/.*/Status: wip/')
problem "$f" 5 "unknown status 'wip'"; check "plan check: an unknown status" $? "$out"
f=$(variant nodate -e '5s/.*/Status: approved/')
problem "$f" 5 "'Status: approved' needs a date: 'Status: approved YYYY-MM-DD'"; check "plan check: approved without a date" $? "$out"
f=$(variant baddate -e '5s/.*/Status: done 2026-02-30/')
problem "$f" 5 "'2026-02-30' in the Status line is not a date"; check "plan check: a date that doesn't exist" $? "$out"
f=$(variant extra -e '5s/.*/Status: approved 2026-11-14 (by the user)/')
problem "$f" 5 "unexpected text after 'Status: approved 2026-11-14'"; check "plan check: text after the date" $? "$out"
f=$(variant noreason -e '5s/.*/Status: abandoned 2026-11-14/')
problem "$f" 5 "'Status: abandoned 2026-11-14' needs the reason after the date"; check "plan check: abandoned without a reason" $? "$out"
for st in "approved 2026-11-14" "done 2024-02-29" "abandoned 2026-11-14 — superseded by another plan"; do
	f=$(variant lifecycle -e "5s/.*/Status: $st/")
	passes "$f"; check "plan check: 'Status: $st' is valid" $? "$out"
done

# Acceptance criteria.
f=$(variant noid -e '18s/.*/- The cabinet shows the lawyer. Test: web./')
problem "$f" 18 "a criterion needs an id: '- AC<n>. ...'"; check "plan check: a criterion without an id" $? "$out"
grep -qF "$f:37: step 3: 'Covers:' names AC4, which is not a criterion" <<<"$out"; check "plan check: Covers names a criterion that doesn't exist" $? "$out"
f=$(variant dupid -e '17s/AC3/AC2/')
problem "$f" 17 "AC2 is defined twice (first at line 15)"; check "plan check: a criterion id twice" $? "$out"
grep -qF "$f:34: step 2: 'Covers:' AC1–AC3 includes criteria that don't exist: AC3" <<<"$out"; check "plan check: a range over a missing criterion" $? "$out"
f=$(variant uncovered -e 37d)
problem "$f" 18 "AC4 is not covered by any step"; check "plan check: an uncovered criterion (a mention after the Covers sentence doesn't count)" $? "$out"
grep -qF "$f:36: step 3 has no 'Covers:'" <<<"$out"; check "plan check: a step without Covers" $? "$out"

# Steps.
f=$(variant nonumber -e '36s/\[x\] 3\. /[x] /')
problem "$f" 36 "a step needs a number"; check "plan check: a step without a number" $? "$out"
f=$(variant nobox -e '36s/- \[x\] 3\./- 3./')
problem "$f" 36 "a step needs a checkbox and a number"; check "plan check: a step without a checkbox" $? "$out"
f=$(variant dupstep -e '36s/3\./2./')
problem "$f" 36 "step 2 appears twice (first at line 34)"; check "plan check: a step number twice" $? "$out"
f=$(variant notest -e '36s/ Test: Vitest\.//')
problem "$f" 36 "step 3 has no 'Test:'"; check "plan check: a step without Test" $? "$out"
f=$(variant nocovers -e '37s/.*/Covers: everything./')
problem "$f" 37 "step 3: 'Covers:' names no criterion (AC<n>)"; check "plan check: Covers without a criterion" $? "$out"
f=$(variant toofar -e '34s/AC1–AC3/AC1–AC6/')
problem "$f" 34 "step 2: 'Covers:' AC1–AC6 includes criteria that don't exist: AC5–AC6"; check "plan check: a range past the last criterion" $? "$out"
f=$(variant backwards -e '34s/AC1–AC3/AC3–AC1/')
problem "$f" 34 "step 2: the range AC3–AC1 runs backwards"; check "plan check: a backwards range" $? "$out"

# Ranges and sentences: AC3 is covered only through step 2's range, AC2 (in the last variant) only
# after a parenthesis with a period in it.
for r in "AC1-AC3" "AC1 – AC3" "AC1 - AC3"; do
	f=$(variant range -e "34s/AC1–AC3/$r/")
	passes "$f"; check "plan check: the range '$r' covers AC2 and AC3" $? "$out"
done
f=$(variant paren -e '33s/.*/  Covers: AC1 (i.e. the rules), AC2./' -e '34s/AC1–AC3/AC1, AC3/')
passes "$f"; check "plan check: a period inside parentheses doesn't end Covers" $? "$out"

# Full-review marks: an optional line "Review: full — <reason>" in a step (here inserted as line 36,
# in step 2); a plan without one stays well-formed (good.md above).
for sep in "—" "–" "-"; do
	f=$(variant mark -e "35s/\$/\\n  Review: full $sep login and sessions/")
	passes "$f" && [[ "$out" == *"3 steps, 1 ticked, 1 marked for a full review)"* ]]
	check "plan check: a full-review mark with a reason is well-formed ('full $sep <reason>')" $? "$out"
done
for v in "full" "full —"; do
	f=$(variant nomarkreason -e "35s/\$/\\n  Review: $v/")
	problem "$f" 36 "step 2: 'Review: full' needs a reason: 'Review: full — <reason>'"
	check "plan check: a full-review mark without a reason ('Review: $v') is a problem" $? "$out"
done
for v in "light" "normal — a small step" "Full — login" ""; do
	f=$(variant othermark -e "35s/\$/\\n  Review: $v/")
	problem "$f" 36 "step 2: unknown review mark '$v': the only one is 'Review: full — <reason>'"
	check "plan check: another review mode ('Review: $v') is a problem" $? "$out"
done
own="step 2: 'Review:' must start a line of its own under the step: 'Review: full — <reason>'"
for c in "inline after Covers|34s/AC1–AC3\\./AC1–AC3. Review: full — login and sessions./" \
	"a nested bullet|35s/\$/\\n  - Review: full — login and sessions/" \
	"in bold|35s/\$/\\n  **Review:** full — login and sessions/"; do
	f=$(variant notownline -e "${c#*|}")
	problem "$f" 34 "$own" && [[ "$out" != *"marked for a full review"* ]]
	check "plan check: a Review mark that doesn't start its own line (${c%%|*}) is a problem" $? "$out"
done
f=$(variant outside -e '35s/$/\n\nReview: full — login and sessions/')
problem "$f" 37 "a 'Review:' line outside a step"; check "plan check: a Review line outside a step is a problem" $? "$out"
f=$(variant backticked -e '35s/$/\n  Note: a risky step gets `Review: full — <reason>`, this one does not./')
passes "$f" && [[ "$out" == *"3 steps, 1 ticked)"* ]]
check "plan check: a backticked mention of the mark in a step's prose is neither a mark nor a problem" $? "$out"
f=$(variant tworeview -e '35s/$/\n  Review: full — login and sessions\n  Review: light/')
problem "$f" 37 "step 2: a second 'Review:' line (the first is at line 36)"; check "plan check: a second Review line in a step is a problem" $? "$out"
f=$(variant reasonac -e '37s/.*/Covers: AC1\n  Review: full — public API: the cabinet of AC4, AC9 later/')
problem "$f" 18 "AC4 is not covered by any step" && [[ "$out" != *AC9* ]]
check "plan check: a criterion named only in a Review reason is not covered (nor checked)" $? "$out"

# Usage and missing files.
run "$B/ecc-plan" check "$P/missing.md"
[[ $rc == 1 && "$out" == *"no such file"* ]]; check "plan check: a missing file exits 1" $? "$out"
for args in "" "frob" "check" "check a b" "approve" "tick $P/good.md" "tick $P/good.md x" "tick $P/good.md 1 2"; do
	# shellcheck disable=SC2086 # split on purpose
	run "$B/ecc-plan" $args
	[[ $rc == 2 && "$out" == *"usage: ecc-plan"* ]]; check "plan: usage for '$args' (exit 2)" $? "$out"
done
run "$B/ecc-plan" --help
[[ $rc == 0 && "$out" == "usage: ecc-plan"* ]]; check "plan: --help" $? "$out"
for args in "review" "review $P/good.md" "review $P/good.md x" "review $P/good.md 1 2"; do
	# shellcheck disable=SC2086 # split on purpose
	run "$B/ecc-plan" $args
	[[ $rc == 2 && "$out" == *"usage: ecc-plan"*"ecc-plan review <plan.md> <step-number>"* && "$out" != *"unknown command"* ]]
	check "plan: usage for review ('$args', exit 2)" $? "$out"
done

# approve: only a draft, only the Status line, mode and line endings kept.
cp "$P/good.md" "$P/a.md" && chmod 640 "$P/a.md"
run "$B/ecc-plan" approve "$P/a.md"
[[ $rc == 0 && "$(sed -n 5p "$P/a.md")" == "Status: approved $(date +%F)" ]]; check "plan approve: draft -> approved <today>" $? "$out"
diff <(sed 5d "$P/good.md") <(sed 5d "$P/a.md") >/dev/null; check "plan approve: changes only the Status line" $?
[[ $(stat -c %a "$P/a.md") == 640 ]]; check "plan approve: keeps the file mode" $? "$(stat -c %a "$P/a.md")"
cp "$P/a.md" "$P/a.before"
run "$B/ecc-plan" approve "$P/a.md"
[[ $rc == 1 && "$out" == *"only a draft can be approved"* ]] && cmp -s "$P/a.md" "$P/a.before"
check "plan approve: refuses an approved plan and leaves it alone" $? "$out"
for st in "done 2026-11-14" "abandoned 2026-11-14 — not needed" "wip"; do
	f=$(variant refuse -e "5s/.*/Status: $st/")
	run "$B/ecc-plan" approve "$f"
	[[ $rc == 1 && "$(sed -n 5p "$f")" == "Status: $st" ]]; check "plan approve: refuses 'Status: $st'" $? "$out"
done
run "$B/ecc-plan" approve "$P/nostatus.md"
[[ $rc == 1 && "$out" == *"no 'Status:' line"* ]]; check "plan approve: refuses a plan without a Status line" $? "$out"
sed 's/$/\r/' "$P/good.md" >"$P/crlf.md"
run "$B/ecc-plan" approve "$P/crlf.md"
[[ $rc == 0 && "$(sed -n 5p "$P/crlf.md")" == "Status: approved $(date +%F)"$'\r' ]]; check "plan approve: keeps CRLF line endings" $? "$out"

# tick: exactly one step, only under ## Steps.
cp "$P/good.md" "$P/t.md"
run "$B/ecc-plan" tick "$P/t.md" 2
[[ $rc == 0 && "$(sed -n 34p "$P/t.md")" == "- [x] 2. Storage"* ]]; check "plan tick: ticks step 2" $? "$out"
diff <(sed 34d "$P/good.md") <(sed 34d "$P/t.md") >/dev/null; check "plan tick: changes only that line" $?
run "$B/ecc-plan" tick "$P/t.md" 2
[[ $rc == 1 && "$out" == *"step 2 in $P/t.md is already ticked (line 34)"* ]]; check "plan tick: refuses a ticked step" $? "$out"
run "$B/ecc-plan" tick "$P/t.md" 3
[[ $rc == 1 && "$out" == *"already ticked (line 36)"* ]]; check "plan tick: refuses a step that was ticked by hand" $? "$out"
run "$B/ecc-plan" tick "$P/t.md" 1
[[ $rc == 0 && "$(sed -n 31p "$P/t.md")" == "- [x] 1. "* && "$(sed -n 25p "$P/t.md")" == "- [ ] 1. "* ]]
check "plan tick: a numbered checkbox outside ## Steps is not the step" $? "$out"
for n in 7 9; do
	run "$B/ecc-plan" tick "$P/t.md" "$n"
	[[ $rc == 1 && "$out" == *"has no step $n under '## Steps' (steps: 1, 2, 3)"* ]]; check "plan tick: refuses step $n (in a comment or a code block)" $? "$out"
done
run "$B/ecc-plan" tick "$P/dupstep.md" 2
[[ $rc == 1 && "$out" == *"step 2 appears more than once"* ]]; check "plan tick: refuses a step number that appears twice" $? "$out"

# review: full for a marked step or the last step of the plan (every other step ticked), else normal.
f=$(variant marked -e '35s/$/\n  Review: full — money: the balance changes/')
run "$B/ecc-plan" review "$f" 2
[[ $rc == 0 && "$out" == $'full\tmarked: money: the balance changes' ]]; check "plan review: a marked step → full, marked, with the reason" $? "$out"
run "$B/ecc-plan" review "$P/good.md" 1
[[ $rc == 0 && "$out" == normal ]]; check "plan review: an unmarked step with another step unticked → normal" $? "$out"
f=$(variant last -e '31s/\[ \]/[x]/')
run "$B/ecc-plan" review "$f" 2
[[ $rc == 0 && "$out" == $'full\tlast step of the plan' ]]; check "plan review: the last step when every other step is ticked → full" $? "$out"
f=$(variant allticked -e '31s/\[ \]/[x]/' -e '34s/\[ \]/[x]/')
run "$B/ecc-plan" review "$f" 3
[[ $rc == 0 && "$out" == $'full\tlast step of the plan' ]]; check "plan review: the last step counts when it is ticked itself" $? "$out"
f=$(variant lastmarked -e '31s/\[ \]/[x]/' -e '35s/$/\n  Review: full — money: the balance changes/')
run "$B/ecc-plan" review "$f" 2
[[ $rc == 0 && "$out" == $'full\tlast step of the plan; marked: money: the balance changes' ]]
check "plan review: a marked last step → full, last step of the plan, with the reason" $? "$out"
run "$B/ecc-plan" review "$P/good.md" 9
[[ $rc == 1 && "$out" == *"has no step 9 under '## Steps' (steps: 1, 2, 3)"* ]]; check "plan review: a missing step → exit 1 with the steps" $? "$out"
run "$B/ecc-plan" review "$P/dupstep.md" 2
[[ $rc == 1 && "$out" == *"step 2 appears more than once"* ]]; check "plan review: refuses a step number that appears twice" $? "$out"
f=$(variant badmark -e '35s/$/\n  Review: light/')
run "$B/ecc-plan" review "$f" 2
[[ $rc == 1 && "$out" == *"step 2 in $f has a malformed 'Review:' line (line 36)"* ]]; check "plan review: a malformed mark → exit 1, not normal" $? "$out"
f=$(variant inlinemark -e '34s/AC1–AC3\./AC1–AC3. Review: full — login and sessions./')
run "$B/ecc-plan" review "$f" 2
[[ $rc == 1 && "$out" == *"step 2 in $f has a malformed 'Review:' line (line 34)"* ]]
check "plan review: a mark that doesn't start its own line → exit 1, not normal" $? "$out"

# --- ecc-review-route --------------------------------------------------------------------------
R="$B/ecc-review-route"
mkdir -p "$TMP/route-nogit" # outside git: --paths there uses the default rules only, whatever the caller's directory
route() { # route <path>... : ecc-review-route --paths with the paths on stdin, outside git; output in $out, exit code in $rc
	out=$(cd "$TMP/route-nogit" && printf '%s\n' "$@" | "$R" --paths 2>&1)
	rc=$?
}
proute() { # proute <plan> <step> <path>... : route with --plan <plan> --step <step>
	local plan=$1 step=$2
	shift 2
	out=$(cd "$TMP/route-nogit" && printf '%s\n' "$@" | "$R" --paths --plan "$plan" --step "$step" 2>&1)
	rc=$?
}
no_route() { # no_route : no line of $out names a reviewer (a line with a TAB)
	[[ "$out" != *$'\t'* ]]
}
alone() { # alone <path> <reviewer>=<rule>... : the route of the path alone is exactly these lines; else noted in $bad
	local p=$1 want r
	shift
	want=$(for r in "$@"; do printf '%s\t%s: %s\n' "${r%%=*}" "${r#*=}" "$p"; done)
	route "$p"
	[[ $rc == 0 && "$out" == "$want" ]] || bad+=$'\n'"$p: exit $rc, got: ${out//$'\n'/ | }"
}
# Documents name no reviewer, also where a specialist's rule would match, and a module's CLAUDE.md
# counts as a boundary only at the module's top.
route docs/plans/x.md README.md backend/internal/leads/entity/notes.md .claude/rules/a.md web/build.log docs/architecture/glossary.md \
	docs/architecture/c4.puml .claude/settings.json backend/internal/leads/entity/CLAUDE.md backend/CLAUDE.md backend/migrations/README.md
[[ $rc == 0 && "$out" == "# documents only: no reviewers; run the documents check" ]]; check "route: documents only → no reviewers, a note" $? "$out"
route
[[ $rc == 0 && "$out" == "# no changed paths" ]]; check "route: no paths → no reviewers, a note" $? "$out"
bad=""
alone backend/internal/leads/entity/lead.go "go-reviewer=backend code"
alone backend/cmd/api/wire.go "go-reviewer=backend code"
alone backend/internal/platform/x/contract/a.go "go-reviewer=backend code" # not a module's contract: one level deeper
[[ -z "$bad" ]]; check "route: backend → go-reviewer only" $? "$bad"
bad=""
alone web/src/components/button.tsx "typescript-reviewer=web code"
alone "web/src/app/(cabinet)/account/page.tsx" "typescript-reviewer=web code"
alone web/tools/tools.lock "typescript-reviewer=web code" # the tool pins are tools/tools.lock at the root only
[[ -z "$bad" ]]; check "route: web → typescript-reviewer only" $? "$bad"
bad=""
alone api/openapi.yaml "code-reviewer=the contract"
[[ -z "$bad" ]]; check "route: openapi.yaml → code-reviewer" $? "$bad"
bad=""
alone backend/internal/leads/contract/events.go "code-reviewer=module boundary" "go-reviewer=backend code"
alone backend/.go-arch-lint.yml "code-reviewer=module boundary" "go-reviewer=backend code"
alone docs/architecture/context-map.md "code-reviewer=module boundary"
alone backend/internal/leads/CLAUDE.md "code-reviewer=module boundary"
[[ -z "$bad" ]]; check "route: a module's contract, .go-arch-lint.yml, context-map.md or a module's CLAUDE.md → code-reviewer" $? "$bad"
route web/src/components/button.tsx backend/internal/leads/entity/lead.go
[[ $rc == 0 && "$out" == $'code-reviewer\tboth halves: backend/internal/leads/entity/lead.go, web/src/components/button.tsx\ngo-reviewer\tbackend code: backend/internal/leads/entity/lead.go\ntypescript-reviewer\tweb code: web/src/components/button.tsx' ]]
check "route: both halves → code-reviewer and both language reviewers" $? "$out"
bad=""
alone backend/migrations/20261209120000_leads_city.sql "go-reviewer=backend code" "database-reviewer=migration"
alone backend/internal/leads/repository/postgres/queries/leads.sql "go-reviewer=backend code" "database-reviewer=SQL"
alone backend/sqlc.yaml "go-reviewer=backend code" "database-reviewer=sqlc config"
alone backend/internal/leads/repository/postgres/store.go "go-reviewer=backend code" "database-reviewer=repository"
alone backend/internal/leads/delivery/worker/worker.go "go-reviewer=backend code" "database-reviewer=worker"
for d in postgres jobs events; do
	alone "backend/internal/platform/$d/x.go" "go-reviewer=backend code" "database-reviewer=database platform"
done
alone backend/cmd/worker/main.go "go-reviewer=backend code" "database-reviewer=River command"
alone backend/cmd/rivermigrations/main.go "go-reviewer=backend code" "database-reviewer=River command"
[[ -z "$bad" ]]; check "route: a migration, a query, a repository, a worker → database-reviewer" $? "$bad"
bad=""
for f in backend/go.mod backend/go.sum; do alone "$f" "go-reviewer=backend code" "security-reviewer=dependencies"; done
for f in web/package.json web/pnpm-lock.yaml; do alone "$f" "typescript-reviewer=web code" "security-reviewer=dependencies"; done
alone tools/tools.lock "code-reviewer=code outside backend/ and web/" "security-reviewer=dependencies"
alone backend/internal/platform/config/secret.go "go-reviewer=backend code" "security-reviewer=secrets and config"
alone .env.example "code-reviewer=code outside backend/ and web/" "security-reviewer=secrets and config"
alone web/src/lib/env.ts "typescript-reviewer=web code" "security-reviewer=secrets and config"
alone backend/internal/platform/httpserver/middleware.go "go-reviewer=backend code" "security-reviewer=HTTP edge and sessions"
for f in web/src/proxy.ts web/src/lib/api/server.ts web/next.config.ts; do
	alone "$f" "typescript-reviewer=web code" "security-reviewer=HTTP edge and sessions"
done
alone backend/internal/leads/gateway/captcha/client.go "go-reviewer=backend code" "security-reviewer=external call"
alone web/src/features/leads/actions.ts "typescript-reviewer=web code" "security-reviewer=Server Action"
[[ -z "$bad" ]]; check "route: go.mod, platform/config, httpserver, a gateway, proxy.ts, actions.ts → security-reviewer" $? "$bad"
bad=""
alone "web/src/app/(public)/[city]/page.tsx" "typescript-reviewer=web code" "seo-specialist=public page"
alone web/src/app/sitemap.ts "typescript-reviewer=web code" "seo-specialist=robots or sitemap"
alone web/src/app/robots.ts "typescript-reviewer=web code" "seo-specialist=robots or sitemap"
alone web/src/lib/routes.ts "typescript-reviewer=web code" "seo-specialist=public routes"
alone web/src/lib/seo/jsonld.ts "typescript-reviewer=web code" "seo-specialist=SEO helpers"
[[ -z "$bad" ]]; check "route: a public page, sitemap.ts → seo-specialist" $? "$bad"
bad=""
for f in Makefile scripts/check-tools.sh tools/install-tools.sh api/vacuum.yaml .github/workflows/ci.yml; do
	alone "$f" "code-reviewer=code outside backend/ and web/"
done
[[ -z "$bad" ]]; check "route: the root Makefile, scripts/, tools/, a CI workflow → code-reviewer" $? "$bad"
route web/src/app/sitemap.ts backend/internal/leads/gateway/captcha/client.go docs/plans/x.md backend/migrations/1.sql \
	web/src/proxy.ts backend/internal/leads/entity/lead.go Makefile api/openapi.yaml
want=$'code-reviewer\tboth halves: backend/internal/leads/gateway/captcha/client.go, web/src/app/sitemap.ts
go-reviewer\tbackend code: backend/internal/leads/gateway/captcha/client.go
typescript-reviewer\tweb code: web/src/app/sitemap.ts
database-reviewer\tmigration: backend/migrations/1.sql
security-reviewer\texternal call: backend/internal/leads/gateway/captcha/client.go
seo-specialist\trobots or sitemap: web/src/app/sitemap.ts'
[[ $rc == 0 && "$out" == "$want" ]]; check "route: each reviewer once, in the fixed order, with the rule and the first path" $? "$out"
route backend/internal/platform/config/secret.go
want=$out
route ./backend/internal/platform/config/secret.go
[[ $rc == 0 && "$out" == "$want" ]]; check "route: --paths accepts ./-prefixed paths" $? "$out"

# --plan and --step: ecc-plan review decides; full adds the team of each changed half, seo-specialist
# stays by paths, documents stay without reviewers; no answer from the plan means no route at all.
lead=backend/internal/leads/entity/lead.go button=web/src/components/button.tsx
proute "$P/marked.md" 2 "$lead"
want=$'# review: full — marked: money: the balance changes
code-reviewer\tfull review: '"$lead"$'
go-reviewer\tbackend code: '"$lead"$'
database-reviewer\tfull review: '"$lead"$'
security-reviewer\tfull review: '"$lead"
[[ $rc == 0 && "$out" == "$want" ]]; check "route: a marked step → the full backend team and the note with the reason" $? "$out"
proute "$P/last.md" 2 "$button" "$lead" backend/migrations/1.sql
want=$'# review: full — last step of the plan
code-reviewer\tboth halves: '"$lead, $button"$'
go-reviewer\tbackend code: '"$lead"$'
typescript-reviewer\tweb code: '"$button"$'
database-reviewer\tmigration: backend/migrations/1.sql
security-reviewer\tfull review: '"$lead"
[[ $rc == 0 && "$out" == "$want" ]]; check "route: the last step → the full team (both halves: the union, rules' reasons first)" $? "$out"
proute "$P/lastmarked.md" 2 "$lead"
want=$'# review: full — last step of the plan; marked: money: the balance changes
code-reviewer\tfull review: '"$lead"$'
go-reviewer\tbackend code: '"$lead"$'
database-reviewer\tfull review: '"$lead"$'
security-reviewer\tfull review: '"$lead"
[[ $rc == 0 && "$out" == "$want" ]]; check "route: a marked last step → the full team, the note names the last step and the reason" $? "$out"
proute "$P/marked.md" 2 "$button" web/src/app/sitemap.ts
want=$'# review: full — marked: money: the balance changes
code-reviewer\tfull review: '"$button"$'
typescript-reviewer\tweb code: '"$button"$'
security-reviewer\tfull review: '"$button"$'
seo-specialist\trobots or sitemap: web/src/app/sitemap.ts'
[[ $rc == 0 && "$out" == "$want" ]]; check "route: full on a web change → code, typescript, security (seo-specialist by paths)" $? "$out"
proute "$P/marked.md" 2 docs/plans/x.md README.md backend/internal/leads/entity/notes.md
want=$'# review: full — marked: money: the balance changes\n# documents only: no reviewers; run the documents check'
[[ $rc == 0 && "$out" == "$want" ]]; check "route: full on documents only → no reviewers" $? "$out"
bad=""
for paths in "$lead" "$button" "$lead $button web/src/proxy.ts backend/migrations/1.sql" "docs/plans/x.md"; do
	# shellcheck disable=SC2086 # the paths split on purpose
	route $paths
	want=$out
	# shellcheck disable=SC2086
	proute "$P/good.md" 1 $paths
	[[ $rc == 0 && "$out" == "$want" ]] || bad+=$'\n'"$paths: exit $rc, got: ${out//$'\n'/ | }; without the plan: ${want//$'\n'/ | }"
done
[[ -z "$bad" ]]; check "route: an ordinary step with a plan → as without it" $? "$bad"
bad=""
proute "$P/nosuch.md" 2 "$lead"
[[ $rc == 1 && "$out" == *"no such file: $P/nosuch.md"* ]] && no_route || bad+=$'\n'"no plan: exit $rc: $out"
proute "$P/good.md" 9 "$lead"
[[ $rc == 1 && "$out" == *"has no step 9"* ]] && no_route || bad+=$'\n'"no step: exit $rc: $out"
[[ -z "$bad" ]]; check "route: a missing plan or step → exit 1, no fallback" $? "$bad"
proute "$P/badmark.md" 2 "$lead"
[[ $rc == 1 && "$out" == *"malformed 'Review:' line"* ]] && no_route; check "route: a malformed mark → exit 1, no ordinary team" $? "$out"
proute "$P/marked.md" 2 Makefile scripts/x.sh
want=$'# review: full — marked: money: the balance changes\ncode-reviewer\tcode outside backend/ and web/: Makefile'
[[ $rc == 0 && "$out" == "$want" ]]; check "route: full on code outside both halves → the note, code-reviewer only" $? "$out"
# An answer ecc-plan review never gives (through a copy of the plugin with a fake ecc-plan) is no route either.
fakeroute="$TMP/routeplugin"
mkdir -p "$fakeroute/bin" "$fakeroute/hooks/scripts"
cp "$R" "$fakeroute/bin/" && cp "$ROOT/hooks/scripts/lib.sh" "$fakeroute/hooks/scripts/"
printf '#!/usr/bin/env bash\nprintf "%%s" "$FAKE_REVIEW"\n' >"$fakeroute/bin/ecc-plan"
chmod +x "$fakeroute/bin/ecc-plan"
bad=""
for a in full $'full\t' $'partial\tx' '' 'normal full'; do
	out=$(cd "$TMP/route-nogit" && printf '%s\n' "$lead" | FAKE_REVIEW=$a "$fakeroute/bin/ecc-review-route" --paths --plan x.md --step 2 2>"$TMP/route.err")
	rc=$?
	err=$(<"$TMP/route.err")
	[[ $rc == 1 && -z "$out" && "$err" == *"unexpected answer from ecc-plan review"* ]] || bad+=$'\n'"'$a': exit $rc: $out | $err"
done
[[ -z "$bad" ]]; check "route: an unknown answer from ecc-plan → exit 1, no ordinary team" $? "$bad"

# git: a range, and the uncommitted changes with new files (staged or not; ignored ones don't count), from
# a subdirectory, answer as --paths does for the same paths.
g="$TMP/routerepo"
mkdir -p "$g/backend/internal/leads/entity" "$g/web/src" "$g/scripts"
printf 'package entity\n' >"$g/backend/internal/leads/entity/lead.go"
printf 'export {}\n' >"$g/web/src/page.tsx"
printf '*.tmp\n' >"$g/.gitignore"
printf '# r\n' >"$g/README.md"
gitc -C "$g" init -q && gitc -C "$g" add -A && gitc -C "$g" commit -qm one
printf 'package entity // two\n' >"$g/backend/internal/leads/entity/lead.go"
mkdir -p "$g/backend/migrations"
printf 'select 1;\n' >"$g/backend/migrations/1.sql"
printf '# r2\n' >"$g/README.md"
gitc -C "$g" add -A && gitc -C "$g" commit -qm two
route README.md backend/internal/leads/entity/lead.go backend/migrations/1.sql
want=$'go-reviewer\tbackend code: backend/internal/leads/entity/lead.go\ndatabase-reviewer\tmigration: backend/migrations/1.sql'
gout=$(cd "$g/web" && "$R" HEAD~1..HEAD 2>&1)
grc=$?
[[ $grc == 0 && "$gout" == "$want" && "$out" == "$want" ]]; check "route: a git range answers as --paths does" $? "$gout"
proute "$P/marked.md" 2 README.md backend/internal/leads/entity/lead.go backend/migrations/1.sql
gout=$(cd "$g/web" && "$R" HEAD~1..HEAD --plan "$P/marked.md" --step 2 2>&1)
grc=$?
[[ $grc == 0 && "$gout" == "$out" && "$out" == "# review: full"* ]]; check "route: --plan with a git range answers as with --paths" $? "range: $gout | paths: $out"
printf 'export const x = 1\n' >"$g/web/src/page.tsx"
mkdir -p "$g/backend/internal/leads/repository/postgres" "$g/backend/internal/leads/gateway/sms"
printf 'package postgres\n' >"$g/backend/internal/leads/repository/postgres/store.go"
gitc -C "$g" add backend/internal/leads/repository/postgres/store.go
printf 'package sms\n' >"$g/backend/internal/leads/gateway/sms/client.go"
printf 'x\n' >"$g/scripts/x.tmp"
gout=$(cd "$g/web" && "$R" 2>&1)
grc=$?
route backend/internal/leads/gateway/sms/client.go backend/internal/leads/repository/postgres/store.go web/src/page.tsx
want=$'code-reviewer\tboth halves: backend/internal/leads/gateway/sms/client.go, web/src/page.tsx
go-reviewer\tbackend code: backend/internal/leads/gateway/sms/client.go
typescript-reviewer\tweb code: web/src/page.tsx
database-reviewer\trepository: backend/internal/leads/repository/postgres/store.go
security-reviewer\texternal call: backend/internal/leads/gateway/sms/client.go'
[[ $grc == 0 && "$gout" == "$want" && "$out" == "$want" ]]; check "route: uncommitted changes with a new file answer as --paths does" $? "$gout"
gout=$(cd "$g/web" && "$R" HEAD 2>&1)
grc=$?
[[ $grc == 0 && "$gout" == "$want" ]]; check "route: one commit as the range counts new files, as no argument does" $? "$gout"

# A move names the old path too (its rules still apply), uncommitted and in a range; a clean tree
# and an empty range have no paths.
m="$TMP/routemove"
mkdir -p "$m/backend/internal/leads/repository/postgres"
printf 'package postgres\n' >"$m/backend/internal/leads/repository/postgres/store.go"
gitc -C "$m" init -q && gitc -C "$m" add -A && gitc -C "$m" commit -qm one
mkdir -p "$m/backend/internal/leads/store"
gitc -C "$m" mv backend/internal/leads/repository/postgres/store.go backend/internal/leads/store/store.go
route backend/internal/leads/repository/postgres/store.go backend/internal/leads/store/store.go
gout=$(cd "$m" && "$R" 2>&1)
gitc -C "$m" commit -qm move
gout2=$(cd "$m" && "$R" HEAD~1..HEAD 2>&1)
[[ "$out" == *database-reviewer* && "$gout" == "$out" && "$gout2" == "$out" ]]
check "route: a moved file counts under its old path too" $? "uncommitted: $gout | range: $gout2"
gout=$(cd "$m" && "$R" 2>&1)
gout2=$(cd "$m" && "$R" HEAD..HEAD 2>&1)
[[ "$gout" == "# no changed paths" && "$gout2" == "# no changed paths" ]]; check "route: a clean tree → the note" $? "$gout | $gout2"

# A name with a newline is one path (shown with "?"), not two: x.md<NL>docs/evil.go is code.
n="$TMP/routenewline"
mkdir -p "$n/x.md"$'\n'"docs"
printf '# r\n' >"$n/README.md"
gitc -C "$n" init -q && gitc -C "$n" add README.md && gitc -C "$n" commit -qm one
printf 'package evil\n' >"$n/x.md"$'\n'"docs/evil.go"
gout=$(cd "$n" && "$R" 2>&1)
gitc -C "$n" add -A && gitc -C "$n" commit -qm two
gout2=$(cd "$n" && "$R" HEAD~1..HEAD 2>&1)
want=$'code-reviewer\tcode outside backend/ and web/: x.md?docs/evil.go'
[[ "$gout" == "$want" && "$gout2" == "$want" ]]; check "route: a name with a newline stays one path" $? "$gout | $gout2"

# The project's file .claude/review-routes.tsv at the repository root: "<mask><TAB><reviewer><TAB><reason>",
# * crosses /; it adds reviewers for non-documents and never removes one.
pr="$TMP/routeproject"
billing=backend/internal/billing/entity/balance.go
mkdir -p "$pr/.claude" "$pr/backend/internal/billing/entity" "$pr/web/src"
printf 'package entity\n' >"$pr/$billing"
printf 'export {}\n' >"$pr/web/src/page.tsx"
routes() { printf '%s\n' "$@" >"$pr/.claude/review-routes.tsv"; } # routes <line>... : the project's file
proute_in() { # proute_in <dir> <path>... : --paths run in <dir>
	local d=$1
	shift
	out=$(cd "$d" && printf '%s\n' "$@" | "$R" --paths 2>&1)
	rc=$?
}
routes '# mask	reviewer	reason' '' $'backend/internal/billing/*\tsecurity-reviewer\tmoney\r'
gitc -C "$pr" init -q && gitc -C "$pr" add -A && gitc -C "$pr" commit -qm one
want=$'go-reviewer\tbackend code: '"$billing"$'\nsecurity-reviewer\tmoney: '"$billing"
proute_in "$pr" "$billing" backend/internal/leads/entity/lead.go
pout=$out prc=$rc
proute_in "$pr" backend/internal/leads/entity/lead.go
printf 'package entity // two\n' >"$pr/$billing"
gout=$(cd "$pr/web" && "$R" 2>&1)
grc=$?
[[ $prc == 0 && "$pout" == "$want" && $rc == 0 && "$out" == $'go-reviewer\tbackend code: backend/internal/leads/entity/lead.go' &&
	$grc == 0 && "$gout" == "$want" ]]
check "route: the project file adds security-reviewer for its mask (* crosses /), for --paths and for git" $? "paths: $pout | other path: $out | git: $gout"
proute_in "$pr/web" "$billing"
pout=$out prc=$rc
mkdir -p "$TMP/route-nogit-file/.claude"
cp "$pr/.claude/review-routes.tsv" "$TMP/route-nogit-file/.claude/"
proute_in "$TMP/route-nogit-file" "$billing"
[[ $prc == 0 && "$pout" == "$want" && $rc == 0 && "$out" == $'go-reviewer\tbackend code: '"$billing" ]]
check "route: --paths inside git reads the project file from the root; outside git, only the defaults" $? "in git: $pout | outside: $out"
routes $'backend/internal/platform/httpserver/*\tcode-reviewer\tthe HTTP edge' $'backend/*\tgo-reviewer\tours'
proute_in "$pr" backend/internal/platform/httpserver/middleware.go
want=$'code-reviewer\tthe HTTP edge: backend/internal/platform/httpserver/middleware.go
go-reviewer\tbackend code: backend/internal/platform/httpserver/middleware.go
security-reviewer\tHTTP edge and sessions: backend/internal/platform/httpserver/middleware.go'
pout=$out prc=$rc
routes $'backend/*\tdatabase-reviewer\tours'
proute_in "$pr" backend/internal/leads/entity/lead.go backend/migrations/1.sql
want2=$'go-reviewer\tbackend code: backend/internal/leads/entity/lead.go\ndatabase-reviewer\tmigration: backend/migrations/1.sql'
[[ $prc == 0 && "$pout" == "$want" && $rc == 0 && "$out" == "$want2" ]]
check "route: the project file can't remove a default (nor change its reason, also from an earlier path)" $? "$pout | $out"
routes $'*\tsecurity-reviewer\teverything'
proute_in "$pr" docs/plans/x.md .claude/rules/a.md
pout=$out prc=$rc
proute_in "$pr" docs/plans/x.md Makefile
want=$'code-reviewer\tcode outside backend/ and web/: Makefile\nsecurity-reviewer\teverything: Makefile'
[[ $prc == 0 && "$pout" == "# documents only: no reviewers; run the documents check" && $rc == 0 && "$out" == "$want" ]]
check "route: the project file doesn't name a reviewer for a document" $? "documents: $pout | with Makefile: $out"
routes '# a comment' $'backend/*\tlawyer-reviewer\tlaw' $'backend/*\tsecurity-reviewer' $'backend/*\tsecurity-reviewer\tmoney\textra' \
	$'backend/*\t\tsecurity-reviewer' $'web/*\tsecurity-reviewer\tweb' $'web/*\tdatabase-reviewer security-reviewer\ttwo' \
	$'\tsecurity-reviewer\tmoney' $'backend/*\tsecurity-reviewer\t' \
	$' backend/*\tsecurity-reviewer\tmoney' $'backend/* \tsecurity-reviewer\tmoney' $'./backend/*\tsecurity-reviewer\tmoney' \
	$'/backend/*\tsecurity-reviewer\tmoney' $'web/src/*\tseo-specialist\tpages'
proute_in "$pr" "$billing"
f="$pr/.claude/review-routes.tsv"
lines=""
for i in {1..14}; do [[ "$out" != *"$f:$i: "* ]] || lines+=" $i"; done
[[ $rc == 1 && "$out" == *"$f:2: "*"lawyer-reviewer"* && "$lines" == " 2 3 4 5 7 8 9 10 11 12 13" ]] && no_route
check "route: an unknown reviewer, a short line, an empty field, a space at a mask's edge or a mask from / or ./ → file:line, exit 1" $? "lines:$lines | $out"
# In a mask [...] is a character class: a directory [city] is written \[city\]; (group) is plain.
routes $'web/src/app/[city]/*\tsecurity-reviewer\ta class' $'web/src/app/\\[city\\]/*\tseo-specialist\tcity pages' \
	$'web/src/app/(shop)/*\tdatabase-reviewer\tthe shop'
proute_in "$pr" "web/src/app/[city]/page.tsx" "web/src/app/(shop)/page.tsx"
pout=$out prc=$rc
proute_in "$pr" web/src/app/c/page.tsx
want=$'typescript-reviewer\tweb code: web/src/app/[city]/page.tsx
database-reviewer\tthe shop: web/src/app/(shop)/page.tsx
seo-specialist\tcity pages: web/src/app/[city]/page.tsx'
[[ $prc == 0 && "$pout" == "$want" && $rc == 0 && "$out" == $'typescript-reviewer\tweb code: web/src/app/c/page.tsx\nsecurity-reviewer\ta class: web/src/app/c/page.tsx' ]]
check "route: a project mask's [...] is a class, \\[city\\] is the directory, (group) needs no escape" $? "$pout | c/: $out"
# A link to nothing is a file that can't be read, not a missing one: no route, not the defaults alone.
rm -f -- "$f" && ln -s nosuch.tsv "$f"
proute_in "$pr" "$billing"
[[ $rc == 1 && "$out" == *"can't read $f"* ]] && no_route; check "route: a dangling project file link → exit 1, no route" $? "$out"
rm -f -- "$f"

bad=""
mkdir -p "$TMP/route-nogit"
for args in "--bogus" "a b" "--paths HEAD" "HEAD --paths"; do
	# shellcheck disable=SC2086 # the arguments split on purpose
	out=$(cd "$g" && "$R" $args 2>&1 </dev/null)
	rc=$?
	[[ $rc == 2 && "$out" == *"usage: ecc-review-route"* ]] || bad+=$'\n'"'$args': exit $rc: $out"
done
out=$(cd "$g" && "$R" nosuch..HEAD 2>&1)
rc=$?
[[ $rc == 2 && "$out" == *"nosuch..HEAD"* ]] || bad+=$'\n'"a range git can't read: exit $rc: $out"
out=$(cd "$TMP/route-nogit" && "$R" 2>&1)
rc=$?
[[ $rc == 2 && "$out" == *"not inside a git repository"* ]] || bad+=$'\n'"outside git: exit $rc: $out"
[[ -z "$bad" ]]; check "route: usage → exit 2 (an unknown option, two sources, a range git can't read, outside git)" $? "$bad"
bad=""
for args in "--plan|x.md|--paths" "--paths|--step|2" "--paths|--plan" "--paths|--plan|x.md|--step|two" "--paths|--plan|a.md|--plan|b.md|--step|1"; do
	IFS='|' read -r -a a <<<"$args"
	out=$(cd "$TMP/route-nogit" && "$R" "${a[@]}" 2>&1 </dev/null)
	rc=$?
	case "$args" in
	*two) w="not a step number: two" ;;
	"--paths|--plan") w="--plan needs a plan file" ;;
	*a.md*b.md*) w="--plan given twice" ;;
	*) w="--plan and --step go together" ;;
	esac
	[[ $rc == 2 && "$out" == *"ecc-review-route: $w"* && "$out" == *"usage: ecc-review-route"* ]] || bad+=$'\n'"'$args': exit $rc: $out"
done
[[ -z "$bad" ]]; check "route: --plan without --step → exit 2 (and the other way round, a bad step, a plan twice)" $? "$bad"
run "$R" --help
[[ $rc == 0 && "$out" == "usage: ecc-review-route"* && "$out" == *"--plan <plan.md> --step <n>"* ]]; check "route: --help" $? "$out"

# --- ecc-checkpoint ----------------------------------------------------------------------------
C="$B/ecc-checkpoint"
for args in "" "frob" "create" "verify" "create a/b" "create a..b" "create x.lock" "create x y" "create x --bogus" "list x" "clear x" "verify x --force" "list --skip-check"; do
	# shellcheck disable=SC2086 # split on purpose
	run "$C" $args
	[[ $rc == 2 && "$out" == *"usage: ecc-checkpoint"* ]]; check "checkpoint: usage for '$args' (exit 2)" $? "$out"
done
mkdir -p "$TMP/nogit"
out=$(cd "$TMP/nogit" && "$C" list 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"not inside a git working copy"* ]]; check "checkpoint: outside git exits 1" $? "$out"

# A repository without commits.
r0="$TMP/cp0"
git init -q -b main "$r0" && printf 'one\n' >"$r0/a.txt"
out=$(cd "$r0" && "$C" list 2>&1)
[[ "$out" == "no checkpoints"* ]]; check "checkpoint list: none yet" $? "$out"
out=$(cd "$r0" && "$C" create c0 --skip-check 2>&1)
rc=$?
[[ $rc == 0 && "$(git -C "$r0" show refs/ecc/checkpoints/c0:a.txt 2>&1)" == one ]]; check "checkpoint create: works before the first commit" $? "$out"
! git -C "$r0" rev-parse -q --verify 'refs/ecc/checkpoints/c0^' >/dev/null && ! git -C "$r0" rev-parse -q --verify HEAD >/dev/null && [[ ! -e "$r0/.git/index" ]]
check "checkpoint create: no parent, HEAD still unborn, no index written" $?
[[ "$(tail -n 1 "$r0/.git/ecc/checkpoints.log" | cut -f3,5)" == "c0"$'\t'"-" ]]; check "checkpoint create: logs '-' for HEAD before the first commit" $? "$(cat "$r0/.git/ecc/checkpoints.log")"
out=$(cd "$r0" && "$C" verify c0 --skip-check 2>&1)
rc=$?
[[ $rc == 0 && "$out" == *"made on no commit; HEAD is none"*"no changes since the checkpoint"* ]]; check "checkpoint verify: a checkpoint from before the first commit" $? "$out"
git -C "$r0" config user.useConfigOnly true # no identity, and git may not guess one
out=$(cd "$r0" && "$C" create c00 --skip-check 2>&1)
rc=$?
[[ $rc == 0 && "$(git -C "$r0" log -1 --format=%an refs/ecc/checkpoints/c00 2>&1)" == ecc-checkpoint ]]; check "checkpoint create: works without a git identity" $? "$out"

# A repository with history, local changes, a new file and an ignored one.
r="$TMP/cp"
mkdir -p "$r/sub"
git init -q -b main "$r"
printf 'base\n' >"$r/a.txt" && printf '*.log\n' >"$r/.gitignore" && printf 'kept\n' >"$r/sub/s.txt"
gitc -C "$r" add -A && gitc -C "$r" commit -q -m base
printf 'changed\n' >"$r/a.txt" && printf 'new\n' >"$r/n.txt" && printf 'noise\n' >"$r/x.log"
gitc -C "$r" add n.txt
head0=$(git -C "$r" rev-parse HEAD) status0=$(git -C "$r" status --porcelain) stage0=$(git -C "$r" ls-files -s)
out=$(cd "$r/sub" && "$C" create c1 --skip-check 2>&1)
rc=$?
c1=$(git -C "$r" rev-parse -q --verify refs/ecc/checkpoints/c1)
[[ $rc == 0 && -n "$c1" && "$out" == *"check: not run (--skip-check)"* ]]; check "checkpoint create: stores refs/ecc/checkpoints/<name>" $? "$out"
[[ "$(git -C "$r" show "$c1:a.txt")" == changed && "$(git -C "$r" show "$c1:n.txt")" == new && "$(git -C "$r" show "$c1:sub/s.txt")" == kept ]] &&
	! git -C "$r" cat-file -e "$c1:x.log" 2>/dev/null
check "checkpoint create: the commit holds the working copy (changes, new files; not ignored ones)" $? "$(git -C "$r" ls-tree -r --name-only "$c1" | tr '\n' ' ')"
[[ "$(git -C "$r" rev-parse "$c1^")" == "$head0" ]]; check "checkpoint create: its parent is HEAD" $?
[[ "$(git -C "$r" rev-parse HEAD)" == "$head0" && "$(git -C "$r" status --porcelain)" == "$status0" && "$(git -C "$r" ls-files -s)" == "$stage0" ]]
check "checkpoint create: branch, index and files unchanged" $? "$(git -C "$r" status --porcelain)"
IFS=$'\t' read -r e iso n c h <<<"$(tail -n 1 "$r/.git/ecc/checkpoints.log")"
[[ "$e" =~ ^[0-9]+$ && "$iso" == 20*T* && "$n" == c1 && "$c" == "$c1" && "$h" == "$head0" ]]; check "checkpoint create: logs epoch, ISO time, name, commit, HEAD" $? "$e|$iso|$n|$c|$h"
out=$(cd "$r" && "$C" create c1 --skip-check 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"exists"*"--force"* && "$(git -C "$r" rev-parse refs/ecc/checkpoints/c1)" == "$c1" ]]; check "checkpoint create: refuses to replace a checkpoint" $? "$out"
# an older checkpoint for list: made now, dated earlier than c1
GIT_COMMITTER_DATE=2026-01-01T00:00:00 bash -c 'cd "$1" && "$2" create c0 --skip-check' _ "$r" "$C" >/dev/null 2>&1

printf 'later\n' >"$r/a.txt"
out=$(cd "$r" && "$C" verify c1 --skip-check 2>&1)
rc=$?
[[ $rc == 0 && "$out" == *"a.txt | 2"* && "$out" == *"1 file changed"* && "$out" == *"check: not run (--skip-check)"* ]]; check "checkpoint verify: git diff --stat to the working copy" $? "$out"
out=$(cd "$r" && "$C" create c1 --skip-check --force 2>&1)
rc=$?
c1b=$(git -C "$r" rev-parse refs/ecc/checkpoints/c1)
[[ $rc == 0 && "$c1b" != "$c1" && "$(git -C "$r" show "$c1b:a.txt")" == later && $(grep -c $'\tc1\t' "$r/.git/ecc/checkpoints.log") == 2 ]]
check "checkpoint create --force: replaces it and logs again" $? "$out"
out=$(cd "$r" && "$C" verify c1 --skip-check 2>&1)
[[ "$out" == *"no changes since the checkpoint"* ]]; check "checkpoint verify: no changes" $? "$out"
out=$(cd "$r" && "$C" verify nope 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"no checkpoint 'nope'"* ]]; check "checkpoint verify: a missing checkpoint exits 1" $? "$out"

out=$(cd "$r" && "$C" list 2>&1)
[[ $(awk '$1 == "c0" { print $NF }' <<<"$out") == changed && $(awk '$1 == "c1" { print $NF }' <<<"$out") == same &&
	$(sed -n 2p <<<"$out" | awk '{ print $1 }') == c0 && "$out" == *"${c1b:0:7}"* ]]
check "checkpoint list: oldest first, short sha, same or changed against the working copy" $? "$out"

# clear keeps the newest 5.
k="$TMP/cpk"
git init -q -b main "$k" && printf 'x\n' >"$k/f"
for i in 1 2 3 4 5 6 7; do
	GIT_COMMITTER_DATE="2026-01-0${i}T00:00:00" bash -c 'cd "$1" && "$2" create "k$3" --skip-check' _ "$k" "$C" "$i" >/dev/null 2>&1
done
out=$(cd "$k" && "$C" clear 2>&1)
rc=$?
left=$(git -C "$k" for-each-ref --format='%(refname:lstrip=3)' refs/ecc/checkpoints/ | sort | tr '\n' ' ')
[[ $rc == 0 && "$left" == "k3 k4 k5 k6 k7 " && "$out" == *"deleted k1"*"deleted k2"* ]]; check "checkpoint clear: keeps the newest 5" $? "$left / $out"
out=$(cd "$k" && "$C" clear 2>&1)
[[ "$out" == "nothing to clear"* ]]; check "checkpoint clear: nothing left to clear" $? "$out"

# The quick check, through a copy of the plugin with a fake ecc-verify.
fake="$TMP/plugin"
mkdir -p "$fake/bin" "$fake/hooks/scripts"
cp "$C" "$fake/bin/" && cp "$ROOT/hooks/scripts/lib.sh" "$fake/hooks/scripts/"
FC="$fake/bin/ecc-checkpoint"
out=$(cd "$r" && "$FC" create v0 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"ecc-verify is missing"*"--skip-check"* ]] && ! git -C "$r" rev-parse -q --verify refs/ecc/checkpoints/v0 >/dev/null
check "checkpoint create: aborts without ecc-verify" $? "$out"
printf '#!/usr/bin/env bash\necho "$PWD $*" >>"%s/verify.calls"\nexit "${FAKE_VERIFY_RC:-0}"\n' "$TMP" >"$fake/bin/ecc-verify"
chmod +x "$fake/bin/ecc-verify"
out=$(cd "$r/sub" && FAKE_VERIFY_RC=1 "$FC" create v1 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"did not pass (ecc-verify quick exited 1)"* ]] && ! git -C "$r" rev-parse -q --verify refs/ecc/checkpoints/v1 >/dev/null
check "checkpoint create: aborts when the quick check fails" $? "$out"
[[ "$(tail -n 1 "$TMP/verify.calls")" == "$r quick" ]]; check "checkpoint create: runs 'ecc-verify quick' from the repository root" $? "$(cat "$TMP/verify.calls")"
out=$(cd "$r" && "$FC" create v1 2>&1)
rc=$?
[[ $rc == 0 && "$out" == *"check: pass (ecc-verify quick)"* ]] && git -C "$r" rev-parse -q --verify refs/ecc/checkpoints/v1 >/dev/null
check "checkpoint create: creates it after a passing check" $? "$out"
out=$(cd "$r" && FAKE_VERIFY_RC=3 "$FC" verify v1 2>&1)
rc=$?
[[ $rc == 1 && "$out" == *"no changes since the checkpoint"*"did not pass (ecc-verify quick exited 3)"* ]]; check "checkpoint verify: a quick check that doesn't pass exits 1" $? "$out"
out=$(cd "$r" && "$FC" verify v1 2>&1)
rc=$?
[[ $rc == 0 && "$out" == *"check: pass (ecc-verify quick)"* ]]; check "checkpoint verify: reports a passing check" $? "$out"
calls=$(wc -l <"$TMP/verify.calls")
out=$(cd "$r" && "$FC" verify v1 --skip-check 2>&1)
[[ "$out" == *"check: not run (--skip-check)"* && $(wc -l <"$TMP/verify.calls") == "$calls" ]]; check "checkpoint verify --skip-check: doesn't run the check" $? "$out"

# --- ecc-go-triage -----------------------------------------------------------------------------
G="$B/ecc-go-triage"
run "$G" a b
[[ $rc == 2 && "$out" == *"usage: ecc-go-triage"* ]]; check "go-triage: usage for two arguments (exit 2)" $? "$out"
run "$G" --help
[[ $rc == 0 && "$out" == "usage: ecc-go-triage"* ]]; check "go-triage: --help" $? "$out"
run "$G" "$TMP/nogit"
[[ $rc == 2 && "$out" == *"has no go.mod"* ]]; check "go-triage: a directory without go.mod exits 2" $? "$out"
run "$G" "$TMP/does-not-exist"
[[ $rc == 2 && "$out" == *"no such directory"* ]]; check "go-triage: a missing directory exits 2" $? "$out"

if command -v go >/dev/null 2>&1; then
	export GOTOOLCHAIN=local GOPROXY=off GOFLAGS= GOWORK=off
	m="$TMP/gm/backend"
	mkdir -p "$m"
	printf 'module example.com/m\n\ngo 1.27\n' >"$m/go.mod"
	printf 'package m\n\nfunc F() int { return 1 }\n' >"$m/m.go"
	want=$'ok build\nok vet\nok test-compile\nskip arch (not installed: make tools)\nskip lint (not installed: make tools)'
	out=$(cd "$TMP/gm" && "$G" 2>&1)
	rc=$?
	[[ $rc == 0 && "$out" == "$want" ]]; check "go-triage: a clean module passes every stage; backend/ by default; missing linters skipped" $? "$out"

	printf 'package m\n\nfunc G() int { return "s" }\n' >"$m/bad.go"
	out=$(cd "$TMP/gm" && "$G" 2>&1)
	rc=$?
	[[ $rc == 1 && "$out" == "FAIL build (go build ./... in backend, exit 1)"* && "$out" == *"bad.go:3:"* && "$out" != *"ok vet"* ]]
	check "go-triage: a compile error stops at build" $? "$out"
	rm "$m/bad.go"

	printf 'package m\n\nimport "fmt"\n\nfunc H() { fmt.Printf("%%d\\n", "s") }\n' >"$m/vet.go"
	run "$G" "$m"
	[[ $rc == 1 && "$out" == $'ok build\nFAIL vet ('* && "$out" == *"wrong type"* && "$out" != *test-compile* ]]; check "go-triage: a vet finding stops at vet" $? "$out"
	rm "$m/vet.go"

	printf 'package m\n\nimport "testing"\n\nfunc helper() int\n\nfunc TestF(t *testing.T) { _ = helper() }\n' >"$m/m_test.go"
	run "$G" "$m"
	[[ $rc == 1 && "$out" == $'ok build\nok vet\nFAIL test-compile ('* && "$out" == *"missing function body"* ]]; check "go-triage: a test that doesn't compile stops at test-compile" $? "$out"
	rm "$m/m_test.go"

	# The pinned linters, faked: each logs its directory and arguments; lint prints LINT_LINES lines.
	mkdir -p "$m/bin"
	printf '#!/usr/bin/env bash\necho "$PWD $*" >>"%s/arch.calls"\nexit "${FAKE_ARCH_RC:-0}"\n' "$TMP" >"$m/bin/go-arch-lint"
	printf '#!/usr/bin/env bash\necho "$*" >>"%s/lint.calls"\nseq 1 "${LINT_LINES:-0}"\nexit "${FAKE_LINT_RC:-0}"\n' "$TMP" >"$m/bin/golangci-lint"
	chmod +x "$m/bin/go-arch-lint" "$m/bin/golangci-lint"
	out=$(cd "$m" && "$G" 2>&1)
	rc=$?
	[[ $rc == 0 && "$out" == $'ok build\nok vet\nok test-compile\nok arch\nok lint' ]]; check "go-triage: runs bin/go-arch-lint and bin/golangci-lint; '.' when it is the module" $? "$out"
	[[ "$(tail -n 1 "$TMP/arch.calls")" == "$m check" && "$(tail -n 1 "$TMP/lint.calls")" == "run ./..." ]]; check "go-triage: 'go-arch-lint check' and 'golangci-lint run ./...' in the module" $? "$(cat "$TMP/arch.calls" "$TMP/lint.calls")"
	out=$(LINT_FLAGS="--concurrency=1 --timeout=5m" "$G" "$m" 2>&1)
	[[ "$(tail -n 1 "$TMP/lint.calls")" == "run --concurrency=1 --timeout=5m ./..." ]]; check "go-triage: passes LINT_FLAGS to golangci-lint" $? "$(tail -n 1 "$TMP/lint.calls")"
	out=$(LINT_LINES=60 FAKE_LINT_RC=1 "$G" "$m" 2>&1)
	rc=$?
	[[ $rc == 1 && "$out" == *$'ok arch\nFAIL lint (bin/golangci-lint run ./... in '*", exit 1)"$'\n1\n'* && "$out" == *$'\n50\n... 10 more lines' ]]
	check "go-triage: a failing stage prints its first 50 lines" $? "$out"
	lints=$(wc -l <"$TMP/lint.calls")
	out=$(FAKE_ARCH_RC=1 "$G" "$m" 2>&1)
	rc=$?
	[[ $rc == 1 && "$out" == *"FAIL arch"* && $(wc -l <"$TMP/lint.calls") == "$lints" ]]; check "go-triage: stops at arch, lint doesn't run" $? "$out"
else
	echo "skip go-triage module cases: go not installed"
fi

# --- the commands and agents call the scripts ----------------------------------------------------
grep -qF '${CLAUDE_PLUGIN_ROOT}/bin/ecc-checkpoint' "$ROOT/commands/checkpoint.md" &&
	! grep -qiE 'CHECKPOINT_NAME|coverage' "$ROOT/commands/checkpoint.md"
check "/ecc:checkpoint runs ecc-checkpoint; no unset variables, no coverage delta" $?
grep -qF '${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan check' "$ROOT/agents/planner.md" &&
	grep -qF '${CLAUDE_PLUGIN_ROOT}/examples/docs/plans/TEMPLATE.md' "$ROOT/agents/planner.md" &&
	! grep -q '^## Acceptance criteria' "$ROOT/agents/planner.md"
check "planner: points at TEMPLATE.md (no inline copy) and runs ecc-plan check" $?
# the planner's text with its lines joined: the list of risky kinds is checked as one phrase
planner=$(tr '\n' ' ' <"$ROOT/agents/planner.md" | tr -s ' ')
missing=""
for k in 'Review: full — <reason>' 'without a reason' 'one line' \
	'Risky: sign-in and sessions; money; personal data; migrations of existing data; a breaking or new public API; cross-module flows.'; do
	[[ "$planner" == *"$k"* ]] || missing+="'$k' "
done
[[ -z "$missing" ]]; check "planner: marks risky steps (six kinds) for a full review with a reason on one line" $? "missing: $missing"
grep -qF '${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan approve' "$ROOT/commands/plan.md"; check "/ecc:plan approves with ecc-plan approve" $?
p2=$(sed -n '/^2\. /,/^3\. /p' "$ROOT/commands/plan.md")
p4=$(sed -n '/^4\. /,/^5\. /p' "$ROOT/commands/plan.md")
[[ "$p2" == *'`Review: full'* && "$p4" == *'`Review: full'*'reason'* && "$p4" == *'full review team'* ]]
check "/ecc:plan shows the marked steps (step 2: check validates the mark; step 4: the steps marked, with reasons)" $?
grep -qF '${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan tick' "$ROOT/agents/tdd-guide.md"; check "tdd-guide ticks with ecc-plan tick" $?
for f in agents/go-build-resolver.md commands/go-build.md commands/build-fix.md; do
	grep -qF '${CLAUDE_PLUGIN_ROOT}/bin/ecc-go-triage' "$ROOT/$f"; check "$f starts with ecc-go-triage" $?
done
missing=$(grep -ohE '\$\{CLAUDE_PLUGIN_ROOT\}/bin/[A-Za-z0-9._-]+' "$ROOT"/agents/*.md "$ROOT"/commands/*.md "$ROOT"/skills/*/SKILL.md |
	sed 's/\.$//' | sort -u | while read -r ref; do [[ -x "$ROOT/${ref#\$\{CLAUDE_PLUGIN_ROOT\}/}" ]] || echo "$ref"; done)
[[ -z "$missing" ]]; check "every \${CLAUDE_PLUGIN_ROOT}/bin/<script> named in agents, commands and skills exists and is executable" $? "$missing"
for s in ecc-plan ecc-checkpoint ecc-go-triage ecc-review-route; do
	[[ -x "$B/$s" ]] && head -n 1 "$B/$s" | grep -qx '#!/usr/bin/env bash' && grep -qx 'set -euo pipefail' "$B/$s"
	check "$s is an executable bash script with set -euo pipefail" $?
done
# grep -q exits at the first match; the writer before it then dies of SIGPIPE, and pipefail turns a match
# into a failure now and then. A list goes through a loop or a here-string instead.
piped=$(grep -nE '[^|]\|[[:space:]]*grep[[:space:]]+-[a-zA-Z]*q' "$B"/ecc-*)
[[ -z "$piped" ]]; check "bin: nothing pipes into grep -q under pipefail" $? "$piped"

echo "--- $pass passed, $fail failed"
[[ $fail == 0 ]]
