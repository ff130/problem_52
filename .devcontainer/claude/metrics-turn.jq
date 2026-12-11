# metrics-turn.jq — 直近1回のやり取りの集計(README「6.2」〜「6.4」「6.6」「6.8」「6.10」)
#
# 使い方:
#   jq -n --slurpfile log <フック記録> --argjson now <現在時刻ms> -f metrics-turn.jq < <transcript>
# 出力: 1つの JSON(フック記録に prompt が無いときは null)

# ---- 判定の正規表現(「6.2」) ----
def RE_UNDERSTANDING: "understanding[0-9]+_[0-9]+\\.md$";
def RE_PROBLEM: "problem[0-9]+_[0-9]+\\.py$";
def RE_VERIFY: "(^|[;&|])\\s*(time\\s+)?(python3?\\s+(-m\\s+)?pytest|pytest|python3?\\s+(\\S+/)?problem[0-9]+_[0-9]+\\.py)(\\s|$)";
# 本題の実行(python3 problemX_Y.py)と、その出力の「実行時間: 1.234 ミリ秒」
def RE_RUN: "(^|[;&|])\\s*(time\\s+)?python3?\\s+(\\S+/)?problem[0-9]+_[0-9]+\\.py(\\s|$)";
def RE_EXEC: "実行時間:\\s*(?<ms>[0-9]+(\\.[0-9]+)?)\\s*ミリ秒";

# ---- 補助 ----
def content_array: if (.message.content | type) == "array" then .message.content else [] end;
def is_tool_result: any(content_array[]; type == "object" and .type == "tool_result");
def tool_uses: [content_array[] | select(type == "object" and .type == "tool_use")];
def basename: sub(".*/"; "");
def file_path: (.input.file_path // "");
def is_write: .name == "Write" or .name == "Edit" or .name == "MultiEdit";
def writes($re): any(.tools[]; is_write and (file_path | test($re)));
def first_written($re): [.tools[] | select(is_write and (file_path | test($re))) | file_path | basename] | first;
def verifies: any(.tools[]; .name == "Bash" and ((.input.command // "") | test(RE_VERIFY)));
def tool_label:
  if .name == "Write" then "Write:\(file_path | basename)(\((.input.content // "") | length))"
  elif .name == "Edit" or .name == "MultiEdit" then "\(.name):\(file_path | basename)"
  elif .name == "Bash" then "Bash:\((.input.command // "") | .[0:60])"
  else (.name // "") end;
def result_text:
  if type == "string" then .
  elif type == "array" then [.[] | select(type == "object" and .type == "text") | .text // ""] | join("\n")
  else "" end;
def tally:
  { in: { input: (map(.input) | add // 0),
          cache_creation: (map(.cache_creation) | add // 0),
          cache_read: (map(.cache_read) | add // 0),
          sum: (map(.ctx) | add // 0) },
    out: (map(.output) | add // 0) };
# 呼び出し 0..k-1 が使ったツールの結果が返った時刻と t0 の最大値(「6.3」)
def end_time($calls; $post; $t0; $k):
  [$t0] + [$calls[0:$k][] | .tools[] | (.id // "") as $id | $post[$id] // empty] | max;

[inputs] as $tr
| [$log[] | select(type == "object")] as $lg
| ([$lg | to_entries[] | select(.value.ev == "prompt")] | last) as $pe
| if $pe == null then null else
    $pe.value.t as $t0
  | ($pe.value.pid // "-") as $pid
  | ([$lg[($pe.key + 1):][] | select(.ev == "stop")] | first) as $stop
  | ($stop != null) as $done
  | (if $done then $stop.t else $now end) as $t3
  | ([$lg[] | select(.ev == "post" and .id != null) | {key: .id, value: .t}] | from_entries) as $post

  # 今回のやり取りの範囲(「6.8」)
  | ($tr | to_entries) as $te
  | ((if $pid != "-" then [$te[] | select(.value.type == "user" and .value.promptId == $pid) | .key] | first else null end)
     // ([$te[] | select(.value.type == "user" and (.value | is_tool_result | not)) | .key] | last)
     // 0) as $s
  | (if $pid == "-" then ($tr | length)
     else ([$te[] | select(.key > $s and .value.type == "user"
                           and .value.promptId != null and .value.promptId != $pid) | .key] | first)
          // ($tr | length) end) as $e

  # API 呼び出し(同じ message.id は1件にまとめる。usage は最後の行、ツールは全行から。「6.4」)
  | ([$tr[$s:$e][] | select(.type == "assistant" and .isSidechain != true and .message.model != "<synthetic>")]
     | reduce .[] as $l ({ids: [], by: {}};
         ($l.message.id // ("line-\(.ids | length)")) as $id
         | if .by[$id] == null
           then .ids += [$id] | .by[$id] = {usage: $l.message.usage, model: $l.message.model, tools: ($l | tool_uses)}
           else .by[$id].usage = ($l.message.usage // .by[$id].usage)
              | .by[$id].model = $l.message.model
              | .by[$id].tools += ($l | tool_uses)
           end)
     | . as $g | [$g.ids[] | $g.by[.]]
     | map({ model, tools,
             input: (.usage.input_tokens // 0),
             cache_creation: (.usage.cache_creation_input_tokens // 0),
             cache_read: (.usage.cache_read_input_tokens // 0),
             output: (.usage.output_tokens // 0) }
           | .ctx = .input + .cache_creation + .cache_read)) as $calls
  | ($calls | length) as $n

  # 本題の実行時間(最後に実行した python3 problemX_Y.py の出力から)
  | ([$calls[].tools[] | select(.name == "Bash" and ((.input.command // "") | test(RE_RUN))) | .id // ""]) as $run_ids
  | ([$tr[$s:$e][] | select(.type == "user" and .isSidechain != true)
      | content_array[]
      | select(type == "object" and .type == "tool_result")
      | select(.tool_use_id as $x | any($run_ids[]; . == $x))
      | [.content | result_text | match(RE_EXEC; "g") | .captures[0].string] | last // empty]
     | last | if . == null then null else tonumber end) as $exec_ms

  # 区間の境目(「6.2」)
  | ([range($n) | select($calls[.] | writes(RE_UNDERSTANDING))] | first) as $cu
  | ([range($n) | select($calls[.] | writes(RE_PROBLEM))] | first) as $cw
  | (if $cu != null and ($cw == null or $cu < $cw) then "understanding"
     elif $cw != null then "problem_file"
     else null end) as $boundary
  | (if $boundary == "understanding" then $cu + 1
     elif $boundary == "problem_file" then $cw
     else null end
     | if . != null and . >= $n then null else . end) as $fs
  | ([range($n) | select($calls[.] | verifies)] | last) as $cc_last
  | (if $done and $fs != null and $cc_last != null and $cc_last >= $fs then $cc_last else null end) as $cc
  | (if $cu == null then null elif ($cw == null or $cu < $cw) then true else false end) as $order_ok

  # 時刻(「6.3」)
  | (if $fs != null then end_time($calls; $post; $t0; $fs) else null end) as $t1
  | (if $cc != null then end_time($calls; $post; $t0; $cc + 1) else null end) as $t2

  | [range($n) as $i
     | $calls[$i]
     | . + {i: $i,
            phase: (if $fs == null or $i < $fs then "understand"
                    elif $cc == null or $i <= $cc then "solve"
                    else "report" end)}] as $pc

  | (if $n == 0 then null else $calls[0].ctx end) as $ctx_start
  | (if $n == 0 then null else $calls[$n - 1].ctx - $ctx_start end) as $ctx_growth

  | {
      boundary: $boundary,
      order_ok: $order_ok,
      understanding_file: (if $cu != null then $calls[$cu] | first_written(RE_UNDERSTANDING) else null end),
      problem_file: (if $cw != null then $calls[$cw] | first_written(RE_PROBLEM) else null end),
      done: $done,
      start_ms: $t0,
      calls: $n,
      models: (reduce ($calls[] | .model | select(. != null)) as $m ([]; if any(.[]; . == $m) then . else . + [$m] end)),
      ctx_start: $ctx_start,
      ctx_growth: $ctx_growth,
      ctx_shrank: (if $ctx_growth == null then null else $ctx_growth < 0 end),
      total: ({ms: ($t3 - $t0)} + ($pc | tally)),
      understand: ({ms: (if $fs == null then $t3 - $t0 else $t1 - $t0 end)}
                   + ($pc | map(select(.phase == "understand")) | tally)),
      solve: (if $fs == null then null
              else {ms: (if $cc == null then $t3 - $t1 else $t2 - $t1 end)}
                   + ($pc | map(select(.phase == "solve")) | tally) end),
      report: (if $cc == null then null
               else {ms: ($t3 - $t2)} + ($pc | map(select(.phase == "report")) | tally) end),
      exec_ms: $exec_ms,
      per_call: [$pc[] | {i, phase, ctx, input, cache_creation, cache_read, output, tools: [.tools[] | tool_label]}]
    }
  end
