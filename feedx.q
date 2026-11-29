/ feedx.q: the blueprint's synthetic feed, with a switch for its batch_sent metrics.
/ Run it from the blueprint checkout in place of feeds/datagen_feed.q, with the same flags plus -metrics:
/   q ~/Code/tickerplant.ai/feedx.q -metrics 0 -mode sharded -tp0 :localhost:5010 -tp1 :localhost:5020 -speedup 100 -bbo 1000 -trades 50
/   -metrics 1  every batch is measured, as the blueprint ships (the default)
/   -metrics N  one batch in N: .gw.transitLag is a sample of the same lags; .gw.throughput counts only those batches
/   -metrics 0  none: no metrics messages at all, so count throughput with beat.q or perf.q instead
/ The RDB sends batch_arrived only for a batch whose batch_sent it saw, so it follows whatever this sends.
/ The feed is unchanged otherwise: this loads it, then replaces .met.batch, which it calls before every publish.

.fx.n:{$[count x; "J"$first x; 1]} (.Q.opt .z.x)`metrics;
system"l feeds/datagen_feed.q";                 / starts the feed's timer; it first fires once this script finishes
.fx.k:0j;
.fx.orig:.met.batch;
.met.batch:{[h;metric;bid;rows;tbl]
  if[.fx.n=1; :.fx.orig[h;metric;bid;rows;tbl]];
  if[.fx.n<1; :()];
  .fx.k+:1;
  if[0=.fx.k mod .fx.n; .fx.orig[h;metric;bid;rows;tbl]]};
-1"feedx: batch_sent on ",$[.fx.n=1; "every batch"; .fx.n<1; "no batch"; "1 batch in ",string .fx.n];
