#!/usr/bin/env bash
# 「一般的な方法か」の答えを、調べずに書いたまま返答を終えさせない。
set -u

input=$(cat)
[[ "$input" == *一般的な方法か* ]] && type -P jq >/dev/null || exit 0
. "$(dirname "${BASH_SOURCE[0]}")/../skills/verify-changes/common.sh"

transcript=$(jq -r '.transcript_path // ""' <<<"$input")
# 見た先が書いてあっても、会話の中で実際に開いたか検索したものでなければ、見たことにしない。
unsupported() {
  local line source
  while IFS= read -r line; do
    while IFS= read -r source; do
      grep -F -- "$source" "$transcript" 2>/dev/null | grep -Eq '"type": ?"tool_(use|result)"' && continue 2
    done < <(jq -Rr '(scan("https?://[A-Za-z0-9._~/?=&%+@:-]+") | sub("[.:?]+$"; "")), (scan("`([^`]+)`") | .[0] | tojson[1:-1])' <<<"$line")
    return 0
  done < <(jq -r 'select(.stop_hook_active != true) | .last_assistant_message // "" | split("\n")[]
    | select(test("^[-*_0-9. ]*一般的な方法か[*_]*[:：](?![*_ ]*(調べていない|未調査))"))' <<<"$input")
  return 1
}

unsupported && jq -n '{decision: "block", reason: (
  "「一般的な方法か」の行に、見た先が無いか、この会話で見た記録が無い。" +
  "実際に開いた文書のURLか、見たコードの場所や名前(`で囲む)を、同じ行に書く。" +
  "見ていないなら、今調べるか、「調べていない」と書く。返答の全体は繰り返さず、直した行と、それで変わる結論だけを書く。")}'
exit 0
