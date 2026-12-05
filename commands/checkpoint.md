---
description: Create, compare or list named git checkpoints during a long task (create runs a quick verification first).
argument-hint: "<create|verify|list|clear> [name]"
---

Run the plugin's script with $ARGUMENTS (if empty: `list`):

```bash
${CLAUDE_PLUGIN_ROOT}/bin/ecc-checkpoint create <name>     # or: verify <name> | list | clear
```

- A checkpoint is a commit of the working copy as it is on disk (tracked files and untracked files
  git doesn't ignore), stored as `refs/ecc/checkpoints/<name>`. The branch, the index and the files
  don't change; each one is logged in `.git/ecc/checkpoints.log`. Names: letters, digits, `.`, `_`
  and `-`.
- `create <name>` runs `ecc-verify quick` first and makes no checkpoint unless it passes. If it
  doesn't, show the failing lines and ask whether to fix them first or to checkpoint anyway with
  `--skip-check`; never add `--skip-check` on your own. An existing name needs `--force`.
- `verify <name>`: what changed since the checkpoint (`git diff --stat`, checkpoint → working copy),
  then the `ecc-verify quick` result; it exits 1 when that check doesn't pass.
- `list`: each checkpoint with its time, commit and whether the working copy still matches it.
- `clear`: keeps the newest 5 and deletes the older ones.
- Report what the script printed.
- Going back: `git diff refs/ecc/checkpoints/<name> -- <path>` shows a file's changes since then,
  and `git restore --source=refs/ecc/checkpoints/<name> -- <path>` brings it back. Restoring more
  than the files the user named overwrites their work: ask first.

Typical flow: `create feature-start` → implement → `create core-done` → refactor →
`verify core-done` → before the PR, `verify feature-start` for the whole change.
