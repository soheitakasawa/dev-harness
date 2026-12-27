# Windowsのjqは改行をCRLFで出し、Git Bashは / で始まる引数をWindowsのパスに書き換える。どちらも、比べる値を変えてしまう。
jq() {
  MSYS2_ARG_CONV_EXCL='*' command jq "$@" | tr -d '\r'
}

MARK_DIR="${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}}/claude-verify-gate"

reason_of() {
  case "$1" in
  verify-changes) echo "コミットの前に、Skillツールで verify-changes スキルを呼び、その手順で確認して、結果をユーザーに報告してから、もう一度コミットする。印はコミットのたびに消える。" ;;
  plan-review) echo "作業ツリーを足す前に、Skillツールで plan-review スキルを呼び、当たる変更かを判断する。当たるなら、計画のレビューの結果をユーザーに伝え、方針の承認を得てから足す。当たらないなら、そう伝えて足してよい。印は作業ツリーを足すたびに消える。" ;;
  esac
}

# git-env.sh がこのセッションのgitに検査を渡したか。渡していれば、コミットはgitの中で止まり、文字の照合は要らない。
is_native() { [[ -f "$MARK_DIR/$1.native" ]]; }

# gitが書き残した、まだ読んでいないコミット(ハッシュと場所)を取り出す。
take_commits() {
  local file="$MARK_DIR/$1.commits.$2" taken="$MARK_DIR/$1.taken.$2.$$"
  mv "$file" "$taken" 2>/dev/null || return 0
  cat "$taken"
  rm -f "$taken"
}

# 引用符で囲んだフルパスと、PowerShellでの git.exe も見る。
is_git_commit() {
  grep -Eq "(^|[^[:alnum:]_-])[Gg][Ii][Tt](\.[Ee][Xx][Ee])?[\"']?[[:space:]]([^;&|]*[[:space:]])?commit([[:space:];&|)<>]|\$)" <<<"$1"
}

# コミットメッセージやPRの題に書いた「git worktree add」で止めないよう、コマンドの先頭にあるものだけを見る。
GIT_HEAD="(^|[;&|(])[[:space:]]*((do|then|else|command|time|sudo|env|nohup|!|[{])[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|'[^']*'|[^[:space:]\"';&|])*[[:space:]]+)*"
GIT_HEAD+="[\"']?([^[:space:]\"';&|]*[/\\\\])?[Gg][Ii][Tt](\.[Ee][Xx][Ee])?[\"']?"
GIT_HEAD+="([[:space:]]+-[^[:space:]]+([[:space:]]+(\"[^\"]*\"|'[^']*'|[^-[:space:]\"'][^[:space:]]*))?)*[[:space:]]+"

is_git_worktree_add() {
  local cmd=$1
  # ブランチの無い作業ツリーは、比べる・試すための一時的なもので、変更に着手しない。同じコマンドでブランチを作るなら、着手とみなす。
  if ! grep -Eq '(switch|checkout)[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*[cCbB]|--create|--force-create|--orphan)' <<<"$cmd"; then
    cmd=$(sed -E 's/worktree[[:space:]]+add([[:space:]][^;&|]*)?[[:space:]](--detach|-[a-z]*d)([[:space:];&|)]|$)/worktree-detached\3/g' <<<"$cmd")
  fi
  grep -Eq "${GIT_HEAD}worktree[[:space:]]+add([[:space:];&|)<>]|\$)" <<<"$cmd"
}

starts_git_commit() { grep -Eq "${GIT_HEAD}commit([[:space:];&|)<>]|\$)" <<<"$1"; }

# gitのhookを飛ばすコマンドか。
skips_git_hooks() {
  local args="([^;&|\"']|\"[^\"]*\"|'[^']*')*"
  grep -Eiq -e "${GIT_HEAD}(commit|push|merge|pull|rebase|am)${args}[[:space:]]--no-veri" \
    -e "${GIT_HEAD}(commit|am)(${args}[[:space:]])?[[:space:]]*-[aqsve]*n[aqsvem]*([[:space:]]|\$)" \
    -e "(^|[;&|(])[[:space:]]*([^[:space:]\"']*[[:space:]]+)*[^[:space:]\"']*git[[:space:]]${args}[\"']?core\.hookspath(=|[[:space:]]+[^-;&|<>0-9[:space:]])" \
    -e "(^|[;&|(])[[:space:]]*git[[:space:]]+config[[:space:]]${args}unset${args}core\.hookspath" \
    -e "(^|[;&|([:space:]])(export[[:space:]]+)?SKIP=[^;&|]*[[:space:]]git[[:space:]]" <<<"$1" && return
  grep -Eiq "(^|[;&|([:space:]:])((HUSKY|LEFTHOOK)[[:space:]]*=[[:space:]]*[\"']?(0|false)|HUSKY_SKIP_HOOKS=1)|GIT_CONFIG_COUNT|GIT_REFLOG_ACTION=|(^|[;&|([:space:]])env[[:space:]]+-i|DEV_HARNESS_[A-Z]*=|hook\.dev-harness" <<<"$1" &&
    grep -Eiq "git(\.exe)?[\"']?[[:space:]]+([^;&|]*[[:space:]])?(commit|push|merge|pull|rebase|am)([[:space:];&|)]|\$)" <<<"$1"
}
