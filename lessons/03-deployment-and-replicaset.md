# 第三课：Deployment 与 ReplicaSet —— 那个"多出来"的中间层

> 第二课我们把 Pod 拆到了进程和命名空间层面。这一课往上看一层：
> 你写的 `kubectl create deployment` 之后，集群里为什么多了个你没写过的 ReplicaSet？
> 删掉 Deployment 时，Pod 凭什么跟着消失？

---

## 一、先看一个让人困惑的现象

第一课你敲过这个：

```bash
kubectl create deployment web --image=nginx:alpine --replicas=3
```

然后 `kubectl get pods` 看到三个名字：

```
web-5d6b5c7df9-4nxmw
web-5d6b5c7df9-5zqkw
web-5d6b5c7df9-pmp77
```

中间那串 `5d6b5c7df9` 你当时可能没在意。现在查一下：

```bash
kubectl get rs
```

```
NAME               DESIRED   CURRENT   READY
web-5d6b5c7df9     3         3         3
```

**你从来没创建过这个 ReplicaSet。** 它自己出现的，名字还正好是 Pod 名字的中间部分。

这一课要回答三个问题：

1. 这个 RS 是谁造的？为什么需要它？
2. Pod 名字里那串 hash 是什么？
3. 删 Deployment 为什么能连带删掉 Pod？

---

## 二、三层结构：各管一段

先给结论，再拆解。

```
Deployment（管"版本"）
    │  我要 nginx:alpine，3 个副本，滚动更新
    ▼
ReplicaSet（管"数量"）
    │  我要 3 个带 pod-template-hash=5d6b5c7df9 的 Pod
    ▼
Pod（管"运行"）
       我要跑一个 nginx 容器
```

**每层只做一件事，而且只跟直接下层打交道。**

- **Deployment** 不知道 Pod 存在。它只管 ReplicaSet：要几个 RS、哪个 RS 该活跃。
- **ReplicaSet** 不知道 Deployment 存在。它只管 Pod 数量：现在是几个，应该是几个。
- **Pod** 不知道上面两层存在。它只关心容器能不能跑起来。

这个"只管下一层"的设计是整个 K8s 的骨架。好处是每层都能独立替换：你不用 Deployment，手写一个 RS，Pod 照样跑；你不用 RS，手写 Pod，也能跑。

### 为什么不直接用 ReplicaSet？

这是初学者最常问的。因为 **ReplicaSet 不会更新**。

RS 只有"凑数"能力：它发现 Pod 少了就补，多了就删。但它**没有"换版本"的概念**。你把 RS 的模板从 `nginx:alpine` 改成 `nginx:1.27`，RS 会说"模板我记下了"，但已经存在的 3 个 Pod **一个都不会动**——因为在它眼里，数量还是 3，任务已完成。

这是 RS 的设计边界：**它保证数量，不保证内容。**

Deployment 补上的正是这一块：它管着**多个** RS，通过"新建一个 RS、把旧的缩到 0"来实现版本切换。所以：

> **ReplicaSet = 数量控制器。Deployment = 版本控制器（通过管理多个 RS 实现）。**

---

## 三、属主关系：ownerReferences

现在回答"删 Deployment 为什么 Pod 会消失"。

每个 K8s 对象里有个字段叫 `metadata.ownerReferences`，记录"我是谁造的"。查一下：

```bash
kubectl get rs web-5d6b5c7df9 -o jsonpath='{.metadata.ownerReferences}'
```

```json
[{
  "apiVersion": "apps/v1",
  "blockOwnerDeletion": true,
  "controller": true,
  "kind": "Deployment",
  "name": "web",
  "uid": "c81bc560-059e-4d8b-a1e1-c616ddd29e75"
}]
```

再查 Pod：

```bash
kubectl get pods -l app=web -o jsonpath='{range .items[*]}{.metadata.name}{" → "}{.metadata.ownerReferences[0].kind}{"\n"}{end}'
```

```
web-5d6b5c7df9-4nxmw → ReplicaSet
web-5d6b5c7df9-5zqkw → ReplicaSet
web-5d6b5c7df9-pmp77 → ReplicaSet
```

**注意这里：Pod 的 owner 是 ReplicaSet，不是 Deployment。**

所以链条是这样的：

```
Deployment  web                          ownerReferences: 空（它是根）
    └── ReplicaSet  web-5d6b5c7df9       ownerReferences: → Deployment/web
          └── Pod  web-5d6b5c7df9-4nxmw  ownerReferences: → ReplicaSet/web-5d6b5c7df9
```

删 Deployment 时，垃圾回收器（garbage collector）沿这条链往下走：先删 RS，再删 RS 的 Pod。这就是级联删除。

### 三个容易搞错的细节

**细节 1：`controller: true` 是什么意思**

一个对象可以有多个 ownerReference，但只能有**一个**标 `controller: true`。它表示"这个对象由谁负责调和"——谁有权修改它的 spec。其他的 owner 只参与垃圾回收，不参与控制。

**细节 2：`blockOwnerDeletion: true` 是什么意思**

它配合 `foreground` 级联策略使用：删除父对象时，父对象会卡在 `deletionTimestamp` 状态，直到所有子对象真正消失。防止"父对象没了但子对象还在跑"的中间态。

**细节 3：属主关系管的是"删除"，不是"数量"**

这点非常关键，我用实验验证过（实验 7）：

```bash
kubectl delete deploy web --cascade=orphan
```

`orphan` 意思是"只删 Deployment，别动下面的"。执行后：

```
replicaset.apps/web-5d6b5c7df9   3   3   3    ← RS 还在
pod/web-5d6b5c7df9-...           1/1 Running  ← Pod 还在
```

而 RS 的 `ownerReferences` 被**清空**了——它变成了"孤儿"。

那么问题来了：**这个没爹的 RS 还会自愈吗？**

我删了它一个 Pod，5 秒后：

```
pod/web-5d6b5c7df9-trtgq   1/1   Running   0   7s    ← 补回来了
```

**依然自愈。** 因为 RS 的调和循环只看 `spec.replicas`，跟有没有爹完全无关。

> **一句话记住：`ownerReferences` 是垃圾回收的引用链，不是控制逻辑的连接线。**
> 控制逻辑靠的是"控制器 watch 某类对象"，跟属主关系是两套独立机制。

---

## 四、pod-template-hash：RS 怎么区分新旧

现在解释 Pod 名字里那串 hash。

查一下 Deployment 和 RS 的 selector 有什么不同：

```bash
kubectl get deploy web -o jsonpath='{.spec.selector.matchLabels}'
# {"app":"web"}

kubectl get rs -l app=web -o jsonpath='{range .items[*]}{.metadata.name}: {.spec.selector.matchLabels}{"\n"}{end}'
# web-5d6b5c7df9: {"app":"web","pod-template-hash":"5d6b5c7df9"}
```

**Deployment 的选择器宽（只有 `app=web`），RS 的选择器窄（多了 hash）。**

这个设计解决了什么问题？

假设两个 RS 的选择器都是 `app=web`。那么：
- 旧 RS 看到 3 个 Pod，认为够了
- 新 RS 也看到这 3 个 Pod，也认为够了
- 结果：新 RS 不创建任何 Pod，滚动更新卡死

加上 hash 之后：
- 旧 RS 只看 `app=web,hash=5d6b5c7df9` 的 Pod，看到 3 个，够了
- 新 RS 只看 `app=web,hash=7b8c57c6d6` 的 Pod，看到 0 个，需要创建 3 个

**两个 RS 各自数各自的，互不干扰。**

### hash 是怎么算出来的

`pod-template-hash` 是对 Pod 模板做哈希得到的。这意味着：

| 你改了什么 | hash 变吗 | 产生新 RS 吗 |
|---|---|---|
| `spec.replicas` 3→5 | 不变 | 否，只是扩容 |
| `spec.template.spec.containers[0].image` | 变 | 是，滚动更新 |
| `spec.template.metadata.labels` 加一个标签 | 变 | 是，滚动更新 |
| `spec.template.spec.containers[0].env` 加一个变量 | 变 | 是，滚动更新 |
| `spec.strategy` | 不变 | 否 |
| `spec.revisionHistoryLimit` | 不变 | 否 |

**这是区分"扩容"和"发布"的分界线：动 `template` 就是发布，动别的就是配置调整。**

一个实际影响：第一课我给你加 `imagePullPolicy` 注释时，取消注释后触发了滚动更新——因为它在 `template` 里面，hash 变了。当时你可能觉得"我只是加了个字段"，但在 K8s 眼里那就是一次发布。

---

## 五、滚动更新的真相：旧 RS 没被删

跑一次更新，然后看 RS 列表：

```bash
kubectl set env deploy web REV=v2
kubectl get rs -l app=web
```

```
NAME               DESIRED   CURRENT   READY   AGE
web-6c6fd4db5d     3         3         3       2s     ← 新的，活跃
web-7f59965487     0         0         0       18s    ← 旧的，缩到 0 但还在
```

**旧 RS 的 `DESIRED=0`，但它没有被删除。**

这是理解回滚的关键：旧 RS 的 Pod 模板**完整保存在 etcd 里**。回滚不需要重新构建任何东西，只需要：

1. 把旧 RS 的 `replicas` 从 0 改回 3
2. 把新 RS 的 `replicas` 从 3 改成 0

两个数字一改，各自的调和循环就开始干活。**没有重新拉镜像，没有重新计算模板，所以回滚几乎是瞬间的。**

### 回滚的两个坑

**坑 1：不带 `--to-revision` 只回退一个版本**

```bash
kubectl rollout undo deploy/web          # 回退到上一个版本
kubectl rollout undo deploy/web --to-revision=1   # 回到 revision 1
```

如果你改坏了三次，只敲 `undo` 一次，只是回到"倒数第二坏"的版本。我第一版脚本就写错了这个语义，实测才发现。

**坑 2：回滚会生成新 revision，旧编号不复用**

回滚到 revision 1 之后：

```bash
kubectl rollout history deploy/web
```

```
REVISION  CHANGE-CAUSE
2         <none>
3         <none>
4         <none>       ← revision 1 的内容，现在叫 4
```

**revision 1 消失了，它变成了 4。** 所以：

- 你不能"回滚到 revision 1 然后再回滚到 revision 1"
- 连续回滚时编号会一直涨
- 脚本里如果硬编码 revision 号，会失效

### 坑 3：`apply` 和 `undo` 混用

回滚时你会看到这条警告：

```
Warning: resource deployments/web was previously managed with 'kubectl apply'.
Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration
annotation, which may cause unexpected behavior on future 'kubectl apply' operations.
```

原因：`apply` 靠 `last-applied-configuration` 这个注解算三方 diff。`undo` 直接改 spec，不改注解。于是注解里还是旧内容，下次 `apply` 会按错误的基准算 diff。

**实践建议：要么全程用 `apply` + 改文件，要么全程用 `set`/`patch` + `undo`，别混。**

---

## 六、revisionHistoryLimit：你能回滚多远

每个旧 RS 都占一点 etcd 空间。为了不让历史无限增长，Deployment 有个字段控制保留数量：

```yaml
spec:
  revisionHistoryLimit: 10   # 默认值
```

我做了实测（实验 6）：连续改 5 次模板，得到 6 个 RS（1 活跃 + 5 历史）。然后把限制改成 2：

```bash
kubectl patch deploy web -p '{"spec":{"revisionHistoryLimit":2}}'
```

几秒后：

```
web-5964978f95   0   0   0
web-75bfc57456   0   0   0
web-fc4c8b5f4    3   3   3    ← 只剩 1 活跃 + 2 历史
```

**4 个旧 RS 被垃圾回收器删掉了。**

所以这个字段直接决定"你能回滚多远"：

- `10`（默认）：能回滚 10 个版本
- `2`：只能回滚 2 个版本，再往前就没了
- `0`：完全不能回滚（旧 RS 立刻被删）

代价很小（每个 RS 就几 KB），除非你在做高频发布，否则不用动它。

---

## 七、级联删除的三种策略

`kubectl delete` 有个 `--cascade` 参数，三种值：

### `background`（默认）

```bash
kubectl delete deploy web
```

立即返回，垃圾回收在后台异步进行。你会看到 Pod 状态变成 `Terminating` 然后消失。

**适合：日常删除，不关心何时删完。**

### `foreground`

```bash
kubectl delete deploy web --cascade=foreground
```

命令会**阻塞**，直到所有子对象真正消失才返回。父对象在这期间处于 `deletionTimestamp` 已设置但对象还在的状态。

**适合：脚本里需要"删干净了再继续"的场景。**

### `orphan`

```bash
kubectl delete deploy web --cascade=orphan
```

只删父对象，子对象保留，但清空它们的 `ownerReferences`。

**适合：想"接管"现有工作负载。** 比如你想把手工创建的 RS 纳入新的 Deployment 管理，或者临时摘掉 Deployment 但保持服务运行。

实测结果（实验 7）：

| 操作 | RS | Pod | 孤儿 RS 还自愈吗 |
|---|---|---|---|
| `--cascade=orphan` 删 Deployment | 保留 | 保留 | **会** |
| 默认删 Deployment | 删除 | 删除 | — |
| 默认删 ReplicaSet | 删除 | 删除 | — |

---

## 八、一个危险陷阱：selector 重叠

这是生产环境真实会踩的坑。

假设你有两个 Deployment：

```yaml
# web
spec:
  replicas: 3
  selector:
    matchLabels:
      app: web
```

```yaml
# web2（错误示范）
spec:
  replicas: 2
  selector:
    matchLabels:
      app: web      # ← 和 web 一样
```

两个都 apply 之后：

```
NAME   READY   UP-TO-DATE   AVAILABLE
web    3/3     3            3
web2   2/2     2            2
```

看起来都正常。但实际 Pod 总数是 **5**，而按设计应该是 3+2=5——等等，这个数字好像对的？

问题不在数量，在**归属混乱**。`web2` 创建的 Pod 也带 `app=web` 标签，所以 `web` 的 RS 会把这些 Pod 算进自己的账上。结果是：

- `web` 认为"我有 5 个 Pod，超过 3 个了，该删 2 个"
- `web2` 认为"我有 5 个 Pod，超过 2 个了，该删 3 个"
- 两个 RS 互相删对方的 Pod，陷入拉锯

我实测时数量碰巧稳定，但**删除 web2 时问题暴露了**：它带走了一部分共享 Pod，`web` 短暂缺员后才补齐。

> **规则：同一 namespace 内，每个 Deployment 的 selector 必须唯一。**

K8s 不会阻止你创建重叠的 selector，因为它无法判断"重叠"是不是有意的（比如蓝绿部署可能故意共享标签）。这个责任在你。

---

## 九、实测数据汇总

这一课的所有结论都在你的集群上跑过：

| 实验 | 命令 | 观察到的结果 |
|---|---|---|
| 三层结构 | `apply` 一份 Deployment | 1 Deploy + 1 RS + 3 Pod |
| 属主链 | 查 `ownerReferences` | Deploy 空 / RS→Deploy / Pod→RS |
| hash 隔离 | 对比 selector | Deploy 宽，RS 窄（多 hash） |
| 滚动更新 | `set env` 改模板 | 新 RS 起 3，旧 RS 缩到 0 但保留 |
| 回滚 | `undo --to-revision=1` | 旧 RS 扩回 3，新 RS 缩到 0，revision 1→4 |
| 历史限制 | `revisionHistoryLimit: 2` | 6 个 RS 自动清理到 3 个 |
| 孤儿删除 | `--cascade=orphan` | RS/Pod 保留，ownerRef 清空，**仍自愈** |
| 级联删除 | 默认删 RS | Pod 一起消失 |
| selector 重叠 | 两个 Deploy 同 selector | 5 个 Pod，删除时互相牵连 |

---

## 十、课后练习

**练习 1（理解属主与标签的双重身份）**

先创建一个 Deployment，然后手工创建一个"裸 Pod"，标签只设 `app=web`：

```bash
kubectl run rogue --image=nginx:alpine --labels=app=web
kubectl get pods -l app=web
```

结果：**4 个 Pod 共存，RS 不管它。**

因为 RS 的 selector 是 `app=web,pod-template-hash=<hash>`，这个裸 Pod 缺 hash 标签，不在 RS 的"账"里。RS 既不会删它，也不会因为它的存在而少创建 Pod。

再试一次，把 hash 标签也加上：

```bash
HASH=$(kubectl get rs -l app=web -o jsonpath='{.items[0].metadata.name}' | sed 's/.*-//')
kubectl run rogue2 --image=nginx:alpine --labels="app=web,pod-template-hash=$HASH"
kubectl get pods -l app=web
```

结果：**它 1 秒内就被 Terminating 了。**

因为这次它在 RS 的 selector 里，RS 一看"现在有 4 个，应该 3 个"，立刻删掉一个——而它没有 ownerReference，是唯一可以被删的（其他三个都是 RS 自己造的，删了还要重建）。

> **这个对比说明两件事：**
> 1. RS 按**标签**数数，不按血缘数数。
> 2. `ownerReferences` 决定"能不能被连带删除"，标签决定"算不算我的"。

**练习 2（理解 hash）**

只改 `replicas`，观察 RS 数量变不变；再改 `image`，观察 RS 数量。用 `kubectl get rs` 对比。

**练习 3（理解回滚边界）**

把 `revisionHistoryLimit` 设成 1，然后连续改 3 次模板，再尝试 `--to-revision=1`。会报 `unable to find specified revision`。这就是"回滚不是万能的"。

**练习 4（思考题）**

如果两个 Deployment 的 selector 完全一样，`kubectl get pods -l app=web` 返回 5 个 Pod，你怎么判断哪个 Pod 属于哪个 Deployment？

答案在 Pod 的 `ownerReferences` 里——顺着 RS 往上找。这也是为什么排障时要看 owner 链，不能只看标签。

---

## 十一、下一课预告

现在你知道 Deployment 管版本、RS 管数量、Pod 管运行。但还有个问题没解决：

**Pod 的 IP 会变，Service 怎么找到它们？**

下一课讲 **Service**：为什么需要它、`ClusterIP` / `NodePort` / `LoadBalancer` 的区别、Endpoints 是怎么自动维护的，以及那个经典的"Service 不通"排障路径。

---

## 附：常用命令速查

```bash
# 看三层结构
kubectl get deploy,rs,pods -l app=web

# 看属主链
kubectl get pod <pod> -o jsonpath='{.metadata.ownerReferences}'

# 看 RS 的新旧关系
kubectl get rs -l app=web --sort-by=.metadata.creationTimestamp

# 看历史版本
kubectl rollout history deploy/web

# 回滚
kubectl rollout undo deploy/web                    # 上一个版本
kubectl rollout undo deploy/web --to-revision=2    # 指定版本

# 看滚动更新进度
kubectl rollout status deploy/web

# 暂停/恢复滚动更新（金丝雀发布常用）
kubectl rollout pause deploy/web
kubectl rollout resume deploy/web

# 孤儿删除（保留工作负载，摘掉控制器）
kubectl delete deploy web --cascade=orphan
```
