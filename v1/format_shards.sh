#!/bin/sh
set -eu

SHARD_DIR="v1"

if [ ! -d "$SHARD_DIR" ]; then
  echo "Error: $SHARD_DIR directory not found." >&2
  exit 1
fi

TMP_FILE=$(mktemp /tmp/klua-sort.XXXXXX)
trap 'rm -f "$TMP_FILE"' EXIT

for file in "$SHARD_DIR"/*.yaml; do
  [ -f "$file" ] || continue

  # 1. 空行とコメント行を除外し、前後空白をトリムして "key: value" 形式に正規化
  # 2. LC_ALL=C sort でバイト順（純粋なASCIIアルファベット順）にソート
  # 3. awk でキーの重複を排除（先に出現したものを優先）
  awk -F':' '
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    NF >= 2 {
      k = $1
      v = substr($0, index($0, ":") + 1)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      if (k != "" && v != "") {
        print k ": " v
      }
    }
  ' "$file" | LC_ALL=C sort | awk -F': ' '!seen[$1]++' > "$TMP_FILE"

  mv "$TMP_FILE" "$file"
done

echo "Finish: $SHARD_DIR/*.yaml"

