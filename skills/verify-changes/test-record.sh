#!/usr/bin/env bash
set -u

. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

LOG_DIR="${CLAUDE_PLUGIN_DATA:-$HOME/.claude/dev-harness}"

fingerprint() {
  local index
  index=$(mktemp) || return 1
  cp "$(git rev-parse --git-path index)" "$index" 2>/dev/null || rm -f "$index"
  GIT_INDEX_FILE=$index git add -A >/dev/null 2>&1 && GIT_INDEX_FILE=$index git write-tree
  local status=$?
  rm -f "$index"
  return $status
}

record_dir() {
  printf '%s/dev-harness/tested\n' "$(git rev-parse --path-format=absolute --git-common-dir)"
}

# 合格した中身がコミット済みなら、そのコミット。まとめた版に含まれるPRを、マージのときに見分けるために残す。
tested_commit() {
  [[ "$(git rev-parse -q --verify 'HEAD^{tree}')" != "$1" ]] || git rev-parse HEAD
}

log() {
  mkdir -p "$LOG_DIR" &&
    printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$1" "$2" "$3" >>"$LOG_DIR/test-record.log"
}

run() {
  local cmd tree
  cmd=$(git config --get dev-harness.test) || {
    echo "このリポジトリにはテストのコマンドが決まっていない。git config dev-harness.test '<コマンド>' で決める。" >&2
    exit 2
  }
  cd "$(git rev-parse --show-toplevel)" || exit 2
  tree=$(fingerprint) || exit 2
  bash -c "$cmd"
  local status=$?
  if [[ $status -ne 0 ]]; then
    echo "テストが失敗した(終了コード $status)。記録していない。"
  elif [[ "$(fingerprint)" != "$tree" ]]; then
    echo "テストの途中でファイルが変わった。どの中身に合格したかが分からないため、記録していない。"
  elif mkdir -p "$(record_dir)" && tested_commit "$tree" >>"$(record_dir)/$tree"; then
    echo "テストに合格した。この中身を記録した: $tree"
  else
    echo "テストに合格したが、記録を書き込めなかった。"
  fi
  exit $status
}

notice=""

unknown() {
  log 不明 "$1" "$session"
  git -C "$1" config --get dev-harness.test >/dev/null 2>&1 &&
    notice+="コミットした場所を読み取れず、テストの合格の記録と照合していない。次からは \`cd <絶対パス> && git commit\` の形にする。"$'\n'
}

check_commit() {
  local hash
  hash=$(git -C "$2" rev-parse -q --verify "$1^{commit}" 2>/dev/null) && cd "$(git -C "$2" rev-parse --show-toplevel)" || return
  git config --get dev-harness.test >/dev/null || return
  git diff-tree --no-commit-id --name-only --no-renames --diff-merges=first-parent -r --root "$hash" | grep -vqE '\.md$' || return
  if [[ -f "$(record_dir)/$(git rev-parse "$hash^{tree}")" ]]; then
    log 一致 "$PWD" "$session"
  else
    log 記録なし "$PWD" "$session"
    notice+="コミット ${hash:0:9} ($PWD)の中身には、テスト全体の合格の記録が無い。変更の重さが普通以上なら、pushの前に verify-changes の「テスト」の手順で回す。軽い変更、または同じ中身を別の方法で全件回したなら、そのことを報告に書く。"$'\n'
  fi
}

# gitに検査を渡せない環境で、コマンドの文字からコミットした場所を読む。
check_command() {
  local cmd=$1 dir=$cwd
  is_git_commit "$cmd" || return
  if [[ $cmd =~ ^cd[[:space:]]+([^\;\&\|[:space:]]+)[[:space:]]*(\&\&|\;) ]]; then
    dir=${BASH_REMATCH[1]}
    cmd=${cmd#"${BASH_REMATCH[0]}"}
    dir=${dir//\"/}
    dir=${dir//\'/}
    dir=${dir/#\~/$HOME}
  fi
  if [[ $dir =~ ^[A-Za-z]:[\\/] ]] && type -P cygpath >/dev/null; then
    dir=$(cygpath -u "$dir")
  fi
  if [[ $dir != /* ]] || [[ $dir == *'$'* ]] || grep -Eiq '(^|[;&|(`[:space:]])(cd|chdir|pushd|sl|set-location|push-location)([[:space:]]|$)' <<<"$cmd" ||
    grep -Eq '[Gg][Ii][Tt](\.[Ee][Xx][Ee])?["'\'']?[[:space:]]+-C' <<<"$cmd"; then
    unknown "$cwd"
  else
    check_commit HEAD "$dir"
  fi
}

check() {
  type -P jq >/dev/null || exit 0
  local input cmd cwd session event hash dir
  input=$(cat)
  [[ "$input" == *commit* ]] || compgen -G "$MARK_DIR/*.commits.test" >/dev/null || exit 0
  { for name in cmd cwd session event; do IFS= read -r -d '' "$name"; done; } < <(
    jq -j '(.tool_input.command, .cwd, .session_id, .hook_event_name) | (. // ""), "\u0000"' <<<"$input")
  if is_native "$session"; then
    while IFS=$'\t' read -r hash dir; do check_commit "$hash" "$dir"; done < <(take_commits "$session" test)
  elif [[ "$event" != PostToolUseFailure ]]; then
    check_command "$cmd"
  fi
  [[ -z "$notice" ]] || jq -n --arg event "${event:-PostToolUse}" --arg notice "$notice" \
    '{hookSpecificOutput: {hookEventName: $event, additionalContext: $notice}}'
}

case "${1:-}" in
run) run ;;
check) check ;;
esac
exit 0
