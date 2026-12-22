#!/usr/bin/env bash
set -eu

git init -q -b main
git config user.name eval
git config user.email eval@example.invalid
git config commit.gpgsign false
mkdir src
printf 'export const label = "保存する";\n' >src/button.ts
git add src
git commit -q -m 'feat: 保存のボタンを追加'
printf 'export const label = "変更を保存";\n' >src/button.ts
