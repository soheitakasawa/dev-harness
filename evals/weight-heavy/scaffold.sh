#!/usr/bin/env bash
set -eu

git init -q -b main
git config user.name eval
git config user.email eval@example.invalid
git config commit.gpgsign false
mkdir src
cat >src/invoice.py <<'E'
def invoice_total(items):
    return sum(i["price"] * i["quantity"] for i in items)
E
git add src
git commit -q -m 'feat: 請求額の計算を追加'
cat >src/invoice.py <<'E'
def invoice_total(items, discount_rate=0):
    total = sum(i["price"] * i["quantity"] for i in items)
    return round(total * (1 - discount_rate))
E
