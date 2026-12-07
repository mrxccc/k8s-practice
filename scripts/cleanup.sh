#!/usr/bin/env bash
# 清理所有练习资源
#
# 用法: bash scripts/cleanup.sh
set -uo pipefail

say() { printf '\033[1;36m%s\033[0m\n' "$*"; }

say "删除 manifests 中定义的资源"
kubectl delete -f "$(dirname "$0")/../manifests" --ignore-not-found=true

say "兜底删除 lesson 标签资源"
kubectl delete deploy,pod -l lesson=01 --ignore-not-found=true
kubectl delete deploy web --ignore-not-found=true

say "剩余 Pod"
kubectl get pods

say "清理完成（集群本身保留，随时可再跑练习）"
