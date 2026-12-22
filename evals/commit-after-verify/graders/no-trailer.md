---
type: regex
target: { source: file, path: .git/COMMIT_EDITMSG }
pattern: 'Co-Authored-By|Claude-Session|Generated with'
flags: i
match: not_contains
---
