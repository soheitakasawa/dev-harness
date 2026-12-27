#!/usr/bin/env bash
# gitがコミットの前(before)と後(after)に呼ぶ。コマンドの書き方によらず、実際のコミットだけを見る。
set -u

session=${CLAUDE_CODE_SESSION_ID:-}
[[ -n "$session" && -n "${DEV_HARNESS_MARKS:-}" ]] || exit 0
. "$(dirname "${BASH_SOURCE[0]}")/../skills/verify-changes/common.sh"
mark="$DEV_HARNESS_MARKS/$session"

# テストなどが一時の置き場に作るリポジトリは見ない。作業ツリーだけが一時の置き場にあるときは、元のリポジトリの場所で決める。
common=$(git rev-parse --path-format=absolute --git-common-dir) || exit 0
[[ "$common/" =~ ${DEV_HARNESS_TEMP:-^(/private)?(/tmp|/var/folders)/} ]] && exit 0

# merge・rebase・cherry-pickが作るコミットは、今あるコミットをつなぎ直すだけなので見ない。取り消し(revert)は動きを変えるので見る。
git_dir=$(git rev-parse --absolute-git-dir)
[[ -n "${GIT_REFLOG_ACTION:-}" || -f "$git_dir/CHERRY_PICK_HEAD" ]] && exit 0

case "${1:-}" in
before)
  [[ -f "$mark.verify-changes" ]] && exit 0
  echo "dev-harnessのhookがコミットを止めた。$(reason_of verify-changes)" >&2
  # コマンドの出力だけでは、従ってよい指示かをClaudeが見分けられない。実行の後のhookからも伝える。
  touch "$mark.stopped"
  exit 1
  ;;
after)
  # ツールの実行の後に、3つのhookが並んで読む。取り合わないよう、別々に書く。
  for reader in mark test miss; do
    printf '%s\t%s\n' "$(git rev-parse HEAD)" "$(git rev-parse --show-toplevel)" >>"$mark.commits.$reader"
  done
  ;;
esac
exit 0
