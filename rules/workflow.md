# Workflow (all files)

Loaded every session; keep it short. Plugin commands are namespaced `/ecc:<name>`.

- **Non-trivial work** (new behavior, a contract change, several files): `/ecc:plan` first (it writes
  `docs/plans/<slug>.md`) and wait for the user's "go". Design questions (boundaries, data model, new
  dependency): `architect` agent; hard-to-reverse decisions get an ADR in `docs/adr/`.
- **Models.** The lead designs, plans, briefs and accepts; agents run on the model and effort of
  their definitions (plugin `agents/*.md`): design and every review on `fable`, implementation
  (`tdd-guide`, `e2e-runner`, `refactor-cleaner`) on `opus`, mechanics (`*-build-resolver`,
  `doc-updater`) on `sonnet`. Never pass `model` or `effort` to a plugin agent (`ecc:<name>` or its
  bare name); a built-in agent gets an explicit `model` outside the heavy family (`fable`,
  `mythos`; `sonnet`/`haiku` for lookups); no forks. The lead changes at most 20 lines of code and
  tests per commit itself, with Edit or Write (its writes of code through the shell are refused);
  the budget is per commit and renews with the next commit once the charged files are committed;
  amending or resetting doesn't renew it — a bigger fix goes to the implementing agent with the
  exact list of findings. When the heavy model hits its usage limit (the error is in this session:
  the session's own limit error, or the failure notification of an agent run in the background),
  the heavy roles run on the latest `opus` with effort `max` until the limit resets: call the agent
  with exactly `model: opus` and `effort: max` — the guard allows this override only then. Hooks
  enforce this and guard the settings switches, the marker and the installed plugin: after
  installation only the user changes the plugin; the lead prepares a change in a copy. Only the user
  changes the table or lifts a limit.
- **What the guards don't cover**: they catch drift through ordinary tool calls and shell commands
  and are not a sandbox; the plugin README («Чего эти проверки не дают») lists what they miss.
- **Hooks are protection.** A refusal names a cause: fix the cause; never route around a hook through
  another tool. A question to the user (an existing test's expectation, a check's config, `go.mod`,
  tests or configs through the shell; the plugin README lists them) is the user's control over the
  checks: the agent makes the change the task needs and waits for the answer. The lead never shapes
  a brief or an edit so that a hook stays silent ("add lines instead of changing the assertion") and
  reports a long wait to the user instead of working around it.
- **Agent context.** An agent works under a soft limit of 300K tokens of context and a hard limit of
  450K. For a task that must read a large, important document, the lead may raise them to 500K and
  600K, saying so in the brief; never higher. At the soft limit the agent finishes the current edit,
  writes a handover file (the task; what is done, with evidence; what is in progress and what
  remains; decisions and assumptions; the state of the checks; open questions) and stops. Past the
  hard limit it does nothing but write that file. The lead continues with a fresh agent of the same
  type, given the handover and the original brief. Every new round of work goes to a fresh agent
  with a brief built from files, not to an old agent. Agents read the sections they need, not whole
  large files.
- **Small batches**: about 100 changed lines (generated code aside) is a normal change; cut work so
  each step can merge to main within a day; unfinished work stays behind a flag.
- **No guessing.** If the request, docs or code don't say how something should behave, ask with
  concrete options and a recommendation. Record minor choices you made in an "Assumptions" section.
- **Check current versions** before recommending a library, tool or language feature
  (`go list -m -versions`, `npm view <pkg> version`, release notes). Never from memory.
- **Library behavior is read, not assumed**: `go doc <pkg>.<Symbol>` / `-src`, the module cache,
  official docs (context7) before relying on what pgx, River, goose, Next.js or React does.
- **Tests first** (`/ecc:tdd`); a bug fix starts with a failing test that reproduces it. Existing
  test expectations change only when the requirement changes.
- **Done** = `/ecc:verify` (`ecc-verify full`) green once per step that changes code: at its end,
  after every edit of the step, its docs included, and before the merge to main; then **Review**
  for anything non-trivial. A change of docs only is checked with
  `make docs-check` (and `ecc-plan check` for a plan), with no full run; the report then says so on
  a line that starts «НЕ ПРОВЕРЕНО:». Report real output; never weaken a check to pass it.
- **Review** (`/ecc:code-review`): `ecc-verify status` reads the ledger; on `NOT VERIFIED` the gate
  runs once, before any reviewer, and reviewers never run it. `ecc-review-route` names the team
  from the changed paths and the plan step: exactly that team, never one of your own. A step marked
  `Review: full — <reason>` and the last step of a plan get the full team. Reviewers review the
  diff (or the range they were given) and the unchanged code it calls or relies on, as far as the
  diff reaches it; a reviewer's probe is two hook questions to the user (writing the test and
  deleting it). A finding's `Guard:` (a lint rule or a test) lands in the same edit as its fix;
  `Later: step <n>` goes into that step of the plan, `Later: stage <stage>` where the project's
  `CLAUDE.md` says.
- **Git**: one concern per change; conventional commit messages (`feat(leads): assign lead`);
  never commit secrets, `.env`, dumps or generated data from production; never `--no-verify`;
  push and open PRs only when asked.
- **Personal data**: never request, paste or use real client data (DB dumps, logs, screenshots);
  generate test data.
- **Hard-to-undo actions** (pushing, deleting data, migrations on shared databases, deploys, CI
  changes): ask first.
- When the user corrects something that could recur: `/ecc:learn`.
