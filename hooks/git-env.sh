#!/usr/bin/env bash
# Claudeが動かすgitとghにだけ、コミットとマージの検査を渡す。環境変数で渡すので、ユーザーの設定は変えない。
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$ROOT/skills/verify-changes/common.sh"

# WindowsのPowerShellツールには、/ を含む値が渡らない。検査の名前だけが届くとgitが動かなくなるため、Windowsでは渡さない。
[[ -n "${CLAUDE_ENV_FILE:-}" ]] && ! type -P cygpath >/dev/null || exit 0
printf 'export PATH=%q:"$PATH"\n' "$ROOT/hooks/bin" >>"$CLAUDE_ENV_FILE"

type -P jq >/dev/null || exit 0
# 設定に書いた検査をgitが動かすのは、2.54から。
[[ "$(git version 2>/dev/null)" =~ ([0-9]+)\.([0-9]+) ]] &&
  ((BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] >= 54))) || exit 0
session=$(jq -r '.session_id // ""')
[[ -n "$session" ]] || exit 0

# Claudeの中から起動したClaudeでは、親が渡した分に重ねない。
base=${DEV_HARNESS_CONFIG_BASE:-${GIT_CONFIG_COUNT:-0}}
n=$base
put() { printf 'export %s=%q\n' "$1" "$2"; }
config() {
  put "GIT_CONFIG_KEY_$n" "$1"
  put "GIT_CONFIG_VALUE_$n" "$2"
  n=$((n + 1))
}
{
  put DEV_HARNESS_CONFIG_BASE "$base"
  put DEV_HARNESS_GATE "$ROOT/hooks/git-gate.sh"
  put DEV_HARNESS_MARKS "$MARK_DIR"
  # pre-commitではなくprepare-commit-msgで止めるのは、--no-verify で飛ばされないため。
  # 台本が無いときに通すのは、プラグインを前の版に戻しても、動いているセッションのコミットを止め続けないため。
  config hook.dev-harness-before.event prepare-commit-msg
  config hook.dev-harness-before.command '[ ! -f "$DEV_HARNESS_GATE" ] || bash "$DEV_HARNESS_GATE" before'
  config hook.dev-harness-after.event post-commit
  config hook.dev-harness-after.command '[ ! -f "$DEV_HARNESS_GATE" ] || bash "$DEV_HARNESS_GATE" after'
  put GIT_CONFIG_COUNT "$n"
} >>"$CLAUDE_ENV_FILE" && mkdir -p "$MARK_DIR" && touch "$MARK_DIR/$session.native"
exit 0
