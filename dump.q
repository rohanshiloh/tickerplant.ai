/ tickerplant.ai : run the runbook's labs on the live sharded stack, and write what they return to disk
/ usage, in the CTRL tab, with the stack up (steps 03 to 05) and the feed running:
/   cd ~/Code/blueprints-scalable-ingestion && q ~/Code/tickerplant.ai/dump.q
/   q)tpDump[]       / Run It 05-06, labs A-D and F-K, practicalities, P1, P8, compression: about 2 minutes
/   q)tpVariants[]   / H+ and J+, typed into running processes and reverted at the end: about 1 minute
/   q)tpEod[]        / Lab E: ends the day on both TPs, which moves their date on by one
/ Each writes ~/Code/tickerplant.ai/<name>.txt. Each query is trapped, so one failure prints its error and the rest still run.
/ The lines are the labs' own. A line for another tab goes over a handle to that process (gw, w, hd, t0 ...).
/ Changes on the live stack: Lab B and G force two extra WDB0 flushes; Lab G patches WDB0's purge and restores it;
/ Lab H lowers RDB0's cap for 10 s and restores it; Lab K publishes two 999.99 test trades, which stay for the day.
/ Each original setting is stashed on its process before it changes (.wdb.sigRDB0, .met.maxBytes0, .met.memWarned0,
/ .met.g0, .hdb.T0, .u.upd0, .u.eod0). tpRestore[] puts each back and deletes the stashes; tpDump[] and tpVariants[]
/ call it at the end, and after an interrupted run you call it yourself, then dmpClose[]. What it can't undo is listed at it.
/ Not run, because they restart processes or need another stack: the Lab F and F+ restart drills, Lab H basic mode,
/ E+, K+, P2-P7 and P9. Lab K step 3 is checked only if a chained TP is listening on 5110. P10 has bench/bench.sh.

/ the blueprint checkout: $BP, or the runbook's default. Relative paths below (data/..., tick/...) start there.
.dmp.bp:$[count b:getenv`BP; b; getenv[`HOME],"/Code/blueprints-scalable-ingestion"];
.dmp.out:getenv[`HOME],"/Code/tickerplant.ai/";
system"cd ",.dmp.bp;
.dmp.ports:`TP0`RDB0`WDB0`IDB0`TP1`RDB1`WDB1`IDB1`HDB`GW!5010 5011 5013 5015 5020 5021 5023 5025 5012 5030;

/ ── helpers ─────────────────────────────────────────────────────────────
/ is anything listening on this port?
up:{[p] h:@[hopen;(`$"::",string p;1000);{0Ni}]; if[null h; :0b]; hclose h; 1b};
/ a query on another process by port, over a short-lived handle
rq:{[port;qry] h:@[hopen;(`$"::",string port;2000);{`$"no connection: ",x}]; if[-11h=type h; :h];
  r:@[h;qry;{`$"remote error: ",x}]; hclose h; r};
/ a shell command, written to a file first so the q line needs no extra quoting
sh:{[cmd] `:/tmp/tpdump.sh 0: (cmd;"exit 0"); system"sh /tmp/tpdump.sh 2>&1"};   / exit 0 in the script: q redirects only the last command of "a; b"
/ Lab G's sampler body, run in a loop: a 20 ms timer can't fire while tpDump[] runs.
/ gaps: the RDB's oldest row is over 1 s of event time past the IDB's newest. ovl: the two tiers overlap
/ (not `over`, which is a q keyword).
/ A new event id starts on the first sample of each gap or overlap, after one that wasn't. The 20 ms is only the
/ sleep between scans; the two IPC scans add to it, so dmpSample returns the measured mean interval.
/ The scans of RDB0 and IDB0 add some load to both while it runs.
dmpSample:{[secs] t0:.z.p; e:t0+secs*0D00:00:01; n:0; ge:oe:0; ig:io:0b;
  while[.z.p<e;
    rlo:r0"exec min time from trade"; ihi:i0"exec max time from trade"; g:rlo-ihi; n+:1;
    gap:$[null g; 0b; 0D00:00:01<g];        / null: a tier with no trades, nothing to compare
    ov:$[null g; 0b; g<0D];
    if[gap; if[not ig; ge+:1]; `gaps insert (.z.p;ge;rlo;ihi;g)];
    if[ov; if[not io; oe+:1]; `ovl insert (.z.p;oe;rlo;ihi;neg g)];
    ig:gap; io:ov;
    system"sleep 0.02"];
  el:1e-9*`long$.z.p-t0;
  `samples`seconds`meanIntervalMs`gapEvents`overlapEvents!(n;el;1e3*el%n;ge;oe)};
/ every trade TP<port> logged is in WDB<port> exactly once, in memory or in today/, compared id by id.
/ Snapshot the WDB's ids, replay the log, then split the log's ids at the WDB's newest one (mx):
/   at or below mx: each must be in the snapshot (missing), and the snapshot must hold nothing else (extra);
/   above mx: logged after the snapshot, or lost at the tail. A second WDB read after the replay tells them
/   apart: tailMissing counts those still absent. Id 0 (Lab K's test trade) is left out.
dmpIds:{[w;lo] w({[lo] v:(exec tradeId from trade),raze {@[get;` sv .wdb.tmp,x,`trade`tradeId;`long$()]} each key .wdb.tmp; v where v>lo};lo)};
/ the two handles live in dmpChkH, so dmpClose[] can see them even if dmpChk fails before closing them
dmpChkH:`int$();
dmpChk:{[tp;wdb]
  dmpChkH::`int$(); dmpChkH,::hopen tp; dmpChkH,::hopen wdb;
  r:.[dmpChk0;(dmpChkH 0;dmpChkH 1);{(`dmpErr;x)}];
  @[hclose;;{}] each dmpChkH; dmpChkH::`int$();
  $[(0h=type r) and `dmpErr~first r; 'last r; r]};
dmpChk0:{[t;w]
  lg:t".u.L"; ix:t"cols[trade]?`tradeId";
  ids:dmpIds[w;0];
  mx:max ids; dmpLog::`long$();
  `upd set {[ix;t;x] if[t=`trade; v:(),x ix; dmpLog,::v where v>0]}[ix];
  -11!lg;
  lo:dmpLog where dmpLog<=mx; hi:dmpLog where dmpLog>mx;
  w2:dmpIds[w;mx];                                   / the WDB again, now the replay has given it time to catch up
  wu:`u#distinct ids; lu:`u#distinct lo; w2u:`u#distinct w2;
  miss:lo where not lo in wu; xtra:wu where not wu in lu; tail:hi where not hi in w2u;
  dups:{$[count[x]>count distinct x; 5 sublist where 1<count each group x; `long$()]};   / sublist, not #: # pads with nulls
  (`log`wdbMaxId`logTrades`inWdb`missing`extra`dupInWdb`dupInLog`logAfterMax`tailMissing,
   `someMissing`someExtra`someDupInWdb`someDupInLog`someTailMissing)!(
    lg; mx; count lo; count ids; count miss; count xtra; count[ids]-count wu; count[lo]-count lu;
    count hi; count tail; 5 sublist miss; 5 sublist xtra; dups ids; dups lo; 5 sublist tail)};

/ put back each setting the dumps change, from the original stashed on its process, then delete the stash and
/ J+'s .u.ix and .u.maxId. Each entry says which ones it found (1b = was changed, now restored). Safe to run twice.
/ Not undone: the extra WDB0 flushes (Lab B, G), Lab K's test trades, Lab D's p on the HDB, and WDB0's IDB handle,
/ which the patched purge may open early (the stock code opens the same handle on its next flush anyway).
.dmp.fixTP:"{a:`upd0 in key `.u; if[a; .u.upd:.u.upd0; delete upd0 from `.u]; b:`eod0 in key `.u; if[b; .u.endofday:.u.eod0; delete eod0 from `.u]; c:`maxId in key `.u; if[c; delete maxId from `.u]; if[`ix in key `.u; delete ix from `.u]; `upd`endofday`watermark!(a;b;c)}[]";
tpRestore:{[]
  `wdb0`rdb0`hdb`tp0`tp1!(
    rq[5013;"{a:`sigRDB0 in key `.wdb; if[a; .wdb.sigRDB:.wdb.sigRDB0; delete sigRDB0 from `.wdb]; enlist[`purge]!enlist a}[]"];
    rq[5011;"{a:`maxBytes0 in key `.met; if[a; .met.maxBytes:.met.maxBytes0; delete maxBytes0 from `.met]; if[`memWarned0 in key `.met; .met.memWarned:.met.memWarned0; delete memWarned0 from `.met]; b:`g0 in key `.met; if[b; system\"g \",string .met.g0; delete g0 from `.met]; `cap`gc`capMb`g!(a;b;.met.maxBytes%1e6;system\"g\")}[]"];
    rq[5012;"{a:`T0 in key `.hdb; if[a; system\"T \",string .hdb.T0; delete T0 from `.hdb]; `timeout`T!(a;system\"T\")}[]"];
    rq[5010;.dmp.fixTP];
    rq[5020;.dmp.fixTP])};

/ close every IPC handle the dumps keep in globals, and drop the names so a rerun never closes a stale number
dmpClose:{[]
  n:`gw`r0`r1`w`i0`hd`t0`t1`h0`h1`k0`h`r`i`dmpChkH inter key `.;
  hs:raze {v:get x; $[type[v] in -6 6h; v; ()]} each n;
  {@[hclose;x;{}]} each distinct hs where hs>2;
  if[count d:n except `dmpChkH; ![`.;();0b;d]];      / never with an empty list: that deletes everything in root
  dmpChkH::`int$();
  n};

/ one query: echo it, then its result. Comment lines become section headers. Lists of strings print as lines.
dmpRun:{[q]
  if["/"=first q; :"\n",q,"\n"];
  show1:{v:value x; $[10h=type v; v,"\n"; 0h<>type v; .Q.s v; not count v; .Q.s v; all 10h=type each v; ("\n" sv v),"\n"; .Q.s v]};
  "q)",q,"\n",@[show1;q;{"'",x,"\n"}],"\n"};
dmpWrite:{[name;qs]
  file:hsym `$.dmp.out,name,".txt";
  c:system"c"; system"c 2000 2000";                 / wide console so tables are not truncated
  -1"running ",name,"; if it is interrupted, run tpRestore[] and dmpClose[]";
  t0:.z.p; out:raze dmpRun each qs;
  system"c ",(" " sv string c);                     / restore the console size
  out,:"\n/ ",string[.z.p-t0]," elapsed\n";
  file 0: "\n" vs out;
  -1"wrote ",(1_string file);
  file};

tpQueries:(
  "/ ── the session and the checkout";
  ".z.P";
  "(.z.K;.z.k;.z.o)";
  "@[{use x; `loaded};`kx.log;{`$\"use failed: \",x}]";
  "system\"cd\"";
  "sh\"git log -1 --format='%h %cd'; git status --short | head -20\"";
  "sh\"grep -nF '.wdb.sig' sharded/wdb.q\"";
  "sh\"grep -nF 'pub[t;' tick/tick.q; grep -nF 'enlist (`upd' tick/tick.q\"";
  "/ ── Run It 05: processes and ports";
  "up each .dmp.ports";
  "$[all u:up each .dmp.ports; `allUp; `$\"DOWN, so their labs will fail: \",\", \" sv string where not u]";
  "sh\"ps -eo pid,etime,%cpu,rss,command | grep '[q] '\"";
  "sh\"lsof -nP -iTCP -sTCP:LISTEN | grep -E ':50(1[0-5]|2[0-5]|30)'\"";
  "/ ── Run It 06: the gateway";
  "gw:hopen 5030";
  "gw(`.gw.health;::)";
  "gw(`.gw.footprint;::)";
  "system\"sleep 2\"; gw(`.gw.footprint;::)";
  "gw(`.gw.lastTrade;`AAPL)";
  "gw(`.gw.lastTradeH;`TSLA;`TSLA)";
  "gw(`.gw.tradeStats;`AAPL)";
  "gw(`.gw.help;::)";
  "/ ── Lab A: sharding and routing (GW tab lines go over gw)";
  "gw\"shard\"";
  "gw\"shard each `AAPL`MSFT`NVDA`TSLA\"";
  "gw\".gw.route`TSLA\"";
  "gw\".gw.route`\"";
  "gw\".gw.tradeCountByShard[]\"";
  "r0:hopen 5011; r1:hopen 5021";
  "r0\"exec asc distinct first each string sym from trade\"";
  "r1\"exec asc distinct first each string sym from trade\"";
  "(r0;r1)@\\:\"count distinct trade`sym\"";
  "/ ── Lab B: the WDB flush (WDB0 tab lines go over w)";
  "w:hopen 5013";
  "w\".wdb.intv, .wdb.flushMs\"";
  "w\"system\\\"cd\\\"\"";
  "w\".wdb.i\"";
  "w\"key `:today\"";
  "w\"select n:count i, lo:min time, hi:max time from trade\"";
  "w\"\\\\t .wdb.flush[]\"";
  "w\"key `:today\"";
  "w\"count get `:today/0/trade\"";
  "sh\"ls data/segment0/sym/today | tr '\\n' ' '; echo; ls data/segment0/sym/today/0/trade | tr '\\n' ' '; echo; du -sh data/segment0/sym/today data/segment1/sym/today\"";
  "/ ── Lab C: the IDB and the RDB hand-off";
  "i0:hopen 5015";
  "q:\"select n:count i, lo:min time, hi:max time from trade\"";
  "(`idb`rdb)!(i0 q; r0 q)";
  "(i0 q)[`hi]<(r0 q)`lo";
  "i0\".idb.loaded\"";
  "select n:count i, lo:min time, hi:max time by date, sym from i0\"selectFunc[`trade;.z.D;.z.D;`AAPL`MSFT]\"";
  "(r0;i0)@\\:\"`long$1e-6*first system\\\"w\\\"\"";
  "i0\".idb.reload[]\"";
  "i0\".idb.loaded\"";
  "/ ── Lab D: the segmented HDB (HDB tab lines go over hd)";
  "sh\"cat data/hdb/par.txt; ls data/hdb; ls data/segment0/sym data/segment1/sym; ls data/segment0/sym/$(ls data/segment0/sym | grep '^20' | tail -1)\"";
  "hd:hopen 5012";
  "hd\"system\\\"cd\\\"\"";
  "hd\".Q.pv\"";
  "hd\".Q.pd\"";
  "hd\"select n:count i by date from trade\"";
  "hd\"select n:count i by s:`$1#'string sym from trade where date=last date\"";
  "hd\"meta trade\"";
  "hd\".hdb.shards, .hdb.eodCount\"";
  "hd\"p:{hsym`$x,\\\"/\\\",string[last .Q.pv],\\\"/trade/sym\\\"}\"";
  "hd\"key each get each p each (\\\"../segment0/sym\\\";\\\"../segment1/sym\\\")\"";
  "hd\"sym?`AAPL\"";
  "/ ── Lab F: tickerplant internals (TP0 tab lines go over t0)";
  "t0:hopen 5010; t1:hopen 5020";
  "t0\".u.w\"";
  "t0\"sum each .z.W\"";
  "t0\".u.L\"";
  "t0\".u.i\"";
  "t0\"-11!(-2;.u.L)\"";
  "(t0;t1)@\\:\"(.u.d;.u.i;.u.j)\"";
  "/ every trade a TP logged is in its WDB exactly once, in memory or in today/ (the failure Lab F warns about)";
  "dmpChk[5010;5013]";
  "dmpChk[5020;5023]";
  "/ ── Lab G: the hand-off gap, then the confirmed version, then back";
  "/ rows are samples, not events: ev numbers each run of consecutive gap (or overlap) samples. wallSpan is a lower bound on";
  "/ how long an event lasted, and one shorter than the measured sample interval can be missed entirely.";
  "gaps:([]t:`timestamp$();ev:`long$();rlo:`timespan$();ihi:`timespan$();g:`timespan$())";
  "ovl:0#gaps";
  "dmpSample 30";
  "select events:count distinct ev, samples:count i, worstEventTime:max g from gaps";
  "select start:min t, wallSpan:max[t]-min t, samples:count i, eventTime:max g, ihi:last ihi by ev from gaps";
  "select events:count distinct ev, samples:count i, worstEventTime:max g from ovl";
  "/ if tpDump[] is interrupted from here on, run tpRestore[]: it puts back WDB0's purge, RDB0's cap and anything else changed";
  "w\"if[not `sigRDB0 in key `.wdb; .wdb.sigRDB0:.wdb.sigRDB]\"";
  "w\".wdb.sigRDB:{[cutoff] if[.wdb.idbH<=0;.wdb.idbH:hopen .wdb.idb]; .wdb.idbH\\\".idb.reload[]\\\"; .wdb.sigRDB0 cutoff}\"";
  "w\"\\\\t .wdb.flush[]\"";
  "gaps:0#gaps; ovl:0#ovl";
  "dmpSample 30";
  "select events:count distinct ev, samples:count i, worstEventTime:max g from gaps";
  "select events:count distinct ev, samples:count i, worstEventTime:max g from ovl";
  "select start:min t, wallSpan:max[t]-min t, samples:count i, eventTime:max g, rlo:last rlo by ev from ovl";
  "w\".wdb.sigRDB:.wdb.sigRDB0\"";
  "w\".wdb.sigRDB~.wdb.sigRDB0\"";
  "/ ── Lab H step 1: force RDB0's soft cap for 10 s, then restore it";
  "r0\"`long$1e-6*first system\\\"w\\\"\"";
  "r0\".met.maxBytes%1e6\"";
  "mx0:r0\".met.maxBytes\"";
  "r0\"if[not `maxBytes0 in key `.met; .met.maxBytes0:.met.maxBytes; .met.memWarned0:.met.memWarned]\"";
  "r0\".met.maxBytes:`long$0.5*first system\\\"w\\\"\"";
  "system\"sleep 10\"";
  "r0\".met.memWarned\"";
  "gw\"select shard,tbl,rows_per_sec,arrived_rows_per_sec from .gw.throughput 0D00:00:10\"";
  "r0\".met.maxBytes:.met.maxBytes0; .met.memWarned:.met.memWarned0\"";
  "mx0=r0\".met.maxBytes\"";
  "/ ── Lab I: a TP log that says how far it's safe to read (local, in /tmp)";
  "L:`:/tmp/mg.log; .[L;();:;()]; h:hopen L";
  "h enlist (`.mg.hdr;0x0 sv 0xbebafecaefbeadde)";
  "read1(L;0;32)";
  "0x0 sv reverse read1(L;24;8)";
  "o:hcount L; h enlist (`upd;`trade;([]sym:`AAPL`MSFT;price:189.5 411.2))";
  "o:hcount L; h enlist (`upd;`trade;([]sym:enlist`NVDA;price:enlist 121.4))";
  "L 1: @[read1 L;24+til 8;:;reverse 0x0 vs o]";
  "0x0 sv reverse read1(L;24;8)";
  "o=0x0 sv reverse read1(L;24;8)";
  "read1(L;o;hcount[L]-o)";
  ".mg.hdr:{[o] -1\"header: newest message at byte \",string o;}";
  "upd:{[t;x] -1\"upd \",string[t],\" rows=\",string count x;}";
  "-11!(-2;L)";
  "-11!L";
  "/ the same replay, collected so it shows up in this file rather than on the console";
  ".mg.seen:(); .mg.hdr:{[o] .mg.seen,:enlist (`hdr;o);}; upd:{[t;x] .mg.seen,:enlist (t;count x);}; -11!L; .mg.seen";
  "hclose h; hdel L";
  "/ ── Lab J: a CEP across both shards, and a slow consumer (this process is the CEP)";
  "vwap:([sym:`$()] pv:`float$(); vol:`float$())";
  "upd:{[t;x] if[t=`trade; `vwap set vwap+select pv:sum `float$size*price, vol:sum `float$size by sym from x]}";
  ".u.end:{[d] `vwap set 0#vwap}";
  "h0:hopen 5010; h1:hopen 5020";
  "{x\"(.u.sub[`trade;`];1b)\"} each (h0;h1)";
  "hw0:h0\".z.w\"";
  "system\"sleep 2\"; (h0;h1)@\\:\"\"; count vwap";
  "exec asc distinct first each string sym from vwap";
  "select sym, vwap:pv%vol from vwap where sym in `AAPL`MSFT`NVDA`TSLA";
  "t0({sum .z.W x};hw0)";
  "system\"sleep 20\"";
  "t0({sum .z.W x};hw0)";
  "h0\"\"; t0({sum .z.W x};hw0)";
  "hclose each (h0;h1)";
  "/ ── Lab K: driving tick.q and u.q by hand (publishes one 999.99 test trade to each TP)";
  "t0\"(.u.t;.u.i;.u.j;.u.L;.u.d)\"";
  "tm:r0\"exec max time from trade\"";
  "row:{(x;y;\"N\";`;100e;999.99e;`;0h;0i;0j;\"N\";`;0Nn;0Nn;0b)}";
  "count row[tm;`AAPL]";
  "neg[t0](`.u.upd;`trade;row[tm;`AAPL])";
  "neg[t1](`.u.upd;`trade;row[tm;`AAPL])";
  "/ inside a running function an async send waits in this process until the handle is flushed; at a console it goes at once";
  "neg[t0][]; neg[t1][]; system\"sleep 1\"";
  "(r0;r1)@\\:\"select time,sym,price from trade where price=999.99e\"";
  "gw(`.gw.tradeStats;`AAPL)";
  "first gw(`.gw.route;`AAPL)";
  "n:0; upd:{[t;x] n+::count x}; .u.end:{[d]}";
  "k0:hopen 5010";
  "k0\"(.u.sub[`trade;`AAPL];1b)\"";
  "system\"sleep 2\"; k0\"\"; n";
  "system\"sleep 2\"; k0\"\"; n";
  "k0\"(.u.add[`trade;`MSFT];1b)\"";
  "k0\"last .u.w`trade\"";
  "k0\"(.u.sub[`trade;`IBM];1b)\"";
  "k0\"last .u.w`trade\"";
  "hclose k0";
  "system\"sleep 0.5\"; t0\"count each .u.w\"";
  "$[up 5110; rq[5110;\"count each .u.w\"]; `$\"no chained TP on 5110 (Lab K step 3 not started)\"]";
  "/ ── Practicalities: lag, throughput, metrics, disk";
  "gw(`.gw.transitLag;\"n\"$.z.p-0D00:01)";
  "gw(`.gw.throughput;0D00:00:15)";
  "r0\"select count i by metric from metrics\"";
  "sh\"du -sh data/segment0/sym20* data/segment1/sym20* data/segment0/sym data/segment1/sym 2>/dev/null\"";
  "/ ── P1: perf.q, if it has been loaded into the processes";
  "{$[1b~rq[x;\"`perf in key `\"]; rq[x;\"select from 0!.perf.stats where time=max time\"]; `$\"perf.q not loaded\"]} each .dmp.ports";
  "/ ── P8: appended vs memory-mappable log (local, in /tmp)";
  "m:(`upd;`t;(`a;1f;1))";
  "x:`:/tmp/log1; .[x;();:;()]; h:hopen x";
  "\\t do[10000;h enlist m]";
  "hclose h; l1:get x; .Q.w[]`used`mmap";
  "y:`:/tmp/log2; .[y;();:;()]";
  "\\t do[10000;y upsert enlist m]";
  "z:`:/tmp/log3; .[z;();:;()]";
  "\\t z upsert 10000#enlist m";
  "l3:get z; .Q.w[]`used`mmap";
  "(l1~l3; l3 9500)";
  "hdel each x,y,z;";
  "/ ── Production Patterns: compression, on a copy of one HDB column";
  "dp:{d:key x; last asc d where d like \"20*\"} `:data/segment0/sym";
  "src:` sv `:data/segment0/sym,dp,`trade`price";
  "-19!(src;`:/tmp/price;17;2;6)";
  "-21!`:/tmp/price";
  "/ the runbook's form, a date path relative to the HDB's directory (data/hdb holds no dates in a segmented HDB)";
  "hd\"-19!(hsym`$string[last .Q.pv],\\\"/trade/price\\\";`:/tmp/price2;17;2;6)\"";
  "/ algorithm 3 (snappy) needs libsnappy; 2 (gzip) needs only zlib";
  ".z.zd:17 3 0; (`:/tmp/zd) set til 1000000; -21!`:/tmp/zd";
  "system\"x .z.zd\"";
  ".z.zd:17 2 6; (`:/tmp/zd) set til 1000000; -21!`:/tmp/zd";
  "system\"x .z.zd\"; hdel `:/tmp/zd;";
  "hdel `:/tmp/price;";
  "/ ── the end: dates (an end of day during the dump makes the lab checks above inconsistent)";
  "(t0;t1)@\\:\".u.d\"";
  "gw(`.gw.footprint;::)";
  "/ ── restore anything still changed, then close every handle this dump opened";
  "tpRestore[]";
  "dmpClose[]";
  ".z.P");

tpVariantQueries:(
  "/ ── H+ 1: -T, a query timeout on the HDB, then back to no limit";
  ".z.P";
  "/ if tpVariants[] is interrupted, run tpRestore[]";
  "hd:hopen 5012";
  "hd\"if[not `T0 in key `.hdb; .hdb.T0:system\\\"T\\\"]\"";
  "hd\"\\\\T 5\"";
  "hd\"{while[1b;]}[]\"";
  "hd\"1+1\"";
  "hd\"system\\\"T \\\",string .hdb.T0\"";
  "hd\"system\\\"T\\\"\"";
  "/ ── H+ 2: -w, a hard memory cap, on a throwaway q (never a live process)";
  "(`:/tmp/tpw.q) 0: (\"-1 .Q.s1 system\\\"w\\\"\";\"a:til 10000000\";\"-1\\\"80 MB: fine\\\"\";\"b:til 30000000\";\"-1\\\"240 MB: survived\\\"\";\"exit 0\")";
  "sh\"${Q:-q} /tmp/tpw.q -w 200 -q </dev/null; echo \\\"exit $?\\\"\"";
  "hdel `:/tmp/tpw.q";
  "/ ── H+ 3: -g on RDB0, over two WDB purges, then back to the blueprint's setting";
  "r0:hopen 5011";
  "r0\"system\\\"g\\\"\"";
  "r0\"if[not `g0 in key `.met; .met.g0:system\\\"g\\\"]\"";
  "r0\".Q.w[]`used`heap\"";
  "r0\".Q.gc[]\"";
  "r0\"\\\\g 1\"";
  "system\"sleep 25\"";
  "r0\".Q.w[]`used`heap\"";
  "r0\"system\\\"g \\\",string .met.g0\"";
  "r0\"system\\\"g\\\"\"";
  "/ ── J+: recover a CEP from IDB + RDB with a tradeId watermark (wraps .u.upd and .u.endofday on both TPs, reverted below)";
  "t0:hopen 5010; t1:hopen 5020";
  "{x\".u.ix:cols[trade]?`tradeId; .u.maxId:0N\"} each (t0;t1)";
  "{x\"if[not `upd0 in key `.u; .u.upd0:.u.upd]; .u.upd:{[t;x] if[t=`trade; .u.maxId:max .u.maxId,x .u.ix]; .u.upd0[t;x]}\"} each (t0;t1)";
  "{x\"if[not `eod0 in key `.u; .u.eod0:.u.endofday]; .u.endofday:{.u.maxId:0N; .u.eod0[]}\"} each (t0;t1)";
  "system\"sleep 2\"; (t0;t1)@\\:\".u.maxId\"";
  "vwap:([sym:`$()] pv:`float$(); vol:`float$()); M:0N 0N; L:0N 0N";
  "agg:{select pv:sum `float$size*price, vol:sum `float$size by sym from x}";
  "upd:{[t;x] if[t=`trade; s:h?.z.w; x:select from x where tradeId>M s; if[count x; @[`L;s;:;max x`tradeId]; `vwap set vwap+agg x]]}";
  ".u.end:{[d] `vwap set 0#vwap; M::0N 0N}";
  "h:(hopen 5010;hopen 5020); r:(hopen 5011;hopen 5021); i:(hopen 5015;hopen 5025)";
  "M:{last x\"(.u.sub[`trade;`];.u.maxId)\"} each h";
  "M";
  "wait:{[s] k:0; while[(k<100) and M[s]>r[s]\"exec max tradeId from trade\"; system\"sleep 0.1\"; k+:1]; k}; wait each 0 1";
  "snap:{[s] q:({select pv:sum `float$size*price, vol:sum `float$size by sym from trade where tradeId<=x};M s); (i[s] q)+r[s] q}";
  "vwap:vwap+(+/)snap each 0 1";
  "system\"sleep 2\"; h@\\:\"\"; L";
  "select sym, vwap:pv%vol from vwap where sym in `AAPL`MSFT`NVDA`TSLA";
  "{[s] k:0; while[(k<100) and L[s]>r[s]\"exec max tradeId from trade\"; system\"sleep 0.1\"; k+:1]; k} each 0 1";
  "chk:{[s] q:({exec sum `float$size from trade where tradeId<=x};L s); (i[s] q)+r[s] q}";
  "(exec sum vol from vwap; sum chk each 0 1)";
  "hclose each h,r,i";
  "{x\".u.upd:.u.upd0; .u.endofday:.u.eod0\"} each (t0;t1)";
  "{x\"(.u.upd~.u.upd0; .u.endofday~.u.eod0)\"} each (t0;t1)";
  "tpRestore[]";
  "dmpClose[]";
  ".z.P");

tpEodQueries:(
  "/ ── Lab E: end of day on both shards";
  ".z.P";
  "t0:hopen 5010; t1:hopen 5020; h:hopen 5012; i0:hopen 5015; w:hopen 5013";
  "(t0;t1)@\\:\".u.d\"";
  "d0:h\"@[{last .Q.pv};::;0Nd]\"";
  "d0";
  "h\"select n:count i by date from trade\"";
  "(i0;w)@\\:\"count trade\"";
  "w\".wdb.i\"";
  "/ the flush sends the end of day now, not when this function next goes idle (see Lab K in tpDump)";
  "neg[t0]\".u.endofday[]\"; neg[t1]\".u.endofday[]\"; neg[t0][]; neg[t1][]";
  "k:0";
  "\\t while[(k<120) and not d0<h\"@[{last .Q.pv};::;0Nd]\"; system\"sleep 1\"; k+:1]";
  "k";
  "(t0;t1)@\\:\".u.d\"";
  "h\".hdb.eodCount\"";
  "h\"select n:count i by date from trade\"";
  "h\"select n:count i, u:count distinct tradeId, test999:sum price=999.99e by date from trade where date=last date\"";
  "h\"select n:count i by s:`$1#'string sym from trade where date=last date\"";
  "h\"meta trade\"";
  "(i0;w)@\\:\"count trade\"";
  "w\"(.wdb.i;key `:today)\"";
  "i0\".idb.loaded\"";
  "sh\"ls data/segment0/sym data/segment1/sym; ls data/segment0/sym/today 2>&1 | head -3; ls data/segment0/sym2* data/segment1/sym2*\"";
  "dmpClose[]";
  ".z.P");

tpDump:{[] dmpWrite["tpData";tpQueries]};
tpVariants:{[] dmpWrite["tpVariants";tpVariantQueries]};
tpEod:{[] dmpWrite["tpEod";tpEodQueries]};

-1"dump → tpDump[]  tpVariants[]  tpEod[]   write ~/Code/tickerplant.ai/tpData.txt, tpVariants.txt, tpEod.txt";
