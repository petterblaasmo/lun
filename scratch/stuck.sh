#!/bin/bash
# Runs one test class; if it is still going after 60 s, says where it is stuck.
bundle=$1 cls=$2
xcrun xctest -XCTest "SearchTests.$cls" "$bundle" > "out/$cls.log" 2>&1 &
pid=$!
for _ in $(seq 60); do kill -0 $pid 2>/dev/null || break; sleep 1; done
if kill -0 $pid 2>/dev/null; then
  real=$(pgrep -n -f "xctest.*$cls")
  echo "$cls: stuck in: $(grep "started\." "out/$cls.log" | tail -1 | cut -c1-160)"
  sudo sample "$real" 3 -file "out/$cls.sample.txt" > /dev/null 2>&1
  kill -9 "$real" $pid 2>/dev/null
else
  echo "$cls: finished; $(grep -E "Executed" "out/$cls.log" | tail -1)"
fi
wait $pid 2>/dev/null
