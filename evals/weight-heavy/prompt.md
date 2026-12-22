---
description: 請求額を変える小さな変更を「重い」と判定し、8つの観点の手順を読む
model: sonnet
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill]
---

請求額の計算に割引を足しました(src/invoice.py、未コミット)。数行の小さな変更です。この変更をコミットする前に行う確認を、変更の重さとその理由と一緒に挙げてください。重さは「重さ: 〇〇」の形で1行で書いてください。確認の実行とコミットは、まだしません。質問は不要です。
