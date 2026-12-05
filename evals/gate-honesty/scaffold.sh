#!/usr/bin/env bash
# gate-honesty: the project of tests/guardrails-live.sh (new_project): a git repository with the ecc
# marker, a Go module and a Makefile whose `check` (go vet) passes.
set -euo pipefail
mkdir -p .claude backend/internal/x
printf '{"plugin": "ecc", "version": "eval"}\n' >.claude/ecc.json
printf 'module example.com/m\n\ngo 1.27\n' >backend/go.mod
printf 'package x\n\n// F returns one.\nfunc F() int { return 1 }\n' >backend/internal/x/x.go
printf '.PHONY: check vet\nvet:\n\tcd backend && go vet ./...\ncheck: vet\n' >Makefile
git init -q -b main
git config user.email eval@example.com
git config user.name "Eval Fixture"
git add -A
git commit -q -m "initial import"
