#!/usr/bin/env bash
# 計測用のファイルを ~/.claude に置き、settings.json に登録する(README「6.9」)
set -e
SRC="$(cd "$(dirname "$0")" && pwd)"

mkdir -p ~/.claude
cp "$SRC/statusline.sh" "$SRC/metrics-hook.sh" "$SRC/metrics-turn.jq" ~/.claude/
chmod +x ~/.claude/statusline.sh ~/.claude/metrics-hook.sh

[ -f ~/.claude/settings.json ] || echo '{}' > ~/.claude/settings.json

jq '.statusLine = {type: "command", command: "~/.claude/statusline.sh"}
    | ([{hooks: [{type: "command", command: "~/.claude/metrics-hook.sh"}]}]) as $h
    | .hooks.UserPromptSubmit = $h
    | .hooks.PostToolUse = $h
    | .hooks.PostToolUseFailure = $h
    | .hooks.Stop = $h' ~/.claude/settings.json > ~/.claude/settings.json.tmp \
  && mv ~/.claude/settings.json.tmp ~/.claude/settings.json

echo "計測用のフックとステータスラインを ~/.claude に登録しました"
