#!/usr/bin/env bash
# tplog-demo.sh: builds two side-by-side tick stacks for throughput experiments
#   vanilla/  KX kdb-tick as shipped (TP logs every update itself)
#   fast/     Alvi Kabir's "q Tips: Optimizing Your Real-Time" Part 4 code:
#             tplogger (decoupled, batched, memory-mappable log), -25! broadcast,
#             automatic pause/resume of slow subscribers with partial log replay
# Both use ports 5090 (TP), 5091 (tplogger), 5092 (RDB) so they never touch the live sharded stack.
# Usage:  bash tplog-demo.sh   (creates ~/Code/tplog-demo)
set -euo pipefail
D="${1:-$HOME/Code/tplog-demo}"
mkdir -p "$D/vanilla/tick" "$D/fast/tick"

SCHEMA='t:([]time:`timespan$();sym:`symbol$();seqno:`long$();price:`float$();size:`long$());'

# ---------- vanilla: straight from KxSystems/kdb-tick ----------
for f in tick.q tick/u.q tick/r.q; do
  curl -fsSLo "$D/vanilla/$f" "https://raw.githubusercontent.com/KxSystems/kdb-tick/master/$f"
done
echo "$SCHEMA" > "$D/vanilla/tick/sym.q"

# ---------- fast: Part 4 code as published ----------
echo "$SCHEMA" > "$D/fast/tick/sym.q"

cat > "$D/fast/tick/util.q" <<'EOF'
\d .u
get_log:{hsym `$"tplog",string x}
log_count:{@[count get@;x;0]}
replay:{
  if[y>z;'"invalid range"];
  upds:get f:get_log x;
  if[y>=c:count upds;:()];
  z:min (c;z);
  -1 string[.z.P],"::","," sv ("Replaying ",1_string f;"start:",string y;"end:",string z);
  ps:@[get;`.z.ps;{{value x;}}];
  while[y<z;ps upds[y];y+:1;];
 }
EOF

cat > "$D/fast/tick/u.q" <<'EOF'
\d .u
init:{s::t!count[t::tables`.]#enlist ()!()}

del:{
  if[not count s x;:()];
  if[not count k:first where y in/:s[x];:()];
  s[x;k]_:s[x;k]?y;
  if[not count s[x;k];s[x]:enlist[k] _ s x];
 };

.z.pc:{del[;x]each t};

sel:{$[y~enlist`;x;select from x where sym in y]}

pub:{[t;x]{[t;x;syms;hdls]if[count x:sel[x;syms];-25!(hdls except key paused;(`upd;t;x))]}[t;x]'[key s t;value s t]}

add:{del[x;.z.w];k:$[null y;(::);asc] (),y;s[x;enlist k]:enlist $[count s x;s[x;k];`int$()],.z.w;(x;$[98=type v:value x;@[0#v;`sym;`g#];'"not table"])}

sub:{if[x~`;:sub[;y]each t];if[not x in t;'x];del[x].z.w;add[x;y]}

end:{-25!(all_hdls[];(`.u.end;x))}

// new additions
paused:(`int$())!`long$();

all_hdls:{distinct (raze/)value each value s}
pause_sub:{
  hdls:distinct all_hdls[] inter ((),x) except key paused;
  if[count hdls;-1 string[.z.P],"::","Paused handles:",-3!hdls];
  paused[hdls]:i;
 }
resume_sub:{
  if[not count paused;:()];
  unpaused:(k where (k:key paused) in (),x)#paused;
  if[count unpaused;
    {neg[x](`.u.replay;d;y;i)}'[key unpaused;value unpaused];
    paused::k _ paused;
    -1 string[.z.P],"::","Resumed handles:",-3!k;
  ];
 }
EOF

cat > "$D/fast/tick.q" <<'EOF'
" " sv ("kdb+tick";string .z.K;string .z.k)
system"l tick/",(src:first .z.x,enlist"sym"),".q"
if[not system"p";system"p 5010"]

\l tick/u.q
\l tick/util.q
\d .u
MAX_OUTPUT_BYTES:1024*1024; //1MB
ld:{i::@[.u.log_count;.u.get_log x;0];};
tick:{init[];if[not min(`time`sym~2#key flip value@)each t;'`timesym];@[;`sym;`g#]each t;d::.z.D;ld d};
endofday:{end d;d+:1;0(`.u.ld;d)};
ts:{
  if[d<x;
    if[d<x-1;system"t 0";'"more than one day?"];
    endofday[];
  ];
  pause_sub[where .z.W > MAX_OUTPUT_BYTES];
  resume_sub[where .z.W <= MAX_OUTPUT_BYTES];
 };

if[system"t";
  .z.ts:{pub'[t;value each t];i+::sum 0<{count value x} each t;@[`.;t;@[;`sym;`g#]0#];ts .z.D};
  upd:{[t;x]
    if[not -16=type first first x;
      if[d<"d"$a:.z.P;.z.ts[]];
      a:"n"$a;
      x:$[0>type first x;a,x;(enlist(count first x)#a),x]];
    t insert x;
 }];

if[not system"t";system"t 1000";
  .z.ts:{ts .z.D};
  upd:{[t;x]
    ts"d"$a:.z.P;
    if[not -16=type first first x;a:"n"$a;x:$[0>type first x;a,x;(enlist(count first x)#a),x]];
    f:key flip value t;
    pub[t;$[0>type first x;enlist f!x;flip f!x]];
    i+:1;
 }];

\d .
.u.tick[src];
EOF

cat > "$D/fast/tick/tplogger.q" <<'EOF'
\l tick/util.q
upds:();
FLUSH_THRESHOLD:10000;
upd:{
  upds,:enlist (`upd;x;y);
  .u.lc+:1;
  if[FLUSH_THRESHOLD<count upds;flush[];];
 }
create_log:{if[not count key x;x set ();];}
flush:{
  .u.log_file upsert upds;
  upds::();
 }
.u.start:{
  create_log .u.log_file:.u.get_log .u.d:x;
  .u.lc:.u.log_count .u.log_file;
 }
.u.end:{flush[];.u.start x+1;}
.z.ts:.z.exit:{flush[];}
.u.init:{
  if[not system"t";system "t 30000";];
  .u.tp_handle:hopen `$":",first .z.x,enlist(":5010");
  .u.start last .u.tp_handle"(.u.sub[`;`];.u.d)";
 }
.u.init[];
EOF

# One change from the article: macOS sleep takes plain seconds, so "10s" became "10".
cat > "$D/fast/tick/r.q" <<'EOF'
\l tick/util.q
.u.end:{t:tables`.;t@:where `g=attr each t@\:`sym;.[;();0#]each t;@[;`sym;`g#] each t;};
.u.tp_h:hopen `$":",first .z.x,enlist ":5010";
upd:insert;
replay:{
  (t;(i;dt)):x;
  (.[;();:;].)each t;
  f:.u.get_log dt;
  last_count:.u.log_count f;
  try:0;
  while[(try<5) and i>last_count;
    system"sleep 10";
    if[last_count = curr_count:.u.log_count f;
      try+:1;
      last_count:curr_count;
    ];
  ];
  .[.u.replay;(dt;0;i);()];
 };

replay (.u.tp_h)"(.u.sub[`;`];`.u `i`d)";
EOF

echo "Built $D/vanilla and $D/fast"
