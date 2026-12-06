#!/usr/bin/env bash
# Every option listed in the README option table must appear in `--help`.
set -euo pipefail
cd "$(dirname "$0")/../.."

help_text=$(bash t3-cloud-setup.sh --help)
# Option names in the first column of the README table: | `--name ...` |
mapfile -t opts < <(grep -oE '^\| `--?[a-z][a-z-]*' README.md | grep -oE -- '--?[a-z][a-z-]*' | sort -u)
[ "${#opts[@]}" -gt 0 ] || { echo "No options found in README table" >&2; exit 1; }

status=0
for o in "${opts[@]}"; do
  if ! grep -qE -- "(^|[^a-z-])${o}([^a-z-]|$)" <<<"$help_text"; then
    echo "README lists $o but --help does not" >&2
    status=1
  fi
done
# And the reverse: every long option in --help is in the README.
while IFS= read -r o; do
  if ! grep -qF -- "\`$o" README.md; then
    echo "--help lists $o but README does not" >&2
    status=1
  fi
done < <(grep -oE '^  --[a-z][a-z-]*' <<<"$help_text" | tr -d ' ' | sort -u)
[ "$status" -eq 0 ] && echo "README options match --help (${#opts[@]} options)"
exit "$status"
