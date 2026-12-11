#!/usr/bin/env bash
# selftest.sh — 受け入れ基準の確認(README「9」)
# 疑似データで集計・フック・待ち方・install.sh を確かめる。失敗があれば非ゼロで終了する。

SRC="$(cd "$(dirname "$0")" && pwd)"
TURN_JQ="$SRC/metrics-turn.jq"
HOOK="$SRC/metrics-hook.sh"
B=1700000000000
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "成功: $1"; }
ng()   { FAIL=$((FAIL + 1)); echo "失敗: $1"; [ -n "$2" ] && echo "    $2"; }

# ---------- 疑似データを作る関数 ----------
u_prompt() {  # $1=promptId
  jq -nc --arg p "$1" '{type: "user", isSidechain: false, promptId: $p,
                        message: {role: "user", content: "CLAUDE.md を実行して"}}'
}
u_result() {  # $1=tool_use_id [$2=promptId(省略時 p1)]
  jq -nc --arg id "$1" --arg p "${2:-p1}" '{type: "user", isSidechain: false, promptId: $p,
     message: {role: "user", content: [{type: "tool_result", tool_use_id: $id, content: "ok"}]}}'
}
# $1=message.id $2=input $3=cache_creation $4=cache_read $5=output $6=content(JSON配列。空なら文字の応答) [$7=model] [$8=isSidechain]
asst() {
  jq -nc --arg id "$1" --argjson i "$2" --argjson cc "$3" --argjson cr "$4" --argjson o "$5" \
     --argjson c "${6:-[]}" --arg m "${7:-claude-test}" --argjson sc "${8:-false}" '
    {type: "assistant", isSidechain: $sc,
     message: {id: $id, model: $m, role: "assistant",
               content: (if ($c | length) == 0 then [{type: "text", text: "完了しました"}] else $c end),
               usage: {input_tokens: $i, cache_creation_input_tokens: $cc, cache_read_input_tokens: $cr, output_tokens: $o}}}'
}
t_bash()  { jq -nc --arg id "$1" --arg c "$2" '{type: "tool_use", id: $id, name: "Bash", input: {command: $c}}'; }
t_write() { jq -nc --arg id "$1" --arg f "$2" --arg c "$3" '{type: "tool_use", id: $id, name: "Write", input: {file_path: $f, content: $c}}'; }
t_read()  { jq -nc --arg id "$1" '{type: "tool_use", id: $id, name: "Read", input: {file_path: "/work/CLAUDE.md"}}'; }
thinking() { echo '[{"type":"thinking","thinking":"考え中"}]'; }
rep() { local s="" i; for ((i = 0; i < $2; i++)); do s+="$1"; done; printf '%s' "$s"; }

U200="$(rep あ 200)"
X300="$(rep x 300)"
W_U="$(t_write t1 /work/understanding10_1.md "$U200")"
W_P="$(t_write t2 /work/problem10_1.py "$X300")"

# 疑似データAの transcript。変数で一部を差し替える。
#   A1/A2: assistant 1/2 のツール  A3_MODEL: assistant 3 のモデル  A4_CR: assistant 4 の cache_read
#   A4_TOOLS: assistant 4 のツール  A_UNTIL: 1 なら assistant 1 の結果までで終える
#   A_SPLIT: 1 なら m1 と m3 を複数行に分ける
mkA() {
  u_prompt p1
  asst m0 10 1000 0 20 "[$(t_bash t0 'ls problem10_*.py')]"
  u_result t0
  [ "$A_SPLIT" = 1 ] && asst m1 5 100 1000 1 "$(thinking)"
  asst m1 5 100 1000 80 "[${A1:-$W_U}]"
  u_result t1
  [ "$A_UNTIL" = 1 ] && return
  asst m2 4 300 1100 150 "[${A2:-$W_P}]"
  u_result t2
  if [ "$A_SPLIT" = 1 ]; then
    asst m3 3 100 1400 1 "[$(t_bash t3 'python3 -m pytest problem10_1.py')]" "${A3_MODEL:-claude-test}"
    asst m3 3 100 1400 30 "[$(t_bash t3 'python3 -m pytest problem10_1.py'),$(t_bash t3b 'ls')]" "${A3_MODEL:-claude-test}"
  else
    asst m3 3 100 1400 30 "[$(t_bash t3 'python3 -m pytest problem10_1.py')]" "${A3_MODEL:-claude-test}"
  fi
  u_result t3
  asst m4 2 50 "${A4_CR:-1500}" 20 "[${A4_TOOLS}]"
}
logA() {
  jq -nc --argjson B "$B" '
    {ev: "prompt", t: $B, pid: "p1"}, {ev: "post", t: ($B + 6000), id: "t0"},
    {ev: "post", t: ($B + 20000), id: "t1"}, {ev: "post", t: ($B + 45000), id: "t2"},
    {ev: "post", t: ($B + 55000), id: "t3"}, {ev: "stop", t: ($B + 60000)}'
}
mkB() {
  u_prompt p1
  asst m0 10 1000 0 50 "[$(t_read t0)]"
  u_result t0
  asst m1 5 200 1000 100 "[$(t_write t1 "${B_PATH:-/work/problem10_1.py}" "$X300")]"
  u_result t1
  asst m2 3 100 1200 30 "[$(t_bash t2 'python3 -m pytest problem10_1.py')]"
  u_result t2
  asst m3 2 50 1300 20 "[]"
}
logB() {
  jq -nc --argjson B "$B" '
    {ev: "prompt", t: $B, pid: "p1"}, {ev: "post", t: ($B + 8000), id: "t0"},
    {ev: "post", t: ($B + 40000), id: "t1"}, {ev: "post", t: ($B + 50000), id: "t2"},
    {ev: "stop", t: ($B + 55000)}'
}

# 集計(Stop フックと同じ方法)。$1=transcript $2=フック記録 $3=now
turn() { jq -n --slurpfile log "$2" --argjson now "$3" -f "$TURN_JQ" < "$1"; }

# $1=項目名 $2=集計結果 $3=jq の条件
check() {
  if [ -n "$2" ] && jq -e "$3" >/dev/null 2>&1 <<<"$2"; then ok "$1"; else ng "$1" "$(jq -c '{boundary,order_ok,calls,understand,solve,report,total,phases:[.per_call[]?.phase]}' <<<"$2" 2>&1 | head -c 600)"; fi
}

A_EXPECT='.understand.ms == 20000 and .understand.in.sum == 2115 and .understand.out == 100
  and .solve.ms == 35000 and .solve.in.sum == 2907 and .solve.out == 180
  and .report.ms == 5000 and .report.in.sum == 1552 and .report.out == 20
  and .total.ms == 60000 and .total.in.sum == 6574 and .total.out == 300 and .calls == 5'

echo "== 疑似データA =="
logA > "$W/logA.jsonl"
mkA > "$W/transcriptA.jsonl"
R=$(turn "$W/transcriptA.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "A: done / calls" "$R" '.done == true and .calls == 5'
check "A: models" "$R" '.models == ["claude-test"]'
check "A: boundary / order_ok" "$R" '.boundary == "understanding" and .order_ok == true'
check "A: understanding_file / problem_file" "$R" '.understanding_file == "understanding10_1.md" and .problem_file == "problem10_1.py"'
check "A: 理解" "$R" '.understand.ms == 20000 and .understand.in.sum == 2115 and .understand.out == 100'
check "A: 解く" "$R" '.solve.ms == 35000 and .solve.in.sum == 2907 and .solve.out == 180'
check "A: 報告" "$R" '.report.ms == 5000 and .report.in.sum == 1552 and .report.out == 20'
check "A: 全体" "$R" '.total.ms == 60000 and .total.in.sum == 6574 and .total.out == 300'
check "A: phase" "$R" '[.per_call[].phase] == ["understand","understand","solve","solve","report"]'
check "A: ctx" "$R" '[.per_call[].ctx] == [1010,1105,1404,1503,1552]'
check "A: ctx_start / ctx_growth / ctx_shrank" "$R" '.ctx_start == 1010 and .ctx_growth == 542 and .ctx_shrank == false'
check "A: tools" "$R" '[.per_call[].tools] == [["Bash:ls problem10_*.py"],["Write:understanding10_1.md(200)"],["Write:problem10_1.py(300)"],["Bash:python3 -m pytest problem10_1.py"],[]]'
check "A: start_ms" "$R" ".start_ms == $B"

echo "== 疑似データAを変えた確認 =="
A1="$(t_write t1 /work/problem10_1.py "$X300")" A2="$(t_write t2 /work/understanding10_1.md "$U200")" mkA > "$W/tA_rev.jsonl"
R=$(turn "$W/tA_rev.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "順序が逆: boundary / order_ok" "$R" '.boundary == "problem_file" and .order_ok == false'
check "順序が逆: 区間" "$R" '.understand.ms == 6000 and .understand.in.sum == 1010 and .understand.out == 20
  and .solve.ms == 49000 and .solve.in.sum == 4012 and .solve.out == 260
  and .report.ms == 5000 and .report.in.sum == 1552 and .report.out == 20'
check "順序が逆: phase" "$R" '[.per_call[].phase] == ["understand","solve","solve","solve","report"]'

A_UNTIL=1 mkA > "$W/tA_until.jsonl"
R=$(turn "$W/tA_until.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "理解のファイルの書き込みで終わる" "$R" '.boundary == "understanding" and .calls == 2
  and .understand.ms == 60000 and .understand.in.sum == 2115 and .understand.out == 100
  and .solve == null and .report == null'

A3_MODEL=claude-test-b mkA > "$W/tA_model.jsonl"
R=$(turn "$W/tA_model.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "モデルが切り替わった" "$R" '.models == ["claude-test","claude-test-b"]'
{ cat "$W/tA_model.jsonl"; asst syn 0 0 0 0 "[]" "<synthetic>"; } > "$W/tA_syn.jsonl"
R=$(turn "$W/tA_syn.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "<synthetic> を足しても models・calls は変わらない" "$R" '.models == ["claude-test","claude-test-b"] and .calls == 5'

for cmd in 'cat problem10_1.py' 'grep -n solve problem10_1.py' 'wc -l problem10_1.py'; do
  { A4_TOOLS="$(t_bash t4 "$cmd")" mkA; u_result t4; asst m5 1 10 1600 10 "[]"; } > "$W/tA_read.jsonl"
  R=$(turn "$W/tA_read.jsonl" "$W/logA.jsonl" $((B + 65000)))
  check "読むだけのコマンド($cmd)" "$R" '[.per_call[].phase] == ["understand","understand","solve","solve","report","report"]
    and .solve.ms == 35000 and .solve.in.sum == 2907 and .solve.out == 180'
done
{ A4_TOOLS="$(t_bash t4 'python3 problem10_1.py')" mkA; u_result t4; asst m5 1 10 1600 10 "[]"; } > "$W/tA_run.jsonl"
R=$(turn "$W/tA_run.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "最後に python3 problem10_1.py: cc が assistant 4" "$R" '[.per_call[].phase] == ["understand","understand","solve","solve","solve","report"]'

echo "== 実行時間 =="
u_result_text() {  # $1=tool_use_id $2=結果の文字列
  jq -nc --arg id "$1" --arg t "$2" '{type: "user", isSidechain: false, promptId: "p1",
     message: {role: "user", content: [{type: "tool_result", tool_use_id: $id, content: $t}]}}'
}
check "実行していない回は exec_ms が null" "$(turn "$W/transcriptA.jsonl" "$W/logA.jsonl" $((B + 65000)))" '.exec_ms == null'
{ A4_TOOLS="$(t_bash t4 'python3 problem10_1.py')" mkA; u_result_text t4 $'答え: 42\n実行時間: 1.110 ミリ秒'; asst m5 1 10 1600 10 "[]"; } > "$W/tA_exec.jsonl"
R=$(turn "$W/tA_exec.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "python3 problem10_1.py の出力から exec_ms" "$R" '.exec_ms == 1.11'
{ A4_TOOLS="$(t_bash t4 'python3 problem10_1.py')" mkA; u_result_text t4 '実行時間: 5.000 ミリ秒'
  asst m5 1 10 1600 10 "[$(t_bash t5 'cd /work && python3 problem10_1.py')]"; u_result_text t5 '実行時間: 2.5 ミリ秒'
  asst m6 1 10 1600 10 "[$(t_bash t6 'python3 -m pytest problem10_1.py')]"; u_result_text t6 '実行時間: 9.000 ミリ秒'
  asst m7 1 10 1600 10 "[]"; } > "$W/tA_exec2.jsonl"
R=$(turn "$W/tA_exec2.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "複数回実行したら最後の値(pytest の出力は使わない)" "$R" '.exec_ms == 2.5'
H="$W/home_sl"; mkdir -p "$H/.claude/metrics"; cp "$W/logA.jsonl" "$H/.claude/metrics/sl.jsonl"
SL=$(jq -nc --arg tp "$W/tA_exec.jsonl" '{session_id: "sl", transcript_path: $tp, model: {display_name: "M"}, context_window: {used_percentage: 5.4}}' \
  | HOME="$H" bash "$SRC/statusline.sh" | tail -n 1)
if [[ "$SL" == *"| 実行時間:[(1.110ミリ秒)]" ]]; then ok "ステータスラインに実行時間"; else ng "ステータスラインに実行時間" "$SL"; fi
SL=$(jq -nc --arg tp "$W/transcriptA.jsonl" '{session_id: "sl", transcript_path: $tp}' | HOME="$H" bash "$SRC/statusline.sh" | tail -n 1)
if [[ "$SL" == *"| 実行時間:[(-)]" ]]; then ok "ステータスライン: 実行時間が無いときは -"; else ng "ステータスライン: 実行時間が無いとき" "$SL"; fi

A4_CR=300 mkA > "$W/tA_shrank.jsonl"
R=$(turn "$W/tA_shrank.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "文脈が小さくなった" "$R" '.ctx_growth == -658 and .ctx_shrank == true'

mkA | head -n 2 > "$W/tA_one.jsonl"
R=$(turn "$W/tA_one.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "呼び出しが1回だけ" "$R" '.calls == 1 and .ctx_start == 1010 and .ctx_growth == 0'

echo "== 疑似データB =="
logB > "$W/logB.jsonl"
mkB > "$W/transcriptB.jsonl"
R=$(turn "$W/transcriptB.jsonl" "$W/logB.jsonl" $((B + 60000)))
check "B: done / calls" "$R" '.done == true and .calls == 4'
check "B: boundary / order_ok" "$R" '.boundary == "problem_file" and .order_ok == null'
check "B: understanding_file / problem_file" "$R" '.understanding_file == null and .problem_file == "problem10_1.py"'
check "B: 理解" "$R" '.understand.ms == 8000 and .understand.in.sum == 1010 and .understand.out == 50'
check "B: 解く" "$R" '.solve.ms == 42000 and .solve.in.sum == 2508 and .solve.out == 130'
check "B: 報告" "$R" '.report.ms == 5000 and .report.in.sum == 1352 and .report.out == 20'
check "B: 全体" "$R" '.total.ms == 55000 and .total.in.sum == 4870 and .total.out == 200'
check "B: phase" "$R" '[.per_call[].phase] == ["understand","solve","solve","report"]'
check "B: ctx" "$R" '.ctx_start == 1010 and .ctx_growth == 342 and .ctx_shrank == false'

B_PATH=/work/problem10.py mkB > "$W/tB_badname.jsonl"
R=$(turn "$W/tB_badname.jsonl" "$W/logB.jsonl" $((B + 60000)))
check "ファイル名が規則に合わない" "$R" '.boundary == null and .solve == null and .report == null and .problem_file == null
  and ([.per_call[].phase] | all(. == "understand")) and .understand.ms == 55000 and .understand.in.sum == .total.in.sum'

echo "== その他の確認 =="
{ cat "$W/transcriptA.jsonl"
  u_prompt p2
  asst n0 9 0 2000 40 "[$(t_bash u0 'pytest -q')]"
  u_result u0 p2
  asst n1 9 0 2100 30 "[]"; } > "$W/tA_next.jsonl"
{ cat "$W/logA.jsonl"
  jq -nc --argjson B "$B" '{ev: "prompt", t: ($B + 62000), pid: "p2"}, {ev: "post", t: ($B + 63000), id: "u0"}, {ev: "stop", t: ($B + 70000)}'
} > "$W/logA_next.jsonl"
L=$(wc -l < "$W/logA.jsonl")
head -n "$L" "$W/logA_next.jsonl" > "$W/logA_fixed.jsonl"
R=$(turn "$W/tA_next.jsonl" "$W/logA_fixed.jsonl" $((B + 65000)))
check "集計の固定: 疑似データAと同じ" "$R" "$A_EXPECT"
R=$(turn "$W/tA_next.jsonl" "$W/logA_next.jsonl" $((B + 65000)))
check "集計の固定: 記録を固定しないと p2 の集計(calls 2)になる" "$R" '.calls == 2'

{ mkA | head -n -1; asst m4 2 50 1500 1 "[]"; asst m4 2 50 1500 50 "[]"; } > "$W/tA_dup.jsonl"
R=$(turn "$W/tA_dup.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "同じ message.id の2行: 最後の行の値" "$R" '.calls == 5 and .report.out == 50 and .per_call[4].output == 50'

A_SPLIT=1 mkA > "$W/tA_split.jsonl"
R=$(turn "$W/tA_split.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "1回の呼び出しが複数行に分かれた" "$R" "$A_EXPECT"

{ cat "$W/transcriptA.jsonl"; asst side1 100 100 100 100 "[$(t_write s1 /work/problem10_9.py x)]" claude-test true; } > "$W/tA_side.jsonl"
R=$(turn "$W/tA_side.jsonl" "$W/logA.jsonl" $((B + 65000)))
check "isSidechain が true の行は集計に入らない" "$R" "$A_EXPECT"

R=$(jq -n --slurpfile log /dev/null --argjson now "$B" -f "$TURN_JQ" < "$W/transcriptA.jsonl")
check "フック記録に prompt が無いときは null" "$R" '. == null'

echo "== 待ち方の確認 =="
eval "$(sed -n '/^wait_transcript() {/,/^}/p' "$HOOK")"
elapsed() { echo "$(( $(date +%s%3N) - $1 ))"; }
in_range() { [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]; }

mkA | head -n -1 > "$W/w1.jsonl"
s=$(date +%s%3N); ( sleep 2; mkA | tail -n 1 >> "$W/w1.jsonl" ) &
wait_transcript "$W/w1.jsonl" p1; rc=$?; e=$(elapsed "$s"); wait
if [ $rc = 0 ] && in_range "$e" 1500 3500; then ok "待ち方1: 2秒後に追記 → 成功(${e}ms)"; else ng "待ち方1" "rc=$rc ${e}ms"; fi

mkA | head -n -1 > "$W/w2.jsonl"
s=$(date +%s%3N); wait_transcript "$W/w2.jsonl" p1 4; rc=$?; e=$(elapsed "$s")
if [ $rc = 1 ] && in_range "$e" 3000 5000; then ok "待ち方2: 書き終わらない → 上限で失敗(${e}ms)"; else ng "待ち方2" "rc=$rc ${e}ms"; fi

mkA | head -n -2 > "$W/w3.jsonl"   # 最後が tool_use を含む assistant
s=$(date +%s%3N); ( sleep 1; u_prompt p2 >> "$W/w3.jsonl" ) &
wait_transcript "$W/w3.jsonl" p1; rc=$?; e=$(elapsed "$s"); wait
if [ $rc = 0 ] && in_range "$e" 500 2500; then ok "待ち方3: 次のやり取りの user を追記 → 成功(${e}ms)"; else ng "待ち方3" "rc=$rc ${e}ms"; fi

s=$(date +%s%3N); wait_transcript "$W/transcriptA.jsonl" p1; rc=$?; e=$(elapsed "$s")
if [ $rc = 0 ] && in_range "$e" 300 1500; then ok "待ち方4: 書き終わっている → すぐ成功(${e}ms)"; else ng "待ち方4" "rc=$rc ${e}ms"; fi

echo "== install.sh =="
H="$W/home_install"; mkdir -p "$H/.claude"
echo '{"theme":"dark","hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"echo x"}]}]}}' > "$H/.claude/settings.json"
HOME="$H" bash "$SRC/install.sh" >/dev/null
cp "$H/.claude/settings.json" "$W/settings1.json"
HOME="$H" bash "$SRC/install.sh" >/dev/null
if cmp -s "$W/settings1.json" "$H/.claude/settings.json" \
   && jq -e '.theme == "dark" and (.hooks.PreToolUse | length == 1)
     and .statusLine == {type: "command", command: "~/.claude/statusline.sh"}
     and ([.hooks.UserPromptSubmit, .hooks.PostToolUse, .hooks.PostToolUseFailure, .hooks.Stop]
          | all(. == [{hooks: [{type: "command", command: "~/.claude/metrics-hook.sh"}]}]))' "$H/.claude/settings.json" >/dev/null \
   && [ -x "$H/.claude/metrics-hook.sh" ] && [ -x "$H/.claude/statusline.sh" ] && [ -f "$H/.claude/metrics-turn.jq" ]; then
  ok "install.sh を2回実行しても同じ内容・既存の設定が残る"
else
  ng "install.sh" "$(cat "$H/.claude/settings.json")"
fi

echo "== フック =="
H="$W/home_hook"; mkdir -p "$H/.claude/metrics"
HOOK_OUT="$W/hook_stdout.txt"; : > "$HOOK_OUT"
run_hook() { HOME="$H" bash "$HOOK" >> "$HOOK_OUT"; }   # 標準入力に入力 JSON

# 記録の書式と、標準出力に何も出ないこと
echo '{"hook_event_name":"UserPromptSubmit","session_id":"fmt","prompt_id":"pp","cwd":"/tmp"}' | run_hook
echo '{"hook_event_name":"PostToolUse","session_id":"fmt","tool_use_id":"tu1"}' | run_hook
echo '{"hook_event_name":"PostToolUseFailure","session_id":"fmt","tool_use_id":"tu2"}' | run_hook
echo '{"hook_event_name":"UserPromptSubmit","session_id":""}' | run_hook
if jq -s -e 'length == 3 and .[0].ev == "prompt" and .[0].pid == "pp" and (.[0].t | type == "number")
     and .[1] == {ev: "post", t: .[1].t, id: "tu1"} and .[2].id == "tu2"' "$H/.claude/metrics/fmt.jsonl" >/dev/null; then
  ok "フック記録の書式"
else
  ng "フック記録の書式" "$(cat "$H/.claude/metrics/fmt.jsonl")"
fi

# $1=session_id $2=transcript $3=cwd [CLAUDE_PROJECT_DIR は環境変数で]。prompt は時刻 B で記録しておく
stop_hook() {
  logA | head -n 1 > "$H/.claude/metrics/$1.jsonl"
  jq -nc --arg s "$1" --arg tp "$2" --arg cwd "$3" '{hook_event_name: "Stop", session_id: $s, transcript_path: $tp, cwd: $cwd}' | run_hook
}
# $1=results.jsonl $2=待つ前の行数。追記されるまで最長35秒待ち、最後の行を出す
wait_result() {
  local i
  for ((i = 0; i < 70; i++)); do
    if [ -f "$1" ] && [ "$(wc -l < "$1")" -gt "$2" ]; then tail -n 1 "$1"; return 0; fi
    sleep 0.5
  done
  echo null; return 1
}
count() { [ -f "$1" ] && wc -l < "$1" || echo 0; }

D1="$W/proj1"; mkdir -p "$D1/sub"
echo "clearなし 2回目" > "$W/note_tmp"
mkdir -p "$D1/metrics"; cp "$W/note_tmp" "$D1/metrics/note.txt"
TEN=$(( B / 1000 + 10 ))
touch -d "@$TEN" "$D1/understanding10_1.md" "$D1/problem10_1.py" "$D1/other.txt" "$D1/sub/problem10_2.py"
touch -d "@$(( B / 1000 - 3600 ))" "$D1/problem10_0.py"
CLAUDE_PROJECT_DIR="$D1" stop_hook s1 "$W/transcriptA.jsonl" /somewhere/else
R=$(wait_result "$D1/metrics/results.jsonl" 0)
check "保存場所: CLAUDE_PROJECT_DIR の metrics/ に追記" "$R" '.session_id == "s1" and .calls == 5'
check "保存場所: note.txt の内容が note に入る" "$R" '.note == "clearなし 2回目"'
check "結果の付加項目" "$R" ".cwd == \"/somewhere/else\" and .transcript_path == \"$W/transcriptA.jsonl\""
check "見逃しの検査: files_seen(古いもの・サブフォルダ・対象外は入らない)" "$R" '.files_seen == ["problem10_1.py","understanding10_1.md"] and .undetected_write == false'

D2="$W/proj2"; mkdir -p "$D2"
touch -d "@$TEN" "$D2/understanding10_1.md" "$D2/problem10_1.py"
A1="$(t_bash t1 'cat > understanding10_1.md <<EOF')" A2="$(t_bash t2 'cat > problem10_1.py <<EOF')" mkA > "$W/tA_bashwrite.jsonl"
stop_hook s2 "$W/tA_bashwrite.jsonl" "$D2"
R=$(wait_result "$D2/metrics/results.jsonl" 0)
check "保存場所: cwd の metrics/ に追記" "$R" '.session_id == "s2"'
check "見逃しの検査: Bash で書くと undetected_write" "$R" '.understanding_file == null and .problem_file == null
  and .files_seen == ["problem10_1.py","understanding10_1.md"] and .undetected_write == true'

D3="$W/proj3"; mkdir -p "$D3"; touch -d "@$TEN" "$D3/other.txt"
stop_hook s3 "$W/transcriptA.jsonl" "$D3"
R=$(wait_result "$D3/metrics/results.jsonl" 0)
check "見逃しの検査: ファイルが無い回は [] / false" "$R" '.files_seen == [] and .undetected_write == false and .note == ""'

D4="$W/proj4"; mkdir -p "$D4"; : > "$D4/metrics"
n=$(count "$H/.claude/metrics/results.jsonl")
stop_hook s4 "$W/transcriptA.jsonl" "$D4"
R=$(wait_result "$H/.claude/metrics/results.jsonl" "$n")
check "保存場所: metrics/ を作れないときは ~/.claude/metrics/results.jsonl" "$R" '.session_id == "s4" and .calls == 5'

n=$(count "$H/.claude/metrics/results.jsonl")
stop_hook s5 "$W/transcriptA.jsonl" "$W/no_such_dir"
R=$(wait_result "$H/.claude/metrics/results.jsonl" "$n")
check "見逃しの検査: フォルダが無いと null、記録は止まらない" "$R" '.session_id == "s5" and .files_seen == null and .undetected_write == null and .calls == 5'

# 報告が transcript に書かれる前に待ちが終わる場合。prompt_id が「-」だと待ちが効かず、
# 報告の無い transcript で集計してしまう。やり直して、あとから書かれた報告を拾えること
D6="$W/proj6"; mkdir -p "$D6"
mkA | head -n -1 > "$W/tA_late.jsonl"
( sleep 3; mkA | tail -n 1 >> "$W/tA_late.jsonl" ) &
logA | head -n 1 | jq -c '.pid = "-"' > "$H/.claude/metrics/s6.jsonl"
jq -nc --arg tp "$W/tA_late.jsonl" --arg cwd "$D6" '{hook_event_name: "Stop", session_id: "s6", transcript_path: $tp, cwd: $cwd}' | run_hook
R=$(wait_result "$D6/metrics/results.jsonl" 0); wait
check "報告が遅れて書かれても、やり直して報告を拾う" "$R" '.calls == 5 and .report.out == 20 and .report.in.sum == 1552'
if grep -q 'sid=s6 pid=- retries=[1-9] ok$' "$H/.claude/metrics/finalize.log"; then ok "finalize.log: やり直した回数と ok を残す"; else ng "finalize.log(s6)" "$(cat "$H/.claude/metrics/finalize.log" 2>&1)"; fi

# 報告がいつまでも書かれない場合は、やり直しを打ち切って、あるものだけで記録し、ログに残す
D7="$W/proj7"; mkdir -p "$D7"
mkA | head -n -1 > "$W/tA_nolate.jsonl"
logA | head -n 1 | jq -c '.pid = "-"' > "$H/.claude/metrics/s7.jsonl"
jq -nc --arg tp "$W/tA_nolate.jsonl" --arg cwd "$D7" '{hook_event_name: "Stop", session_id: "s7", transcript_path: $tp, cwd: $cwd}' \
  | METRICS_REPORT_RETRIES=2 METRICS_RETRY_SLEEP=0.2 run_hook
R=$(wait_result "$D7/metrics/results.jsonl" 0)
check "報告が来ない: 打ち切って記録する(報告の分は無い)" "$R" '.calls == 4 and .report.in.sum == 0 and .session_id == "s7"'
if grep -q 'sid=s7 pid=- retries=2 report_missing$' "$H/.claude/metrics/finalize.log"; then ok "finalize.log: 報告が欠けたことを残す"; else ng "finalize.log(s7)" "$(cat "$H/.claude/metrics/finalize.log" 2>&1)"; fi

if [ ! -s "$HOOK_OUT" ]; then ok "metrics-hook.sh が標準出力に何も出さない"; else ng "metrics-hook.sh の標準出力" "$(head -c 300 "$HOOK_OUT")"; fi

echo
echo "結果: 成功 $PASS 件、失敗 $FAIL 件"
[ "$FAIL" -eq 0 ]