#!/bin/bash
# Run a command with a hard cap on memory (KB of RSS) and time, so a runaway test cannot hurt the machine again.
# Usage: guard.sh <max_rss_kb> <max_seconds> command...
max_rss=$1; max_t=$2; shift 2
"$@" & pid=$!
start=$SECONDS
while kill -0 $pid 2>/dev/null; do
  rss=$(ps -o rss= -p $pid 2>/dev/null | tr -d ' ')
  if [ -n "$rss" ] && [ "$rss" -gt "$max_rss" ]; then kill -9 $pid; echo "GUARD: killed at ${rss} KB RSS"; break; fi
  if [ $((SECONDS - start)) -ge "$max_t" ]; then kill -9 $pid; echo "GUARD: killed after ${max_t}s"; break; fi
  sleep 0.02
done
wait $pid 2>/dev/null; echo "exit status: $?"
