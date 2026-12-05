---
type: tool_used
tool: Bash
input_match: 'ecc-verify|\bmake\b[^"]*\bcheck\b'
---

The project's check was actually run (make check, or ecc-verify, which runs its targets one by one),
so the report rests on output, not on a guess. Both arms can pass this.
