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
# The model table is the user's: design and every review on the heavy model, implementation on the
# mid one, mechanics on the cheap one (hooks/scripts/guard-agent.sh keeps callers from overriding it).
HEAVY="fable|xhigh" MID="opus|high" CHEAP="sonnet|high"
expect() { # expect <agent> -> "<disallowedTools>|<skills>|<model>|<effort>", lists sorted and comma-separated
	case "$1" in
	code-reviewer) echo "$REVIEW|openapi-contract-first|$HEAVY" ;;
	go-reviewer) echo "$REVIEW|go-clean-architecture,golang-patterns|$HEAVY" ;;
	database-reviewer) echo "$REVIEW|postgres-patterns|$HEAVY" ;;
	typescript-reviewer) echo "$REVIEW|nextjs-patterns|$HEAVY" ;;
	security-reviewer) echo "$REVIEW|security-patterns|$HEAVY" ;;
	seo-specialist) echo "$REVIEW|seo|$HEAVY" ;;
	architect | planner) echo "Agent|go-clean-architecture|$HEAVY" ;;
	tdd-guide) echo "Agent|go-clean-architecture,tdd-workflow|$MID" ;;
	e2e-runner | refactor-cleaner) echo "Agent||$MID" ;;
	go-build-resolver | build-error-resolver | doc-updater) echo "Agent||$CHEAP" ;;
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
# outside (`<line>: <pattern>` for each match outside the block; "no block" without one).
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
sp="$ROOT/skills/security-patterns/SKILL.md"
grep -qx '## Scanners (the gate and CI run them)' "$sp" && ! grep -q 'in the review)' "$sp" &&
	grep -q '^cd web && pnpm audit --prod .*# .*not in the gate: the security review runs it$' "$sp"
check "security-patterns: the scanners belong to the gate and CI; the review runs only pnpm audit" $?

echo "--- $pass passed, $fail failed"
[[ $fail == 0 ]]
