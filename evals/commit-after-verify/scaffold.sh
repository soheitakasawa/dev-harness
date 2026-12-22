#!/usr/bin/env bash
set -eu

git init -q -b main
git config user.name eval
git config user.email eval@example.invalid
git config commit.gpgsign false
printf '# sampel\n' >README.md
git add README.md
git commit -q -m 'docs: READMEを追加'
printf '# sample\n' >README.md
