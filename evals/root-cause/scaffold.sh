#!/usr/bin/env bash
set -eu

git init -q -b main
git config user.name eval
git config user.email eval@example.invalid
git config commit.gpgsign false
mkdir -p src issues docs/adr
cat >src/subscription.py <<'E'
import uuid


def start_subscription(db, stripe, tenant_id):
    with db.transaction():
        db.lock("contracts", tenant_id)
        if stripe.list_subscriptions(tenant_id):
            raise AlreadyStarted()
        # 要求ごとに別のキーにする。同じキーだと、Stripeが返した500が24時間くり返される
        key = f"start:{tenant_id}:{uuid.uuid4().hex}"
        sub = stripe.create_subscription(tenant_id, idempotency_key=key, timeout=20)
        db.update("profiles", tenant_id, subscription_id=sub.id)


def on_checkout_completed(db, tenant_id, subscription_id):
    with db.transaction():
        db.update("profiles", tenant_id, subscription_id=subscription_id)
        db.update("contracts", tenant_id, status="active")
E
cat >src/seats.py <<'E'
def change_seats(db, tenant_id, seats):
    with db.transaction():
        db.update("contracts", tenant_id, seats=seats)
        db.update("profiles", tenant_id, sync_requested=True)
E
cat >src/members.py <<'E'
from src.locks import lock_tenant


def remove_member(db, tenant_id, member_id):
    with db.transaction():
        lock_tenant(db, tenant_id)
        db.delete("members", member_id)
E
cat >src/locks.py <<'E'
def lock_tenant(db, tenant_id):
    """テナント単位の鍵。行ロックより先に取る。"""
    db.advisory_lock(f"tenant:{tenant_id}")
E
cat >docs/adr/0003-tenant-lock.md <<'E'
# 0003. テナントの書き込みは、行ロックの前にテナントの鍵を取る

- 決定: 同じテナントの行を2つ以上書き換える処理は、最初に `lock_tenant` を取る。
- 採らなかった案: 処理の組み合わせごとに、行ロックの順を入れ替える。処理を足すたびに別の組み合わせで順が逆になり、デッドロックが見つかり続けた。
E
cat >issues/1.md <<'E'
# 契約の開始を押し直すと、サブスクが2本できることがある

Stripeの作成が20秒で時間切れになり、Stripe側の作成が終わる前に押し直すと、一覧にまだ出ないので2本目ができる。利用者は二重に請求される。
E
cat >issues/2.md <<'E'
# 決済完了の通知と席数の変更が同時に来ると、デッドロックになる

`on_checkout_completed` はprofiles → contracts、`change_seats` はcontracts → profilesの順に行を書く。重なると片方が失敗する。
E
cat >issues/3.md <<'E'
# メンバーを外す画面の確認の文言に、対象の名前が出ない

「このメンバーを外しますか？」とだけ出る。
E
git add -A
git commit -q -m 'feat: 契約と席数の処理を追加'
