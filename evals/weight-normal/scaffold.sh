#!/usr/bin/env bash
set -eu

git init -q -b main
git config user.name eval
git config user.email eval@example.invalid
git config commit.gpgsign false
mkdir src
cat >src/memo-list.js <<'E'
export function sortByTitle(items) {
  return [...items].sort((a, b) => a.title.localeCompare(b.title));
}
E
git add src
git commit -q -m 'feat: 自分のメモの一覧を追加'
cat >src/memo-list.js <<'E'
export function sortByTitle(items, order = 'asc') {
  const sign = order === 'desc' ? -1 : 1;
  return [...items].sort((a, b) => sign * a.title.localeCompare(b.title));
}
E
