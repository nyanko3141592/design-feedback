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
  node "$cli" -C "$root" push "$root/1-route.png" -t "$title" --author UI担当 -m "$note" -c "1-route.png=旅程の詳細"
done
