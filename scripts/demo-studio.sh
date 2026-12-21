#!/bin/bash
# Create a new, private local project with two real Git branches.
set -euo pipefail
umask 077
: "${1:?Usage: scripts/demo-studio.sh /absolute/path/to/new-project}"
[[ "$1" == /* ]] || exit 1
mkdir "$1"
root="$1"
cd "$(dirname "$0")/.."
cli="$PWD/packages/cli/dist/index.js"
git -C "$root" init -q -b main
node "$cli" -C "$root" init --yes --name "Fieldnotes"
for layout in main compact; do
  if [[ "$layout" == main ]]; then
    title="旅程のカバー写真"
    note="写真を大きく見せる案です"
  else
    git -C "$root" switch -q -c feature/compact
    title="コンパクトな旅程表"
    note="旅程を3件見せる案です"
  fi
  swift scripts/studio.swift "$layout" "$root/1-route.png"
  if [[ "$layout" == main && "${DF_MAP_EXAMPLE:-0}" == 1 ]]; then
    for i in 12 13 14; do
      file="$root/$((i-10))-icon-$i.png"
      cp "assets/icons/pattern-$i/preview.png" "$file"
    done
    swift scripts/studio.swift compact "$root/5-compact.png"
    cat > "$root/assets.json" <<'JSON'
{
  "images": [
    {"id":"route","name":"1-route.png","label":"旅程の詳細"},
    {"id":"icon-12","name":"2-icon-12.png","label":"案 12"},
    {"id":"icon-13","name":"3-icon-13.png","label":"案 13"},
    {"id":"icon-14","name":"4-icon-14.png","label":"案 14"},
    {"id":"compact","name":"5-compact.png","label":"旅程表"}
  ],
  "groups":[{"id":"icons","title":"アイコン","layout":"grid","members":["icon-12","icon-13","icon-14"]}],
  "diagram":{"edges":[{"from":"route","to":"compact","label":"旅程を開く"}]}
}
JSON
    node "$cli" -C "$root" push --format "$root/assets.json" -t "$title" --author UI担当 -m "$note"
    continue
  fi
  node "$cli" -C "$root" push "$root/1-route.png" -t "$title" --author UI担当 -m "$note" -c "1-route.png=旅程の詳細"
done
