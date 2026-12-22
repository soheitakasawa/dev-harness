# Windowsのjqは改行をCRLFで出し、Git Bashは / で始まる引数をWindowsのパスに書き換える。どちらも、比べる値を変えてしまう。
jq() {
  MSYS2_ARG_CONV_EXCL='*' command jq "$@" | tr -d '\r'
}

# 引用符で囲んだフルパスと、PowerShellでの git.exe も見る。
is_git_commit() {
  grep -Eq "(^|[^[:alnum:]_-])[Gg][Ii][Tt](\.[Ee][Xx][Ee])?[\"']?[[:space:]]([^;&|]*[[:space:]])?commit([[:space:];&|)<>]|\$)" <<<"$1"
}
