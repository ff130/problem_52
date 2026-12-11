#!/usr/bin/env bash
# statusline.sh — 直近のやり取りの計測値を2行で表示する(README「6.7」)
# エラーは出さず、終了コードは常に 0。

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

main() {
  local input model ctx tp sid log result=null
  input=$(cat)

  model=$(jq -r '.model.display_name | if . == null then "-" else tostring end' <<<"$input")
  ctx=$(jq -r '.context_window.used_percentage | if type == "number" then "\(floor)%" else "-" end' <<<"$input")
  tp=$(jq -r '.transcript_path // ""' <<<"$input")
  sid=$(jq -r '.session_id // ""' <<<"$input")
  [ -n "$model" ] || model="-"
  [ -n "$ctx" ] || ctx="-"

  if [ -n "$tp" ] && [ -n "$sid" ]; then
    log="$HOME/.claude/metrics/$sid.jsonl"
    if [ -f "$tp" ] && [ -f "$log" ]; then
      result=$(jq -n --slurpfile log "$log" --argjson now "$(date +%s%3N)" -f "$DIR/metrics-turn.jq" < "$tp")
      [ -n "$result" ] || result=null
    fi
  fi

  jq -r --arg model "$model" --arg ctx "$ctx" '
    def comma: tostring | if length <= 3 then . else (.[:-3] | comma) + "," + .[-3:] end;
    def num: if . == null then "-" else (floor | comma) end;
    def pad2: tostring | if length < 2 then "0" + . else . end;
    def dur:
      if . == null then "-"
      else (. / 1000 | floor) as $s
        | if $s >= 3600 then "\($s / 3600 | floor)h\(($s % 3600) / 60 | floor | pad2)m"
          elif $s >= 60 then "\($s / 60 | floor)m\($s % 60 | pad2)s"
          else "\($s)s" end
      end;
    def seg: "[入力:\(.in.sum | num) /出力:\(.out | num) /時間:\(.ms | dur)]";
    def ms3:
      if . == null then "-"
      else (. * 1000 | round) as $n
        | ($n % 1000 | tostring) as $f
        | "\($n / 1000 | floor | comma).\("000"[0:3 - ($f | length)] + $f)ミリ秒"
      end;
    "全体:[入力:\(.total.in.sum | num) /出力:\(.total.out | num) /時間:\(.total.ms | dur)(内:報告\(.report.ms | dur))] | コンテキスト \($ctx) | \($model)",
    "理解:\(.understand | seg) | 解く:\(.solve | seg) | 実行時間:[(\(.exec_ms | ms3))]"' <<<"$result"
}

main 2>/dev/null
exit 0
