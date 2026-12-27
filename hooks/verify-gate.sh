#!/usr/bin/env bash
set -u
shopt -s extglob

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

. "$ROOT/skills/verify-changes/common.sh"
input=$(cat)

# Windowsではコマンドの起動が遅いため、止める対象でありえない入力は、jqを起動する前に抜ける。
if [[ "${1:-}" == check || "${1:-}" == consume ]] &&
  [[ "$input" != *commit* && "$input" != *mcp__github__* && "$input" != *orktree* && "$input" != *git* && "$input" != *DEV_HARNESS_* ]] &&
  ! { [[ "$1" == consume ]] && compgen -G "$MARK_DIR/*.@(commits.mark|stopped)" >/dev/null; }; then
  exit 0
fi

if ! type -P jq >/dev/null; then
  if [[ "${1:-}" == check ]] &&
    grep -Eq 'git.*(commit|worktree.*add)|mcp__github__(push_files|create_or_update_file|merge_pull_request)|DEV_HARNESS_UNTESTED|"EnterWorktree"' <<<"$input"; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"jqが無いため、確認や計画のレビューが済んだかを判定できず、止めた。jqを入れるようユーザーに伝える。"}}'
  fi
  exit 0
fi

session=$(jq -r '.session_id // "nosession"' <<<"$input")
tool=$(jq -r '.tool_name // ""' <<<"$input")

mark_of() { echo "$MARK_DIR/$session.$1"; }

# この操作の前に呼ぶスキル。
needed_skills() {
  local cmd
  cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
  if [[ "$tool" == mcp__github__push_files || "$tool" == mcp__github__create_or_update_file ]] ||
    { ! is_native "$session" && is_git_commit "$cmd"; }; then
    echo verify-changes
  fi
  # pathを渡したEnterWorktreeは、今ある作業ツリーに移るだけで、足さない。
  if is_git_worktree_add "$cmd" ||
    [[ "$tool" == EnterWorktree && -z "$(jq -r '.tool_input.path // ""' <<<"$input")" ]]; then
    echo plan-review
  fi
}

decide() {
  jq -n --arg decision "$1" --arg reason "$2" '{hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: $decision,
    permissionDecisionReason: $reason
  }}'
  exit 0
}

case "${1:-}" in
mark)
  skill=$(jq -r '.tool_input.skill // ""' <<<"$input")
  file=$(jq -r '.tool_input.file_path // ""' <<<"$input")
  partial=$(jq -r '(.tool_input.offset // .tool_input.limit) != null' <<<"$input")
  for name in verify-changes plan-review; do
    if [[ "$tool" == Skill && "${skill#dev-harness:}" == "$name" ]] ||
      [[ "$tool" == Read && "$partial" == false && -n "$file" && "$file" -ef "$ROOT/skills/$name/SKILL.md" ]]; then
      mkdir -p "$MARK_DIR" && touch "$(mark_of "$name")"
    fi
  done
  ;;
check)
  for name in $(needed_skills); do
    [[ -f "$(mark_of "$name")" ]] || decide deny "$(reason_of "$name")"
  done
  if [[ "$tool" == mcp__github__merge_pull_request ]]; then
    IFS=$'\t' read -r cwd number repo < <(
      jq -r '[.cwd, .tool_input.pull_number, "\(.tool_input.owner)/\(.tool_input.repo)"] | @tsv' <<<"$input")
    reason=$(cd "$cwd" && bash "$ROOT/hooks/merge-gate.sh" gh pr merge "$number" -R "$repo" 2>&1) || decide deny "$reason"
  fi
  # 飛ばしてよいかをAIに判断させないよう、denyではなくaskで、ユーザーに直接確かめる。
  if [[ "$tool" == Bash || "$tool" == PowerShell ]]; then
    cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
    [[ "$cmd" != *DEV_HARNESS_UNTESTED=* ]] ||
      decide ask "テスト全体の合格の記録が無いPRをマージするコマンド。テストなしで進めてよいときだけ許可する。"
    ! skips_git_hooks "$cmd" ||
      decide ask "gitのhook(コミットやpushの前の自動検査)を飛ばすコマンド。検査なしで進めてよいときだけ許可する。"
  fi
  ;;
consume)
  event=$(jq -r '.hook_event_name // ""' <<<"$input")
  commits=$(take_commits "$session" mark)
  [[ -z "$commits" ]] || rm -f "$(mark_of verify-changes)"
  if rm "$(mark_of stopped)" 2>/dev/null; then
    commits=stopped
    jq -n --arg event "$event" --arg reason "$(reason_of verify-changes)" \
      '{hookSpecificOutput: {hookEventName: $event, additionalContext: "このコマンドの中のコミットを、dev-harnessのhookが止めた。\($reason)"}}'
  fi
  for name in $(needed_skills); do
    # ブランチ名の重複などで作業ツリーを足せなかったときは、同じ計画のままやり直せるようにする。
    [[ "$name" == plan-review && "$event" == PostToolUseFailure ]] || rm -f "$(mark_of "$name")"
  done
  # コミットが通ったのにgitが何も書き残していなければ、検査が届いていない。素通りを続けないよう、文字の照合に戻す。
  if [[ -z "$commits" && "$event" == PostToolUse ]] && is_native "$session" &&
    starts_git_commit "$(jq -r '.tool_input.command // ""' <<<"$input")"; then
    rm -f "$(mark_of native)" "$(mark_of verify-changes)"
  fi
  ;;
clear)
  rm -f "$(mark_of verify-changes)" "$(mark_of plan-review)"
  ;;
esac
exit 0
