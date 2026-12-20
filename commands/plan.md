---
description: Restate the request, surface open questions and risks, and write an ordered test-first plan to docs/plans/<slug>.md (testable acceptance criteria, scope, small steps that each merge). Waits for your "go" before any code is written.
argument-hint: <what to build or change>
---

Use the **planner** agent to plan: $ARGUMENTS

1. If the request needs a design decision (new module, cross-module flow, data model,
   infrastructure), use the **architect** agent first. It writes its proposal into the project:
   an ADR in `docs/adr/` with `status: proposed`, and `docs/architecture/` or a module's
   `CLAUDE.md` where the design changes them. The plan links the ADR.
2. The planner reads `${CLAUDE_PLUGIN_ROOT}/STACK.md`, the `go-clean-architecture` skill, `docs/architecture/`, the
   `CLAUDE.md` of the modules involved and the closest existing example in the codebase, then
   writes the plan to `docs/plans/<slug>.md` with `Status: draft` and runs
   `${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan check` on it (the template's sections, criteria ids,
   `Test:` and `Covers:` on every step, every criterion covered, a `Review: full — <reason>` mark
   with its reason). A file rather than a chat
   message: you can read and edit it, a changed plan shows as a diff, it survives compaction and
   new sessions, and reviewers check the change against it. A draft is not code: nothing is built
   from it until you approve it.
3. If anything the plan depends on is undecided, ask with AskUserQuestion (concrete options,
   recommendation first) instead of assuming. Record each answer under "Decisions" in the plan
   file and let the planner finish the steps.
4. Show the path, the acceptance criteria and the steps. Show every `Card:` line in full, or say that
   the plan changes no card: this is how the module's document will describe the function, and the
   user approves these words before the code. Then list the steps marked `Review: full` with their
   reasons (the full review team sees the whole plan once, after its last step, and looks hardest at
   these), or say that none is marked, and stop. Write no code until the user
   replies "go" or approves a changed plan. Then put the changes into the file first, fix what
   `${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan check docs/plans/<slug>.md` reports (a problem that changes
   the plan's content goes back to the user), run
   `${CLAUDE_PLUGIN_ROOT}/bin/ecc-plan approve docs/plans/<slug>.md` (it sets
   `Status: approved <today>` and refuses anything but a draft), and set the linked ADRs the user
   agreed to `status: accepted`.
5. After "go", one step per commit: `/ecc:tdd docs/plans/<slug>.md step <n>`. The commit has the card,
   the test and the code, ticks the step's box (`ecc-plan tick docs/plans/<slug>.md <n>`, which the
   tdd-guide runs when the step is done) and says on a line that starts with `NOT VERIFIED:` that the
   gate runs after the last step. After the last step, once, over the plan's whole diff:
   `/ecc:verify`, `/ecc:code-review` (it checks the plan's acceptance criteria and cards), one round
   of fixes, `/ecc:verify`. A project whose `.claude/rules/workflow.md` sets another order follows
   that. If the plan turns out wrong, stop, update the plan and get the user's OK for the change
   before going on; a card whose words change is such a change.
