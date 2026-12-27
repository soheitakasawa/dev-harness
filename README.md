<p align="center">
  <img src="assets/hero.png" width="880" alt="dev-harness: 確認するまで、コミットさせない。確認の観点8、段階の進め方10、スキル5、hook 4。">
</p>

# dev-harness

**確認を済ませるまでコミットさせない、Claude Codeのプラグイン**

[![Claude Code](https://img.shields.io/badge/Claude_Code-2.1.295+-D97757?style=flat&logo=claude&logoColor=white)](https://code.claude.com/docs/en/plugins/overview)
[![git](https://img.shields.io/badge/git-2.31+-F05032?style=flat&logo=git&logoColor=white)](https://git-scm.com/)
[![jq](https://img.shields.io/badge/jq-required-555555?style=flat)](https://jqlang.org/)
[![macOS](https://img.shields.io/badge/macOS-確認済み-000000?style=flat&logo=apple)](#前提条件)
[![MIT](https://img.shields.io/badge/license-MIT-2E9E5B?style=flat)](LICENSE)

## 作業の流れ

<p align="center">
  <img src="assets/flow.png" width="880" alt="dev-workflowの流れ。あなたが頼むと、エージェントが起票とトリアージをし、直すかをあなたが決める。エージェントは方針を決めて計画をレビューし、前提が崩れたら方針決めに戻る。重い変更では別のモデルも計画を読む。計画をレビューした変更は、あなたの承認を得てから実装する。実装の後は、変更の重さに応じて確認する。普通と重い変更は、別のモデルが差分を1回レビューし、指摘で直したら確認をやり直す。結果の報告の後、あなたの指示でコミットする。hookは、verify-changesを呼んだ印が無ければコミットを止めて確認へ戻し、あれば通して、コミットの後に印を消し、テスト済みの中身かをログに残す。fixのコミットなら、hookが促し、エージェントが取りこぼしの種類を記録する。記録は、次のセッションの開始時に、直近90日に多い取りこぼしとしてあなたに知らされる。取り込みもあなたの指示を待ち、最後に引き継ぐ。">
</p>

`dev-workflow` で進めるときの流れです。`dev-workflow` を使わない作業でも、コミットの前の確認とhookの関門は同じように働きます。

## 構成

| 種類 | 名前 | 用途 |
| --- | --- | --- |
| hook | [`verify-gate.sh`](hooks/verify-gate.sh) | `verify-changes` を呼ぶまで `git commit` を、`plan-review` を呼ぶまで `git worktree add` を止める。gitのhookを飛ばすコマンドは、ユーザーに確かめる |
| hook | [`git-env.sh`](hooks/git-env.sh)、[`git-gate.sh`](hooks/git-gate.sh) | Claudeが動かすgitに検査を渡し、`verify-changes` を呼ぶまでのコミットを、gitの中で止める |
| hook | [`merge-gate.sh`](hooks/merge-gate.sh)、[`bin/gh`](hooks/bin/gh) | Claudeが `gh pr merge` を動かすとき、PRの最新の中身にテスト全体の合格の記録が無ければ止める |
| hook | [`claim-check.sh`](hooks/claim-check.sh) | 計画や報告の「一般的な方法か」に、見た先(その会話で開いたURLか、見たコードの場所)が無ければ、1回だけ書き直させる |
| hook | [`load-rules.sh`](hooks/load-rules.sh) | 共通の規則を、セッションとサブエージェントに読み込ませる |
| hook | [`test-record.sh`](skills/verify-changes/test-record.sh) | コミットした中身が、テストに合格した中身と同じかをログに残し、合格の記録が無ければClaudeに知らせる |
| hook | [`miss-record.sh`](skills/verify-changes/miss-record.sh) | `fix` のコミットの後に取りこぼしの種類の記録を促し、セッションの開始時に、多い種類を知らせる |
| スキル | [`dev-workflow`](skills/dev-workflow/SKILL.md) | 起票から引き継ぎまでを、10段階で進める |
| スキル | [`plan-review`](skills/plan-review/SKILL.md) | 本番・権限・外部の挙動に頼る変更の前提を、書く前に確かめる |
| スキル | [`verify-changes`](skills/verify-changes/SKILL.md) | コミットの前に、変更の重さに応じて確かめる。重い変更は8つの観点をすべて見る |
| スキル | [`layer-rules`](skills/layer-rules/SKILL.md) | 層をまたぐコードを書く・レビューする |
| スキル | [`edr-checks`](skills/edr-checks/SKILL.md) | セキュリティ製品に監視された端末で試す |
| 規則 | [`rules/CLAUDE.md`](rules/CLAUDE.md) | 応答の言語、書く量、テスト、危ない操作など、すべての作業の決まり |

スキルは、場面に合うものをClaudeが自分で呼びます。

---

## セットアップ

### 前提条件

- **Claude Code** 2.1.295以上
- **git** 2.31以上、**bash**、**jq**
- macOSで動作を確認済み。Linux(Ubuntu、Debian、Fedora、Amazon Linux、Alpine)は、hookのテストだけを確認済み
- Windowsでは、先に [Git for Windows](https://git-scm.com/downloads/win) と [jq](https://jqlang.org/download/) を入れる。hookのテストだけを確認済み。WSL 2の中でも使える見込み(未確認)

> [!IMPORTANT]
> Git for Windowsが無いWindowsでは、hookが動かず、Claude Codeのコマンドがすべて止まります。止まったら、Git for Windowsを入れて新しいセッションを開くか、`/plugin` でこのプラグインを無効にします。

### インストール手順

#### 1. マーケットプレイスの追加とインストール

Claude Codeの中で実行します。

```
/plugin marketplace add soheitakasawa/dev-harness
/plugin install dev-harness@soheitakasawa
```

#### 2. 新しいセッションを開く

コミットの前の確認が有効になります。設定は要りません。

#### 3. テストの記録を使う(任意)

リポジトリごとに、テストのコマンドを決めます。gitの設定に入るため、リポジトリには残りません。

```bash
git config dev-harness.test 'npm test'
```

決めたリポジトリでは、`verify-changes` がテストをこのコマンドで流し、合格した中身を記録します。コミットのたびに、ログ(`test-record.log`)に `一致`・`記録なし`・`不明` のどれかを1行残し、`記録なし` と `不明` はその場でClaudeにも知らせます。コミットは止めません。

### 取りこぼしの記録

`fix` のコミットをすると、Claudeが、何を確かめ損ねたかを7種類(と「不具合ではない」)から選んで記録します。新しいセッションを始めたときに、直近90日の次の2つを表示します。該当が無ければ、何も表示しません。

- 今いるリポジトリで多い種類の上位3つと件数
- 3つ以上のサービス(リポジトリ、または件名の範囲)で出ている種類と、サービスの数

設定は要りません。記録は、その端末の `~/.claude/dev-harness/miss-record.log` にだけ残ります。Claude Codeの外で行ったコミットは記録しません。

---

## 使い方

| 頼み方 | 動き |
| --- | --- |
| `この修正をコミットして` | `verify-changes` で確かめ、結果を報告してからコミットする |
| `この不具合を、dev-workflowで進めて` | 起票・トリアージ・方針決め・計画のレビュー・着手・実装・確認・別のモデルによるレビュー・記録と反映・引き継ぎの順に進める |

コミット・push・取り込みの前には、指示を待ちます。いつも `dev-workflow` で進めるなら、プロジェクトの `CLAUDE.md` に「`dev-workflow` スキルで進める。」と書きます。

> [!NOTE]
> hookは確認と計画のレビューのし忘れを防ぐもので、中身は検査しません。作業ツリーを足さずに始める作業では、計画のレビューを飛ばしても止まりません。`git merge`、`git cherry-pick`、`git rebase`、`gh api` での書き込みと、ブランチを作らない一時的な作業ツリー(`--detach`)は止めません。`git revert` と、衝突を直した後のマージのコミットは、gitが2.54以上なら止めます。
>
> コミットは、gitが実際にコミットするときに止めます。別名、台本、ほかの言語からgitを動かしても、`--no-verify` を付けても止まります。ユーザーのgitの設定は変えず、Claudeのコマンドにだけ環境変数で渡します。一時の置き場(`/tmp`、`/var/folders`)のリポジトリ、コンテナや別の端末の中のgitは見ません。gitを使わずに書き込むライブラリも見ません。gitが2.54より古いときと、Windowsでは、コマンドの文字だけで判断するため、別名や台本の中のコミットは止まりません。
>
> `--no-verify`、`core.hooksPath`、`HUSKY=0` などでプロジェクトのhookを飛ばすコマンドは、実行の前に許可を求める画面が出ます。答える人がいない実行(`claude -p`)では、拒否されます。
>
> マージは、`git config dev-harness.test` でテストのコマンドを決めたリポジトリで、`gh pr merge` とGitHubのMCPのマージを確かめます。文書だけのPRと、合格した版に含まれるPR(積み重ねたPRの下側も)は止めません。コミットしていないファイルが混ざった合格は、PRの中身と一致しないため使えません。`gh api` でのマージ、`gh` の別名、`gh` をフルパスで呼ぶとき、別のリポジトリのPR、GitHubの画面でのマージは見ません。Windowsでは、MCPのマージだけを確かめます。ユーザーが `!` で動かすコマンドにも効くので、テストなしでマージするときは、先頭に `DEV_HARNESS_UNTESTED=1` を付けます。

---

## 開発

| コマンド | 内容 |
| --- | --- |
| `bash tests/hooks.sh` | hookの判定と、同梱するファイルの漏れを確かめる(約11秒) |
| `claude plugin eval . --scaffold --allow-tools Bash --no-publish -j 3` | プラグインのありとなしで、Claudeが手順どおりに動くかを比べる。モデルを42回動かすので、利用枠を使う |

## ライセンス

[MIT](LICENSE)。次の2つを元に、書き直した部分を含みます。

- `dev-workflow` の手順: [mattpocock/skills](https://github.com/mattpocock/skills)([MIT](skills/dev-workflow/procedures/LICENSE))
- `verify-changes` のテストの見方: [obra/superpowers](https://github.com/obra/superpowers)([MIT](skills/verify-changes/LICENSE-superpowers))
