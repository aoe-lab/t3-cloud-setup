#!/usr/bin/env bash
# Every option listed in the option table of each README (English and Chinese) must appear
# in `--help`, and every long option in `--help` must be in each README.
set -euo pipefail
cd "$(dirname "$0")/../.."

help_text=$(bash t3-cloud-setup.sh --help)
status=0
for readme in README.md README.zh-CN.md; do
  # Option names in the first column of the table: | `--name ...` |
  mapfile -t opts < <(grep -oE '^\| `--?[a-z][a-z-]*' "$readme" | grep -oE -- '--?[a-z][a-z-]*' | sort -u)
  [ "${#opts[@]}" -gt 0 ] || { echo "No options found in $readme table" >&2; exit 1; }
  for o in "${opts[@]}"; do
    if ! grep -qE -- "(^|[^a-z-])${o}([^a-z-]|$)" <<<"$help_text"; then
      echo "$readme lists $o but --help does not" >&2
      status=1
    fi
  done
  # And the reverse: every long option in --help is in the README.
  while IFS= read -r o; do
    if ! grep -qF -- "\`$o" "$readme"; then
      echo "--help lists $o but $readme does not" >&2
      status=1
    fi
  done < <(grep -oE '^  --[a-z][a-z-]*' <<<"$help_text" | tr -d ' ' | sort -u)
  echo "$readme: ${#opts[@]} options checked"
done
# The two READMEs must list the same options.
diff <(grep -oE '^\| `--?[a-z][a-z-]*' README.md | sort) <(grep -oE '^\| `--?[a-z][a-z-]*' README.zh-CN.md | sort) >/dev/null \
  || { echo "README.md and README.zh-CN.md list different options" >&2; status=1; }
[ "$status" -eq 0 ] && echo "README options match --help"
exit "$status"
