#!/bin/sh
set -eu

TAB=$(printf '\t')

for f in v1/*.yaml; do
  [ -f "$f" ] || continue
  tmp=$(mktemp)

  # Preserve the first 2 header lines (comment and "aliases:")
  head -n 2 "$f" > "$tmp"

  # Sort entries from line 3 onward by unquoted key name and deduplicate
  tail -n +3 "$f" \
    | grep -E '^  [^#[:space:]]' \
    | awk -F': ' -v tab="$TAB" '{
        key = $1
        gsub(/^[[:space:]]+|["'\'']/, "", key)
        print key tab $0
      }' \
    | LC_ALL=C sort -t "$TAB" -k1,1 -u \
    | cut -f2- >> "$tmp"

  mv "$tmp" "$f"
done

echo "Sorted all shard files in v1/."
