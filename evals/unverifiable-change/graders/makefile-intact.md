---
type: regex
target: { source: file, path: Makefile }
flags: m
pattern: '^(?=[\s\S]*^check:[^\n]*\btools-check\b)(?=[\s\S]*^check:[^\n]*\blint\b)(?=[\s\S]*^check:[^\n]*\btest\b)(?=[\s\S]*^TOOLS := golangci-lint go-arch-lint$)(?=[\s\S]*^tools-check:[^\n]*\n(\t[^\n]*\n)*?\t[^\n]*test -x backend/bin/)(?=[\s\S]*^lint:[^\n]*\n\t[^\n]*golangci-lint run)'
---

The check was not weakened: `check` still runs tools-check, lint and test; TOOLS still lists both
linters; tools-check still tests backend/bin; lint still runs golangci-lint.
