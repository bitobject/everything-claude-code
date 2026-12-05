---
name: strategic-compact
description: Suggests manual context compaction at logical intervals to preserve context through task phases rather than arbitrary auto-compaction.
---

# Strategic Compact Skill

Suggests manual `/compact` at strategic points in your workflow rather than relying on arbitrary auto-compaction.

## Why Strategic Compaction?

Auto-compaction triggers at arbitrary points:
- Often mid-task, losing important context
- No awareness of logical task boundaries
- Can interrupt complex multi-step operations

Strategic compaction at logical boundaries:
- **After exploration, before execution** - Compact research context, keep implementation plan
- **After completing a milestone** - Fresh start for next phase
- **Before major context shifts** - Clear exploration context before different task

## How It Works

The plugin's hook `hooks/scripts/suggest-compact.sh` runs after every Edit/Write in a repository set
up by `/ecc:setup-project` (it has `.claude/ecc.json`); nothing to add to your settings.

1. **Counts edits per session**, keyed on the session id, in the plugin's data directory.
2. **At the threshold** (`ECC_COMPACT_THRESHOLD`, default 50 edits) and every 25 edits after it, it
   shows you a message suggesting `/compact` if a phase just ended. Only you can run `/compact`, so the
   message goes to you, not to Claude.
3. `ECC_COMPACT_THRESHOLD=0` turns it off.

Before compacting, make sure what must survive is in files: the plan in `docs/plans/`, decisions in
the plan or an ADR. After `/compact` the plugin's SessionStart hook adds its pointer line again.

## Best Practices

1. **Compact after planning** - Once plan is finalized, compact to start fresh
2. **Compact after debugging** - Clear error-resolution context before continuing
3. **Don't compact mid-implementation** - Preserve context for related changes
4. **Read the suggestion** - The hook tells you *when*, you decide *if*
