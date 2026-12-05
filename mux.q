/ mux.q: one ordered stream of chosen tables from several TPs, with its own log, published like a TP.
/ Start it from the blueprint folder, after the stack is up (it reads the TPs' logs by their relative paths):
/   cd ~/Code/blueprints-scalable-ingestion && q ~/Code/tickerplant.ai/mux.q -tps 5010 5020 -tables trade -p 5100
/ Subscribe to it like a TP, in one sync call: (.u.sub[`trade;`];.u.i;.u.L), then -11!(i;L) for the day so far.
/ Its log is rebuilt from the TPs' logs each time it starts, so a restart truncates today's mux log.

\l tick/sym.q
\l tick/u.q
.u.init[];
if[not system"p"; system"p 5100"];

.mux.o:.Q.opt .z.x;
.mux.tps:$[`tps in key .mux.o; "J"$.mux.o`tps; 5010 5020];
.mux.tables:$[`tables in key .mux.o; `$.mux.o`tables; enlist`trade];
.mux.dir:(system"cd"),"/data/mux/";              / absolute, so subscribers can replay from any folder
system"mkdir -p ",.mux.dir;
.mux.say:{-1 string[.z.p]," mux: ",x;};
.mux.src:(`int$())!`long$();                     / TP handle -> port
.mux.done:`int$();                               / TPs that have ended the current day
.mux.held:();                                    / (handle;table;data) from TPs already on the next day
.mux.bcast:.u.end;                               / u.q's end: tells our own subscribers
.u.d:0Nd;

/ open the mux log for date d
.mux.open:{[d]
  .u.d:d; .u.L:hsym`$.mux.dir,"mux",string d;
  .u.L set ();
  .u.i:0j; .u.l:hopen .u.L;}

/ the one place a message enters the stream: log it, count it, publish it
.mux.pass:{[t;x]
  if[not 98h=type x; c:cols t; x:$[0>type first x; enlist c!x; flip c!x]];   / log entries hold columns, live ones tables
  .u.l enlist (`upd;t;x); .u.i+:1;
  .u.pub[t;x];}

/ catch-up: messages replayed from a TP log, keeping only our tables
upd:{[t;x] if[t in .mux.tables; .mux.pass[t;x]]};

/ subscribe to one TP and replay what it published before that, with no gap and no overlap
.mux.join:{[p]
  h:hopen p;
  s:"(",(";" sv {".u.sub[`",string[x],";`]"} each .mux.tables),";.u.i;.u.L;.u.d)";
  (n;f;d):-3#h s;                                / one call: the TP can't publish between the subscribe and .u.i
  if[null .u.d; .mux.open d];
  if[not d=.u.d; .mux.say "warning: TP ",string[p]," is on ",string[d],", the mux log is for ",string .u.d];
  i0:.u.i; t0:.z.p;
  if[not null f; -11!(n;f)];                     / exactly the first n messages; later ones wait in the socket
  .mux.say "joined TP ",string[p],": read ",string[n]," log messages in ",string[(`long$.z.p-t0) div 1000000]," ms, kept ",string[.u.i-i0]," (",(", " sv string .mux.tables),")";
  .mux.src[h]:p;}

.mux.join each .mux.tps;

/ live: in arrival order, except a TP that has already ended the day waits for the others
upd:{[t;x] $[.z.w in .mux.done; .mux.held,:enlist(.z.w;t;x); .mux.pass[t;x]]};

.u.end:{[d]
  .mux.done:distinct .mux.done,.z.w;
  if[not all key[.mux.src] in .mux.done;
    :.mux.say "TP ",string[.mux.src .z.w]," ended ",string[d],"; holding its next-day messages until the other TP ends"];
  .mux.roll d}

.mux.roll:{[d]
  .mux.bcast d;
  hclose .u.l; .mux.open d+1;
  .mux.done:`int$();
  h:.mux.held; .mux.held:();
  {.mux.pass . 1_x} each h;
  .mux.say "end of day ",string[d],": told ",string[count union/[.u.w[;;0]]]," subscriber(s), new log ",(1_string .u.L),", released ",string[count h]," held message(s)";}

.mux.pc0:.z.pc;
.z.pc:{[h]
  if[h in key .mux.src;
    .mux.say "lost TP ",string[.mux.src h],": its data stops here";
    .mux.src:(enlist h)_.mux.src; .mux.done:.mux.done except h];
  .mux.pc0 h}

.z.ts:{.mux.say string[.u.i]," messages logged today from ",string[count .mux.src]," TP(s); ",string[count union/[.u.w[;;0]]]," subscriber(s)"};
system"t 30000";
.mux.say "listening on ",string[system"p"],"; today's log is ",1_string .u.L;
