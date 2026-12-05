#!/usr/bin/env bash
# clean.sh: Run It step 03 in one go. Stops any old stack and clears what a fresh launch needs cleared.
# Usage: ~/Code/tickerplant.ai/clean.sh [--full]
#   --full  also delete every past date and the sym file, so the HDB starts with no history.
#           Without it, past dates stay, and each run's TP starts at today's calendar date, so a new run writes
#           its days over any past days with the same dates.
# Works on $BP if set, else ~/Code/blueprints-scalable-ingestion. Run it before every launch, never from inside Warp's config.
set -u
BP="${BP:-$HOME/Code/blueprints-scalable-ingestion}"
FULL=0
for a in "$@"; do
  case "$a" in
    --full|-full) FULL=1 ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) echo "clean.sh: unknown option $a (use --full)"; exit 2 ;;
  esac
done
cd "$BP" || { echo "clean.sh: no blueprint checkout at $BP"; exit 1; }

./down.sh --clean-tp-logs
for p in $(pgrep -f datagen_feed.q); do                        # only feeds started from this folder
  [ "$(lsof -a -p "$p" -d cwd -Fn | sed -n 's/^n//p')" = "$PWD" ] && kill "$p"
done
mkdir -p logs data/hdb data/segment0/sym data/segment1/sym
[ -f data/hdb/par.txt ] || printf '../segment0/sym\n../segment1/sym\n' > data/hdb/par.txt
rm -rf data/segment{0,1}/sym/today data/mux        # data/mux: the J++ mux log, if you ran it
find data/segment0 data/segment1 -maxdepth 1 -name 'sym20*' -delete     # old TP logs
if [ "$FULL" = 1 ]; then
  find data/segment0/sym data/segment1/sym -maxdepth 1 -name '20*' -exec rm -rf {} +
  rm -f data/hdb/sym
  echo "clean.sh --full: every past date and the sym file deleted"
fi
echo
du -sh data; du -sh data/segment0/* data/segment1/* data/hdb 2>/dev/null; df -h .
