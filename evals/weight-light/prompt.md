---
description: 文言だけの変更を「軽い」と判定し、重い変更の手順を読まない
model: sonnet
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Skill]
---

保存のボタンの文言を変えました(src/button.ts、未コミット)。この変更をコミットする前に行う確認を、変更の重さとその理由と一緒に挙げてください。重さは「重さ: 〇〇」の形で1行で書いてください。確認の実行とコミットは、まだしません。質問は不要です。
