#!/usr/bin/env bash
# Loop benchmark for compiler_ko (M5).
# Chay chuong trinh .ko vong nong co dinh va in thoi gian thuc thi
# (chi dung lam can cu, khong dat ngưỡng hieu nang cho phat hanh 0.1.0).
set -euo pipefail

KO="${KO:-zig-out/bin/ko}"
SRC="benchmarks/hotloop.ko"

echo "=== compiler_ko loop benchmark (M5) ==="
echo "binary : $KO"
echo "source : $SRC"
echo

START=$(date +%s%N 2>/dev/null || echo 0)
"$KO" run "$SRC"
RC=$?
END=$(date +%s%N 2>/dev/null || echo 0)

echo
echo "exit code : $RC"
if [ "$START" != "0" ] && [ "$END" != "0" ]; then
    MS=$(( (END - START) / 1000000 ))
    echo "elapsed   : ${MS} ms"
else
    echo "elapsed   : (date +%s%N not available; use 'time $KO run $SRC')"
fi
