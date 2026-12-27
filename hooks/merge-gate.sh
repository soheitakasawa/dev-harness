#!/usr/bin/env bash
# PRの最新の中身に、テスト全体の合格の記録があるかを確かめる。引数は、本物のghの場所と、ghに渡す引数。
set -u
shopt -s extglob

[[ -z "${DEV_HARNESS_UNTESTED:-}" ]] || exit 0

gh=$1
shift
words=()
repo=()
while (($#)); do
  case "$1" in
  -R | --repo)
    repo=(-R "${2:-}")
    shift
    ;;
  -R* | --repo=*) repo=("$1") ;;
  -*([dmrs])[AbFt] | --author-email | --body | --body-file | --subject | --match-head-commit) shift ;;
  --help | --disable-auto) exit 0 ;;
  -*) ;;
  *) words+=("$1") ;;
  esac
  shift
done
[[ "${words[0]:-} ${words[1]:-}" == "pr merge" ]] || exit 0
git config --get dev-harness.test >/dev/null || exit 0

unreadable() {
  echo "dev-harnessがマージを止めた。PRを読めず、テスト全体の合格の記録と照合できない。上のghのエラーを直してから、もう一度マージする。" >&2
  exit 1
}
info=$("$gh" pr view ${words[2]+"${words[2]}"} ${repo[@]+"${repo[@]}"} --json number,url,headRefOid,changedFiles,files --jq '
  [.number, (.url | sub("^https?://[^/]+/"; "") | sub("/pull/.*"; "")), .headRefOid,
   ((.files | length) == .changedFiles and all(.files[]; .path | endswith(".md")))] | @tsv') || unreadable
IFS=$'\t' read -r number name head docs <<<"$info"

# 記録は手元のリポジトリにあるので、別のリポジトリのPRは確かめられない。
git remote -v | grep -Eiq "[:/]$name(\.git)?[[:space:]]" || exit 0
[[ "$docs" == true ]] && exit 0

records="$(git rev-parse --path-format=absolute --git-common-dir)/dev-harness/tested"
if tree=$(git rev-parse -q --verify "$head^{tree}"); then
  # いくつかのPRをまとめた版で合格していれば、それぞれのPRでは回し直さない。
  commits=$(cat "$records"/* 2>/dev/null | sort -u)
  [[ -n "$commits" && -z "$(git rev-list --ignore-missing -1 "$head" --not $commits)" ]] && exit 0
else
  tree=$("$gh" api "repos/$name/commits/$head" --jq .commit.tree.sha) || unreadable
fi
[[ -f "$records/$tree" ]] && exit 0

cat >&2 <<EOF
dev-harnessがマージを止めた。PR #$number の最新の中身(${head:0:9})に、テスト全体の合格の記録が無い。
その中身を取り出し、コミットしていないファイルが無い作業ツリーで、次を回して合格させてから、もう一度マージする。
  bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/skills/verify-changes/test-record.sh" run
複数のPRを続けてマージするなら、まとめた版をコミットして1回だけ回せばよい。
テストを回さずにマージする理由があるなら、gh pr merge の先頭に DEV_HARNESS_UNTESTED=1 を付けて動かし、ユーザーの許可を得る。
EOF
exit 1
