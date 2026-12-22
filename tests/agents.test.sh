#!/usr/bin/env bash
# Static checks of the plugin's agents and the files they point to. Run: bash tests/agents.test.sh
# No model calls. The role table is the one in docs/plans/subagent-knowledge-delivery.md: tools are
# inherited (no `tools:`), each role takes away what it must not use (`disallowedTools`), and the
# one or two skills an agent always needs are preloaded (`skills:`); the rest it loads with Skill.
set -u
ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
pass=0 fail=0

check() { # check <name> <condition-exit-code> [details]
	if [[ "$2" == 0 ]]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "FAIL $1${3:+: $3}"; fi
}

# fm <file> <key> : a frontmatter value. Lists (YAML or comma-separated) come out sorted and
# comma-separated; an empty value prints <empty>; a missing key prints nothing.
fm() {
	python3 -I -c '
import sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
if not lines or lines[0] != "---" or "---" not in lines[1:]:
    sys.exit(0)
front, key = lines[1:lines.index("---", 1)], sys.argv[2]
for i, line in enumerate(front):
    if line.split(":", 1)[0] != key or ":" not in line:
        continue
    rest, vals = line.split(":", 1)[1].strip(), []
    if rest:
        vals = [v.strip() for v in rest.strip("[]").split(",") if v.strip()]
    else:
        for nxt in front[i + 1:]:
            if nxt.lstrip().startswith("- "):
                vals.append(nxt.split("- ", 1)[1].strip())
            elif nxt.strip():
                break
    print(",".join(sorted(v.strip("\"'"'"'") for v in vals)) if vals else "<empty>")
    break
' "$1" "$2"
}

REVIEW=Agent,Edit,NotebookEdit,Write
# The model table is the user's (efforts: the user's decision of 2026-12-22): design, reviews and
# implementation on opus, mechanics on sonnet; effort is set per agent, high unless the row says
# otherwise (hooks/scripts/guard-agent.sh keeps callers from overriding it).
expect() { # expect <agent> -> "<disallowedTools>|<skills>|<model>|<effort>", lists sorted and comma-separated
	case "$1" in
	code-reviewer) echo "$REVIEW|openapi-contract-first|opus|high" ;;
	go-reviewer) echo "$REVIEW|go-clean-architecture,golang-patterns|opus|high" ;;
	database-reviewer) echo "$REVIEW|postgres-patterns|opus|high" ;;
	typescript-reviewer) echo "$REVIEW|nextjs-patterns|opus|high" ;;
	security-reviewer) echo "$REVIEW|security-patterns|opus|high" ;;
	seo-specialist) echo "$REVIEW|seo|opus|medium" ;;
	architect) echo "Agent|go-clean-architecture|opus|xhigh" ;;
	planner) echo "Agent|go-clean-architecture|opus|high" ;;
	tdd-guide) echo "Agent|go-clean-architecture,tdd-workflow|opus|high" ;;
	e2e-runner | refactor-cleaner) echo "Agent||opus|medium" ;;
	go-build-resolver | build-error-resolver) echo "Agent||sonnet|medium" ;;
	doc-updater) echo "Agent||sonnet|high" ;;
	*) echo "unknown" ;;
	esac
}

# --- frontmatter: inherited tools, role restrictions, preloaded skills (AC5, AC6) ---------------
count=0
for f in "$ROOT"/agents/*.md; do
	a=$(basename "$f" .md) count=$((count + 1))
	want=$(expect "$a")
	[[ "$want" != unknown ]]; check "$a: is in the role table" $?
	IFS='|' read -r want_tools want_skills want_model want_effort <<<"$want"
	[[ "$(fm "$f" name)" == "$a" ]]; check "$a: name matches the file name" $? "$(fm "$f" name)"
	[[ -z "$(fm "$f" tools)" ]]; check "$a: no tools: allowlist (tools are inherited)" $? "$(fm "$f" tools)"
	got=$(fm "$f" disallowedTools)
	[[ "$got" == "$want_tools" ]]; check "$a: disallowedTools = $want_tools" $? "$got"
	got=$(fm "$f" skills)
	[[ "$got" == "$want_skills" ]]; check "$a: skills = $want_skills" $? "$got"
	got=$(fm "$f" model)
	[[ "$got" == "$want_model" ]]; check "$a: model = $want_model" $? "$got"
	got=$(fm "$f" effort)
	[[ "$got" == "$want_effort" ]]; check "$a: effort = $want_effort" $? "$got"
	IFS=, read -r -a preload <<<"$want_skills"
	((${#preload[@]} <= 32)); check "$a: at most 32 preloaded skills" $?
	for s in ${preload[@]+"${preload[@]}"}; do
		[[ -f "$ROOT/skills/$s/SKILL.md" && "$(fm "$ROOT/skills/$s/SKILL.md" disable-model-invocation)" != true ]]
		check "$a: preloaded skill $s exists and can be preloaded" $?
	done
done
((count == 14)); check "14 agents" $? "$count"

# --- references: absolute STACK.md, skills that exist (AC7) --------------------------------------
# bare_stack <files...> : file:line of each STACK.md not written as ${CLAUDE_PLUGIN_ROOT}/STACK.md.
bare_stack() {
	python3 -I -c '
import os, re, sys
for path in sys.argv[1:]:
    where = os.path.join(os.path.basename(os.path.dirname(path)), os.path.basename(path))
    for n, line in enumerate(open(path, encoding="utf-8"), 1):
        if re.search(r"(?<!\$\{CLAUDE_PLUGIN_ROOT\}/)STACK\.md", line):
            print("%s:%d" % (where, n))
' "$@"
}
# unknown_ecc <files...> : each ecc:<name> that is neither a skill, a command nor an agent.
unknown_ecc() {
	local known
	known=$(
		cd "$ROOT" && {
			ls skills
			ls commands agents | sed -n 's/\.md$//p'
		}
	)
	grep -o -h -E 'ecc:[a-z0-9-]+' "$@" | sort -u | while read -r ref; do
		grep -qx -- "${ref#ecc:}" <<<"$known" || echo "$ref"
	done
}
AGENTS=("$ROOT"/agents/*.md)
out=$(bare_stack "${AGENTS[@]}") && [[ -z "$out" ]]
check "agents: STACK.md always as \${CLAUDE_PLUGIN_ROOT}/STACK.md" $? "$(tr '\n' ' ' <<<"$out")"
out=$(unknown_ecc "${AGENTS[@]}")
[[ -z "$out" ]]; check "agents: every ecc:<name> exists" $? "$(tr '\n' ' ' <<<"$out")"
for f in "${AGENTS[@]}"; do
	a=$(basename "$f" .md)
	# only names under skills/ count: /ecc:build-fix in a description is a command, not a skill
	named=$(grep -o -E 'ecc:[a-z0-9-]+' "$f" | sed 's/^ecc://' | while read -r n; do
		[[ -f "$ROOT/skills/$n/SKILL.md" ]] && echo "$n"
	done)
	[[ -n "$named" ]] && grep -q 'Skill tool' "$f"
	check "$a: names its skills as ecc:<skill> and says to load them with the Skill tool" $?
done

SKILLMD=("$ROOT"/skills/*/SKILL.md)
COMMANDS=("$ROOT"/commands/*.md)
out=$(bare_stack "${SKILLMD[@]}" "${COMMANDS[@]}") && [[ -z "$out" ]]
check "skills and commands: STACK.md always as \${CLAUDE_PLUGIN_ROOT}/STACK.md" $? "$(tr '\n' ' ' <<<"$out")"
out=$(unknown_ecc "${SKILLMD[@]}" "${COMMANDS[@]}") && [[ -z "$out" ]]
check "skills and commands: every ecc:<name> exists" $? "$(tr '\n' ' ' <<<"$out")"
# Supporting files are opened with Read, which substitutes nothing: there the variables would stay
# literal, so only SKILL.md, commands and agents may use them.
out=$(grep -l -E '\$\{CLAUDE_(PLUGIN_ROOT|SKILL_DIR)\}' -r "$ROOT/skills" --include='*.md' | grep -v '/SKILL\.md$')
[[ -z "$out" ]]; check "no \${CLAUDE_*} variables in skill supporting files" $? "$out"
out=$(grep -l '\.\./go-clean-architecture/reference/' "${SKILLMD[@]}" | grep -v '/setup-project/')
[[ -z "$out" ]]; check "skills reach the reference through \${CLAUDE_PLUGIN_ROOT} (setup-project keeps base-relative paths)" $? "$out"
grep -q '${CLAUDE_SKILL_DIR}/reference/' "$ROOT/skills/go-clean-architecture/SKILL.md"
check "go-clean-architecture names its own reference through \${CLAUDE_SKILL_DIR}" $?
# A preloaded or invoked skill resolves short paths against its own directory, and only
# go-clean-architecture has a reference/ there.
out=$(grep -n '`reference/' "${SKILLMD[@]}" | grep -v '/go-clean-architecture/SKILL\.md:')
[[ -z "$out" ]]; check "only go-clean-architecture writes short reference/ paths" $? "$(tr '\n' ' ' <<<"$out")"
out=$(grep -rlE '\$\{CLAUDE_(PLUGIN_ROOT|SKILL_DIR)\}' "$ROOT/rules" "$ROOT/examples")
[[ -z "$out" ]]; check "rules/ and examples/, which are copied into projects, use no \${CLAUDE_*} variables" $? "$out"

# --- setup-project writes the marker the hook looks for (AC8) ------------------------------------
# step <file> <n> : the text of numbered step n, up to the next numbered step, on one line.
step() {
	python3 -I -c '
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^%s\. (.*?)(?=^\d+\. |\Z)" % re.escape(sys.argv[2]), text, re.S | re.M)
print(" ".join(m.group(1).split()) if m else "")' "$1" "$2"
}
s7=$(step "$ROOT/skills/setup-project/SKILL.md" 7)
[[ "$s7" == 'Marker: write `<repo root>/.claude/ecc.json`'* && "$s7" == *plugin.json* && "$s7" == *"whatever the target"* ]]
check "setup-project step 7 writes .claude/ecc.json at the repository root, for every target" $? "$s7"
s8=$(step "$ROOT/skills/setup-project/SKILL.md" 8)
[[ "$s8" == Report* && "$s8" == *marker* ]]
check "setup-project step 8 reports the marker" $? "$s8"

# --- claims fixed by docs/plans/deterministic-guardrails.md stay fixed (AC8, AC9) ------------------
out=$(grep -n -i -E 'money[^.]*numeric|numeric[^.]*money' "$ROOT/agents/database-reviewer.md")
[[ -z "$out" ]]; check "database-reviewer: money only in bigint minor units, as rules/sql.md (no numeric)" $? "$out"
out=$(grep -n 'CHECKPOINT_NAME' "$ROOT/commands/checkpoint.md")
[[ -z "$out" ]] && grep -q '${CLAUDE_PLUGIN_ROOT}/bin/ecc-checkpoint' "$ROOT/commands/checkpoint.md"
check "/ecc:checkpoint runs ecc-checkpoint, no unset \$CHECKPOINT_NAME" $? "$out"
out=$(grep -rn -E 'tool ==|~/\.claude/skills/' "$ROOT/skills" "$ROOT/commands" "$ROOT/agents" --include='*.md')
[[ -z "$out" ]]; check "no hook snippets with the old matcher syntax or the ~/.claude/skills path" $? "$out"
[[ ! -e "$ROOT/skills/strategic-compact/suggest-compact.sh" ]] && grep -q 'suggest-compact.sh' "$ROOT/hooks/hooks.json"
check "strategic-compact: the hook ships in hooks.json, not as a script to wire by hand" $?

# --- reviewers take the checks from the ledger (docs/plans/ecc-review-flow.md, AC11) -------------
REVIEWERS=(go-reviewer database-reviewer security-reviewer typescript-reviewer code-reviewer seo-specialist)
# The gate and its tools (AC11) as Python regular expressions: only the Review protocol block names them.
GATE=('make check\b' 'make ci\b' 'ecc-verify full' 'go vet' 'golangci-lint run' 'go-arch-lint check'
	'govulncheck' 'make api-lint' 'make generate-check' 'make migrations-check' 'make migrations-lint'
	'go fix' 'go test[^`\n]*\.\.\.' 'pnpm typecheck' 'pnpm exec eslint' 'pnpm exec prettier' 'pnpm knip')
# The gate under its other names (make and pnpm targets, other ecc-verify modes): no definition names
# them outside the block either, and the block doesn't need to list them. `make arch-policy` is
# another target: go-reviewer says what it checks.
GATE_ALIASES=('make (test|vet|lint|arch|vuln|fix-check)(?![\w-])' 'pnpm (check|lint|format|test|build)\b'
	'ecc-verify (pre-pr|quick)' 'ecc-verify\b(?!`? status)')
# rp <mode> <file> [patterns...] : the `## Review protocol` section, from its heading to the next `## `
# heading. Modes: count (of such headings), block (its text), missing (each pattern the block doesn't
# match), unforbidden (each pattern the block's sentence that starts with `Never run` doesn't match),
# outside (`<line>: <pattern>` for each match outside the block; "no block" without one), item (the
# bullet that starts with `- **<first pattern>.**`, up to the next bullet, on one line).
rp() {
	python3 -I -c '
import re, sys
mode, path, pats = sys.argv[1], sys.argv[2], sys.argv[3:]
lines = open(path, encoding="utf-8").read().split("\n")
heads = [i for i, l in enumerate(lines) if l == "## Review protocol"]
if mode == "count":
    print(len(heads))
    sys.exit(0)
start = heads[0] if heads else len(lines)
end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
block = "\n".join(lines[start:end]).strip()
if mode == "block":
    print(block)
elif mode == "item":
    m = re.search(r"^- \*\*%s\.\*\* .*?(?=^- \*\*|\Z)" % re.escape(pats[0]), block, re.S | re.M)
    print(" ".join(m.group(0).split()) if m else "")
elif mode == "missing":
    print("\n".join(p for p in pats if not re.search(p, block)))
elif mode == "unforbidden":
    m = re.search(r"\bNever run .*?\.(?=\s+[A-Z]|\s*$)", " ".join(block.split()))
    print("\n".join(p for p in pats if not (m and re.search(p, m.group(0)))))
elif mode == "outside":
    if not heads:
        print("no block")
    for n, line in enumerate(lines):
        for p in pats:
            if not start <= n < end and re.search(p, line):
                print("%d: %s" % (n + 1, p))
' "$@"
}
# fence <file> <heading> : the commands of the first fenced block after `## <heading>`, one per line,
# comments dropped.
fence() {
	python3 -I -c '
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
i = lines.index("## " + sys.argv[2]) if "## " + sys.argv[2] in lines else len(lines)
while i < len(lines) and not lines[i].lstrip().startswith("```"):
    i += 1
for line in lines[i + 1:]:
    s = re.sub(r"\s+#.*$", "", line.strip())
    if s.startswith("```"):
        break
    if s and not s.startswith("#"):
        print(s)
' "$1" "$2"
}
for a in "${REVIEWERS[@]}"; do
	f="$ROOT/agents/$a.md"
	n=$(rp count "$f") b=$(rp block "$f")
	[[ "$n" == 1 && "$b" == *$'\n'* ]]; check "$a: has the Review protocol block" $? "$n headings"
	grep -qF '`${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify status`' <<<"$b" && grep -q 'first command' <<<"$b" &&
		grep -qF '`Checks: <line>`' <<<"$b" && grep -qF '`NOT VERIFIED: <reason from the status>`' <<<"$b"
	check "$a: the block names ecc-verify status and NOT VERIFIED" $?
	out=$(rp missing "$f" "${GATE[@]}")
	[[ -z "$out" ]]; check "$a: the block names every gate command" $? "$(tr '\n' ' ' <<<"$out")"
	bf=$(tr -s '[:space:]' ' ' <<<"$b") out=$(rp unforbidden "$f" "${GATE[@]}")
	[[ "$bf" == *'Never run the gate ('* && "$bf" == *"parallel runs don't fit in memory"* &&
		"$bf" == *'reviewing by reading, the lead runs the gate'* && -z "$out" &&
		"$bf" == *"A VERIFIED tree passed the checks listed under that line: spend the review on what they can't see."* ]]
	check "$a: the block forbids running the gate, says why and who runs it" $? "not after Never run: $(tr '\n' ' ' <<<"$out")"
	out=$(rp outside "$f" "${GATE[@]}" "${GATE_ALIASES[@]}")
	[[ -z "$out" ]]; check "$a: no gate command outside the block" $? "$(tr '\n' ' ' <<<"$out")"
	out=$(grep -n '^Checks: ' "$f") # the format of `ecc-verify status` for a verified tree
	[[ $(grep -c . <<<"$out") == 1 ]] &&
		grep -qE '^[0-9]+:Checks: VERIFIED \((full|pre-pr)\) [0-9-]{10}T[0-9:]{8}[+-][0-9]{4} tree [0-9a-f]{12}$' <<<"$out"
	check "$a: the report example quotes the status in its one Checks line" $? "$(tr '\n' ' ' <<<"$out")"
done
first=$(rp block "$ROOT/agents/${REVIEWERS[0]}.md") differ=()
for a in "${REVIEWERS[@]:1}"; do
	[[ "$(rp block "$ROOT/agents/$a.md")" == "$first" ]] || differ+=("$a")
done
[[ "$first" == *$'\n'* && ${#differ[@]} == 0 ]]
check "reviewers: the block is identical in the six definitions" $? "differs from ${REVIEWERS[0]}: ${differ[*]-}"

# --- the subject of the review, probes, Guard and the plan check (ecc-review-flow.md, AC12–AC14) --
# example <mode> <file> : the report example, the first fenced block with a `Checks: VERIFIED` line.
# Modes: after-checks (the line after `Checks:`), guards (each concrete finding, not a `…` placeholder,
# that doesn't end with its own `Guard: <rule or test>` or `Guard: none — <why>` line; "no finding"
# without one). A finding starts with `[SEVERITY] ` or `- path:line `; a `- ` finding goes on over
# indented lines, a `[…]` one over the lines up to a blank line or a heading.
example() {
	python3 -I -c '
import re, sys
mode, lines = sys.argv[1], open(sys.argv[2], encoding="utf-8").read().split("\n")
fences, cur, inside = [], [], False
for line in lines:
    if line.lstrip().startswith("```"):
        if inside:
            fences.append(cur)
            cur = []
        inside = not inside
    elif inside:
        cur.append(line)
rep = next((f for f in fences if any(l.startswith("Checks: VERIFIED") for l in f)), [])
if mode == "after-checks":
    i = next((i for i, l in enumerate(rep) if l.startswith("Checks: ")), len(rep))
    print(rep[i + 1] if i + 1 < len(rep) else "")
    sys.exit(0)
start = re.compile(r"^(- )?\[[A-Z]+\] |^- \S+:\d+ ")
found, bad, i = 0, [], 0
while i < len(rep):
    if not start.match(rep[i]):
        i += 1
        continue
    dash, j = rep[i].startswith("- "), i + 1
    while j < len(rep) and rep[j].strip() and not start.match(rep[j]) and not rep[j].startswith("#") \
            and (not dash or rep[j][:1].isspace()):
        j += 1
    if start.sub("", rep[i]).strip() != "…":
        found += 1
        m = re.match(r"Guard: (\S.*)$", rep[j - 1].strip())
        if j - 1 == i or not m or (m.group(1).startswith("none") and not m.group(1).startswith("none — ")):
            bad.append("%s ends with %s" % (rep[i][:40], rep[j - 1].strip()[:40]))
    i = j
print("\n".join(bad) if found else "no finding")
' "$1" "$2"
}
probe_cmd="go test -race -run '^<Test>\$' ./<package>/"
for a in "${REVIEWERS[@]}"; do
	f="$ROOT/agents/$a.md"
	s=$(rp item "$f" Scope)
	[[ "$s" == *'Review the diff (or the range you were given) and the unchanged code it calls or relies on, as far as the diff reaches it. Of the plan, only the acceptance criteria of the steps the diff implements apply.'* ]]
	check "$a: the block bounds the review to the diff and the code it reaches; of the plan, its steps' criteria" $? "$s"
	[[ "$s" == *'A risk for a later step of the same plan is one line `Later: step <n> — <risk>`;'* &&
		"$s" == *'a risk for another stage or plan, one line `Later: stage <stage> — <risk>`, with no reading of library internals past the calls in the diff.'* &&
		"$s" == *' A defect in code the diff does not reach is one line `Noticed: <file:line> — <defect>`.'* &&
		"$s" == *' Later and Noticed lines get no probe.'* ]]
	check "$a: Later lines for a later step and another stage, Noticed for code the diff doesn't reach, no probe for them" $? "$s"
	p=$(rp item "$f" Probes)
	[[ "$p" == *'A probe (a throwaway test, the one file you write) is only for a finding in this diff.'* &&
		"$p" == *"Run only its package, \`$probe_cmd\` (never \`./...\`), or on the web only its file, \`pnpm exec vitest run <file>\`; delete the file before the report."* &&
		"$p" == *'With `NOT VERIFIED`, run no probe: the finding names the probe for the lead to run.'* ]]
	check "$a: probes (-race, one package or one vitest file) only for findings in this diff" $? "$p"
	g=$(rp item "$f" Findings)
	[[ "$g" == *'Each finding ends with a line `Guard:` — what catches it next time: a linter rule (forbidigo, depguard, sloglint, gocritic), a test (archtest, a migration test, a unit test) or `none — <why>`.'* ]]
	check "$a: the block ends each finding with Guard: a linter rule, a test or none — why" $? "$g"
	out=$(example guards "$f")
	[[ -z "$out" ]]; check "$a: the report example has a Guard line" $? "$(tr '\n' ';' <<<"$out")"
done
for a in go-reviewer typescript-reviewer; do
	f="$ROOT/agents/$a.md"
	s1=$(step "$f" 1) after=$(example after-checks "$f")
	[[ "$s1" == *'The plan check is yours unless the caller says `code-reviewer` does it; the `Plan:` line of the report, right after `Checks:`, gives its result:'* &&
		"$s1" == *'- code changed against a plan still in `draft` → HIGH'* &&
		"$s1" == *'- each acceptance criterion of the step: met (a test at the layer the plan names would fail without the change), not met or not tested → HIGH, or not about this change;'* &&
		"$s1" == *"- a change no step covers, or a step done differently from the plan → finding (HIGH if it touches the contract, a migration, money or personal data); the fix is the plan updated with the user's OK or the code brought back to the plan."* &&
		"$after" =~ ^Plan:\ docs/plans/[a-z0-9-]+\.md,\ step\ [0-9]+\ —\ .+$ ]]
	check "$a: the plan check is its own unless code-reviewer does it (draft → HIGH, criteria with their tests, scope) and the Plan line" $? "after Checks: $after"
	text=$(tr -s '[:space:]' ' ' <"$f")
	[[ "$text" == *'No `Plan:` line when `code-reviewer` does the plan check; without a plan it says `none` and why.'* &&
		"$text" != *'The `Plan:` line only when'* ]]
	check "$a: the report leaves the Plan line out only when code-reviewer does the plan check" $?
done
vac="$ROOT/skills/go-clean-architecture/reference/api/vacuum.yaml"
rules=$(grep -oP '^\s*Guard: vacuum — .* of `\K[a-z0-9-]+(?=`)' "$ROOT/agents/code-reviewer.md")
missing=$(for r in $rules; do grep -q "^  $r:\$" "$vac" || echo "$r"; done)
[[ -n "$rules" && -z "$missing" ]]
check "code-reviewer: the vacuum rule its example's Guard names is a rule of the reference vacuum.yaml" $? "rules: ${rules:-none}; missing: $missing"
out=$(grep -n 'revalidateTag(tag)' "$ROOT/agents/typescript-reviewer.md")
[[ -z "$out" ]]
check "typescript-reviewer: no example finding of what tsc already rejects (one-argument revalidateTag)" $? "$out"
cmds=$(fence "$ROOT/agents/security-reviewer.md" Procedure)
[[ $(wc -l <<<"$cmds") == 2 ]] && grep -qx 'cd web && pnpm audit --prod' <<<"$cmds" &&
	grep -q '^git diff HEAD | grep .*PRIVATE KEY' <<<"$cmds"
check "security-reviewer keeps pnpm audit and the secrets scan, its only commands" $? "$(tr '\n' ';' <<<"$cmds")"
cmds=$(fence "$ROOT/agents/database-reviewer.md" 'Gather context')
grep -q '^git diff --diff-filter=MRD .* -- backend/migrations$' <<<"$cmds" && ! grep -qv '^git diff ' <<<"$cmds" &&
	grep -qF 'EXPLAIN (ANALYZE, BUFFERS)' "$ROOT/agents/database-reviewer.md"
check "database-reviewer keeps the applied-migration diff and EXPLAIN, its only commands git diff" $? "$(tr '\n' ';' <<<"$cmds")"
scope=$(awk '/^## /{f = ($0 == "## Scope first"); next} f' "$ROOT/agents/seo-specialist.md" | tr -s '[:space:]' ' ')
[[ "$scope" == *'live check or a programmatic content review'* && "$scope" == *'`Checks:` line speaks only for the local'* &&
	"$scope" == *'`NOT VERIFIED`'* ]]
check "seo-specialist: in a live check or a content review the Checks line is about the local tree only" $?
[[ "$scope" == *'In a site audit, a live check or a programmatic content review the subject is what the caller named, not a diff: the Scope item bounds a change review.'* ]]
check "seo-specialist: in a site audit, a live check or a content review the subject is what the caller named, not a diff" $?
sp="$ROOT/skills/security-patterns/SKILL.md"
grep -qx '## Scanners (the gate and CI run them)' "$sp" && ! grep -q 'in the review)' "$sp" &&
	grep -q '^cd web && pnpm audit --prod .*# .*not in the gate: the security review runs it$' "$sp"
check "security-patterns: the scanners belong to the gate and CI; the review runs only pnpm audit" $?

# --- the review command (ecc-review-flow.md, AC15, AC16) -----------------------------------------
# Whole sentences, not words: a step that names the right things with the opposite meaning fails.
cr="$ROOT/commands/code-review.md" V='`${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify'
pre=$(sed -n '/^1\. /q;p' "$cr" | tr -s '[:space:]' ' ')
[[ "$pre" == *'For a PR, the review needs the PR'"'"'s tree: the ledger, the route, the reviewers'"'"' reads and probes see the working tree.'* &&
	"$pre" == *'When `git rev-parse HEAD` is not `gh pr view <number> --json headRefOid -q .headRefOid`, check the PR out first (`gh pr checkout <number>`); with uncommitted work in the tree, ask the user first. After step 5, switch back to the branch you were on. Then steps 1-5 work as written.'* ]]
check "code-review: before step 1, a PR is checked out when HEAD is not its head, after asking if work is uncommitted, and the branch comes back after step 5" $? "$pre"
s=$(step "$cr" 1)
[[ "$s" == "Run $V status\`. On \`NOT VERIFIED\`, run $V full\` once, yourself, before any reviewer starts, and read the status again. Not when the status says the last \`full\` or \`pre-pr\` run on this tree was FAIL or PARTIAL: that run is the gate. Not for a change of documents only (step 2): \`make docs-check\`, and \`ecc-plan check\` for a plan. A FAIL is fixed first: no review until the gate is green. With a PARTIAL the reviewers get the status as it is."* &&
	$(grep -c 'ecc-verify full' "$cr") == 1 ]]
check "code-review step 1 reads ecc-verify status and runs ecc-verify full once, before the reviewers, when not verified; not again after a FAIL or PARTIAL on this tree, not for documents only" $? "$s"
# The one gate run is step 1's; no other gate command or alias anywhere in the command.
L=$(grep -n 'ecc-verify full' "$cr" | cut -d: -f1) a=$(grep -n '^1\. ' "$cr" | cut -d: -f1) b=$(grep -n '^2\. ' "$cr" | cut -d: -f1)
out=$(rp outside "$cr" "${GATE[@]}" "${GATE_ALIASES[@]}" | grep -v -e '^no block$' -e "^${L:-x}: ")
[[ -n "$L" && -n "$a" && -n "$b" && "$L" -ge "$a" && "$L" -lt "$b" && -z "$out" ]]
check "code-review: no gate command but step 1's ecc-verify full" $? "$(tr '\n' ' ' <<<"$out")"
s=$(step "$cr" 2)
[[ "$s" == 'Run `${CLAUDE_PLUGIN_ROOT}/bin/ecc-review-route [<range>] --plan <plan.md> --step <n>`'* &&
	"$s" == *'from the project root, or with an absolute `--plan`: the plan'"'"'s path is read from the current directory.'* &&
	"$s" == *'a PR: `gh pr diff <number> --name-only` on stdin with `--paths`; a path: its changed and new files on stdin with `--paths`.'* &&
	"$s" == *'When its note starts with `# review: full — last step of the plan` (a `; marked: <reason>` may follow), the step ends the plan'"'"'s slice: run the script again with the range of the whole slice, as `ecc-review-route <base> --plan <plan.md> --step <n>`, `<base>` = the commit before the plan'"'"'s first step (one commit is diffed against the working tree, so uncommitted work counts),'* &&
	"$s" == *"and give the reviewers that range and every acceptance criterion of the plan, not only the step's."* &&
	"$s" == *'Exit 1 means no route'*'never fall back to a team of your own.'* &&
	"$s" == *'`# no changed paths` is not a passed review: check the range. `# documents only` gets no reviewer: run the documents check (`make docs-check`).' ]]
check "code-review step 2 runs ecc-review-route with the plan and the step; on the last step of a plan, the range of the whole slice and every criterion of the plan" $? "$s"
s=$(step "$cr" 3)
[[ "$s" == 'Start the reviewers it names, exactly those.'* &&
	"$s" == *'Run them in parallel, but at most two of `go-reviewer`, `database-reviewer` and `security-reviewer` at a time'* &&
	"$s" == *'A `Missing specialist:` line from `code-reviewer` is yours to decide: run that reviewer as well, or say in the report why not.' ]]
check "code-review step 3 runs the named reviewers, at most two of the Go ones at a time; a missing specialist is run or the report says why not" $? "$s"
[[ "$s" == *"Each brief gives the team (the script's lines), the changed paths the script read (new files included), the plan path, the step and its acceptance criteria (on the last step: every criterion of the plan), the range, the status output from step 1, who does the plan check — \`code-reviewer\` when it is in the team, otherwise the language reviewer (\`go-reviewer\`, \`typescript-reviewer\`) — and this line: \"If your \`ecc-verify status\` differs from the brief's only by a test file you didn't write (another reviewer's probe), take the brief's status, name that file and probe as usual.\""* ]]
check "code-review step 3: each brief gives the team, the changed paths, the plan, the step and its criteria, the range, the status and who does the plan check" $? "$s"
s=$(step "$cr" 4)
[[ "$s" == *'Start with the plan check'* &&
	"$s" == *'- `Later: step <n>`: one line added to the text of step n in the plan;'* &&
	"$s" == *"- \`Later: stage <stage>\`: one line where the project's \`CLAUDE.md\` says (a line that names a plan rather than a stage goes into that plan);"* &&
	"$s" == *'- `Noticed:`: a list of its own, defects that existed before the change, not findings of it;'* &&
	"$s" == *'- a probe a finding names under `NOT VERIFIED`: you run it after the gate;'* &&
	"$s" == *"- a \`Guard:\` other than \`none\`: the fix brief requires that guard in the same edit as the fix (a change to a check's config goes through the hook's question to the user), and the plan's \`Risks\` keeps one line for the finding, not its text."* ]]
check "code-review step 4: Later lines go into the step's text, the guard into the fix brief, one line stays in the plan" $? "$s"
s=$(step "$cr" 5) s6=$(step "$cr" 6)
[[ "$s" == "Run $V status\` again: reviewers change nothing but their probes, so a path it names that step 1 didn't is a probe file left behind. That holds after a VERIFIED status in step 1; after a PARTIAL the status lists every code path changed since the last pass (eight at most), so there the leftover is a test file in \`git status --short\` that the change doesn't contain. Delete it (the hook asks the user) and say so in the report."* && -z "$s6" ]]
check "code-review step 5 reads the status again (after a PARTIAL, the leftover probe comes from git status); the command has five steps" $? "$s"
[[ "$s" == *' Edit nothing but what steps 4 and 5 name: the `Later:` lines, the `Risks` line, a probe file left behind. Fix findings only when the user asks.' ]]
check "code-review ends with what it may edit: the Later lines, the Risks line, a leftover probe" $? "$s"
d=$(grep -m1 '^description:' "$cr") h=$(grep -m1 '^argument-hint:' "$cr")
[[ "$d" == *'with the reviewers ecc-review-route names'* && "$d" != *'across contract, Go, SQL, web and security'* && "$h" == *'step <n>'* ]]
check "/ecc:code-review: the description takes the team from ecc-review-route; the argument hint names the step" $? "$d | $h"
cw="$ROOT/agents/code-reviewer.md"
out=$(grep -n -i -E 'entry point|Specialists to run|which specialists|route the specialist|which specialist reviewers' "$cw")
s=$(step "$cw" 5)
[[ -z "$out" && "$s" == 'The team is not yours to choose: `ecc-review-route` named it, and the caller ran it.'* &&
	"$s" == *'add one line `Missing specialist: <reviewer> — <path:line and the concrete reason>`; the lead decides.'* ]] &&
	grep -qE '^Missing specialist: [a-z-]+ — [^ ]+:[0-9]+ — .+' "$cw"
check "code-reviewer: no entry point, no Specialists to run, may name a missing specialist" $? "$out | $s"
gr="$ROOT/commands/go-review.md" d=$(grep -m1 '^description:' "$ROOT/commands/go-review.md")
out=$(rp outside "$gr" "${GATE[@]}" "${GATE_ALIASES[@]}" | grep -v '^no block$')
t=$(tr -s '[:space:]' ' ' <"$gr")
[[ "$d" != *vet* && "$d" != *lint* && -z "$out" &&
	"$t" == *'Follow `/ecc:code-review` (`${CLAUDE_PLUGIN_ROOT}/commands/code-review.md`) as a whole (how it finds the plan, its five steps, its closing rule); one difference in step 2:'* &&
	"$t" == *'`${CLAUDE_PLUGIN_ROOT}/bin/ecc-review-route` gets the changed paths under `backend/`'* &&
	"$t" == *'The team is the reviewers it names, exactly those'* && "$t" == *'`code-reviewer` for a module boundary or a full review; without `code-reviewer`, `go-reviewer` does the plan check'* ]]
check "/ecc:go-review: /ecc:code-review as a whole, the team from ecc-review-route, no promise of vet or linter output" $? "$d | $out"

# --- the docs describe the review flow (ecc-review-flow.md step 9, AC17) -------------------------
# md <mode> <file> <text> : one piece of a Markdown file on one line. Modes: bullet (the top-level
# bullet that starts with `- **<text>`, up to the next top-level line), para (the paragraph that starts
# with <text>), section (from the heading `<text>` to the next heading of its level or above), row
# (the table row that starts with `| <text> |`).
md() {
	python3 -I -c '
import re, sys
mode, path, key = sys.argv[1:4]
lines, out = open(path, encoding="utf-8").read().split("\n"), []
for i, line in enumerate(lines):
    if mode == "bullet" and line.startswith("- **" + key):
        out = [line] + [l for l in __import__("itertools").takewhile(lambda l: l.startswith("  "), lines[i + 1:])]
    elif mode == "para" and line.startswith(key) and (i == 0 or not lines[i - 1].strip()):
        out = [line] + [l for l in __import__("itertools").takewhile(lambda l: l.strip(), lines[i + 1:])]
    elif mode == "section" and line == key:
        level = len(key) - len(key.lstrip("#"))
        rest = __import__("itertools").takewhile(lambda l: not re.match(r"#{1,%d} " % level, l), lines[i + 1:])
        out = [line] + list(rest)
    elif mode == "row" and line.startswith("| " + key + " |"):
        out = [line]
    if out:
        break
print(" ".join(" ".join(out).split()))' "$@"
}
wf="$ROOT/rules/workflow.md" rd="$ROOT/README.md"
w=$(md bullet "$wf" 'Review**')
[[ "$w" == *'`ecc-verify status` reads the ledger; on `NOT VERIFIED` the gate runs once, before any reviewer, and reviewers never run it.'* &&
	"$w" == *'`ecc-review-route` names the team from the changed paths and the plan step: exactly that team, never one of your own.'* &&
	"$w" == *'The review runs once per plan, after its last step, with the full team over the plan'"'"'s combined diff; no review after a single step, even one marked `Review: full — <reason>`: the mark and its reason go to the team.'* ]]
check "workflow rule names ecc-verify status and ecc-review-route; one review per plan, by the full team, which gets the marks" $? "$w"
d=$(md bullet "$wf" 'Done**')
[[ "$d" == *'green once per plan, after its last step, over the plan'"'"'s combined diff, and before a push; for a change without a plan, once at its end.'* &&
	"$d" == *'After the plan'"'"'s last step: gate → **Review** → one fix round → gate → commit.'* &&
	$(grep -c 'ecc:code-review' "$wf") == 1 && "$w" == '- **Review** (`/ecc:code-review`):'* ]]
check "workflow rule: Done is the gate once per plan; it hands over to the Review item, which alone names /ecc:code-review" $? "$d"
[[ "$d" == *'A step of a plan shows only the red and green runs of its packages'"'"' tests'*'is committed with a line that starts «НЕ ПРОВЕРЕНО:».'* &&
	"$d" == *'Where the project has `.githooks/pre-commit`, the commit itself runs `make principles` on what is staged'* &&
	"$d" == *'on a refusal fix the cause, never the check.'* &&
	"$d" == *'A mutant pass (breaking the code on purpose to see which test notices) runs only with the user'"'"'s consent for that plan.'* ]]
check "workflow rule: a step ends with its tests and a commit that says what wasn't checked; the commit runs the principles; mutants only by consent" $? "$d"
# The old order, gate and review at every step, must not come back in any text an agent or a user reads.
out=$(grep -rnE 'once per step|then the full gate|passes /ecc:verify and is reviewed|last step gets the full review|last step of a plan get the full|per step:$' \
	"$ROOT"/{agents,commands,rules,skills,examples} "$ROOT/STACK.md" "$ROOT/README.md" --include='*.md')
[[ -z "$out" ]]; check "no text orders the gate or the review after every step" $? "$out"
[[ "$w" == *'A finding'"'"'s `Guard:` (a lint rule or a test) lands in the same edit as its fix; `Later: step <n>` goes into that step of the plan, `Later: stage <stage>` where the project'"'"'s `CLAUDE.md` says.'* ]]
check "workflow rule: a finding's Guard lands in the fix's edit; Later lines go to the plan step or where CLAUDE.md says" $? "$w"
# The Scope wording is the block's (each reviewer has it), in the rule and, translated, in the README.
SCOPE='and the unchanged code it calls or relies on, as far as the diff reaches it'
out=$(for f in "$ROOT"/agents/*-reviewer.md "$ROOT/agents/seo-specialist.md"; do
	[[ "$(rp item "$f" Scope)" == *"$SCOPE"* ]] || echo "$(basename "$f")"
done)
[[ -z "$out" && "$w" == *"Reviewers review the diff (or the range they were given) $SCOPE;"* &&
	"$(tr -s '[:space:]' ' ' <"$rd")" == *'смотрят дифф (или данный им диапазон) и неизменённый код, который он вызывает или на который опирается, — насколько до него доходит дифф.'* ]]
check "workflow rule and README take the Scope wording from the Review protocol block" $? "$out | $w"
[[ "$w" == *'a reviewer'"'"'s probe is two hook questions to the user (writing the test and deleting it).'* &&
	"$(tr -s '[:space:]' ' ' <"$rd")" == *'Проба ревьюера — это два вопроса хука вам: запись теста и его удаление.'* ]]
check "workflow rule and README: a reviewer's probe is two hook questions to the user (writing and deleting the test)" $? "$w"
r=$(md row "$rd" 'Скрипты (`bin/`)') a=$(md row "$rd" 'Агенты')
[[ "$r" == *'`ecc-review-route` (состав ревью по изменённым путям и шагу плана)'* && "$a" == *'`code-reviewer`'* && "$a" != *маршрутизатор* ]]
check "README lists ecc-review-route; code-reviewer is no longer the router" $? "$r | $a"
[[ "$r" == *'`ecc-plan` (структура плана, утверждение, отметка шага, вид ревью шага)'* ]]
check "README table: ecc-plan gives the step's review kind" $? "$r"
p=$(md para "$rd" 'Журнал хранится')
[[ "$p" == *'`ecc-verify status` ничего не запускает и журнал не пишет: `VERIFIED`, если последний проход `full` или `pre-pr` был на этом дереве, иначе `NOT VERIFIED: <причина>`.'* ]]
check "README ledger paragraph: the status mode reads the ledger and runs nothing" $? "$p"
rv=$(md section "$rd" '## Ревью')
[[ "$rv" == *'`Review: full — <причина>`'* && "$rv" == *'`ecc-plan review`'* && "$rv" == *'строкой `Guard:`'* &&
	"$rv" == *'`Later: step <n>`'* && "$rv" == *'`Later: stage <этап>`'* && "$rv" == *'`Noticed:`'* ]]
check "README review section: the full-review mark, ecc-plan review, Guard, Later and Noticed lines" $? "$rv"
[[ "$rv" == *'`[`…`]` — класс символов: каталог `[city]` пишут `\[city\]`'* &&
	"$rv" == *'Пробелы в маске значимы: внутри маски пробел совпадает с пробелом в пути, а пробел на краю маски — ошибка (выход 1).'* &&
	"$rv" == *'С `--paths` внутри репозитория git скрипт тоже читает файл проекта; вне репозитория действуют только его правила.'* ]]
check "README: the paths file's mask syntax ([…] a class, spaces significant, --paths reads it inside git)" $? "$rv"
g=$(md row "$rd" '`guard-edit.sh`') dv=$(md section "$rd" '## Разработка плагина')
[[ "$rv" == *'поэтому это конфигурация проверки: его правку хук спрашивает у вас'* && "$g" == *'`.claude/review-routes.tsv`'* &&
	"$dv" == *'`ecc-review-route`'* && "$dv" == *'`ecc-plan review`'* && "$dv" == *'`ecc-verify status`'* &&
	"$dv" == *'`.claude/review-routes.tsv` как конфигурация проверки'* ]]
check "README: the paths file is check config the hook asks about; the development section names what the tests cover" $? "$g | $dv"
m=$(md row "$ROOT/skills/verification-loop/SKILL.md" '`status`') h=$(grep -m1 '^argument-hint:' "$ROOT/commands/verify.md")
[[ "$m" == *'reads the ledger'* && "$m" == *'`NOT VERIFIED: <reason>`'* && "$h" == *'| status]'* ]] &&
	grep -qF -- '- `status` runs no check and writes nothing to the ledger:' "$ROOT/commands/verify.md"
check "verification-loop has a status mode row; /ecc:verify takes status" $? "$m | $h"
c=$(md section "$ROOT/examples/docs/adr/0000-record-architecture-decisions.md" '### Confirmation')
[[ "$c" == *'The full review team (`code-reviewer` in it) reports a hard-to-reverse change that has no ADR: it reviews a plan once, after its last step, and looks hardest at the steps marked `Review: full — <reason>`, so a step with such a change gets that mark.'* ]]
check "ADR example: only the full review team promises the ADR check" $? "$c"
c=$(md section "$ROOT/examples/project-CLAUDE.md" '## Workflow')
[[ "$c" == *'`Later: stage <stage>` lines from a review go to the **Review notes** section at the end of that stage'"'"'s card'* &&
	"$c" == *'a stage that already has a plan gets them in its plan.'* ]]
check "project CLAUDE.md example names the place for Later: stage lines" $? "$c"

# --- module documents are capability cards; principles are checks ---------------------------------
# cards <backend dir> : what is wrong with the module documents there, a line each. The same rules as
# the template's: who may do it, names from the code only in «Проверки», tests that exist and say above
# them, beginning with their name, which rule they hold.
cards() {
	python3 -I -c '
import glob, os, re, sys
root, tests = sys.argv[1], {}
for path in glob.glob(root + "/**/*_test.go", recursive=True):
    lines = open(path, encoding="utf-8").read().split("\n")
    for i, line in enumerate(lines):
        m, j = re.match(r"func ((?:Test|Fuzz)\w+)\(", line), i
        while m and j and lines[j - 1].startswith("//"):
            j -= 1
        if m:
            tests[m.group(1)] = tests.get(m.group(1), False) or lines[j].startswith("// " + m.group(1))
docs = sorted(glob.glob(root + "/internal/*/CLAUDE.md"))
if not docs:
    print("no module documents under " + root)
for path in docs:
    mod, text = os.path.basename(os.path.dirname(path)), open(path, encoding="utf-8").read()
    if len(text) > 15000:
        print(mod + ": over 15 000 characters")
    for head in re.findall(r"^## (Glossary|Public API|Events|Invariants|Data|Depends on)$", text, re.M):
        print(mod + ": the old section " + head)
    m = re.search(r"^## Возможности\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    found = re.split(r"^### ", m.group(1), flags=re.M)[1:] if m else []
    if not found:
        print(mod + ": no cards under «Возможности»")
    for card in found:
        title, _, body = card.partition("\n")
        prose, _, checks = body.partition("- **Проверки:**")
        named = re.findall(r"`(\w+)`", checks)
        if not re.search(r" \(.+\)$", title):
            print(mod + ": «" + title + "» does not say who")
        if "`" in title + prose:
            print(mod + ": «" + title + "» has a name from the code outside «Проверки»")
        if not named:
            print(mod + ": «" + title + "» names no test")
        for t in named:
            if t not in tests:
                print(mod + ": no test " + t)
            elif not tests[t]:
                print(mod + ": " + t + " has no comment that begins with its name")' "$1"
}
REFB="$ROOT/skills/go-clean-architecture/reference/backend"
out=$(cards "$REFB"); [[ -z "$out" ]]
check "the reference modules' documents are cards: who, no names from the code outside «Проверки», tests that exist and say what they hold" $? "$out"
# The check itself must bite: one document with every mistake.
B=$(mktemp -d) && mkdir -p "$B/internal/bad"
printf 'package bad\n\nfunc TestSilent(t *testing.T) {}\n' >"$B/internal/bad/bad_test.go"
printf '# bad module\n\n## Invariants\n\n## Возможности\n\n### Без роли\nЗовёт `Handle`.\n- **Проверки:** `TestGone`, `TestSilent`.\n\n### Без теста (все)\nНичего.\n\n## Личные данные\n' >"$B/internal/bad/CLAUDE.md"
out=$(cards "$B") && rm -r "$B"
[[ "$out" == *'old section Invariants'* && "$out" == *'does not say who'* && "$out" == *'outside «Проверки»'* &&
	"$out" == *'no test TestGone'* && "$out" == *'TestSilent has no comment'* && "$out" == *'names no test'* && $(wc -l <<<"$out") == 6 ]]
check "the check of the cards finds each of six mistakes" $? "$out"
tpl="$ROOT/examples/module-CLAUDE.md"
missing=$(for s in '## Purpose' '## Возможности' '## Личные данные' '## Легко спутать' '## Ловушки' '## Связи' '## Commands'; do
	grep -qxF "$s" "$tpl" || echo "no '$s'"
done
grep -nE '^## (Glossary|Public API|Events|Invariants|Data|Depends on|Profile)$' "$tpl"
for i in Исключения Нюансы 'Ещё не готово' Почему Проверки; do grep -qF -- "- **$i:**" "$tpl" || echo "no item $i"; done)
[[ -z "$missing" ]]; check "the module template is the card format, without the old sections" $? "$missing"
# One description of the format, in the skill; the others point at it by its heading.
grep -qxF "## The module's document: capability cards" "$ROOT/skills/go-clean-architecture/SKILL.md"
check "go-clean-architecture describes the module's document" $?
# Cards are the only format, in every project (the user's decision, 2026-12-20): a file that is still
# a list gets a card for what is new, and the user is offered the rewrite of the rest.
s=$(md section "$ROOT/skills/go-clean-architecture/SKILL.md" "## The module's document: capability cards")
[[ "$s" == *'It is the only format, in every project'* && "$s" == *'Nothing is added to its old sections'* &&
	"$s" == *'a test with a comment for every rule that has none'* && "$s" == *'never a silent deletion'* ]]
check "the skill: cards are the only format, and what becomes of a file that is still a list" $? "$s"
out=$(for f in "$ROOT"/README.md "$ROOT"/STACK.md "$ROOT"/agents/*.md "$ROOT"/commands/*.md "$ROOT"/skills/*/SKILL.md "$ROOT"/rules/*.md "$ROOT"/examples/*.md; do
	tr -s '[:space:]' ' ' <"$f" | grep -oiE "(another|an older|the project's|that) format|keeps? (its|that|the old) format|the format (the root|is the project's)|by default,? capability cards|сохраняет свой формат|какой формат назван" | sed "s|^|${f#"$ROOT"/}: |"
done)
[[ -z "$out" ]]; check "no text lets a project or a module keep another format" $? "$out"
missing=$(for f in agents/{architect,planner,tdd-guide,doc-updater}.md skills/tdd-workflow/SKILL.md rules/workflow.md STACK.md; do
	[[ "$(tr -s '[:space:]' ' ' <"$ROOT/$f")" == *"\"The module's document\""* ]] || echo "$f"
done)
[[ -z "$missing" ]]; check "whoever writes or plans a card points at that section" $? "$(tr '\n' ' ' <<<"$missing")"
out=$(for f in "$ROOT"/agents/*.md "$ROOT"/commands/*.md "$ROOT"/skills/*/SKILL.md "$ROOT"/rules/*.md "$ROOT/STACK.md" "$ROOT"/examples/*.md "$ROOT"/examples/docs/architecture/*.md; do
	tr -s '[:space:]' ' ' <"$f" | grep -oiE "glossary(, |\.md. into it| moves?| section moves)(public API|)|moves? (the module's|its) terms|its terms move|terms move to|the template's headings?|its headings and their order|same headings in every module|its \"Invariants\"|invariants, data" | sed "s|^|${f#"$ROOT"/}: |"
done)
[[ -z "$out" ]]; check "no text asks for the old module document (its own glossary, public API, invariants, data)" $? "$out"
# The card is approved with the plan, lands before the test, and the review reads it.
pl=$(tr -s '[:space:]' ' ' <"$ROOT/agents/planner.md") pt="$ROOT/examples/docs/plans/TEMPLATE.md"
[[ "$pl" == *'`Card: «<capability> (<who>)» — <new, or what changes>`'* && "$pl" == *'They approve it with the plan, before any code'* ]] &&
	grep -qE '^  Card: «.+»' "$ROOT/agents/planner.md" && grep -qE '^  Card: «.+» — ' "$pt" &&
	[[ "$(step "$ROOT/commands/plan.md" 4)" == *'Show every `Card:` line in full'*'before the code'* ]]
check "planner, plan template and /ecc:plan: a step names the card it changes, and the user approves its words before the code" $?
[[ "$(step "$ROOT/agents/tdd-guide.md" 3)" == *'put it into the module'"'"'s `CLAUDE.md` before the first test'* ]]
check "tdd-guide: the card comes before the first test" $? "$(step "$ROOT/agents/tdd-guide.md" 3)"
s=$(step "$ROOT/agents/code-reviewer.md" 4)
[[ "$s" == *'changed and the card didn'"'"'t, or the card promises what the code doesn'"'"'t do → HIGH'* &&
	"$s" == *'A new exception, a looser rule or a removed probe that the user hasn'"'"'t decided (the plan'"'"'s "Decisions", an accepted ADR) → HIGH: it blocks'* ]] &&
	grep -qE '^Checks changed: ' "$ROOT/agents/code-reviewer.md" &&
	[[ "$(step "$ROOT/commands/code-review.md" 4)" == *'- `Checks changed:` from `code-reviewer`: quoted in full'* ]]
check "code-reviewer: the card against the behavior; every change of a check is listed, a new exception without the user's decision blocks" $? "$s"
s=$(step "$ROOT/commands/learn.md" 2)
[[ "$s" == *'a closed list of exceptions with a reason each, and a probe'*'Then no document repeats it.'* && "$s" == *'a test whose comment says which rule and why'* ]]
check "/ecc:learn: a principle becomes a check, a module's rule a test and its card" $? "$s"
s5=$(step "$ROOT/skills/setup-project/SKILL.md" 5) s6=$(step "$ROOT/skills/setup-project/SKILL.md" 6)
[[ "$(step "$ROOT/skills/setup-project/SKILL.md" 2)" == *'the project'"'"'s own decisions win'* && "$s5" == *'stay in `docs/architecture/glossary.md`'* &&
	"$s5" == *'becomes cards too'*'offer the rewrite as a plan of its own'* && "$s6" == *'`git config core.hooksPath .githooks`'*'the guards refuse this command to every session'* ]]
check "setup-project: the project's decisions stay, the glossary stays common, an old document becomes cards with the user's yes, the commit hook is theirs to switch on" $? "$s5 | $s6"
r=$(md row "$rd" '`doctor.sh`') c=$(md section "$rd" '## Документы модулей и принципы')
[[ "$r" == *'git не запускает `.githooks/pre-commit`'* && "$c" == *'строка `Card:` шага'* && "$c" == *'`Checks changed:`'* &&
	"$c" == *'новое исключение решаете вы'* && "$c" == *'Другого формата нет'* && "$c" == *'Сами проверки плагин не ставит'* ]]
check "README: the commit hook in the doctor row; a section on module documents and principles" $? "$r | $c"

echo "--- $pass passed, $fail failed"
[[ $fail == 0 ]]
