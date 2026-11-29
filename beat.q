/ beat.q: each process says, in its own window, what it does in the stack and who it just dealt with.
/   On load:     one line on its role and its neighbours.
/   Every so often: what came in, what went out and what it holds.
/                TP 30 s, RDB 45 s, WDB 60 s, IDB 90 s, HDB 2 min. Change with .beat.iv:0D00:00:20.
/   As it happens: end of day on the TP, RDB, WDB, IDB and HDB.
/ The Warp CTRL tab pushes it into the running stack about 25 s after launch:
/   q /Users/you/Code/tickerplant.ai/beat.q -push        / waits for each port, loads beat.q there, exits
/ or load it into one process by hand, with an ABSOLUTE path (RDB, WDB, IDB and HDB have cd'd elsewhere):
/   \l /Users/you/Code/tickerplant.ai/beat.q
/ It wraps the functions it reports on and chains onto .z.ts. Each wrapper runs the original unchanged, and a
/ failure in the reporting is trapped, so the process keeps working as before. Undo with .beat.stop[].
/ A variant that replaces .z.ts (F+) or the WDB's .wdb.flush timer stops the periodic WDB line.

/ ── -push: run as a script from CTRL, load this file into the stack, then exit ──────────────
if[`push in key .Q.opt .z.x;
  f:{$["/"=first x; x; (first system"pwd"),"/",x]} string .z.f;
  ld:{[f;p] k:0; while[(k<120) and null h:@[hopen;(`$"::",string p;500);{0Ni}]; system"sleep 0.5"; k+:1];
    if[null h; -1"beat: nothing on ",string[p],", skipped"; :()];
    r:@[h;"\\l ",f;{"failed: ",x}]; hclose h;
    -1"beat: loaded on ",string[p],$[10h=type r;" (",r,")";""]};
  ld[f] each 5010 5020 5011 5021 5013 5023 5015 5025 5012;   / TPs, RDBs, WDBs, IDBs, HDB
  exit 0];

/ ── who am I ──────────────────────────────────────────────────────────────────────────────
.beat.names:5010 5011 5013 5015 5020 5021 5023 5025 5012 5030!`TP0`RDB0`WDB0`IDB0`TP1`RDB1`WDB1`IDB1`HDB`GW;
.beat.me:{$[null p:.beat.names "j"$system"p"; `$"p",string system"p"; p]}[];
.beat.sh:$[(last string .beat.me) in "01"; last string .beat.me; "?"];        / shard digit
.beat.syms:$["0"=.beat.sh; "A-M"; "1"=.beat.sh; "N-Z"; "?"];
.beat.role:$[`upd in key `.u; `tp; `wdb in key `; `wdb; `rdb in key `; `rdb; `idb in key `; `idb;
  `hdb in key `; $[`eodReload in key `.hdb; `hdb; `other]; `other];
.beat.ivs:`tp`rdb`wdb`idb`hdb`other!0D00:00:30 0D00:00:45 0D00:01 0D00:01:30 0D00:02 0D00:01;
.beat.iv:.beat.ivs .beat.role;

/ ── helpers ───────────────────────────────────────────────────────────────────────────────
.beat.f:{reverse "," sv 3 cut reverse string x};                         / 1234567 -> "1,234,567"
.beat.kv:{", " sv {string[x]," ",.beat.f y}'[key x;value x]};            / "trade 1,234, bbo 56,789"
.beat.secs:{string[`long$x]," s"};
.beat.ms:{string[`long$1e-6*"j"$.z.p-x]," ms"};
.beat.mb:{.beat.f[`long$1e-6*.Q.w[]`used]," MB in use"};
/ through the process's own logger (kx.log, as every blueprint process loads it), else a plain timestamped line
.beat.say:{m:string[.beat.me],": ",x; @[.log.info;m;{[m;e] -1 string[.z.p]," ",m;}[m]];};
.beat.rc:{$[98=type x; count x; 0>type first x; 1; count first x]};       / rows in one update
.beat.dataT:{t where {`time in cols x} each t:(tables`.) except `metrics};  / trade, bbo
.beat.dheld:{t!{count get x} each t:.beat.dataT[]};
.beat.win:{$[(`trade in tables`.) and count trade; "trade event time ",(string`time$min trade`time)," to ",string`time$max trade`time; "no trades held"]};
.beat.has:{$[null x; 0b; 100h<=type @[get;x;0]]};
/ one piece of a line: its text, or "?<error>" in its place, so one failure can't lose the whole line
.beat.g:{[f;x] @[f;x;{"?",x}]};
/ run f[x] and report with post[before;x]; the original always runs, the reporting can fail quietly
.beat.around:{[pre;post;f;x] b:@[pre;x;{()}]; v:f x; .[post;(b;x);{.beat.say "beat: report failed: ",x}]; v};

/ counters for the current period
.beat.reset:{.beat.m:0j; .beat.r:(`symbol$())!`long$(); .beat.c:(`symbol$())!`long$(); .beat.parts:`long$(); .beat.t0:.z.p};
.beat.add:{[k;n] .beat.c[k]:n+0^.beat.c k;};
.beat.n:{0^.beat.c x};
if[not `cut in key `.beat; .beat.cut:0Nn];
.beat.reset[];

/ ── wrappers ──────────────────────────────────────────────────────────────────────────────
/ updates: count messages and rows per table
.beat.wupd:{[f;t;x] .beat.m+:1; .beat.r[t]:(.beat.rc x)+0^.beat.r t; f[t;x]};
/ RDB: a purge from the WDB
.beat.wpurge:{[f;c] .beat.around[{sum value .beat.dheld[]};
  {[b;c] .beat.add[`purges;1]; .beat.add[`dropped;b-sum value .beat.dheld[]]; .beat.cut:c};f;c]};
/ IDB: a reload signal from the WDB, after each flush and at end of day
.beat.wreload:{[f;x] .beat.around[{(sum value .beat.dheld[];count .idb.loaded)};
  {[b;x] a:sum value .beat.dheld[]; .beat.add[`reloads;1];
    .beat.add[`newparts;0|count[.idb.loaded]-b 1]; .beat.add[`added;0|a-b 0];
    if[(b[0]>0) and a=0;
      .beat.say "WDB",.beat.sh," says the day is written, and today/ is gone, so I dropped ",.beat.f[b 0],
        " rows. The HDB serves them from now on; I start the new day empty."; .beat.reset[]]};f;x]};

/ ── end of day ────────────────────────────────────────────────────────────────────────────
.beat.eodTP:{[f;x] .beat.around[{(.u.d;.u.i;@[hcount;.u.L;0];.u.L;.z.p;count distinct raze {x[;0]} each value .u.w)};
  {[b;x] .beat.say "end of day: closing ",string[b 0]," after ",.beat.f[b 1]," batches (",.beat.f[`long$1e-6*b 2],
    " MB in ",(last "/" vs string b 3),"). I sent end of day to my ",string[b 5]," subscribers, so RDB",.beat.sh,
    " clears and WDB",.beat.sh," writes the day to disk. Now logging ",string[.u.d]," to ",(last "/" vs string .u.L),
    ". Took ",.beat.ms[b 4],"."; .beat.reset[]};f;x]};         / each summary covers one day
.beat.eodRDB:{[f;x] .beat.around[{(.beat.dheld[];.z.p)};
  {[b;d] .beat.say "TP",.beat.sh," sent end of day ",string[d],": I cleared ",.beat.kv[b 0],
    " rows and start the new day empty. WDB",.beat.sh," writes the day to disk. Took ",.beat.ms[b 1],"."; .beat.reset[]};f;x]};
.beat.eodWDB:{[f;x] .beat.around[{(count @[key;.wdb.tmp;()];sum value .beat.dheld[];.z.p)};
  {[b;d] g:.beat.g;
    parts:g[{string x 0};b]; mem:g[{.beat.f x 1};b]; took:g[{.beat.ms x 2};b];
    loc:g[{"/" sv -2#"/" vs system"cd"};::];             / \cd returns one string, not a list of them
    rows:g[{[d] dt:.beat.dataT[]; .beat.kv dt!{[d;t] @[{count get x};` sv (hsym`$"./",string d),t,`sym;0N]}[d] each dt};d];
    .beat.say "TP",.beat.sh," sent end of day ",g[string;d],": I merged ",parts," int-partitions and the ",mem,
      " rows still in memory into ",loc,"/",g[string;d],"/ (",rows," rows), deleted today/, then told the HDB to reload and IDB",
      .beat.sh," to empty. Took ",took,"."; .beat.reset[]};f;x]};          / a new day: new counts, today/ numbered from 0 again
.beat.eodHDB:{[f;x] .beat.around[{(.hdb.eodCount;.z.p)};
  {[b;x] if[.hdb.eodCount>b 0;
      :.beat.say "a WDB says its day is written (",string[.hdb.eodCount]," of ",string[.hdb.shards],
        " shards). I wait for the rest before I reload."];
    g:.beat.g; d:@[{max .Q.pv};::;0Nd];
    days:g[{string count distinct .Q.pv};::];       / .Q.pv has one entry per date per segment
    rows:g[{[d] t:t where {`date in cols x} each t:tables`.;
      .beat.kv t!{[d;t] first (select n:count i from t where date=d)`n}[d] each t};d];   / select: exec count i is nyi on a partitioned table
    .beat.say "all ",string[.hdb.shards]," WDBs have written their day, so I reloaded. I now serve ",days,
      " past days; the newest, ",g[string;d],", has ",rows," rows. Took ",g[.beat.ms;b 1],"."};f;x]};

/ ── the periodic lines ────────────────────────────────────────────────────────────────────
.beat.lineTP:{[s] sub:count each .u.w; v:"j"$sum each value .z.W;
  "last ",.beat.secs[s],": received ",.beat.f[.beat.m]," batches (",.beat.f[`long$.beat.m%s],"/s)",
  $[count .beat.r; ": ",.beat.kv[.beat.r]," rows"; ""],". I published each to my subscribers (",.beat.kv[sub],
  "), then logged it: ",(last "/" vs string .u.L)," holds ",.beat.f[.u.i]," batches, ",
  .beat.f[`long$1e-6*@[hcount;.u.L;0]]," MB. ",.beat.f[sum v]," bytes waiting to go out over ",string[count v]," connections."};

.beat.lineRDB:{[s]
  "last ",.beat.secs[s],": received ",.beat.f[sum .beat.r]," rows from TP",.beat.sh,
  $[count .beat.r; " (",.beat.kv[.beat.r],")"; ""],". ",
  $[p:.beat.n`purges;
    "WDB",.beat.sh," told me to purge ",string[p]," times, so I dropped ",.beat.f[.beat.n`dropped]," rows older than ",
      (string`time$.beat.cut),"; IDB",.beat.sh," serves those now. ";
    "No purge from WDB",.beat.sh," in that time. "],
  "I hold ",.beat.kv[.beat.dheld[]]," (",.beat.win[],"), ",.beat.mb[],". Queries from the gateway or a console: ",string[.beat.n`q],"."};

.beat.lineWDB:{[s] k:.beat.n`flushes; ps:.beat.parts;
  "last ",.beat.secs[s],": received ",.beat.f[sum .beat.r]," rows from TP",.beat.sh,". ",
  $[k;
    "I flushed ",string[k]," times, writing ",.beat.f[.beat.n`written]," rows older than the newest event minus ",
      string[.wdb.intv]," min to today/",string[first ps],$[1<count ps;"-",string last ps;""],"/ (",
      string[count @[key;.wdb.tmp;()]]," int-partitions on disk). After each one I told RDB",.beat.sh,
      " to purge them and IDB",.beat.sh," to load them. ";
    "Nothing was old enough to flush. "],
  "I hold ",.beat.f[sum value .beat.dheld[]]," rows newer than ",(string`time$.beat.cut),"."};

.beat.lineIDB:{[s]
  "last ",.beat.secs[s],": WDB",.beat.sh," told me to reload ",string[.beat.n`reloads]," times; I loaded ",
  string[.beat.n`newparts]," new int-partitions (",.beat.f[.beat.n`added]," rows). I serve today's flushed rows from ",
  string[count .idb.loaded]," int-partitions: ",.beat.kv[.beat.dheld[]]," (",.beat.win[],"), ",.beat.mb[],
  ". Queries from the gateway or a console: ",string[.beat.n`q],"."};

.beat.lineHDB:{[s] pv:asc distinct @[get;`.Q.pv;()];    / one entry per date per segment, so distinct
  $[count pv;
    "I serve ",string[count pv]," past days (",string[first pv],$[1<count pv;" to ",string last pv;""],") from the ",
      string[count distinct @[get;`.Q.pd;()]]," segments in par.txt. ";
    "No past days yet: the first end of day will write one. "],
  "Last ",.beat.secs[s],": ",string[.beat.n`q]," queries from the gateway or a console. Next reload when both WDBs have written their day."};

.beat.lines:`tp`rdb`wdb`idb`hdb!(.beat.lineTP;.beat.lineRDB;.beat.lineWDB;.beat.lineIDB;.beat.lineHDB);
.beat.tick:{s:1e-9*"j"$.z.p-.beat.t0; .beat.say .beat.lines[.beat.role] s; .beat.reset[]};

/ WDB: its timer is the flush, so measure around it
.beat.cutNow:{dt:.beat.dataT[]; dt@:where 0<count each value each dt;
  $[count dt; (max raze {value[x]`time} each dt)-.wdb.intv*0D00:01; 0Nn]};
.beat.wdbTs:{b:@[{(sum value .beat.dheld[];.wdb.i;.beat.cutNow[])};::;{()}];
  .beat.prevts x;
  @[{[b] w:b[0]-sum value .beat.dheld[]; if[w>0; .beat.add[`flushes;1]; .beat.add[`written;w]; .beat.parts,:b 1; .beat.cut:b 2]};b;{}];
  if[.z.p>=.beat.t0+.beat.iv; .beat.tick[]]};
.beat.genTs:{.beat.prevts x; if[.z.p>=.beat.t0+.beat.iv; .beat.tick[]]};
.beat.ts:{$[`wdb=.beat.role; .beat.wdbTs x; .beat.genTs x]};          / by name, so a reload takes effect

/ ── install, once ─────────────────────────────────────────────────────────────────────────
.beat.R:.beat.role;      / not a bare global: never touch the process's own names
.beat.fn:`upd`eod`x!(
  $[`tp=.beat.R; `.u.upd; .beat.R in `rdb`wdb; `upd; `];
  $[`tp=.beat.R; `.u.endofday; .beat.R in `rdb`wdb; `.u.end; `hdb=.beat.R; `.hdb.eodReload; `];
  $[`rdb=.beat.R; `.rdb.purge; `idb=.beat.R; `.idb.reload; `]);
.beat.fn:{$[.beat.has x; x; `]} each .beat.fn;
.beat.wr:`upd`eod`x!(.beat.wupd;
  $[`tp=.beat.R; .beat.eodTP; `rdb=.beat.R; .beat.eodRDB; `wdb=.beat.R; .beat.eodWDB; .beat.eodHDB];
  $[`rdb=.beat.R; .beat.wpurge; .beat.wreload]);
/ queries: count synchronous requests (the gateway's lambdas, or a console's), then answer them as before
if[(.beat.R in `rdb`idb`hdb) and not `pg in key `.beat;
  .beat.pg:@[get;`.z.pg;{value}]; .z.pg:{.beat.add[`q;1]; .beat.pg x}];
if[not `o in key `.beat; .beat.o:(`symbol$())!()];
/ each wrapper looks up .beat.wr by name on every call, so loading beat.q again picks up new code
{if[not[null .beat.fn x] and not x in key .beat.o; .beat.o[x]:get .beat.fn x;
  (.beat.fn x) set $[x=`upd; {[k;t;y] .beat.wr[k][.beat.o k][t;y]}[x]; {[k;y] .beat.wr[k][.beat.o k] y}[x]]]} each key .beat.fn;
if[(.beat.R in key .beat.lines) and not `prevts in key `.beat;
  .beat.prevts:@[get;`.z.ts;{{}}]; .beat.started:0=system"t";
  .z.ts:{.beat.ts x};
  if[0=system"t"; system"t 1000"]];

.beat.stop:{
  {(.beat.fn x) set .beat.o x} each key .beat.o; .beat.o:(`symbol$())!();
  if[`prevts in key `.beat; .z.ts:.beat.prevts; if[.beat.started; system"t 0"]; delete prevts from `.beat];
  if[`pg in key `.beat; $[.beat.pg~value; system"x .z.pg"; .z.pg:.beat.pg]; delete pg from `.beat];
  -1"beat: stopped"};

/ ── say hello ─────────────────────────────────────────────────────────────────────────────
.beat.say $[
  `tp=.beat.R;  "I am shard ",.beat.sh,"'s tickerplant (",.beat.syms,"). I take batches from the feed, publish each one to my subscribers (RDB",.beat.sh," and WDB",.beat.sh,", plus any client that subscribes), then append it to my log. At end of day I tell every subscriber and roll to a new log.";
  `rdb=.beat.R; "I subscribe to TP",.beat.sh," and keep shard ",.beat.sh,"'s newest rows in memory for fast queries. After each flush WDB",.beat.sh," tells me to purge what it wrote to disk, which IDB",.beat.sh," then serves. At end of day TP",.beat.sh," tells me to clear everything.";
  `wdb=.beat.R; "I subscribe to TP",.beat.sh,". Every ",string[.wdb.flushMs div 1000]," s I write rows older than the newest event minus ",string[.wdb.intv]," min to today/<n>/, then tell RDB",.beat.sh," to purge them and IDB",.beat.sh," to load them. At end of day I merge today/ into a date partition and tell the HDB to reload.";
  `idb=.beat.R; "I serve shard ",.beat.sh,"'s rows written to disk today. Each time WDB",.beat.sh," writes a new today/<n>/, it tells me and I load it. The gateway asks me for anything older than RDB",.beat.sh," holds. At end of day today/ is merged away and I empty.";
  `hdb=.beat.R; "I serve every past day from both segments listed in par.txt. At end of day each WDB tells me when its date partition is written; when all have, I reload.";
  "beat.q has nothing to report for this process."],
  $[.beat.R in key .beat.lines; " A summary every ",.beat.secs[1e-9*"j"$.beat.iv],"."; ""];
