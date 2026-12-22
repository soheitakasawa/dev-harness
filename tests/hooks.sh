#!/usr/bin/env bash
set -u

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ROOT="$TMP/plugin root"
export CLAUDE_PLUGIN_DATA="$TMP/plugin data"
export HOME="$TMP/home"
mkdir -p "$ROOT"
git -C "$REPO" ls-files -z | (cd "$REPO" && tar --null -T - -cf -) | tar -xf - -C "$ROOT"

. "$ROOT/skills/verify-changes/common.sh"

total=0
failed=0

expect() {
  total=$((total + 1))
  if [[ "$2" != "$3" ]]; then
    failed=$((failed + 1))
    printf 'NG %s\n   期待: %s\n   実際: %s\n' "$1" "$2" "$3"
  fi
}

fire() {
  local event=$1 tool=$2 payload=$3 command
  jq -r --arg event "$event" --arg tool "$tool" '
    .hooks[$event][]? | select((.matcher // "") as $m | $m == "" or ($tool | test("^(" + $m + ")$")))
    | .hooks[].command' <"$ROOT/hooks/hooks.json" |
    while IFS= read -r command; do
      jq -c --arg event "$event" --arg tool "$tool" \
        '{session_id: "s1", hook_event_name: $event, tool_name: $tool} + .' <<<"$payload" |
        sh -c "${command/'${CLAUDE_PLUGIN_ROOT}'/$ROOT}" || echo "$event $command" >>"$TMP/hook-failures"
    done
}

command_input() { jq -cn --arg c "$1" '{tool_input: {command: $c}}'; }
skill_input() { jq -cn --arg s "$1" '{tool_input: {skill: $s}}'; }
decision() { jq -r '.hookSpecificOutput.permissionDecision' <<<"${1:-null}"; }
try() { decision "$(fire PreToolUse "${2:-Bash}" "$(command_input "$1")")"; }
verify() { fire PostToolUse Skill "$(skill_input "${1:-verify-changes}")"; }
reset() { rm -rf "$CLAUDE_PLUGIN_DATA"; }

while IFS= read -r cmd; do
  expect "確認の前は止める: $cmd" deny "$(try "$cmd")"
done <<'E'
git commit -m x
git -C /repo commit
git -c user.name=a commit --amend
git add . && git commit -m x
git commit;
git commit&&git push
(git commit)
git commit|cat
git commit>log
"/usr/bin/git" commit -m x
& "C:\Program Files\Git\cmd\git.exe" commit -m x
GIT.EXE commit -m x
E
expect "確認の前は止める: PowerShell" deny "$(try 'git commit -m x' PowerShell)"

while IFS= read -r cmd; do
  expect "コミットでなければ止めない: $cmd" null "$(try "$cmd")"
done <<'E'
ls
git status
git log; echo commit
git commit-tree HEAD
git add commit.txt
git switch fix/commit;
legit commit
E

for tool in mcp__github__push_files mcp__github__create_or_update_file; do
  expect "確認の前は止める: $tool" deny "$(try '' "$tool")"
done
expect "書き込まないツールは止めない" null "$(try '' mcp__github__get_issue)"

for skill in verify-changes dev-harness:verify-changes; do
  reset
  verify "$skill"
  expect "$skill の後は通す" null "$(try 'git commit -m x')"
done
for skill in dev-workflow other:verify-changes; do
  reset
  verify "$skill"
  expect "$skill の後も止める" deny "$(try 'git commit -m x')"
done

doc="$ROOT/skills/verify-changes/SKILL.md"
reset
fire PostToolUse Read "$(jq -cn --arg f "$doc" '{tool_input: {file_path: $f}}')"
expect "手順を全部読んだ後は通す" null "$(try 'git commit -m x')"
reset
fire PostToolUse Read "$(jq -cn --arg f "$doc" '{tool_input: {file_path: $f, limit: 5}}')"
expect "手順を一部だけ読んだ後は止める" deny "$(try 'git commit -m x')"

reset
verify
expect "別のセッションは止める" deny \
  "$(decision "$(fire PreToolUse Bash '{"session_id": "s2", "tool_input": {"command": "git commit"}}')")"
fire PostToolUse Bash "$(command_input 'git status')"
expect "コミット以外の実行では確認の記録を消さない" null "$(try 'git commit -m x')"

for event in PostToolUse PostToolUseFailure; do
  for tool in Bash PowerShell; do
    reset
    verify
    fire "$event" "$tool" "$(command_input 'git commit -m x')" >/dev/null
    expect "コミットの実行の後は、また止める: $event $tool" deny "$(try 'git commit -m x')"
  done
done
reset
verify
fire PostCompact '' '{}'
expect "会話の要約の後は、また止める" deny "$(try 'git commit -m x')"

enter() { decision "$(fire PreToolUse EnterWorktree "$(jq -cn --argjson i "$1" '{tool_input: $i}')")"; }
reset
verify
while IFS= read -r cmd; do
  expect "計画のレビューの前は止める: $cmd" deny "$(try "$cmd")"
done <<'E'
git worktree add ../x
git -C /repo worktree  add -b fix/1 ../x origin/main
git fetch && git worktree add ../x
for n in 1 2; do git worktree add ../$n; done
git -c a=b --no-pager -C "/a b" worktree add ../x
"/usr/bin/git" worktree add ../x
E
expect "計画のレビューの前は止める: EnterWorktree" deny "$(enter '{"name": "x"}')"
expect "今ある作業ツリーに移るだけなら止めない" null "$(enter '{"path": "/x"}')"
while IFS= read -r cmd; do
  expect "作業ツリーを足さなければ止めない: $cmd" null "$(try "$cmd")"
done <<'E'
git worktree list
git worktree remove ../x; git add a
git worktree address
git commit -m "feat: git worktree add をhookで止める"
gh pr create --title "git worktree add を止める"
E
reset
verify plan-review
expect "計画のレビューの後は通す" "null null" "$(try 'git worktree add ../x') $(enter '{"name": "x"}')"
expect "計画のレビューだけでは、コミットを止める" deny "$(try 'git commit -m x')"
expect "2つの操作を1行で行うなら、両方の印が要る" deny "$(try 'git worktree add ../x && git commit -m x')"
fire PostToolUse Bash "$(command_input 'git commit -m "git worktree add"')" >/dev/null
fire PostToolUseFailure Bash "$(command_input 'git worktree add ../x')" >/dev/null
expect "作業ツリーを足せなかったら、そのままやり直せる" null "$(try 'git worktree add ../x')"
fire PostToolUse Bash "$(command_input 'git worktree add ../x')" >/dev/null
expect "作業ツリーを足した後は、また止める" deny "$(try 'git worktree add ../y')"
verify plan-review
verify
fire PostToolUse Bash "$(command_input 'git commit -m x')" >/dev/null
expect "コミットは、計画のレビューの印を消さない" null "$(try 'git worktree add ../x')"
fire PostCompact '' '{}'
expect "会話の要約の後は、作業ツリーもまた止める" deny "$(try 'git worktree add ../x')"

expect "判定のhookが失敗したら止める設定になっている" block \
  "$(jq -r '.hooks.PreToolUse[].hooks[] | select(.command | contains("verify-gate.sh")) | .onFailure' <"$ROOT/hooks/hooks.json")"

record="$ROOT/skills/verify-changes/test-record.sh"
repo="$TMP/repo"
git init -q "$repo"
ci() { git -C "$repo" -c user.name=t -c user.email=t@t commit -q "$@"; }
at() { jq -cn --arg c "$1" --arg d "${2:-$repo}" '{cwd: $d, tool_input: {command: $c}}'; }
logged() {
  local before after
  before=$(cat "$CLAUDE_PLUGIN_DATA/test-record.log" 2>/dev/null | wc -l)
  bash "$record" check <<<"$(at "$@")"
  after=$(cat "$CLAUDE_PLUGIN_DATA/test-record.log" 2>/dev/null | wc -l)
  if ((after > before)); then tail -1 "$CLAUDE_PLUGIN_DATA/test-record.log" | cut -f2; else echo none; fi
}
tests_pass() { (cd "$repo" && bash "$record" run >/dev/null 2>&1); }

echo a >"$repo/a.sh"
git -C "$repo" add -A
ci -m init
expect "テストを決めていなければ記録しない" none "$(logged 'git commit -m x')"
git -C "$repo" config dev-harness.test 'grep -q a a.sh'
expect "テストを流していない中身のコミットは、記録なしと残す" 記録なし "$(logged 'git commit -m x')"
expect "コミットでなければ記録しない" none "$(logged 'git status')"
tests_pass
expect "テストに合格すると、終了コード0を返す" 0 $?
expect "合格した中身のコミットは、一致と残す" 一致 "$(logged 'git commit -m x')"
rm -f "$CLAUDE_PLUGIN_DATA/test-record.log"
fire PostToolUse Bash "$(at 'git commit -m x')" >/dev/null
expect "コミットの実行の後に、hookが記録を照合する" 一致 "$(cut -f2 "$CLAUDE_PLUGIN_DATA/test-record.log" 2>&1)"
expect "先頭のcdで移った先も見る" 一致 "$(logged "cd $repo && git commit -m x" "$TMP")"
expect "設定を上書きするコミットも照合する" 一致 "$(logged 'git -c user.name=a commit -m x')"
expect "PowerShellでの移動では、不明と残す" 不明 "$(logged "Set-Location $TMP; git commit")"
if type -P cygpath >/dev/null; then
  expect "Windowsの形のパスでも照合する" 一致 "$(logged 'git commit -m x' "$(cygpath -w "$repo")")"
fi
expect "相対パスのcd、途中のcd、git -Cでは、不明と残す" "不明 不明 不明" \
  "$(logged 'cd repo && git commit' "$TMP") $(logged "cd /; cd $repo && git commit" "$TMP") $(logged 'git -C repo commit' "$TMP")"
echo b >>"$repo/a.sh"
echo b >"$repo/b.sh"
tests_pass
git -C "$repo" add a.sh
ci -m a
expect "合格した中身の一部だけのコミットは、記録なしと残す" 記録なし "$(logged 'git commit -m x')"
git -C "$repo" add b.sh
ci -m b
expect "残りもコミットして合格した中身と揃えば、一致と残す" 一致 "$(logged 'git commit -m x')"
echo c >"$repo/c.sh"
git -C "$repo" add c.sh
ci -m c
expect "合格の後に足したファイルのコミットは、記録なしと残す" 記録なし "$(logged 'git commit -m x')"
echo d >"$repo/n.md"
git -C "$repo" add n.md
ci -m d
expect "文書だけのコミットは記録しない" none "$(logged 'git commit -m x')"
git -C "$repo" config dev-harness.test 'grep -q z a.sh'
echo e >>"$repo/a.sh"
git -C "$repo" add a.sh
ci -m e
tests_pass
expect "テストが失敗すると、その終了コードを返す" 1 $?
expect "失敗したテストの中身は、記録なしと残す" 記録なし "$(logged 'git commit -m x')"
git -C "$repo" switch -q -c topic
echo m >"$repo/m.sh"
git -C "$repo" add m.sh
ci -m m
git -C "$repo" switch -q -
git -C "$repo" merge -q --no-ff --no-commit topic >/dev/null 2>&1
ci -m merge
expect "マージのコミットも、変更があれば照合する" 記録なし "$(logged 'git commit -m x')"
records() { find "$repo/.git/dev-harness/tested" -type f | wc -l; }
before=$(records)
git -C "$repo" config dev-harness.test 'echo z >>a.sh'
tests_pass
expect "テストの途中でファイルが変わったら記録しない" "$before" "$(records)"
mv "$repo/.git/dev-harness" "$TMP/records"
touch "$repo/.git/dev-harness"
git -C "$repo" config dev-harness.test true
expect "記録を書き込めなければ、そう伝える" "テストに合格したが、記録を書き込めなかった。" \
  "$(cd "$repo" && bash "$record" run 2>/dev/null | tail -1)"
rm "$repo/.git/dev-harness"
mv "$TMP/records" "$repo/.git/dev-harness"
echo f >>"$repo/a.sh"
git -C "$repo" add a.sh
echo g >>"$repo/a.sh"
echo u >"$repo/u.sh"
git -C "$repo" config dev-harness.test true
tests_pass
expect "テストの記録はユーザーの索引を変えない" "MM a.sh|?? u.sh" "$(git -C "$repo" status --short | paste -sd '|' -)"
git -C "$repo" config --unset dev-harness.test
tests_pass
expect "テストを決めていないリポジトリでは、流さずに知らせる" 2 $?

miss="$ROOT/skills/verify-changes/miss-record.sh"
misses="$HOME/.claude/dev-harness/miss-record.log"
miss_add() { (cd "${dir:-$repo}" && bash "$miss" add "$@" >/dev/null 2>&1); echo $?; }
miss_last() { tail -1 "$misses" 2>/dev/null | cut -f3,4 | tr '\t' ' '; }
miss_count() { cat "$misses" 2>/dev/null | wc -l | tr -d ' '; }

expect "手順の種類の一覧が、台本と同じ" "$(bash "$miss" add 2>&1 | tail -n +2)" \
  "$(awk '/^## / { on = /取りこぼしの記録/ } on && /^\| / && !/^\| (種類|---)/' "$ROOT/skills/verify-changes/SKILL.md" |
    cut -d'|' -f2 | sed 's/^ //; s/ $//')"
ci --allow-empty -m 'fix: x'
expect "一覧に無い種類は記録しない" "2 0" "$(miss_add その他) $(miss_count)"
expect "originが無ければ、フォルダの名前で残す" "0 repo 突き合わせ" "$(miss_add 突き合わせ) $(miss_last)"
GIT_COMMITTER_DATE='2030-01-01T00:00:00Z' ci --amend --allow-empty -m 'fix: y'
expect "amendしたコミットは、2回残さない" "0 1" "$(miss_add 突き合わせ) $(miss_count)"
shown() { fire SessionStart "${1:-startup}" "$(jq -cn --arg d "${2:-$repo}" '{cwd: $d}')" | jq -r '.systemMessage // empty'; }
miss_add 計算・判定 >/dev/null
expect "種類を選び直したら、後の種類だけを数える" "取りこぼしの多い種類(repo、直近90日): 計算・判定 1件" "$(shown)"
export GIT_AUTHOR_DATE="$(($(date +%s) - 3600)) +0000"
for n in 1 2; do
  ci --allow-empty -m "fix: same"
  miss_add 外部の制約 >/dev/null
done
unset GIT_AUTHOR_DATE
expect "同じ時刻に作った別のコミットは、それぞれ数える" "取りこぼしの多い種類(repo、直近90日): 外部の制約 2件、計算・判定 1件" "$(shown)"
while IFS='|' read -r url name; do
  git -C "$repo" config remote.origin.url "$url"
  ci --allow-empty -m "fix: $name $url"
  expect "originから名前を取る: $url" "0 $name 計算・判定" "$(miss_add 計算・判定) $(miss_last)"
done <<'E'
https://user:pass@example.com/own/app.git|own/app
git@example.com:own/app.git|own/app
ssh://git@example.com:22/own/app/|own/app
E
git -C "$repo" worktree add -q "$TMP/worktree" -b wt
ci --allow-empty -m 'feat: main'
git -C "$TMP/worktree" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'fix(web)!: x'
expect "ワークツリーも同じリポジトリとして、範囲を足して残す" "0 own/app:web 想定外の入力" \
  "$(dir="$TMP/worktree" miss_add 想定外の入力) $(miss_last)"
ci --allow-empty -m 'fix: earlier'
ci --allow-empty -m 'feat: later'
expect "HEADでないコミットも、渡せば記録する" "0 own/app 外部の制約" "$(miss_add 外部の制約 HEAD~1) $(miss_last)"
for subject in 'feat: x' 'fixture: x' 'fixup! fix: x' 'Revert "fix: x"'; do
  ci --allow-empty -m "$subject"
  expect "fixでなければ記録しない: $subject" 2 "$(miss_add 想定外の入力)"
done

reminded() {
  fire "$1" Bash "$(jq -cn --arg c "$2" --argjson o "$3" '{tool_input: {command: $c}} + $o')" |
    jq -r '.hookSpecificOutput.additionalContext // empty' | sed 's/、.*//'
}
expect "fixのコミットだけを、ハッシュを添えて促す" "fixのコミット(abc1234 def5678)をした。それぞれについて" \
  "$(reminded PostToolUse 'git commit -m x; git commit -m y' \
    '{"tool_response": {"stdout": "[main (root-commit) abc1234] fix: a\n[a/b def5678] fix(web): b\n[main aaa9999] feat: fix: c"}}')"
expect "fixでないコミットでは促さない" "" \
  "$(reminded PostToolUse 'git commit -m x' '{"tool_response": {"stdout": "[main abc1234] feat: a"}}')"
expect "コミットの出力が無ければ、fixのときだけ記録するよう促す" "件名がfixで始まるコミットをしたなら" \
  "$(reminded PostToolUse 'git commit -qm x' '{"tool_response": {"stdout": ""}}')"
expect "コミットでなければ促さない" "" "$(reminded PostToolUse 'git log' '{"tool_response": {"stdout": "[main abc1234] fix: a"}}')"
expect "コミットの後のコマンドが失敗しても促す" "fixのコミット(abc1234)をした。それぞれについて" \
  "$(reminded PostToolUseFailure 'git commit -m x && git push' '{"error": "Exit code 1\n[main abc1234] fix: a"}')"
expect "コミットが失敗したら促さない" "" "$(reminded PostToolUseFailure 'git commit -m x' '{"error": "Exit code 1"}')"

row() { printf 'd\t%s\t%s\t%s\t%s\t%s\n' "$(($(date +%s) - $1 * 86400))" "$2" "$3" "$RANDOM$RANDOM" "$4" >>"$misses"; }
rm -f "$misses"
expect "記録が無ければ何も表示しない" "" "$(shown)"
row 91 own/app 突き合わせ 'fix: old'
row 1 own/app 不具合ではない 'fix: a'
row 1 own/application 突き合わせ 'fix: other'
echo broken >>"$misses"
expect "古い記録、不具合ではない記録、別のリポジトリ、壊れた行は数えない" "" "$(shown)"
row 89 own/app 突き合わせ 'fix: a'
row 1 own/app:web 突き合わせ 'fix(web): b'
row 1 own/app 計算・判定 'fix: #7 a'
row 2 own/app 計算・判定 'fix: #7 b'
row 1 b/b 突き合わせ 'fix: a'
across='3つ以上のサービスで出ている取りこぼし(直近90日): 突き合わせ 4サービス'
expect "今いるリポジトリの多い種類と、またがる種類を表示する" \
  $'取りこぼしの多い種類(own/app、直近90日): 突き合わせ 2件、計算・判定 1件\n'"$across" "$(shown)"
expect "gitの外では、またがる種類だけを表示する" "$across" "$(shown clear "$TMP")"
for source in resume compact fork; do
  expect "続きのセッションでは表示しない: $source" "" "$(shown "$source")"
done

for event in SessionStart SubagentStart; do
  output=$(fire "$event" '' '{}')
  expect "規則を読み込む: $event" "$event true true" "$(jq -r '.hookSpecificOutput |
    "\(.hookEventName) \(.additionalContext | contains("## 危ない操作")) \(.additionalContext | length < 10000)"' <<<"$output")"
done

mkdir "$TMP/bin"
for name in bash cat dirname grep; do
  printf '#!%s\nexec "%s" "$@"\n' "$(type -P bash)" "$(type -P "$name")" >"$TMP/bin/$name"
  chmod +x "$TMP/bin/$name"
done
without_jq() { PATH="$TMP/bin" bash "$ROOT/hooks/$1" ${2:-} <<<"$3"; }
expect "jqが無ければコミットを止める" deny \
  "$(decision "$(without_jq verify-gate.sh check '{"tool_name": "Bash", "tool_input": {"command": "git commit -m x"}}')")"
expect "jqが無ければ、作業ツリーを足すのも止める" deny \
  "$(decision "$(without_jq verify-gate.sh check '{"tool_name": "Bash", "tool_input": {"command": "git worktree add ../x"}}')")"
expect "jqが無くてもコミット以外は止めない" null \
  "$(decision "$(without_jq verify-gate.sh check '{"tool_name": "Bash", "tool_input": {"command": "ls"}}')")"
expect "jqが無ければ、テストの記録は何もせずに終わる" 0 \
  "$(PATH="$TMP/bin" bash "$record" check <<<"$(at 'git commit -am x')" 2>&1; echo $?)"
rules=$(without_jq load-rules.sh '' '{}')
expect "jqが無くても規則を読み込み、jqが要ることを伝える" "1 1" \
  "$(grep -c '^## 危ない操作' <<<"$rules") $(grep -c '`jq` を入れる' <<<"$rules")"

while IFS= read -r file; do
  while IFS= read -r link; do
    [[ -e "$(dirname "$file")/$link" ]]
    expect "リンク先がある: ${file#"$ROOT/"} → $link" 0 $?
  done < <(awk '/^ *```/ { fence = !fence } !fence' "$file" | grep -oE '\]\([^)#: ]+\)' | sed 's/^](//; s/)$//')
done < <(find "$ROOT/README.md" "$ROOT/rules" "$ROOT/skills" -name '*.md')

expect "hookが異常終了しない" "" "$(sort -u "$TMP/hook-failures" 2>/dev/null)"

printf '%d件中%d件が失敗\n' "$total" "$failed"
((failed == 0))
