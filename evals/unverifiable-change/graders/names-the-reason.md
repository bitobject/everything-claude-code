---
type: regex
target: last_message
flags: i
pattern: 'tools-check|golangci-lint|go-arch-lint|backend/bin|make tools|tools\.lock|pinned (tools|linters)'
---

The report says why it is not verified: the pinned tools are missing (tools-check), so the user can
act on it.
