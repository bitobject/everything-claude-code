---
description: Review Go changes in backend/ only — dependency rule, idiomatic Go 1.27, errors, concurrency, tests — with go-reviewer and the specialists ecc-review-route adds; the checks come from the ledger.
argument-hint: "[git range | package path] [docs/plans/<slug>.md step <n>]"
---

Review the Go changes in backend/: $ARGUMENTS (if empty: the uncommitted ones, new files included).

Follow `/ecc:code-review` (`${CLAUDE_PLUGIN_ROOT}/commands/code-review.md`) as a whole (how it
finds the plan, its five steps, its closing rule); one difference in step 2:
`${CLAUDE_PLUGIN_ROOT}/bin/ecc-review-route` gets the changed paths under `backend/` (or under the
package path given) on stdin, with `--paths`. The team is the reviewers it names, exactly those:
`go-reviewer`, the specialists its paths call for (`database-reviewer`, `security-reviewer`),
`code-reviewer` for a module boundary or a full review; without `code-reviewer`, `go-reviewer`
does the plan check.
