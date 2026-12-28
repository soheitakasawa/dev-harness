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
  bash "$record" check <<<"$(at "$@")" >/dev/null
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

# 場所はgitの外にし、テストの記録の知らせを混ぜない。
reminded() {
  fire "$1" Bash "$(jq -cn --arg c "$2" --argjson o "$3" --arg d "$TMP" '{cwd: $d, tool_input: {command: $c}} + $o')" |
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

each() {
  local name=$1 want=$2 tool=${3:-Bash} cmd
  while IFS= read -r cmd; do expect "$name: $cmd" "$want" "$(try "$cmd" "$tool")"; done
}
reset
verify
each "gitのhookを飛ばすなら、ユーザーに確かめる" ask <<'E'
git commit --no-verify -m x
git commit -m "a b" --no-verify
git commit -nm x
git commit -qan -m x
cd /a && git push -u origin b --no-verify
git -C /a merge --no-verify b
git am -n x.patch
git -c core.hooksPath=/dev/null push
git config core.hooksPath /dev/null
git config --unset core.hooksPath
HUSKY=0 git push
export HUSKY=0; git push
SKIP=mypy git commit -m x
GIT_CONFIG_COUNT=0 git commit -m x
git -c hook.dev-harness-before.enabled=false commit -m x
A="b c" D=/x git push --no-verify
command git commit -n -m x
{ git commit -n -m x; }
git -c "core.hooksPath=/dev/null" commit -m x
env -u GIT_CONFIG_COUNT git commit -m x
unset GIT_CONFIG_COUNT; git commit -m x
env -i git commit -m x
GIT_REFLOG_ACTION=x git commit -m x
E
expect "gitのhookを飛ばすなら、ユーザーに確かめる: PowerShell" ask "$(try '$env:HUSKY = "0"; git push' PowerShell)"
each "飛ばさなければ、確かめない" null <<'E'
git push -n
git commit -m "--no-verify"
git commit -mnote
git config --get core.hooksPath
git config core.hooksPath
git config core.hooksPath 2>/dev/null; git push
git config --get core.hooksPath >/dev/null
A=1 git push origin b
git -C /a push origin b
HUSKY=0 pnpm install
SKIP=3; echo git
grep -rn "git push --no-verify" .
gh pr create --body "git push --no-verify"
E
reset
expect "確認の前なら、飛ばすかを聞く前に止める" deny "$(try 'git commit --no-verify -m x')"
each "ブランチの無い一時的な作業ツリーは止めない" null <<'E'
git worktree add --detach ../x origin/main
git fetch && git worktree add -q -d ../x; ls
E
each "一時的な作業ツリーでも、ブランチを作るなら止める" deny <<'E'
git worktree add --detach ../x && git -C ../x switch -c fix/1
git worktree add --detach ../x && git -C ../x switch --create=fix/1
git worktree add --detach ../x; git worktree add ../y
A=1 git worktree add ../y
E

# ここから、実際のgitにコミットの検査を渡して確かめる。
native="$TMP/native"
session_start() {
  : >"$TMP/env"
  CLAUDE_ENV_FILE="$TMP/env" fire SessionStart '' '{"session_id": "s9"}' >/dev/null
}
reset
session_start
if ! grep -q GIT_CONFIG_COUNT "$TMP/env"; then
  echo "gitが2.54より古いかWindowsのため、gitに渡す検査は確かめていない: $(git version)"
  expect "検査を渡せなければ、文字の照合に任せる" 0 "$(find "$CLAUDE_PLUGIN_DATA" -name '*.native' 2>/dev/null | wc -l | tr -d ' ')"
else
  git init -q "$native"
  git -C "$native" config dev-harness.test true
  in_session() {
    # $1のコマンドを、Claudeのツールと同じく、渡した環境で動かす。
    (cd "$native" && . "$TMP/env" && export DEV_HARNESS_TEMP='^$' CLAUDE_CODE_SESSION_ID=s9 \
      GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_EDITOR=true && eval "$1") 2>&1
  }
  allow() { fire PostToolUse Skill '{"session_id": "s9", "tool_input": {"skill": "verify-changes"}}'; }
  finish() { fire "${1:-PostToolUse}" Bash "$(jq -cn --arg d "$TMP" '{session_id: "s9", cwd: $d, tool_input: {command: "x"}}')" | jq -r '.hookSpecificOutput.additionalContext'; }
  tree() { git -C "$native" log --oneline 2>/dev/null | wc -l | tr -d ' '; }
  try9() { decision "$(fire PreToolUse Bash "$(jq -cn --arg c "$1" '{session_id: "s9", tool_input: {command: $c}}')")"; }

  expect "gitが検査するセッションでは、文字の照合で止めない" "null deny" "$(try9 'echo git commit') $(try9 'git worktree add ../x')"
  while IFS= read -r cmd; do
    out=$(in_session "$cmd")
    expect "確認の前は、gitの中で止まる: $cmd" "0 1" "$(tree) $(grep -c 'verify-changes スキルを呼び' <<<"$out")"
  done <<'E'
git commit --allow-empty -qm x
git commit --allow-empty -qm x --no-verify
git -c core.hooksPath=/dev/null commit --allow-empty -qm x
git -c alias.ci=commit ci --allow-empty -qm x
bash -euo pipefail -c "git commit --allow-empty -qm x"
echo "git commit --allow-empty -qm x" >../s.sh; bash ../s.sh
python3 -c 'import subprocess; subprocess.run(["git","commit","--allow-empty","-qm","x"])'
cd .. && git -C native commit --allow-empty -qm x
E
  expect "止めたことを、hookからも1回だけ伝える" "1 0" \
    "$(finish PostToolUseFailure | grep -c 'hookが止めた。コミットの前に') $(finish | grep -c 'hookが止めた')"
  allow
  in_session 'echo a >a.sh; git add a.sh; git commit -qm "fix: a"; echo b >b.sh; git add b.sh; git commit -qm "feat: b"'
  expect "確認の後は、1つのコマンドの中の2つのコミットを通す" 2 "$(tree)"
  told=$(finish)
  expect "合格の記録が無いコミットを、1つずつ知らせる" 2 "$(grep -c '合格の記録が無い' <<<"$told")"
  expect "fixのコミットだけ、種類の記録を促す" "fixのコミット($(git -C "$native" log -1 --format=%h HEAD~1))をした" "$(grep -oE 'fixのコミット\([^)]*\)をした' <<<"$told")"
  expect "同じコミットを、2回は知らせない" "" "$(finish)"
  in_session 'git commit --allow-empty -qm x' >/dev/null
  expect "コミットの後は、また止める" 2 "$(tree)"
  finish >/dev/null

  allow
  (cd "$native" && bash "$record" run >/dev/null 2>&1)
  in_session 'git commit --amend -qm "feat: c"' >/dev/null
  expect "合格した中身のコミットでは、何も知らせない" "" "$(finish PostToolUseFailure)"
  expect "コミットの後のコマンドが失敗しても、印を消す" 1 "$(in_session 'git commit --allow-empty -qm x' | grep -c スキルを呼び)"

  allow
  in_session 'git switch -qc one; echo 1 >one; git add one; git commit -qm one; git switch -q -; echo 2 >two; git add two; git commit -qm two; git tag two' >/dev/null
  finish >/dev/null
  before=$(tree)
  in_session 'git merge -q --no-edit one' >/dev/null
  expect "マージが作るコミットは止めない" "$((before + 2))" "$(tree)"
  in_session 'git switch -qc three HEAD~1; git cherry-pick one >/dev/null' >/dev/null
  expect "cherry-pickが作るコミットは止めない" one "$(git -C "$native" log -1 --format=%s)"
  in_session 'git switch -qc four one; git rebase -q three~1' >/dev/null
  expect "rebaseが作るコミットは止めない" "one two" "$(git -C "$native" log -2 --format=%s | paste -sd ' ' -)"
  in_session 'git switch -qc five two~1; git cherry-pick one two >/dev/null' >/dev/null
  expect "続けてのcherry-pickも止めない" 'two one' "$(git -C "$native" log -2 --format=%s | paste -sd ' ' -)"
  expect "つなぐだけのコミットは知らせない" "" "$(finish)"

  in_session 'git revert --no-edit HEAD' >/dev/null
  expect "取り消しのコミットは、確認の前は止める" two "$(git -C "$native" log -1 --format=%s)"
  allow
  in_session 'git revert --quit; git reset -q --hard; git revert --no-edit HEAD' >/dev/null
  expect "取り消しのコミットは、確認の後は通す" 'Revert "two"' "$(git -C "$native" log -1 --format=%s)"
  finish >/dev/null

  before=$(tree)
  in_session 'DEV_HARNESS_GATE=/none/git-gate.sh; git commit --allow-empty -qm x' >/dev/null
  expect "検査の台本が無くなっても、コミットを止め続けない" "$((before + 1))" "$(tree)"
  in_session 'git commit --allow-empty -qm x' >/dev/null
  fire PostToolUse Bash '{"session_id": "s9", "tool_input": {"command": "git commit -m x; ls"}}' >/dev/null
  expect "gitの中で止めたときは、文字の照合に戻さない" null "$(try9 'git commit -m x')"
  fire PostToolUse Bash '{"session_id": "s9", "tool_input": {"command": "echo git commit"}}' >/dev/null
  expect "コミットを動かしていなければ、文字の照合に戻さない" null "$(try9 'git commit -m x')"
  fire PostToolUseFailure Bash '{"session_id": "s9", "tool_input": {"command": "git commit -m x"}}' >/dev/null
  expect "コミットが失敗したときは、文字の照合に戻さない" null "$(try9 'git commit -m x')"
  fire PostToolUse Bash '{"session_id": "s9", "tool_input": {"command": "git commit -m x"}}' >/dev/null
  expect "コミットが通ったのにgitが書き残していなければ、文字の照合に戻す" deny "$(try9 'git commit -m x')"

  before=$(tree)
  in_session 'unset DEV_HARNESS_TEMP; git commit --allow-empty -qm x' >/dev/null
  expect "一時の置き場のリポジトリは止めない" "$((before + 1))" "$(tree)"
  in_session 'unset CLAUDE_CODE_SESSION_ID; git commit --allow-empty -qm x' >/dev/null
  expect "Claudeの外では止めない" "$((before + 2))" "$(tree)"
  expect "Claudeの中のClaudeでも、検査を重ねない" "$(cat "$TMP/env")" "$(. "$TMP/env"; session_start; cat "$TMP/env")"
  expect "前からある設定の後ろに足す" 5 "$(export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=a.b GIT_CONFIG_VALUE_0=c; session_start; . "$TMP/env"; echo "$GIT_CONFIG_COUNT")"
fi

# 計画や報告の「一般的な方法か」の行。
printf '%s\n' '{"message":{"content":[{"type":"tool_use","input":{"url":"https://example.com/doc"}}]}}' \
  '{"message":{"content":[{"type":"tool_result","content":"src/a.py git log --grep=\"x\""}]}}' \
  '{"message":{"content":[{"type":"text","text":"https://example.com/none `zzz`"}]}}' >"$TMP/transcript"
stop() {
  fire Stop '' "$(jq -cn --arg m "$1" --arg t "$TMP/transcript" --argjson a "${2:-false}" \
    '{last_assistant_message: $m, transcript_path: $t, stop_hook_active: $a}')" | jq -r .decision
}
while IFS= read -r line; do
  expect "見た先が無ければ書き直させる: $line" block "$(stop "計画です。"$'\n'"$line"$'\n'"続き https://example.com/doc")"
done <<'E'
一般的な方法か: はい
- **一般的な方法か:** 違います。理由はほかの人に影響するため
一般的な方法か：はい(https://example.com/none)
一般的な方法か: はい(`zzz` と同じ)
1. 一般的な方法か: はい
E
while IFS= read -r line; do
  expect "書き直させない: $line" "" "$(stop "計画です。"$'\n'"$line")"
done <<'E'
一般的な方法か: 調べていない
**一般的な方法か:** 調べていない
一般的な方法か: はい(https://example.com/doc)
一般的な方法か: 違う([文書](https://example.com/doc)。理由は…)
一般的な方法か: はい(`zzz` と `src/a.py` にそろえる)
一般的な方法か: はい(`--grep="x"` の形)
一般的な方法か: はい。https://example.com/doc#sectionと同じ
一般的な方法か: はい。見た先は https://example.com/doc.
> 一般的な方法か: はい(見た先)／調べていない
報告に「一般的な方法か: はい」と書く規則です
E
expect "書き直させるのは1回だけ" "" "$(stop '一般的な方法か: はい' true)"

# PRのマージ。ghの代わりに、決めたPRを返す台本を置く。
mkdir "$TMP/realgh"
cat >"$TMP/realgh/gh" <<'E'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_LOG"
[[ "$1 $2" == "pr view" ]] || exit 0
[[ -z "${GH_FAIL:-}" ]] || exit 1
jq -r "${!#}" "$GH_PR"
E
chmod +x "$TMP/realgh/gh"
export GH_LOG="$TMP/gh.log" GH_PR="$TMP/pr.json"
pr="$TMP/pr"
git init -q "$pr"
git -C "$pr" config user.name t
git -C "$pr" config user.email t@t
git -C "$pr" config dev-harness.test true
git -C "$pr" remote add origin https://github.com/o/r.git
save() { (cd "$pr" && echo "$1" >"$1" && git add -A && git commit -qm "$1" && git rev-parse HEAD); }
pr_is() {
  jq -n --arg h "$1" --arg p "${2:-a.py}" --argjson n "${3:-1}" \
    '{number: 7, url: "https://github.com/o/r/pull/7", headRefOid: $h, changedFiles: $n, files: [{path: $p}]}' >"$GH_PR"
}
# $1のコマンドを動かし、本物のghのマージまで届いたかを返す。
merges() {
  : >"$GH_LOG"
  (cd "${2:-$pr}" && PATH="$ROOT/hooks/bin:$TMP/realgh:$PATH" bash -c "$1") >"$TMP/gh.out" 2>&1
  grep -c '^pr.* merge' "$GH_LOG"
}
base=$(save base)
one=$(save one)
pr_is "$one"
while IFS= read -r cmd; do
  expect "合格の記録が無ければ、マージを止める: $cmd" "0 1" "$(merges "$cmd") $(grep -c 'PR #7 の最新の中身' "$TMP/gh.out")"
done <<'E'
gh pr merge 7 --merge
gh pr merge --rebase -t "x y" 7
gh pr merge -dt "x y" 7
gh pr -R o/r merge 7 -m
gh pr merge
for n in 7; do gh pr merge $n --merge --match-head-commit abc; done
E
# Windowsでは、ほかの言語から台本を起動できず、台本をPATHに置いてもいない。
if ! type -P cygpath >/dev/null; then
  merged=$(merges "python3 -c 'import subprocess; subprocess.run([\"gh\",\"pr\",\"merge\",\"7\"])'")
  expect "ほかの言語から動かすマージも止める" "0 1" "$merged $(grep -c 'PR #7 の最新の中身' "$TMP/gh.out")"
fi
merges 'gh pr merge -db text 7 -R o/r' >/dev/null
expect "本文を番号と取り違えずに、PRを読む" "pr view 7 -R o/r" "$(head -1 "$GH_LOG" | cut -d' ' -f1-5)"
expect "ユーザーが許可した形なら通す" 1 "$(merges 'DEV_HARNESS_UNTESTED=1 gh pr merge 7')"
expect "許可の形は、ユーザーに確かめる" ask "$(try 'DEV_HARNESS_UNTESTED=1 gh pr merge 7 --merge')"
expect "マージでなければ、PRを読まずに通す" "issue list --search merge x" "$(merges 'gh issue list --search "merge x"' >/dev/null; cat "$GH_LOG")"
expect "PRを読めなければ、理由を伝えて止める" "0 1" "$(GH_FAIL=1 merges 'gh pr merge 7') $(grep -c 'PRを読めず' "$TMP/gh.out")"
pr_is "$one" docs/a.md
expect "文書だけのPRは止めない" 1 "$(merges 'gh pr merge 7')"
pr_is "$one" docs/a.md 101
expect "一覧に載りきらないPRは、文書だけとみなさない" 0 "$(merges 'gh pr merge 7')"
pr_is "$one"
git -C "$pr" remote set-url origin https://github.com/o/r2.git
expect "別のリポジトリのPRは見ない" 1 "$(merges 'gh pr merge 7 -R o/r')"
git -C "$pr" remote set-url origin git@github.com:o/r.git
expect "sshのリモートでも見る" 0 "$(merges 'gh pr merge 7')"
mcp() { decision "$(fire PreToolUse mcp__github__merge_pull_request "$(jq -cn --arg d "$pr" '{cwd: $d, tool_input: {owner: "o", repo: "r", pull_number: 7}}')")"; }
expect "MCPのマージも止める" deny "$(PATH="$TMP/realgh:$PATH" mcp)"

(cd "$pr" && echo x >dirty && bash "$record" run >/dev/null)
expect "コミットしていない変更が混ざった合格では通さない" 0 "$(merges 'gh pr merge 7')"
rm "$pr/dirty"
two=$(save two)
(cd "$pr" && bash "$record" run >/dev/null)
expect "まとめた版で合格していれば、含まれるPRを通す" 1 "$(merges 'gh pr merge 7')"
expect "MCPのマージも、合格していれば通す" null "$(PATH="$TMP/realgh:$PATH" mcp)"
pr_is "$(save three)"
expect "合格した後に積んだコミットは止める" 0 "$(merges 'gh pr merge 7')"
(cd "$pr" && bash "$record" run >/dev/null)
(cd "$pr" && git commit -q --amend -m again)
pr_is "$(git -C "$pr" rev-parse HEAD)"
expect "同じ中身なら、コミットが違っても通す" 1 "$(merges 'gh pr merge 7')"
pr_is 1111111111111111111111111111111111111111
expect "手元に無いコミットは止める" 0 "$(merges 'gh pr merge 7')"
git -C "$pr" config --unset dev-harness.test
expect "テストのコマンドを決めていなければ、PRを読まずに通す" "pr merge 7" "$(merges 'gh pr merge 7' >/dev/null; cat "$GH_LOG")"
mkdir -p "$TMP/other/hooks/bin"
cp "$ROOT/hooks/bin/gh" "$TMP/other/hooks/bin/gh"
mkdir "$TMP/link"
ln -s "$ROOT/hooks/bin/gh" "$TMP/link/gh"
expect "自分へのリンクを、本物と取り違えない" 1 "$(merges "PATH='$TMP/link':\$PATH DEV_HARNESS_UNTESTED=1 gh pr merge 7")"
expect "別の場所の同じ台本と、呼び合わない" 1 "$(merges "PATH='$TMP/other/hooks/bin':\$PATH gh pr merge 7")"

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

# 会話の要約の後、Claude Codeはスキルの本文を先頭の5,000トークンまでしか戻さず、超えた分の手順は末尾から失われる。
length=$(jq -Rs length <"$ROOT/skills/dev-workflow/SKILL.md")
expect "dev-workflowの本文が5,000文字以内(今は$length文字)" 1 "$((length <= 5000))"

expect "hookが異常終了しない" "" "$(sort -u "$TMP/hook-failures" 2>/dev/null)"

printf '%d件中%d件が失敗\n' "$total" "$failed"
((failed == 0))
