#!/usr/bin/env bash
# ==============================================================================
# 第三课实验：Deployment → ReplicaSet → Pod 三层结构
#
# 用法：
#   bash scripts/lesson03-demo.sh          # 跑全部实验
#   bash scripts/lesson03-demo.sh 1        # 只跑第 1 个实验
#
# 所有实验都是可重复的：脚本开头会先清理。
# ==============================================================================
set -uo pipefail

NS="${NS:-default}"
DEPLOY="${DEPLOY:-web}"
MANIFEST="$(dirname "$0")/../manifests/03-deployment-rs.yaml"

# 颜色，让输出好读一点
B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; C=$'\033[36m'; N=$'\033[0m'

step()  { printf '\n%s━━━ %s ━━━%s\n' "$B$C" "$1" "$N"; }
note()  { printf '%s  → %s%s\n' "$Y" "$1" "$N"; }
ok()    { printf '%s  ✓ %s%s\n' "$G" "$1" "$N"; }
q()     { printf '%s$ %s%s\n' "$B" "$1" "$N"; }

cleanup() {
  kubectl -n "$NS" delete deploy "$DEPLOY" --ignore-not-found --wait=true >/dev/null 2>&1
  kubectl -n "$NS" delete rs -l "app=$DEPLOY" --ignore-not-found --wait=true >/dev/null 2>&1
  kubectl -n "$NS" delete pods -l "app=$DEPLOY" --ignore-not-found --wait=true >/dev/null 2>&1
}

wait_ready() {
  kubectl -n "$NS" rollout status "deploy/$DEPLOY" --timeout=90s >/dev/null 2>&1
}

# ==============================================================================
exp1() {
  step "实验 1：一份 YAML，三层对象"
  cleanup
  q "kubectl apply -f manifests/03-deployment-rs.yaml"
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  q "kubectl get deploy,rs,pods -l app=$DEPLOY"
  kubectl -n "$NS" get deploy,rs,pods -l "app=$DEPLOY"

  note "Deployment 只有 1 个，ReplicaSet 只有 1 个，Pod 有 3 个"
  note "你只写了 1 份 YAML，另外两层是控制器推导出来的"
  ok "三层结构成立"
}

# ==============================================================================
exp2() {
  step "实验 2：属主链 —— 谁是谁的爹"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  printf '\n%sDeployment 的 ownerReferences（应为空，它是根）%s\n' "$B" "$N"
  kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.metadata.ownerReferences}{"\n"}'

  printf '\n%sReplicaSet 的 ownerReferences（指向 Deployment）%s\n' "$B" "$N"
  kubectl -n "$NS" get rs -l "app=$DEPLOY" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n  → kind="}{.metadata.ownerReferences[0].kind}{" name="}{.metadata.ownerReferences[0].name}{" controller="}{.metadata.ownerReferences[0].controller}{"\n"}{end}'

  printf '\n%sPod 的 ownerReferences（指向 ReplicaSet，不是 Deployment）%s\n' "$B" "$N"
  kubectl -n "$NS" get pods -l "app=$DEPLOY" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n  → kind="}{.metadata.ownerReferences[0].kind}{" name="}{.metadata.ownerReferences[0].name}{"\n"}{end}'

  note "Pod 的 owner 是 RS，不是 Deployment —— 这是最容易记错的一点"
  note "controller=true 表示这个对象由谁负责调和"
  ok "属主链：Deployment → ReplicaSet → Pod"
}

# ==============================================================================
exp3() {
  step "实验 3：pod-template-hash —— RS 怎么区分新旧"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  printf '\n%sDeployment 的 selector（宽）%s\n' "$B" "$N"
  kubectl -n "$NS" get deploy "$DEPLOY" -o jsonpath='{.spec.selector.matchLabels}{"\n"}'

  printf '\n%sReplicaSet 的 selector（窄，多了 hash）%s\n' "$B" "$N"
  kubectl -n "$NS" get rs -l "app=$DEPLOY" -o jsonpath='{range .items[*]}{.metadata.name}: {.spec.selector.matchLabels}{"\n"}{end}'

  printf '\n%sPod 的 labels%s\n' "$B" "$N"
  kubectl -n "$NS" get pods -l "app=$DEPLOY" -o jsonpath='{range .items[*]}{.metadata.name}: {.metadata.labels}{"\n"}{end}'

  note "hash 是从 Pod 模板算出来的，模板不变 hash 就不变"
  note "Deployment 用宽选择器认领所有 RS；RS 用窄选择器只认自己的 Pod"
  ok "这就是新旧 RS 不会互相抢 Pod 的原因"
}

# ==============================================================================
exp4() {
  step "实验 4：滚动更新 —— 旧 RS 去哪了"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  note "当前 RS："
  kubectl -n "$NS" get rs -l "app=$DEPLOY"

  q "kubectl set env deploy/$DEPLOY REV=v2"
  kubectl -n "$NS" set env "deploy/$DEPLOY" REV=v2 >/dev/null
  wait_ready

  note "更新后的 RS："
  kubectl -n "$NS" get rs -l "app=$DEPLOY"

  note "旧 RS 没有消失，只是被缩容到 0（DESIRED=0）"
  note "它的 Pod 模板还完整保存在 etcd 里 —— 这是回滚的物理基础"
  ok "滚动更新 = 新建 RS + 旧 RS 缩到 0（保留）"
}

# ==============================================================================
exp5() {
  step "实验 5：回滚 —— 为什么能瞬间切回去"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  kubectl -n "$NS" set env "deploy/$DEPLOY" REV=v2 >/dev/null
  wait_ready
  kubectl -n "$NS" set env "deploy/$DEPLOY" REV=v3 >/dev/null
  wait_ready

  q "kubectl rollout history deploy/$DEPLOY"
  kubectl -n "$NS" rollout history "deploy/$DEPLOY"

  FIRST_OLD=$(kubectl -n "$NS" get rs -l "app=$DEPLOY" \
    --sort-by=.metadata.creationTimestamp \
    -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.replicas}{"\n"}{end}' | awk '$2=="0"{print $1; exit}')
  note "最早的那个 RS 是 ${FIRST_OLD}，对应 revision 1"

  note "注意：不带 --to-revision 时只回退一个版本，不是回到最初"
  q "kubectl rollout undo deploy/$DEPLOY --to-revision=1"
  kubectl -n "$NS" rollout undo "deploy/$DEPLOY" --to-revision=1 2>&1 | grep -v '^Warning'
  wait_ready

  note "回滚后的 RS："
  kubectl -n "$NS" get rs -l "app=$DEPLOY"

  printf '\n%s回滚后的 history —— 注意 revision 编号变了：%s\n' "$B" "$N"
  kubectl -n "$NS" rollout history "deploy/$DEPLOY"

  note "回滚不是重新部署，是把旧 RS 从 0 扩回 3、把新 RS 缩到 0"
  note "所以它几乎是瞬间完成的，而且不需要重新拉镜像"
  note "回滚本身会生成一个新 revision，旧编号不复用（1 变成 4）"
  note "另外注意上面那条 Warning：apply 和 undo 混用会让 last-applied-configuration 失真"
  ok "旧 RS 就是你的版本库"
}

# ==============================================================================
exp6() {
  step "实验 6：revisionHistoryLimit —— 能回滚多远"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  note "连续改 5 次模板，制造 6 个 RS"
  for i in 2 3 4 5 6; do
    kubectl -n "$NS" set env "deploy/$DEPLOY" REV="v$i" >/dev/null 2>&1
    sleep 2
  done
  wait_ready

  COUNT_BEFORE=$(kubectl -n "$NS" get rs -l "app=$DEPLOY" --no-headers | wc -l | tr -d ' ')
  note "当前 RS 总数：${COUNT_BEFORE}（1 活跃 + $((COUNT_BEFORE - 1)) 历史）"

  q "kubectl patch deploy/$DEPLOY -p '{\"spec\":{\"revisionHistoryLimit\":2}}'"
  kubectl -n "$NS" patch "deploy/$DEPLOY" -p '{"spec":{"revisionHistoryLimit":2}}' >/dev/null
  sleep 5

  COUNT_AFTER=$(kubectl -n "$NS" get rs -l "app=$DEPLOY" --no-headers | wc -l | tr -d ' ')
  kubectl -n "$NS" get rs -l "app=$DEPLOY"
  note "设为 2 后：${COUNT_AFTER} 个（1 活跃 + 2 历史），多余的被垃圾回收"
  ok "revisionHistoryLimit 直接决定你能回滚多远"
}

# ==============================================================================
exp7() {
  step "实验 7：级联删除 —— 三种策略的区别"
  cleanup
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  note "策略 A：--cascade=orphan（只删 Deployment，保留 RS 和 Pod）"
  q "kubectl delete deploy/$DEPLOY --cascade=orphan"
  kubectl -n "$NS" delete "deploy/$DEPLOY" --cascade=orphan >/dev/null
  sleep 3

  printf '\n%s删除后剩余：%s\n' "$B" "$N"
  kubectl -n "$NS" get rs,pods -l "app=$DEPLOY" 2>&1

  printf '\n%s这些 RS 的 ownerReferences（已被清空）：%s\n' "$B" "$N"
  kubectl -n "$NS" get rs -l "app=$DEPLOY" -o jsonpath='{range .items[*]}{.metadata.name}: ownerRef={.metadata.ownerReferences}{"\n"}{end}'

  note "关键实验：孤儿 RS 还会自愈吗？删一个 Pod 试试"
  POD=$(kubectl -n "$NS" get pods -l "app=$DEPLOY" --no-headers | awk '$2=="1/1"{print $1; exit}')
  q "kubectl delete pod $POD"
  kubectl -n "$NS" delete pod "$POD" >/dev/null 2>&1
  sleep 5
  printf '\n%s删除后的 Pod 数量：%s\n' "$B" "$N"
  kubectl -n "$NS" get pods -l "app=$DEPLOY" --no-headers | wc -l | tr -d ' '
  note "孤儿 RS 依然自愈！ownerReferences 管的是连带删除，不是副本数"
  ok "属主关系 = 垃圾回收的引用，不是控制逻辑"

  printf '\n'
  note "策略 B：默认（background，删 RS 连带删 Pod）"
  q "kubectl delete rs -l app=$DEPLOY"
  kubectl -n "$NS" delete rs -l "app=$DEPLOY" >/dev/null
  sleep 3
  kubectl -n "$NS" get pods -l "app=$DEPLOY" 2>&1
  ok "默认级联：Pod 随 RS 一起消失"
}

# ==============================================================================
exp8() {
  step "实验 8（危险）：selector 重叠 —— 两个 Deployment 抢同一批 Pod"
  cleanup
  kubectl -n "$NS" delete deploy web2 --ignore-not-found >/dev/null 2>&1
  kubectl -n "$NS" apply -f "$MANIFEST" >/dev/null
  wait_ready

  note "创建一个 web2，selector 也是 app=web（故意重叠）"
  kubectl -n "$NS" apply -f - >/dev/null <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web2
spec:
  replicas: 2
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
        - name: nginx
          image: nginx:alpine
EOF
  sleep 8

  printf '\n%s两个 Deployment 的状态：%s\n' "$B" "$N"
  kubectl -n "$NS" get deploy web web2 2>&1

  TOTAL=$(kubectl -n "$NS" get pods -l "app=$DEPLOY" --no-headers | wc -l | tr -d ' ')
  printf '\n%s实际 Pod 总数：%s%s\n' "$B" "$TOTAL" "$N"
  note "web 要 3 个，web2 要 2 个，但两边都以为自己满足了"
  note "因为对方创建的 Pod 也带 app=web 标签，被算进了自己的账上"

  note "清理 web2，观察 web 是否会短暂缺员"
  kubectl -n "$NS" delete deploy web2 >/dev/null 2>&1
  sleep 6
  kubectl -n "$NS" get deploy web 2>&1
  ok "删除 web2 时带走了一部分共享 Pod，web 随后补齐 —— 这就是重叠的代价"
  note "结论：同一 namespace 内，Deployment 的 selector 必须唯一"
}

# ==============================================================================
ALL="1 2 3 4 5 6 7 8"

main() {
  command -v kubectl >/dev/null || { echo "kubectl 未安装"; exit 1; }
  kubectl cluster-info >/dev/null 2>&1 || { echo "集群未就绪，先跑 scripts/setup-env.sh"; exit 1; }

  local target="${1:-all}"
  local list
  if [ "$target" = "all" ]; then list="$ALL"; else list="$target"; fi

  printf '%s第三课实验开始（namespace=%s）%s\n' "$B" "$NS" "$N"
  for n in $list; do
    "exp$n" || { echo "实验 $n 失败，继续下一个"; }
  done

  cleanup
  kubectl -n "$NS" delete deploy web2 --ignore-not-found >/dev/null 2>&1
  printf '\n%s全部实验完成，资源已清理。%s\n' "$G" "$N"
  printf '复习用：kubectl get deploy,rs,pods -l app=web\n'
}

main "$@"
