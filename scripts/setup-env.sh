#!/usr/bin/env bash
# 环境自检 + 一键启动 Docker Desktop 内置 Kubernetes
#
# 用法: bash scripts/setup-env.sh
set -euo pipefail

say() { printf '\033[1;36m%s\033[0m\n' "$*"; }
ok()  { printf '\033[1;32m✓ %s\033[0m\n' "$*"; }
bad() { printf '\033[1;31m✗ %s\033[0m\n' "$*"; }

say "1) 检查工具"
for bin in kubectl docker; do
  if command -v "$bin" >/dev/null 2>&1; then
    ok "$bin $(command -v "$bin")"
  else
    bad "缺少 $bin"
    exit 1
  fi
done

say "2) 检查 Docker 引擎"
if docker version --format '{{.Server.Version}}' >/dev/null 2>&1; then
  ok "Docker 引擎 $(docker version --format '{{.Server.Version}}')"
else
  say "引擎未运行，启动 Docker Desktop…"
  open -a Docker
  for _ in $(seq 1 30); do
    if docker version --format '{{.Server.Version}}' >/dev/null 2>&1; then break; fi
    sleep 2
  done
  docker version --format '{{.Server.Version}}' >/dev/null 2>&1 \
    && ok "Docker 引擎已就绪" \
    || { bad "Docker 引擎启动失败，请手动打开 Docker Desktop"; exit 1; }
fi

say "3) 检查 Kubernetes"
state=$(docker desktop kubernetes status 2>/dev/null | awk -F: '/^State:/{gsub(/ /,"",$2); print $2}')
if [ "${state:-}" != "running" ]; then
  bad "Kubernetes 当前状态: ${state:-unknown}"
  settings="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
  if [ -f "$settings" ]; then
    say "尝试开启 kubernetesEnabled 并重启 Docker Desktop…"
    cp "$settings" "$settings.bak"
    python3 - "$settings" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["kubernetesEnabled"] = True
json.dump(d, open(p, "w"), indent=2)
PY
    docker desktop restart >/dev/null 2>&1 || true
    say "等待集群启动（最多 5 分钟）…"
    for i in $(seq 1 60); do
      state=$(docker desktop kubernetes status 2>/dev/null | awk -F: '/^State:/{gsub(/ /,"",$2); print $2}')
      [ "$state" = "running" ] && break
      sleep 5
    done
  fi
fi

if [ "$(docker desktop kubernetes status 2>/dev/null | awk -F: '/^State:/{gsub(/ /,"",$2); print $2}')" = "running" ]; then
  ok "Kubernetes 已运行"
else
  bad "Kubernetes 仍未启动。请打开 Docker Desktop → Settings → Kubernetes → Enable Kubernetes"
  exit 1
fi

say "4) 切换 context 并检查节点"
kubectl config use-context docker-desktop >/dev/null 2>&1 || true
kubectl get nodes
kubectl get ns

ok "环境就绪，可以开始第一课"
