#!/usr/bin/env bash
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
RULES="$ROOT/rules/CLAUDE.md"
context=$(printf '共通の作業規則(`%s`)。すべての作業で守る。\n\n' "$RULES" && cat "$RULES")

if ! type -P jq >/dev/null; then
  printf '%s\n\n%s\n' "$context" '`jq` が無いため、コミットはhookで止まる。`jq` を入れるよう、最初の返答でユーザーに伝える。'
  exit 0
fi
. "$ROOT/skills/verify-changes/common.sh"
jq --arg context "$context" '{hookSpecificOutput: {hookEventName: .hook_event_name, additionalContext: $context}}'
