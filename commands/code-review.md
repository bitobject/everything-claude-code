---
description: Review a change (uncommitted, a git range or a PR) against its plan step with the reviewers ecc-review-route names from the changed paths and the plan; the checks come from the ledger. Findings by severity with file:line, a fix and a guard.
argument-hint: "[git range | PR number | path] [docs/plans/<slug>.md step <n>]"
---

Review: $ARGUMENTS (if empty: the uncommitted changes, new files included).

The plan and its step: those in the arguments; otherwise the plan the change edits (it ticks the
step it implements); otherwise an approved plan whose steps name the changed files. If more than
one could apply, ask which with AskUserQuestion. A small change in one module may have no plan;
say so.

When: the project's `.claude/rules/workflow.md` decides. By default a plan is reviewed once, after its
last step, by the full team and over its whole diff. A single step gets no review of its own, even one
marked `Review: full — <reason>`: the mark and its reason go into the briefs of that one review. A
change without a plan is reviewed when it is finished.

For a PR, the review needs the PR's tree: the ledger, the route, the reviewers' reads and probes
see the working tree. When `git rev-parse HEAD` is not
`gh pr view <number> --json headRefOid -q .headRefOid`, check the PR out first
(`gh pr checkout <number>`); with uncommitted work in the tree, ask the user first. After step 5,
switch back to the branch you were on. Then steps 1-5 work as written.

1. Run `${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify status`. On `NOT VERIFIED`, run
   `${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify full` once, yourself, before any reviewer starts, and
   read the status again. Not when the status says the last `full` or `pre-pr` run on this tree
   was FAIL or PARTIAL: that run is the gate. Not for a change of documents only (step 2):
   `make docs-check`, and `ecc-plan check` for a plan. A FAIL is fixed first: no review until the
   gate is green. With a PARTIAL the reviewers get the status as it is.
2. Run `${CLAUDE_PLUGIN_ROOT}/bin/ecc-review-route [<range>] --plan <plan.md> --step <n>` (without
   a plan, without the two options) from the project root, or with an absolute `--plan`: the
   plan's path is read from the current directory. The range: none for uncommitted changes; a git
   range as given; a PR: `gh pr diff <number> --name-only` on stdin with `--paths`; a path: its
   changed and new files on stdin with `--paths`. When its note starts with
   `# review: full — last step of the plan` (a `; marked: <reason>` may follow), the step ends the
   plan's slice: run the script again with the range of the whole slice, as
   `ecc-review-route <base> --plan <plan.md> --step <n>`, `<base>` = the commit before the plan's
   first step (one commit is diffed against the working tree, so uncommitted work counts), and
   give the reviewers that range and every acceptance criterion of the plan, not only the step's.
   Exit 1 means no route (the plan can't answer, a bad
   `.claude/review-routes.tsv`): fix the cause, never fall back to a team of your own.
   `# no changed paths` is not a passed review: check the range. `# documents only` gets no
   reviewer: run the documents check (`make docs-check`).
3. Start the reviewers it names, exactly those. Each brief gives the team (the script's lines),
   the changed paths the script read (new files included), the plan path, the step and its
   acceptance criteria (on the last step: every criterion of the plan), the range, the status
   output from step 1, who does the plan check — `code-reviewer` when it is in the team, otherwise
   the language reviewer (`go-reviewer`, `typescript-reviewer`) — and this line: "If your
   `ecc-verify status` differs from the brief's only by a test file you didn't write (another
   reviewer's probe), take the brief's status, name that file and probe as usual." Run them in
   parallel, but at most two of `go-reviewer`, `database-reviewer` and `security-reviewer` at a
   time: their Go probes don't fit in memory together. A `Missing specialist:` line from
   `code-reviewer` is yours to decide: run that reviewer as well, or say in the report why not.
4. Merge the reports into one list by severity, deduplicated, each finding with file:line, the
   concrete failure, the fix and its `Guard:`. Start with the plan check (each criterion: met, with
   the test that proves it; not met; or not part of this change). Then:
   - `Checks changed:` from `code-reviewer`: quoted in full, also when it is `none`. A new exception or
     a looser check the user hasn't decided is a question for them, not something to wave through;
   - `Later: step <n>`: one line added to the text of step n in the plan;
   - `Later: stage <stage>`: one line where the project's `CLAUDE.md` says (a line that names a
     plan rather than a stage goes into that plan);
   - `Noticed:`: a list of its own, defects that existed before the change, not findings of it;
   - a probe a finding names under `NOT VERIFIED`: you run it after the gate;
   - a `Guard:` other than `none`: the fix brief requires that guard in the same edit as the fix
     (a change to a check's config goes through the hook's question to the user), and the plan's
     `Risks` keeps one line for the finding, not its text.

   End with a verdict: BLOCK / APPROVE WITH NITS / APPROVE.
5. Run `${CLAUDE_PLUGIN_ROOT}/bin/ecc-verify status` again: reviewers change nothing but their
   probes, so a path it names that step 1 didn't is a probe file left behind. That holds after a
   VERIFIED status in step 1; after a PARTIAL the status lists every code path changed since the
   last pass (eight at most), so there the leftover is a test file in `git status --short` that
   the change doesn't contain. Delete it (the hook asks the user) and say so in the report.

Edit nothing but what steps 4 and 5 name: the `Later:` lines, the `Risks` line, a probe file left
behind. Fix findings only when the user asks.
