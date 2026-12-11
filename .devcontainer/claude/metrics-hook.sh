#!/usr/bin/env bash
# metrics-hook.sh — 計測用フック(README「6.5」「6.6」「6.11」)
# UserPromptSubmit / PostToolUse / PostToolUseFailure / Stop に登録する。
# 標準出力には何も書かない。終了コードは常に 0。

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TURN_JQ="$DIR/metrics-turn.jq"
LOGDIR="$HOME/.claude/metrics"

RE_UNDERSTANDING='understanding[0-9]+_[0-9]+\.md$'
RE_PROBLEM='problem[0-9]+_[0-9]+\.py$'

wait_transcript() {  # $1=transcript $2=この回の prompt_id 。上限 $3 秒(省略時 30)
  local deadline=$(( $(date +%s) + ${3:-30} )) prev=-1 cur
  while [ "$(date +%s)" -lt "$deadline" ]; do
    cur=$(stat -c %s "$1" 2>/dev/null || echo 0)
    if [ "$cur" = "$prev" ] && jq -s -e --arg pid "$2" '
        [.[] | select((.type == "user" or .type == "assistant") and .isSidechain != true)] as $a
        | ($a | last) as $l
        | (($l.type == "assistant") and ([$l.message.content[]? | select(type == "object" and .type == "tool_use")] | length == 0))
          or any($a[]; .type == "user" and .promptId != null and .promptId != $pid)' "$1" >/dev/null 2>&1; then
      return 0
    fi
    prev=$cur; sleep 0.5
  done
  return 1
}

# 集計の1回分。$1=固定したフック記録 $2=transcript(無ければ空)
turn_result() {
  jq -n --slurpfile log "$1" --argjson now "$(date +%s%3N)" -f "$TURN_JQ" < "${2:-/dev/null}"
}

# 最後の検証コマンドまで終わっているのに、「報告」の呼び出しが集計に入っていないか。
# 入っていないと、全体の入力・出力が報告の分だけ少なく記録される。 $1=集計結果
report_missing() {
  jq -e '.report != null and ([.per_call[] | select(.phase == "report")] | length == 0)' <<<"$1" >/dev/null 2>&1
}

# Stop の後の集計(バックグラウンドで実行する)
# $1=固定したフック記録 $2=session_id $3=transcript_path $4=cwd $5=この回の Stop の時刻(ms)
finalize() {
  local snap=$1 sid=$2 tp=$3 cwd=$4 stop_t=$5
  local pid result proj outdir out note seen t0 tries=0 state

  pid=$(jq -rs '[.[] | select(.ev == "prompt")] | last | .pid // "-"' "$snap")
  if [ -n "$tp" ] && [ -f "$tp" ]; then
    wait_transcript "$tp" "$pid"
    result=$(turn_result "$snap" "$tp")
    # Stop の直後は、最後の返答(報告)が transcript にまだ無いことがある。
    # 待ちが早く終わった場合や上限に達した場合でも報告の分が欠けないよう、入るまで間をあけてやり直す。
    while report_missing "$result" && [ "$tries" -lt "${METRICS_REPORT_RETRIES:-10}" ]; do
      sleep "${METRICS_RETRY_SLEEP:-2}"
      tries=$((tries + 1))
      result=$(turn_result "$snap" "$tp")
    done
  else
    result=$(turn_result "$snap" "")
  fi
  rm -f "$snap"
  # 集計できなかった、または今回の prompt が無いときは記録しない
  if [ -z "$result" ] || [ "$result" = "null" ]; then return 0; fi

  # 欠けの原因を後で調べられるよう、1回ごとの結果を残す(やり直した回数と、報告が入ったか)
  state=ok
  if report_missing "$result"; then state=report_missing; fi
  echo "$(date '+%F %T') sid=$sid pid=$pid retries=$tries $state" >> "$LOGDIR/finalize.log" 2>/dev/null

  # 保存場所(「6.6」)
  proj="${CLAUDE_PROJECT_DIR:-$cwd}"
  outdir="$proj/metrics"
  if [ -n "$proj" ] && { [ -d "$outdir" ] || mkdir "$outdir"; } && [ -w "$outdir" ]; then
    out="$outdir/results.jsonl"
  else
    mkdir -p "$LOGDIR"
    out="$LOGDIR/results.jsonl"
  fi

  note=""
  if [ -n "$proj" ] && [ -f "$proj/metrics/note.txt" ]; then
    note=$(head -n 1 "$proj/metrics/note.txt" | tr -d '\r')
  fi

  # 書き込みの見逃しの検査(「6.11」)
  t0=$(jq -r '.start_ms' <<<"$result")
  if [ -n "$proj" ] && [ -d "$proj" ] && [ -r "$proj" ] && [ -x "$proj" ]; then
    seen=$(find "$proj" -mindepth 1 -maxdepth 1 -type f -printf '%T@\t%f\n' \
      | jq -Rn --argjson lo "$((t0 - 2000))" --argjson hi "$((stop_t + 2000))" \
          --arg ru "$RE_UNDERSTANDING" --arg rp "$RE_PROBLEM" '
          [inputs | split("\t") | {ms: (.[0] | tonumber * 1000), f: .[1]}
           | select((.f | test($ru)) or (.f | test($rp)))
           | select(.ms >= $lo and .ms <= $hi) | .f] | sort')
  fi
  [ -n "$seen" ] || seen=null

  jq -c --arg sid "$sid" --arg cwd "$cwd" --arg tp "$tp" --arg note "$note" \
      --argjson seen "$seen" --arg ru "$RE_UNDERSTANDING" --arg rp "$RE_PROBLEM" '
    (if $seen == null then null
     else (any($seen[]; test($ru)) and .understanding_file == null)
       or (any($seen[]; test($rp)) and .problem_file == null) end) as $uw
    | {session_id: $sid, cwd: $cwd, transcript_path: $tp, note: $note}
      + (to_entries
         | map(., if .key == "problem_file"
                  then {key: "files_seen", value: $seen}, {key: "undetected_write", value: $uw}
                  else empty end)
         | from_entries)' <<<"$result" >> "$out"
}

main() {
  local input ev="" sid="" tid="" pid="" tp="" cwd="" now log lines snap
  input=$(cat)
  eval "$(jq -r '@sh "ev=\(.hook_event_name // "") sid=\(.session_id // "") tid=\(.tool_use_id // "") pid=\(.prompt_id // "") tp=\(.transcript_path // "") cwd=\(.cwd // "")"' <<<"$input")" || return 0
  [ -n "$sid" ] || return 0

  mkdir -p "$LOGDIR" || return 0
  log="$LOGDIR/$sid.jsonl"
  now=$(date +%s%3N)

  case "$ev" in
    UserPromptSubmit)
      jq -nc --argjson t "$now" --arg pid "${pid:--}" '{ev: "prompt", t: $t, pid: $pid}' >> "$log" ;;
    PostToolUse|PostToolUseFailure)
      jq -nc --argjson t "$now" --arg id "$tid" '{ev: "post", t: $t, id: $id}' >> "$log" ;;
    Stop)
      jq -nc --argjson t "$now" '{ev: "stop", t: $t}' >> "$log"
      # 記録を、この回の Stop までの行に固定する
      lines=$(wc -l < "$log")
      snap=$(mktemp "$LOGDIR/.snap.XXXXXX") || return 0
      head -n "$lines" "$log" > "$snap"
      finalize "$snap" "$sid" "$tp" "$cwd" "$now" </dev/null >/dev/null 2>&1 &
      ;;
  esac
}

main >/dev/null 2>&1
exit 0