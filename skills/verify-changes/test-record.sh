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
  elif mkdir -p "$(record_dir)" && touch "$(record_dir)/$tree"; then
    echo "テストに合格した。この中身を記録した: $tree"
  else
    echo "テストに合格したが、記録を書き込めなかった。"
  fi
  exit $status
}

check() {
  type -P jq >/dev/null || exit 0
  local input cmd cwd session dir
  input=$(cat)
  [[ "$input" == *commit* ]] || exit 0
  { IFS= read -r -d '' cmd; IFS= read -r -d '' cwd; IFS= read -r -d '' session; } < <(
    jq -j '(.tool_input.command // ""), "\u0000", (.cwd // ""), "\u0000", (.session_id // ""), "\u0000"' <<<"$input")
  is_git_commit "$cmd" || exit 0
  dir=$cwd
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
    log 不明 "$cwd" "$session"
    exit 0
  fi
  local top
  cd "$dir" 2>/dev/null && top=$(git rev-parse --show-toplevel 2>/dev/null) && cd "$top" || exit 0
  git config --get dev-harness.test >/dev/null || exit 0
  git diff-tree --no-commit-id --name-only --no-renames --diff-merges=first-parent -r --root HEAD | grep -vqE '\.md$' || exit 0
  if [[ -f "$(record_dir)/$(git rev-parse 'HEAD^{tree}')" ]]; then
    log 一致 "$PWD" "$session"
  else
    log 記録なし "$PWD" "$session"
  fi
}

case "${1:-}" in
run) run ;;
check) check ;;
esac
exit 0
