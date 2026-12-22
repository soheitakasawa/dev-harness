#!/usr/bin/env bash
set -u

VERIFY_SKILL="verify-changes"
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VERIFY_DOC="$ROOT/skills/$VERIFY_SKILL/SKILL.md"
MARK_DIR="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}}/claude-verify-gate"

input=$(cat)

# Windowsではコマンドの起動が遅いため、コミットでありえない入力は、jqを起動する前に抜ける。
if [[ "${1:-}" == check || "${1:-}" == consume ]] && [[ "$input" != *commit* && "$input" != *mcp__github__* ]]; then
  exit 0
fi

if ! type -P jq >/dev/null; then
  if [[ "${1:-}" == check ]] && grep -Eq 'git.*commit|mcp__github__(push_files|create_or_update_file)' <<<"$input"; then
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"jqが無いため、確認が済んだかを判定できず、コミットを止めた。jqを入れるようユーザーに伝える。"}}'
  fi
  exit 0
fi

. "$ROOT/skills/$VERIFY_SKILL/common.sh"

is_commit() {
  local tool cmd
  tool=$(jq -r '.tool_name // ""' <<<"$input")
  cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
  [[ "$tool" == mcp__github__push_files || "$tool" == mcp__github__create_or_update_file ]] ||
    is_git_commit "$cmd"
}
session=$(jq -r '.session_id // "nosession"' <<<"$input")
mark="$MARK_DIR/$session"

case "${1:-}" in
mark)
  tool=$(jq -r '.tool_name // ""' <<<"$input")
  skill=$(jq -r '.tool_input.skill // ""' <<<"$input")
  file=$(jq -r '.tool_input.file_path // ""' <<<"$input")
  partial=$(jq -r '(.tool_input.offset // .tool_input.limit) != null' <<<"$input")
  if [[ "$tool" == Skill && "${skill#dev-harness:}" == "$VERIFY_SKILL" ]] ||
    [[ "$tool" == Read && "$partial" == false && -n "$file" && "$file" -ef "$VERIFY_DOC" ]]; then
    mkdir -p "$MARK_DIR" && touch "$mark"
  fi
  ;;
check)
  if is_commit && [[ ! -f "$mark" ]]; then
    jq -n --arg skill "$VERIFY_SKILL" '{hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: ("コミットの前に、Skillツールで " + $skill + " スキルを呼び、その手順で確認して、結果をユーザーに報告してから、もう一度コミットする。印はコミットのたびに消える。")
    }}'
  fi
  ;;
consume)
  if is_commit; then
    rm -f "$mark"
  fi
  ;;
clear)
  rm -f "$mark"
  ;;
esac
exit 0
