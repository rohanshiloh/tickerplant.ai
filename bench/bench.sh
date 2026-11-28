#!/usr/bin/env bash
# bench.sh: every publish mode x message size, as fast as possible and then paced.
# Results append to bench.csv in this folder. Uses ports 5091 and 5092 only.
# If q is an alias in your shell, point Q at the binary:  Q=~/.kx/bin/q ./bench.sh
set -u
cd "$(dirname "$0")"
Q="${Q:-q}"
free() {  # stop anything still listening on the two bench ports
  pids=$(lsof -t -i :5091 -i :5092 2>/dev/null)
  if [ -n "$pids" ]; then kill $pids; sleep 1; fi
}

run() {  # mode rows msgs pace
  free
  "$Q" bench.q -role tp -mode "$1" -p 5091 </dev/null >tp.out 2>&1 &
  sleep 1
  "$Q" bench.q -role sub -tp 5091 -p 5092 </dev/null >sub.out 2>&1 &
  sleep 1
  "$Q" bench.q -role pub -tp 5091 -sub 5092 -mode "$1" -rows "$2" -msgs "$3" -pace "$4" -out bench.csv </dev/null
  sleep 1
  free
  rm -f bench_*.log
}

free
rm -f bench.csv bench_*.log tp.out sub.out

for mode in now timer buffer; do
  run "$mode"   1 200000     0    # single-row messages, flat out
  run "$mode" 100  20000     0    # 100-row messages, flat out: 2M rows in 20,000 messages
  run "$mode"   1  50000 10000    # single-row messages at 10,000 a second, for lag
done

column -s, -t bench.csv
