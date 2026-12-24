---
description: Run the full quality gate for the change (make check - pinned tools, generate-check, tidy, fmt, vet, golangci-lint, go-arch-lint and its policy probes, contract lint, migration checks, race tests, govulncheck, go fix; web typecheck, lint, tests, build) and report PASS/FAIL with real output.
argument-hint: "[quick | full | pre-pr | status] [--fresh]"
---

Run the gate with the plugin's script, in mode $ARGUMENTS (if empty: `full`):

```bash
${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify full     # or: quick | pre-pr | status
```

- It runs the project's own targets for every half of the repository (code committed during the
  work counts too; only `quick` limits itself to the halves that differ from HEAD): each target of
  `make check` in order, stopping at the first failure (`make check` as one step when it has a
  recipe of its own; `pre-pr`: `make ci`), and `pnpm check` in `web/`. Then it checks the change for
  files that don't belong (`.env`, dumps, `bin/`, `node_modules/`). A half that exists but ran no
  check is a FAIL, never a PASS.
- `status` runs no check and writes nothing to the ledger: `VERIFIED` (exit 0) when the last
  `full` or `pre-pr` pass ran on this tree, otherwise `NOT VERIFIED: <reason>` (exit 1).
  `/ecc:code-review` and its reviewers read it instead of running the gate.
- After a FAIL, run the same command again: on the same code (documents aside), with the same tools
  and `TEST_DATABASE_URL` set or unset as before, it keeps the steps that passed in the last 12
  hours and runs the failed one and the rest. The table marks a kept step `lint ✓ (earlier)`: quote
  it that way. `full --fresh` (or `pre-pr --fresh`) runs everything; after a PASS a rerun does too.
- `make check` runs the race tests: give the Bash call a long timeout (600000 ms), or run it in the
  background and wait for it.
- The script prints the report table, the Go test mode (with PostgreSQL or `-short`) and the last
  lines of the failing check. It records the result in the ledger, which the Stop gate and the
  status line read. Exit codes: 0 PASS, 1 FAIL, 3 PARTIAL, 2 usage.
- PARTIAL means "not verified": either the Go tests ran without `TEST_DATABASE_URL` although
  database code changed since the last full pass (SQL, migrations, adapters, workers, wiring, or a
  package whose tests use `pgtest`), or the tree changed while the checks ran. Set
  `TEST_DATABASE_URL` (README of the reference) and run again, or put a line in the report that
  starts with `NOT VERIFIED:` and gives the reason.
- Report what the script printed: quote the failing lines, don't paraphrase them. Only PASS of
  `full` or `pre-pr` lets you say the change is done.
- Never make a check pass by weakening it (skipping tests, loosening lint, `//nolint` without a
  reason, editing a check's configuration). If a check looks wrong, stop and say so. The guards ask
  the user before a check's configuration or an existing test's assertions change.
- The `verification-loop` skill explains what each check does and how to read the failures.
