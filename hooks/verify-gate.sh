#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MARK_DIR="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}}/claude-verify-gate"

input=$(cat)

# Windowsではコマンドの起動が遅いため、止める対象でありえない入力は、jqを起動する前に抜ける。
if [[ "${1:-}" == check || "${1:-}" == consume ]] &&
  [[ "$input" != *commit* && "$input" != *mcp__github__* && "$input" != *orktree* ]]; then
  exit 0
fi

if ! type -P jq >/dev/null; then
  if [[ "${1:-}" == check ]] &&
    grep -Eq 'git.*(commit|worktree.*add)|mcp__github__(push_files|create_or_update_file)|"EnterWorktree"' <<<"$input"; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"jqが無いため、確認や計画のレビューが済んだかを判定できず、止めた。jqを入れるようユーザーに伝える。"}}'
  fi
  exit 0
fi

. "$ROOT/skills/verify-changes/common.sh"

session=$(jq -r '.session_id // "nosession"' <<<"$input")
tool=$(jq -r '.tool_name // ""' <<<"$input")

mark_of() { echo "$MARK_DIR/$session.$1"; }

# この操作の前に呼ぶスキル。
needed_skills() {
  local cmd
  cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
  if [[ "$tool" == mcp__github__push_files || "$tool" == mcp__github__create_or_update_file ]] || is_git_commit "$cmd"; then
    echo verify-changes
  fi
  # pathを渡したEnterWorktreeは、今ある作業ツリーに移るだけで、足さない。
  if is_git_worktree_add "$cmd" ||
    [[ "$tool" == EnterWorktree && -z "$(jq -r '.tool_input.path // ""' <<<"$input")" ]]; then
    echo plan-review
  fi
}

reason_of() {
  case "$1" in
  verify-changes) echo "コミットの前に、Skillツールで verify-changes スキルを呼び、その手順で確認して、結果をユーザーに報告してから、もう一度コミットする。印はコミットのたびに消える。" ;;
  plan-review) echo "作業ツリーを足す前に、Skillツールで plan-review スキルを呼び、当たる変更かを判断する。当たるなら、計画のレビューの結果をユーザーに伝え、方針の承認を得てから足す。当たらないなら、そう伝えて足してよい。印は作業ツリーを足すたびに消える。" ;;
  esac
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
    if [[ ! -f "$(mark_of "$name")" ]]; then
      jq -n --arg reason "$(reason_of "$name")" '{hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: $reason
      }}'
      break
    fi
  done
  ;;
consume)
  event=$(jq -r '.hook_event_name // ""' <<<"$input")
  for name in $(needed_skills); do
    # ブランチ名の重複などで作業ツリーを足せなかったときは、同じ計画のままやり直せるようにする。
    [[ "$name" == plan-review && "$event" == PostToolUseFailure ]] || rm -f "$(mark_of "$name")"
  done
  ;;
clear)
  rm -f "$(mark_of verify-changes)" "$(mark_of plan-review)"
  ;;
esac
exit 0
