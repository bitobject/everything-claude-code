# Workflow (all files)

Loaded every session; keep it short. Plugin commands are namespaced `/ecc:<name>`.

- **Non-trivial work** (new behavior, a contract change, several files): `/ecc:plan` first (it writes
  `docs/plans/<slug>.md`) and wait for the user's "go". Design questions (boundaries, data model, new
  dependency): `architect` agent; hard-to-reverse decisions get an ADR in `docs/adr/`.
- **Models.** The lead designs, plans, briefs and accepts; agents run on the model and effort of
  their definitions (plugin `agents/*.md`): design and every review on `opus` (effort `high`;
  `architect` `xhigh`, `seo-specialist` `medium`), implementation on `opus` (`tdd-guide` `high`,
  `e2e-runner` and `refactor-cleaner` `medium`), mechanics on `sonnet` (`*-build-resolver` `medium`,
  `doc-updater` `high`). Never pass `model` or `effort` to a
  plugin agent (`ecc:<name>` or its bare name); a built-in agent gets an explicit `model` outside
  the heavy family (`fable`, `mythos`; `sonnet`/`haiku` for lookups); no forks. The lead changes at
  most 20 lines of code and tests per commit itself, with Edit or Write (its writes of code through
  the shell are refused); the budget is per commit and renews with the next commit once the charged
  files are committed; amending or resetting doesn't renew it — a bigger fix goes to the
  implementing agent with the exact list of findings. Only an agent whose definition is on the heavy
  model (none in the shipped table) may be called with exactly `model: opus` and `effort: max`, and
  only after that model's limit error in this session, until it resets. Hooks enforce this and guard
  the settings switches, the marker and the installed plugin: after installation only the user
  changes the plugin; the lead prepares a change in a copy. Only the user changes the table or lifts
  a limit.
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
- **Token economy**, for the lead and every agent alike: every printed line stays in the context and
  is sent again each turn, and agents are the biggest cost.
  - Read narrowly: `git diff --stat` / `git show --stat` first, then `git diff -- <file>` only for
    the file at hand; `grep -n`, files with offset and limit, the needed sections of documents. No
    whole diffs, whole large files or long command output — an implementing agent checks its own
    change by `--stat` and the one file it doubts, not by printing the patch. A reviewer reads the
    diff it reviews, file by file or area by area, never all at once.
  - Tests without `-v`; on a failure read only the failing part of the log.
  - Replies to the user are short: the outcome, its evidence in a line, what comes next; no diffs or
    document excerpts unless the user asks. An agent's report is short too: the commit, one line per
    red or green run, files, hook questions.
  - Questions to the user and the Assumptions section — the lead's and an agent's — keep their usual
    full form (options, a recommendation, the reasons). Brevity never hides a failure: a red run or a
    failed check is still reported.
  - Every brief carries these rules in its own words: an agent may not load this file.
- **Small batches**: about 100 changed lines (generated code aside) is a normal change; cut work so
  each step can merge to main within a day; unfinished work stays behind a flag.
- **No guessing.** If the request, docs or code don't say how something should behave, ask with
  concrete options and a recommendation. Record minor choices you made in an "Assumptions" section.
- **Check current versions** before recommending a library, tool or language feature
  (`go list -m -versions`, `npm view <pkg> version`, release notes). Never from memory.
- **Library behavior is read, not assumed**: `go doc <pkg>.<Symbol>` / `-src`, the module cache,
  official docs (context7) before relying on what pgx, River, goose, Next.js or React does.
- **What a module can do is written first.** Behavior changes → the module's `CLAUDE.md` (a card in
  the users' words, approved with the plan), then the test, then the code, in one commit. A
  refactoring or one more test of an old rule changes no card. The cases of a rule and its reason are
  in the comment of the test that holds it, not in more paragraphs; a rule goes away only by the
  user's decision. Every module's document is capability cards (the `go-clean-architecture` skill,
  "The module's document"); nothing is added to the old sections of one that is still a list.
- **A principle of every module is a check, not text.** It explains the violation, keeps a closed
  list of exceptions with their reasons and has a probe it must catch. A new exception, a looser rule
  or a removed probe is the user's decision, and the plan's review lists every such change.
- **A comment says what the code can't show**: why it is so, a trap, a prohibition, a unit, a lock
  order, a boundary case. Usually 1–3 lines; no retelling of the code beside it, no lists of its
  fields, errors or callers: everyone who opens the file pays for the text, and a stale retelling
  misleads. A rule shared by several places stands once (the package comment, the contract's
  `info.description`). A decision is a link to its ADR; numbers from plans (`AC14`, `step 3`,
  `docs/plans/…`) are not written, because each plan has its own: the reason goes in words. Changed
  code takes its comment along. Old comments are shortened where the code changes anyway or when the
  user asks, and no reason or trap is lost.
- **Tests first** (`/ecc:tdd`); a bug fix starts with a failing test that reproduces it. Existing
  test expectations change only when the requirement changes.
- **Done** = `/ecc:verify` (`ecc-verify full`) green once per plan, after its last step, over the
  plan's combined diff, and before a push; for a change without a plan, once at its end. A step of a
  plan shows only the red and green runs of its packages' tests (no tidy or generate checks, no
  `go fix`) and is committed with a line that starts «НЕ ПРОВЕРЕНО:». Where the project has
  `.githooks/pre-commit`, the commit itself runs `make principles` on what is staged (a commit of
  documents or `web/` only gets `make docs-check`). So don't run lint, arch or that target by hand
  before a commit, give `git commit` a timeout of 5 minutes, and on a refusal fix the cause, never
  the check. After the plan's last step: gate → **Review** → one fix round → gate → commit. A mutant
  pass (breaking the code on purpose to see which test notices) runs only with the user's consent for
  that plan. A change of docs only is checked with `make docs-check` (and `ecc-plan check` for a
  plan), with no full run; the report then says so on a line that starts «НЕ ПРОВЕРЕНО:». Report real
  output; never weaken a check to pass it.
- **Review** (`/ecc:code-review`): `ecc-verify status` reads the ledger; on `NOT VERIFIED` the gate
  runs once, before any reviewer, and reviewers never run it. `ecc-review-route` names the team
  from the changed paths and the plan step: exactly that team, never one of your own. The review
  runs once per plan, after its last step, with the full team over the plan's combined diff; no
  review after a single step, even one marked `Review: full — <reason>`: the mark and its reason go
  to the team. Reviewers review the diff (or the range they were given) and the unchanged code it
  calls or relies on, as far as the diff reaches it; a reviewer's probe is two hook questions to the
  user (writing the test and deleting it). A finding's `Guard:` (a lint rule or a test) lands in the
  same edit as its fix; `Later: step <n>` goes into that step of the plan, `Later: stage <stage>`
  where the project's `CLAUDE.md` says.
- **Git**: one concern per change; conventional commit messages (`feat(leads): assign lead`);
  never commit secrets, `.env`, dumps or generated data from production; never `--no-verify`;
  push and open PRs only when asked.
- **Personal data**: never request, paste or use real client data (DB dumps, logs, screenshots);
  generate test data.
- **Hard-to-undo actions** (pushing, deleting data, migrations on shared databases, deploys, CI
  changes): ask first.
- When the user corrects something that could recur: `/ecc:learn`.
