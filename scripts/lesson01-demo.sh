#!/usr/bin/env bash
# 第一课：声明式与调和循环——全部实验自动演示
#
# 用法: bash scripts/lesson01-demo.sh
set -uo pipefail

say() { printf '\n\033[1;36m=== %s ===\033[0m\n' "$*"; }
note() { printf '\033[1;33m  %s\033[0m\n' "$*"; }

kubectl config use-context docker-desktop >/dev/null 2>&1

say "实验 0：集群是什么样"
kubectl get nodes
kubectl get ns

say "实验 1：声明 3 个副本"
kubectl apply -f "$(dirname "$0")/../manifests/01-web-deployment.yaml"
kubectl get deploy,pods -l app=web -o wide

say "等待全部就绪"
kubectl wait --for=condition=Ready pod -l app=web --timeout=180s

say "实验 2：删一个 Pod，看它自愈"
POD=$(kubectl get pod -l app=web -o jsonpath='{.items[0].metadata.name}')
note "删除 $POD"
kubectl delete pod "$POD"
sleep 3
kubectl get pods -l app=web
note "名字变了、年龄归零、数量仍是 3 —— 是控制器补的"

say "实验 3：改数字就能扩缩容"
kubectl scale deployment web --replicas=5
sleep 6
kubectl get pods -l app=web
kubectl scale deployment web --replicas=2
sleep 6
kubectl get pods -l app=web

say "实验 4：让容器进程退出，看容器级重启"
kubectl scale deployment web --replicas=2 >/dev/null
sleep 3
POD=$(kubectl get pod -l app=web -o jsonpath='{.items[0].metadata.name}')
note "在 $POD 里退出 nginx"
kubectl exec "$POD" -- nginx -s quit || true
sleep 6
kubectl get pods -l app=web
note "Pod 名字没变，RESTARTS +1 —— 这是容器级自愈"

say "实验 5：spec 与 status"
kubectl get deploy web -o yaml | sed -n '1,40p'
kubectl describe deploy web | tail -20

say "完成"
cat <<'EOF'
  三种自愈，三个层级：
    容器级：容器退出  -> 同 Pod 内重启       (RESTARTS +1)
    Pod 级：Pod 消失  -> 新建 Pod            (名字/年龄变化)
    节点级：节点失联  -> Pod 迁到其他节点    (需要多节点集群)

  清理: bash scripts/cleanup.sh
EOF
