/ beat.q: a status line every 10 s in this process's own window, in the style of the WDB's "WDB flush" line.
/ Load it into a running process with an ABSOLUTE path (RDB, WDB, IDB and HDB have cd'd elsewhere):
/   \l /Users/you/Code/tickerplant.ai/beat.q
/ or into several at once from a q in CTRL (Run It 05).
/ On a TP:  messages and rows per table since the last line, and per second; messages in today's log and its
/           size; bytes queued for subscribers.
/ Elsewhere: rows that arrived since the last line, and per second; rows held now per table; the event-time
/           window of trade held in memory; memory in use.
/ It wraps the update function (.u.upd on a TP, upd elsewhere) to count, and chains onto the existing .z.ts,
/ so the TP's end-of-day check and the WDB's flush keep running. Change the interval with .beat.iv:0D00:00:05.
/ Undo with .beat.stop[]. If perf.q or a variant wraps the same function later, stop that one first.

.beat.iv:0D00:00:10;
.beat.names:5010 5011 5013 5015 5020 5021 5023 5025 5012 5030!`TP0`RDB0`WDB0`IDB0`TP1`RDB1`WDB1`IDB1`HDB`GW;
.beat.me:{$[null p:.beat.names "j"$system"p"; `$"p",string system"p"; p]}[];
.beat.tp:`upd in key `.u;                              / a tickerplant: count at .u.upd

/ rows in one update: a table (subscriber side), a list of columns, or one row of atoms (TP side)
.beat.rc:{$[98=type x; count x; 0>type first x; 1; count first x]};
/ 1234567 -> "1,234,567"
.beat.f:{reverse "," sv 3 cut reverse string x};
.beat.reset:{.beat.m:0j; .beat.r:(`symbol$())!`long$(); .beat.t0:.z.p};
.beat.reset[];
.beat.wrap:{[f;t;x] .beat.m+:1; .beat.r[t]:(.beat.rc x)+0^.beat.r t; f[t;x]};
/ "trade=1,234 (123/s), bbo=..." for the rows counted since the last line
.beat.rates:{[s] ", " sv {[s;t] string[t],"=",.beat.f[.beat.r t]," (",.beat.f[`long$(.beat.r t)%s],"/s)"}[s] each key .beat.r};

.beat.lineTP:{[s]
  v:"j"$sum each value .z.W;
  " " sv (string .beat.me; "msgs=",.beat.f[.beat.m]," (",.beat.f[`long$.beat.m%s],"/s)";
    "rows: ",$[count .beat.r; .beat.rates s; "none"];
    "| log=",.beat.f[.u.i]," msgs, ",.beat.f[`long$1e-6*@[hcount;.u.L;0]],"MB";
    "| queued=",.beat.f[sum v],"B, max ",.beat.f[max 0,v],"B over ",string[count v]," handles")};

.beat.lineDB:{[s]
  ts:t where {`time in cols x} each t:tables`.;
  w:$[(`trade in ts) and count trade; "trade window ",(string`time$min trade`time),"-",string`time$max trade`time; "trade window empty"];
  " " sv (string .beat.me; "in=",.beat.f[sum .beat.r]," rows (",.beat.f[`long$(sum .beat.r)%s],"/s)";
    "| held: ",", " sv {string[x],"=",.beat.f count get x} each ts;
    "| ",w; "| used=",.beat.f[`long$1e-6*.Q.w[]`used],"MB")};

.beat.say:{$[`log in key `.; .log.info x; -1 string[.z.p]," ",x];};
.beat.tick:{s:1e-9*"j"$.z.p-.beat.t0; .beat.say $[.beat.tp; .beat.lineTP s; .beat.lineDB s]; .beat.reset[]};

/ install: wrap the update function once, chain the timer, make sure a timer is running
.beat.fn:$[.beat.tp; `.u.upd; `upd in key `.; `upd; `];
if[not[null .beat.fn] and not `orig in key `.beat; .beat.orig:get .beat.fn; .beat.fn set .beat.wrap[.beat.orig]];
if[not `prevts in key `.beat; .beat.prevts:@[get;`.z.ts;{{}}]; .beat.started:0=system"t"];
.z.ts:{.beat.prevts x; if[.z.p>=.beat.t0+.beat.iv; .beat.tick[]]};
if[0=system"t"; system"t 1000"];

.beat.stop:{if[not null .beat.fn; .beat.fn set .beat.orig]; .z.ts:.beat.prevts; if[.beat.started; system"t 0"];
  delete orig, prevts from `.beat; -1"beat: stopped"};

-1"beat: ",string[.beat.me]," a status line every ",string[.beat.iv],", counting at ",$[null .beat.fn;"nothing";string .beat.fn];
