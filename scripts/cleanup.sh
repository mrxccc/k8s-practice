#!/usr/bin/env bash
# 清理所有练习资源
#
# 用法:
#   bash scripts/cleanup.sh           # 清理全部
#   bash scripts/cleanup.sh 01        # 只清理第一课
#   bash scripts/cleanup.sh 02        # 只清理第二课
set -uo pipefail

say() { printf '\033[1;36m%s\033[0m\n' "$*"; }
LESSON=${1:-}

case "$LESSON" in
  01)
    say "清理第一课资源"
    kubectl delete deploy web --ignore-not-found=true
    ;;
  02)
    say "清理第二课资源"
    kubectl delete pod two-containers crash-demo shared-pid init-demo --ignore-not-found=true --wait=false
    ;;
  03)
    say "清理第三课资源"
    kubectl delete deploy web web2 --ignore-not-found=true
    kubectl delete rs -l app=web --ignore-not-found=true --wait=false
    kubectl delete pod -l app=web --ignore-not-found=true --wait=false
    ;;
  *)
    say "清理全部练习资源"
    kubectl delete deploy web web2 --ignore-not-found=true
    kubectl delete rs -l app=web --ignore-not-found=true --wait=false
    kubectl delete pod two-containers crash-demo shared-pid init-demo --ignore-not-found=true --wait=false
    kubectl delete pod -l app=web --ignore-not-found=true --wait=false
    ;;
esac

say "剩余 Pod"
kubectl get pods

say "清理完成（集群本身保留，随时可再跑练习）"
