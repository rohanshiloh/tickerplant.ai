/ bench.q: time three publish modes of a minimal tickerplant on one machine.
/ One script, three roles, started by bench.sh:
/   q bench.q -role tp  -mode now|timer|buffer -p 5091
/   q bench.q -role sub -tp 5091 -p 5092
/   q bench.q -role pub -tp 5091 -sub 5092 -mode now -rows 1 -msgs 200000 -pace 0 -out bench.csv
/ Modes:  now    log and publish every message as it arrives (this blueprint's TPs)
/         timer  log every message as it arrives, publish what has built up every 100 ms (tick.q with -t 100)
/         buffer keep everything in memory, log and publish it every 100 ms (fastest, loses up to 100 ms on a crash)

opt:.Q.opt .z.x;
arg:{[k;d] $[k in key opt; first opt k; d]};
role:`$arg[`role;"tp"];
mode:`$arg[`mode;"now"];
t:([] time:`timestamp$(); sym:`symbol$(); px:`float$(); sz:`long$());

/ ---------------- tickerplant ----------------
if[role=`tp;
  subs:`int$();
  lf:hsym`$"bench_",string[mode],".log";
  lf set ();
  lh:hopen lf;
  buf:0#t;
  sub:{subs,:.z.w; `t};
  .z.pc:{subs::subs except x};
  send:{[x] if[count[x] and count subs; -25!(subs;(`upd;`t;x))]};
  if[mode=`now;    upd:{[tb;x] lh enlist (`upd;tb;x); send x}];
  if[mode=`timer;  upd:{[tb;x] lh enlist (`upd;tb;x); buf,::x};
                   .z.ts:{send buf; buf::0#t}];
  if[mode=`buffer; upd:{[tb;x] buf,::x};
                   .z.ts:{if[count buf; lh enlist (`upd;`t;buf); send buf; buf::0#t]}];
  if[mode in `timer`buffer; system"t 100"];
  ];

/ ---------------- subscriber ----------------
if[role=`sub;
  tph:hopen `$"::",arg[`tp;"5091"];
  nmsg:0j; nrow:0j; first0:0Np; last0:0Np; lags:`long$();
  upd:{[tb;x] if[null first0; first0::first x`time]; last0::.z.p; nmsg+::1; nrow+::count x; lags,::`long$.z.p-x`time};   / every row's wait; the clock starts at the first row's send time
  pct:{[q] $[count lags; (asc lags) `long$floor (count[lags]-1)*q%100; 0N]};
  stats:{`msgs`rows`secs`p50`p99!(nmsg;nrow;1e-9*`long$last0-first0;pct 50;pct 99)};
  tph"sub[]";
  ];

/ ---------------- publisher ----------------
if[role=`pub;
  tph:hopen `$"::",arg[`tp;"5091"];
  sbh:hopen `$"::",arg[`sub;"5092"];
  R:"J"$arg[`rows;"1"]; N:"J"$arg[`msgs;"100000"]; pace:"J"$arg[`pace;"0"];
  names:`$"S",/:string til 100;
  body:([] time:R#.z.p; sym:R?names; px:R?100f; sz:R?1000);
  emit:{neg[tph](`upd;`t;update time:.z.p from body)};
  $[pace=0;
    do[N; emit[]];
    [gap:`timespan$`long$1e9%pace; st:.z.p; i:0;
     while[i<N; if[.z.p>=st+i*gap; emit[]; neg[tph][]; i+:1]]]];   / flush each one, or they queue in this process
  tph"";                                       / every message has reached the TP
  system"sleep 0.5";                           / let a last 100 ms timer publish
  k:0; while[(k<100) and (N*R)>sbh"nrow"; system"sleep 0.1"; k+:1];
  s:sbh"stats[]";
  lb:tph"hcount lf";
  tpmode:tph"mode";                            / the mode the TP really runs, not the one we asked for
  f:hsym`$arg[`out;"bench.csv"];
  if[not count key f; f 0: enlist "mode,rows,msgs,pace,got_msgs,got_rows,secs,rows_per_s,lag_p50_us,lag_p99_us,log_bytes"];
  line:"," sv (string tpmode;string R;string N;string pace;string s`msgs;string s`rows;
                string s`secs;string `long$s[`rows]%s`secs;string s[`p50] div 1000;string s[`p99] div 1000;string lb);
  fh:hopen f; neg[fh] line; hclose fh;
  -1 line;
  @[tph;"exit 0";{}]; @[sbh;"exit 0";{}];      / sync, so the exit is sent before we quit
  exit 0];
