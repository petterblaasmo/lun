#!/bin/bash
# Pages, birth size, seconds behind before it is shown, seconds after.
sw_vers -productVersion; uname -m
for p in 1 3 10; do
  for a in "0 0 2.5 2" "1000 700 2.5 2" "1200 800 2.5 2" "500 700 2.5 2" "0 0 0 3" "1000 700 0 3"; do PAGES=$p ./probe $a; done
done
