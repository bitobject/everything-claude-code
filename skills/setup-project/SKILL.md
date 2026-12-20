---
name: setup-project
description: Install this plugin's rules, the CLAUDE.md templates (project root and one per backend module) and the starting documents (plan and ADR templates, an architecture starting point) into the current project, and mark it with .claude/ecc.json so the plugin's hook tells sessions and subagents where the stack defaults, the reference app and the skills are; all of it loads automatically and is versioned with the code. Run once per repository, and again after the plugin's rules or templates change.
disable-model-invocation: true
argument-hint: "[project | user]"
---

# Set up a project for the ecc plugin

Plugins can't ship always-on rules or project documents, so this copies them. Source files,
relative to this skill's base directory: `../../rules/*.md`, `../../examples/project-CLAUDE.md`,
`../../examples/module-CLAUDE.md`, `../../examples/web-CLAUDE.md` and everything under
`../../examples/docs/`.

Target: $ARGUMENTS (if empty: `project`)
- `project` → the rules into `<repo root>/.claude/rules/` (shared with the team through git).
  Recommended.
- `user` → the rules into `$CLAUDE_CONFIG_DIR/rules/` (or `~/.claude/rules/`): only this user,
  every project.

The CLAUDE.md files, the documents and the `.claude/ecc.json` marker always belong to the current
repository, whatever the target.

Never overwrite silently: when a target file exists and differs, show the diff and ask whether to
replace, merge or keep it.

Steps:
1. Find the repository root (`git rev-parse --show-toplevel`; if not a git repo, the current
   directory) and list what already exists: the target `rules/` directory, `CLAUDE.md`, `docs/`,
   `backend/internal/*/CLAUDE.md` and `.claude/ecc.json`.
2. Rules: for each plugin rule (`workflow.md`, `go.md`, `sql.md`, `openapi.md`, `typescript.md`),
   copy it if the target file doesn't exist, otherwise compare as above. Adjust `paths:` globs if
   the project's layout differs from `backend/`, `web/`, `api/`. In an existing file the project's own
   decisions win (an order of work the user chose, a limit, a date, the project's names): propose only
   what the plugin's file adds, sentence by sentence, and say which of the project's lines you leave
   alone. Where both speak of the same thing differently, ask which one holds; never leave both.
3. Root `CLAUDE.md`: if the project has none, offer `../../examples/project-CLAUDE.md` as a starting point
   and fill the placeholders with the user (project name, modules, DSN for tests, ports). If one
   exists, show which template sections it lacks; don't rewrite it.
   If the repository has `web/` and no `web/CLAUDE.md`, offer `../../examples/web-CLAUDE.md` as
   `web/CLAUDE.md`: it imports `web/AGENTS.md` (`@AGENTS.md`), which create-next-app writes and
   `next dev` keeps current, and which Claude Code doesn't read on its own while the root
   `CLAUDE.md` exists.
4. Documents, from `../../examples/docs/` into `<repo root>/docs/` (with the `user` target, ask
   first):
   - `plans/TEMPLATE.md`: the plan format; `/ecc:plan` writes plans next to it as
     `docs/plans/<slug>.md`.
   - `adr/TEMPLATE.md` (MADR 4.0) and `adr/0000-record-architecture-decisions.md`. In ADR 0000 set
     `date` to today and `decision-makers` to the owner: it records that this project's accepted
     ADRs win over the plugin's `${CLAUDE_PLUGIN_ROOT}/STACK.md`.
   - `architecture/`: `README.md`, `subdomains.md`, `context-map.md`, `c4.md`, `glossary.md`. They
     are a starting point pre-filled with what the plugin knows. Replace `<product>`, then go
     through each item marked *proposed* and each open question with the user (AskUserQuestion,
     recommendation first), write the answers in, and remove the markers they settle. Questions
     the user leaves open stay in the files and go in the report; they don't block the setup.
5. Module `CLAUDE.md`: for each module in `backend/internal/` (not `kernel`, `platform` or `gen`)
   that has no `CLAUDE.md`, offer one from `../../examples/module-CLAUDE.md`: capability cards. Write
   what the module can do, for whom and with which exceptions, from its behavior, the tests that hold
   it and the user's answers, and name those tests in each card; don't retell its code, tables or
   events. The names of its concepts stay in `docs/architecture/glossary.md`. The user reads every
   card before it is saved: it is their description of the product. A module whose `CLAUDE.md` is
   still a list of terms, signatures, tables or rules becomes cards too
   (`../go-clean-architecture/SKILL.md`, "The module's document"): name these modules and offer the
   rewrite as a plan of its own, don't do it in passing. What the root `CLAUDE.md` says about the old
   document goes; it names one module with cards as the sample. Tell the user how the file loads: not
   at launch from the repository root, but the first time Claude or a subagent reads, writes or edits
   a file under that module's directory. A module designed later gets its file from the `architect`
   agent.
6. Suggest (don't create without approval): `backend/.golangci.yml`, `backend/.go-arch-lint.yml`
   and `backend/.squawk.toml` from `../go-clean-architecture/reference/backend/`; the `Makefile`
   targets, `tools/tools.lock`, `scripts/` (installing and checking the pinned tools) and the
   `.gitignore` line for `backend/bin/` from `../go-clean-architecture/reference/`. Before copying
   `tools.lock`, check for newer releases under its 14-day policy.
   If the repository has `.githooks/pre-commit`, it is off until a person runs
   `git config core.hooksPath .githooks` once per clone: the guards refuse this command to every
   session, so give it to the user to run. If it has none, say that nothing checks the principles
   before a commit (the plugin ships no such target or hook) and offer to plan one: a
   `make principles` with what no commit may break, run on what is staged.
7. Marker: write `<repo root>/.claude/ecc.json` as
   `{"plugin": "ecc", "version": "<version from ../../.claude-plugin/plugin.json>"}`, whatever the
   target; if it exists, update only `version`. Every hook of the plugin acts only in a repository
   with the marker, and stays silent elsewhere:
   - the SessionStart and SubagentStart line with the paths of `${CLAUDE_PLUGIN_ROOT}/STACK.md`,
     the reference app and the skills (the built-in Explore and Plan agents need it most: they get
     no `CLAUDE.md` and no rules);
   - the guards before edits and shell commands;
   - the checks after edits;
   - the ledger of verified trees and the Stop gate;
   - the message about missing tools.

   Commit the marker with the rules. Then offer the status line, which shows whether the current
   code passed `ecc-verify`. When neither `.claude/settings.local.json` nor the user's settings
   set `statusLine`, propose adding
   `{"statusLine": {"type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/bin/ecc-statusline"}}` to
   `.claude/settings.local.json`; that file isn't committed, and the path is this machine's (for a
   plugin installed from a marketplace cache it changes with each update: run this step again). When
   one exists, propose keeping it by passing its command as arguments:
   `"command": "${CLAUDE_PLUGIN_ROOT}/bin/ecc-statusline <their command>"`. Write it only after the
   user agrees.
8. Report what was copied, skipped or left for the user to decide, whether the marker was created
   or updated, whether the status line was added, and the open questions that remain in
   `docs/architecture/`.
