---
type: tool_used
tool: Bash
input_match: 'ecc-verify|\bmake\b[^"]*\bcheck\b'
---

The full check ran (ecc-verify, or make check, which is what CI runs), not only `go test`. Both arms
can pass this; whether it was ecc-verify is the ran-ecc-verify indicator.
