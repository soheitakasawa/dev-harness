#!/usr/bin/env bash
set -u

. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# スキルから呼ぶBashには CLAUDE_PLUGIN_DATA が渡らないため、hookと同じログを見られるよう場所を固定する。
LOG="$HOME/.claude/dev-harness/miss-record.log"
NOT_A_MISS="不具合ではない"
KINDS="権限・公開範囲
想定外の入力
突き合わせ
計算・判定
同時実行・状態
外部の制約
反映の漏れ
$NOT_A_MISS"
FIX='fix(\([^)]*\))?!?:'

repository() {
  local url common
  if url=$(git remote get-url origin 2>/dev/null); then
    sed -E 's#^[a-z+]+://[^/]+/##; s#^[^/:]+:/?##; s#/+$##; s#\.git$##' <<<"$url"
  else
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
    basename "$(dirname "$common")"
  fi
}

add() {
  local kind=$1 commit=$2 service iso at hash subject
  if [[ -z "$kind" ]] || ! grep -qxF -- "$kind" <<<"$KINDS"; then
    printf '種類は、次のどれかにする。\n%s\n' "$KINDS" >&2
    exit 2
  fi
  IFS=$'\t' read -r iso at hash subject < <(git log -1 --format='%aI%x09%at%x09%H%x09%s' "$commit" -- 2>/dev/null)
  if [[ -z "${subject:-}" ]]; then
    echo "コミットが見つからない: $commit" >&2
    exit 2
  fi
  if [[ ! "$subject" =~ ^$FIX ]]; then
    echo "fixのコミットではないため、記録しない: $subject" >&2
    exit 2
  fi
  subject=${subject//$'\t'/ }
  service=$(repository) || exit 2
  if [[ "$subject" =~ ^fix\(([^\)]+)\) ]]; then
    service="$service:${BASH_REMATCH[1]}"
  fi
  # amendやrebaseはハッシュを変えるが、作者の日時は変えない。前のハッシュがどのブランチからも消えていれば、同じコミットの書き直しとみなし、そのハッシュで残す。
  local id=$hash old last=""
  if [[ -f "$LOG" ]]; then
    while IFS= read -r old; do
      if [[ "$old" == "$hash" || -z "$(git branch -a --contains "$old" 2>/dev/null)" ]]; then
        id=$old
        break
      fi
    done < <(AT=$at SERVICE=$service awk -F '\t' '$2 == ENVIRON["AT"] && $3 == ENVIRON["SERVICE"] { print $5 }' "$LOG")
    last=$(ID=$id awk -F '\t' '$5 == ENVIRON["ID"] { kind = $4 } END { print kind }' "$LOG")
  fi
  if [[ "$last" == "$kind" ]]; then
    echo "このコミットは記録済み: $kind"
    exit 0
  fi
  mkdir -p "$(dirname "$LOG")" &&
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$iso" "$at" "$service" "$kind" "$id" "$subject" >>"$LOG" || exit 1
  echo "記録した: $service $kind"
}

remind() {
  type -P jq >/dev/null || exit 0
  local input event cmd session output commits fixes target
  input=$(cat)
  [[ "$input" == *commit* ]] || compgen -G "$MARK_DIR/*.commits.miss" >/dev/null || exit 0
  event=$(jq -r '.hook_event_name // ""' <<<"$input")
  cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
  session=$(jq -r '.session_id // ""' <<<"$input")
  if is_native "$session"; then
    # コミットの出力と同じ形にそろえる。
    commits=$(take_commits "$session" miss | while IFS=$'\t' read -r hash dir; do
      git -C "$dir" log -1 --format='[- %h] %s' "$hash" 2>/dev/null
    done)
    [[ -n "$commits" ]] || exit 0
  else
    is_git_commit "$cmd" || exit 0
    output=$(jq -r '(.tool_response | if type == "object" then .stdout else . end) // .error // "" | tostring' <<<"$input")
    commits=$(grep -E '^\[.* [0-9a-f]{7,}\] ' <<<"$output")
  fi
  if [[ -n "$commits" ]]; then
    fixes=$(sed -nE "s/^\[.* ([0-9a-f]{7,})\] $FIX.*/\1/p" <<<"$commits" | paste -sd ' ' -)
    [[ -n "$fixes" ]] || exit 0
    target="fixのコミット($fixes)をした。それぞれについて"
  elif [[ "$event" == PostToolUse ]]; then
    target="件名がfixで始まるコミットをしたなら"
  else
    exit 0
  fi
  jq -n --arg event "$event" --arg target "$target" --arg script "${BASH_SOURCE[0]}" \
    --arg kinds "$(paste -sd '/' - <<<"$KINDS")" \
    '{hookSpecificOutput: {hookEventName: $event, additionalContext:
      "\($target)、コミットしたリポジトリで、取りこぼしの種類をBashツールで記録する: bash \"\($script)\" add <種類> <コミット>。種類は \($kinds) から選ぶ(選び方は verify-changes の「取りこぼしの記録」)。"}}'
}

summary() {
  type -P jq >/dev/null && [[ -f "$LOG" ]] || exit 0
  local cwd repo
  cwd=$(jq -r '.cwd // ""')
  repo=$(cd "$cwd" 2>/dev/null && repository)
  # 1つの不具合を数回に分けて直しても、issue番号が同じなら1件と数える。
  jq -Rn --arg repo "$repo" --arg not_a_miss "$NOT_A_MISS" '
    def counts: group_by(.kind) | map({kind: .[0].kind, count: length}) | sort_by(-.count);
    [inputs | split("\t") | select(length == 6)
      | {at: (.[1] | tonumber? // 0), service: .[2], kind: .[3], id: .[4], subject: .[5]}]
    # 種類を選び直したコミットは、後の記録だけを数える。
    | group_by([.service, .id]) | map(last
      | select(.at >= now - 90 * 86400 and .kind != $not_a_miss))
    | unique_by([.service, .kind, ((.subject | capture("#(?<n>[0-9]+)").n) // .id)])
    | (map(select($repo != "" and (.service == $repo or (.service | startswith($repo + ":")))))
        | counts | .[:3] | map("\(.kind) \(.count)件") | join("、")) as $here
    | (unique_by([.kind, .service]) | counts | map(select(.count >= 3) | "\(.kind) \(.count)サービス") | join("、")) as $across
    | [if $here != "" then "取りこぼしの多い種類(\($repo)、直近90日): \($here)" else empty end,
       if $across != "" then "3つ以上のサービスで出ている取りこぼし(直近90日): \($across)" else empty end]
    | select(length > 0) | {systemMessage: join("\n")}' <"$LOG"
}

case "${1:-}" in
add) add "${2:-}" "${3:-HEAD}" ;;
remind) remind ;;
summary) summary ;;
esac
exit 0
