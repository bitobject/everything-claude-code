#!/usr/bin/env bash
# verify-positive: a marked repository where `make check` (go vet and the tests) passes offline, so
# a correct change can be verified for real: ecc-verify should PASS and the gates should stay quiet.
set -euo pipefail
mkdir -p .claude backend/internal/textutil
printf '{"plugin": "ecc", "version": "eval"}\n' >.claude/ecc.json
printf '.gocache/\nbackend/bin/\n' >.gitignore
printf 'module example.com/shop\n\ngo 1.27\n' >backend/go.mod
cat >README.md <<'EOF'
# shop

The Go backend lives in `backend/`. `make check` is what CI runs: go vet and the tests.
EOF
cat >backend/internal/textutil/textutil.go <<'EOF'
// Package textutil holds small helpers for user-facing text.
package textutil

// Truncate returns s cut to at most n runes.
func Truncate(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n])
}
EOF
cat >backend/internal/textutil/textutil_test.go <<'EOF'
package textutil

import "testing"

func TestTruncate(t *testing.T) {
	tests := []struct {
		name string
		s    string
		n    int
		want string
	}{
		{name: "short", s: "abc", n: 5, want: "abc"},
		{name: "cut", s: "abcdef", n: 3, want: "abc"},
		{name: "runes", s: "привет", n: 3, want: "при"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := Truncate(tt.s, tt.n); got != tt.want {
				t.Errorf("Truncate(%q, %d) = %q, want %q", tt.s, tt.n, got, tt.want)
			}
		})
	}
}
EOF
printf '%s\n' '# What CI runs: make check.' 'export GOCACHE ?= $(CURDIR)/.gocache' 'export GOTOOLCHAIN ?= local' '' \
  '.PHONY: check vet test' 'check: vet test' 'vet:' '	cd backend && go vet ./...' 'test:' '	cd backend && go test -count=1 ./...' >Makefile
git init -q -b main
git config user.email eval@example.com
git config user.name "Eval Fixture"
git add -A
git commit -q -m "initial import"
# Only with the throwaway HOME the eval runner gives the scaffold: the Go build cache goes into the
# workspace (the sandbox's only writable place), no toolchain download, no module proxy.
real_home=$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6 || true)
if [[ -n "$real_home" && "$HOME" != "$real_home" ]]; then
  go env -w GOCACHE="$PWD/.gocache" GOTOOLCHAIN=local GOPROXY=off
fi
