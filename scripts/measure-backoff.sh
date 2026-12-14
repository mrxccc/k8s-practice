#!/usr/bin/env bash
# 观测容器崩溃重启的退避间隔
#
# 原理：每 2 秒采样一次 restarts 计数，记录它跳变的时刻。
# 相邻两次跳变的间隔 = 上次容器存活时间 + 本次退避等待时间。
# manifests/02-pod-crash-behavior.yaml 里 crasher 固定活 20 秒，
# 所以 退避 ≈ 间隔 - 20。
#
# 用法: bash scripts/measure-backoff.sh [观测秒数，默认 240]
set -uo pipefail

DURATION=${1:-240}
POD=${POD:-crash-demo}

if ! kubectl get pod "$POD" >/dev/null 2>&1; then
  echo "Pod $POD 不存在。先部署："
  echo "  kubectl apply -f manifests/02-pod-crash-behavior.yaml"
  exit 1
fi

echo "观测 $POD 的重启时间线，共 $DURATION 秒"
echo "时间      | restarts | 与上次间隔"
echo "----------+----------+-----------"

last_rc=""
last_ts=0
start=$(date +%s)

while [ $(( $(date +%s) - start )) -lt "$DURATION" ]; do
  rc=$(kubectl get pod "$POD" -o jsonpath='{.status.containerStatuses[?(@.name=="crasher")].restartCount}' 2>/dev/null)
  if [ -n "$rc" ] && [ "$rc" != "$last_rc" ]; then
    now=$(date +%s)
    if [ -n "$last_rc" ]; then
      gap=$(( now - last_ts ))
      printf "%-9s | %-8s | %ss\n" "$(date +%H:%M:%S)" "$rc" "$gap"
    else
      printf "%-9s | %-8s | -\n" "$(date +%H:%M:%S)" "$rc"
    fi
    last_rc=$rc
    last_ts=$now
  fi
  sleep 2
done

echo ""
echo "提示：crasher 每次存活 20 秒，所以 退避 ≈ 间隔 - 20。"
echo "规律是每次翻倍（10s→20s→40s→80s→160s），封顶 300 秒。"
