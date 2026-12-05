#!/usr/bin/env bash
# Checks that .go-arch-lint.yml still forbids what the architecture forbids (make arch-policy).
# `make arch` only shows that today's imports are allowed; a rule widened to let one through
# (`leads-entity: mayDependOn: [kernel, platform]`) passes it. This script copies backend/ to a
# temporary directory, adds one probe file per forbidden import and fails unless go-arch-lint
# reports every probe. The probes come from the modules under internal/ (every directory but the
# shared ones, as in internal/archtest):
#   - a module's entity → platform, its entity → its usecase, its contract → platform;
#   - every package of a module → every package of another module except its contract (a thin
#     module's root package included).
# A probe whose source or target package doesn't exist is skipped.
# Usage: check-arch-policy.sh <backend dir> <go-arch-lint binary>
set -euo pipefail
usage='usage: check-arch-policy.sh <backend dir> <go-arch-lint binary>'
backend=$(cd "${1:?$usage}" && pwd)
lint=${2:?$usage}
shared=" api archtest gen kernel platform "
if [ ! -x "$lint" ]; then
  echo "arch-policy: $lint is not installed: run make tools" >&2
  exit 1
fi

module=$(awk '$1 == "module" { print $2; exit }' "$backend/go.mod")
if [ -z "$module" ]; then
  echo "arch-policy: no module line in $backend/go.mod" >&2
  exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
copy="$tmp/backend"
mkdir "$copy"
find "$backend" -mindepth 1 -maxdepth 1 ! -name bin -exec cp -R {} "$copy/" \; # not the tools

# packages <dir>: dir and the directories below it that hold non-test Go files, relative to
# backend/.
packages() {
  [ -d "$copy/$1" ] || return 0
  (cd "$copy" && find "$1" -name '*.go' ! -name '*_test.go' -printf '%h\n' | sort -u)
}

# has_package <dir>: dir itself holds non-test Go files.
has_package() { [ -n "$(find "$copy/$1" -maxdepth 1 -name '*.go' ! -name '*_test.go' -print -quit 2>/dev/null)" ]; }

# probe <from dir> <to dir>: a file in from's package that imports to's package.
probes=()
probe() {
  local file name what="${1#internal/} → ${2#internal/}"
  file="$1/zz_arch_policy_${#probes[@]}.go"
  name=$(find "$copy/$1" -maxdepth 1 -name '*.go' ! -name '*_test.go' -exec awk '$1 == "package" { print $2; exit }' {} \; -quit)
  printf 'package %s\n\nimport _ "%s/%s" // arch-policy probe: %s\n' "$name" "$module" "$2" "$what" >"$copy/$file"
  probes+=("/$file|$module/$2|$what")
}

modules=()
for dir in "$copy"/internal/*/; do
  m=$(basename "$dir")
  case $shared in *" $m "*) continue ;; esac
  modules+=("$m")
done
# a package of the platform component (internal/platform/*)
platform=$(packages internal/platform | awk -F/ 'NF == 3 && !found { print; found = 1 }')

for m in "${modules[@]}"; do
  if [ -n "$platform" ] && has_package "internal/$m/entity"; then
    probe "internal/$m/entity" "$platform"
  fi
  if has_package "internal/$m/entity" && has_package "internal/$m/usecase"; then
    probe "internal/$m/entity" "internal/$m/usecase"
  fi
  if [ -n "$platform" ] && has_package "internal/$m/contract"; then
    probe "internal/$m/contract" "$platform"
  fi
  for other in "${modules[@]}"; do
    [ "$other" != "$m" ] || continue
    for from in $(packages "internal/$m"); do
      for to in $(packages "internal/$other"); do
        case $to in "internal/$other/contract" | "internal/$other/contract/"*) continue ;; esac
        probe "$from" "$to"
      done
    done
  done
done

if [ "${#probes[@]}" -eq 0 ]; then
  echo "arch-policy: nothing to probe (modules: ${modules[*]:-none})"
  exit 0
fi

# One run for all probes. go-arch-lint exits 1 when it reports anything, as it should here.
"$lint" check --json --output-json-one-line --max-warnings 32768 --project-path "$copy" >"$tmp/out.json" 2>"$tmp/err.txt" || true
if ! grep -q '"ArchWarningsDeps"' "$tmp/out.json"; then
  echo "arch-policy: go-arch-lint did not check the copy:" >&2
  cat "$tmp/err.txt" "$tmp/out.json" >&2
  exit 1
fi
# file|import of every reported dependency (the not-matched and deep-scan warnings have no import)
reported=$(grep -oE '"FileRelativePath":"[^"]*","FileAbsolutePath":"[^"]*","ResolvedImportName":"[^"]*"' "$tmp/out.json" |
  sed -E 's/^"FileRelativePath":"([^"]*)".*"ResolvedImportName":"([^"]*)"$/\1|\2/' || true)
omitted=$(grep -oE '"OmittedCount":[0-9]+' "$tmp/out.json" | grep -oE '[0-9]+$' || echo 0)

missed=()
for p in "${probes[@]}"; do
  grep -qxF "${p%|*}" <<<"$reported" || missed+=("${p##*|}")
done
if [ "${#missed[@]}" -gt 0 ]; then
  echo "arch-policy: go-arch-lint allows ${#missed[@]} of ${#probes[@]} imports the architecture forbids:" >&2
  printf '  %s\n' "${missed[@]}" >&2
  if [ "$omitted" != 0 ]; then echo "  ($omitted warnings omitted by go-arch-lint)" >&2; fi
  if [ -s "$tmp/err.txt" ]; then sed 's/^/  go-arch-lint: /' "$tmp/err.txt" >&2; fi
  echo "Restore the rule in .go-arch-lint.yml: another module is reached only through its contract," >&2
  echo "and entity and contract import no platform package." >&2
  exit 1
fi
echo "arch-policy: go-arch-lint reports all ${#probes[@]} probes (modules: ${modules[*]})"
