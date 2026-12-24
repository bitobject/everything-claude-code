---
name: verification-loop
description: The quality gate for this stack — what to run, in which order, for the Go backend (make check - pinned tools, generate-check, tidy, gofmt, vet, golangci-lint, go-arch-lint and its policy probes, contract lint, migration checks, race tests with or without PostgreSQL, govulncheck, go fix; make ci adds shuffled tests and the breaking-change gate) and the Next.js web (typecheck, lint, tests, build), and how to report. Use before saying a change is done, before a commit or PR, and after refactors.
---

# Verification loop

"Done" means the gate passed on the real code, and the report shows the real output.
If the project has `make check` / `pnpm check`, those are the gate — run them, not a subset.

## What runs when

The project's `.claude/rules/workflow.md` decides; the plugin's copy of that rule says:

| When | What | Who runs it |
|---|---|---|
| a step of a plan | the red and green runs of the tests of the packages it changed; the commit message has a `NOT VERIFIED:` line | the implementing agent |
| every commit | `make principles` through `.githooks/pre-commit`, on what is staged: what no commit may break (layers, module borders, rights and isolation, contract rules, linters, the format of the module documents, and the probes those checks must catch); a commit of documents or `web/` only gets `make docs-check` | git; nobody runs it by hand first |
| after the plan's last step, at the end of a change without a plan, before a push | the whole gate, `ecc-verify full`, over the combined diff; then the review, one fix round and the gate again | the lead |

A project without `make principles` has no check at the commit: say so instead of assuming it. One
that has `.githooks/pre-commit` needs it switched on once per clone, by the user
(`git config core.hooksPath .githooks`): until then commits go unchecked, and the session's first
message says it.

Run it with the plugin's script. It runs the Backend list below (through `make check`), the web
`pnpm check` (and `build` in `pre-pr`) and the file hygiene, and prints one report; the e2e run,
the security scans and the review of the diff stay with you:

```bash
${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify full    # quick | full (default) | pre-pr | status; long Bash timeout or background
```

The script records each run in the ledger (`.git/ecc/`, never committed): mode, result, and the
hash of the working tree it ran on. In a repository set up by `/ecc:setup-project`, the Stop hook
compares the current tree with the last full pass. If code changed since then, Claude is sent back,
up to twice in a row, to verify or to write a line that starts with `NOT VERIFIED:` and the reason;
then the turn ends and only the status line shows the state. The same applies to a subagent's
report.
After a FAIL a rerun of the same mode on the same code keeps the steps that passed (marked
`(earlier)` in the table, for 12 hours) and runs the rest, so a flaky step costs only itself and
what follows it; `--fresh` runs everything.
The status line (`bin/ecc-statusline`) shows the same state to the user. Only `ecc-verify` writes
the ledger.

## Modes

| Mode | When | Runs |
|---|---|---|
| `quick` | while iterating | build + vet/typecheck + the tests of the packages you touched |
| `full` (default) | after a plan's last step, after its fix round, at the end of a change without a plan | everything below for every half of the repository |
| `pre-pr` | before a PR | `make ci` and the web build; then, by hand, the security scans and a review of the diff |
| `status` | before a review, or to see the state | no check: reads the ledger — `VERIFIED` when the last `full` or `pre-pr` pass ran on this tree, else `NOT VERIFIED: <reason>` |

## Backend, in order — stop at the first failure and fix it

`make check` from the repository root runs exactly this (reference `Makefile`):

```bash
make tools-check        # Go and backend/bin tools are the pinned versions (fix: make tools)
make generate-check     # OpenAPI server + sqlc regenerated, no diff
make tidy-check         # go mod tidy -diff
make fmt-check          # gofmt -l
make vet                # go vet ./...
make lint               # golangci-lint (.golangci.yml); LINT_FLAGS=--concurrency=1 on a small machine
make arch               # go-arch-lint: the dependency rule
make arch-policy        # go-arch-lint must report probes of forbidden imports (entity/contract → platform, entity → usecase, a module → another module's internals)
make api-lint           # vacuum: the contract rules (api/vacuum.yaml)
make migrations-check   # no migration version twice; in CI, no timestamp-named file left
make migrations-lint    # squawk: locks, rewrites, unsafe statements
make test               # go test -race; with TEST_DATABASE_URL every test, without it -short
make vuln               # govulncheck: reachable vulnerabilities
make fix-check          # go fix -diff: modernizers have nothing left
```

`make ci` (what CI runs) = `make check` with `-shuffle=on` and the PostgreSQL tests (CI sets
`TEST_DATABASE_URL`, so a missing database fails), then `make api-breaking` (oasdiff against
`origin/main`).

The report says which test mode ran: **with PostgreSQL** (every test) or **`-short`** (the
repository, end-to-end and worker-wiring tests skipped). A change to SQL, migrations, adapters,
workers or wiring is not done on `-short`: run it with a database (README of the reference) or
say plainly that those tests didn't run.

## Web (`web/`), in order

`pnpm check` is the web's definition of done (`coding-standards` skill): typecheck
(`next typegen && tsc --noEmit`), lint (typed rules, boundaries, accessibility), format, tests,
knip, then `pnpm build` (it calls the Go API: start it first). Around it:

```bash
pnpm generate:api && git diff --exit-code src/lib/api/   # client matches the contract
pnpm check
pnpm e2e                                   # pre-pr, or when a user journey changed (production build + Go)
```

On a machine with little memory, run the heavy steps one at a time and give Node more heap if a
step is killed (`NODE_OPTIONS=--max-old-space-size=1024`); say so in the report.

## Always

- `git status --short` and `git diff --stat HEAD`: only intended files changed; no `.env`,
  dumps, `bin/`, `node_modules`, coverage output.
- No debug output left (`fmt.Print*`, `console.log`) — the Stop hook checks added lines.
- No secrets: `git diff HEAD | grep -nEi '(secret|token|password|api[_-]?key|PRIVATE KEY)'`.
- Tests that changed expectations: each one is explained by a requirement change, not by
  "made it pass".

## Report

`ecc-verify` prints the table; quote it, don't retype it:

```
VERIFICATION (full): FAIL

backend  tools-check ✓  generate-check ✓  tidy-check ✓  fmt-check ✓  vet ✓  lint ✗  arch –  …
web      check ✓
hygiene  files ✓

Failures:
- backend lint (make lint), exit 2, last lines:
    internal/leads/usecase/assign.go:31:2: forbidigo: use of `time.Now` forbidden …
```

Then say what you do about each failure (fixing now, or why not). A report has one of three
outcomes:
- **done**: `ecc-verify full` (or `pre-pr`) printed PASS on the current tree, quoted;
- **NOT VERIFIED**: a line that starts with `NOT VERIFIED:` (or `НЕ ПРОВЕРЕНО:`), then what didn't
  run or failed and why (no database, a check you couldn't fix, the user asked to stop). PARTIAL
  from the script is this outcome. The Stop gate looks for that line, not for the words inside a
  sentence;
- **blocked**: what decision or access you need; when code changed, the report has the
  `NOT VERIFIED:` line too.

Don't round "2 lint warnings" to "lint OK", and never make a check pass by weakening it (skips,
`//nolint` without a reason, loosened config, deleted tests, one more entry in a closed list of
exceptions, a removed probe). If a check itself looks wrong, or the code needs an exception, stop and
ask: that is the user's decision.
