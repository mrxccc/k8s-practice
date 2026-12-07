# 第一课：K8s 是什么——声明式与调和循环

> 目标：不背概念，先建立一个正确的直觉。学完你能回答三个问题：
> 1. 为什么要有 K8s？
> 2. 「声明式」到底声明的是什么？
> 3. K8s 凭什么能自己把东西修回来？

---

## 一、先想一个没有 K8s 的世界

你有一台服务器，上面跑三个服务：前端、后端、数据库。麻烦事大概是这样：

- 端口要手动分配，冲突了就撞车
- 某个服务内存泄漏把机器吃满，其他服务一起完蛋
- 服务半夜崩了，没人重启它，早上才发现
- 大促流量翻十倍，你只能连夜手工再开两台、改 Nginx 上游
- 发新版本想先起一台新的验证，结果新旧两套端口、日志、配置全搅在一起

这些事的共同点：**你想要的「最终结果」很清楚，但从「现状」到「结果」的每一步都要你亲手做，而且得一直盯着，偏了就再拉回来。**

这类工作叫**过程式**（imperative）：你得描述每一步怎么做。

## 二、K8s 的核心只有一句话

> 你只负责写下「我要什么样」，K8s 负责不断把它变成现实。

你写 `replicas: 3`，意思是「我要 3 个副本一直活着」。你不用告诉它怎么启动、崩了怎么补。

它内部有个永不停止的循环：

```
        期望状态 (spec)  ←—— 你写的 YAML
              │
              ├── 对比 ──┐
              │          │
        现实状态 (status) ┘
              │
              ▼
        有差异？动手修。
```

这个「对比 + 修正」的循环叫**调和循环**（reconcile loop）。它是理解 K8s 的唯一钥匙，后面所有东西（Deployment、Service、Ingress、HPA）都是它的延伸。

**餐厅类比：** 你写 YAML 就是点菜，说清菜名和数量；你不用进厨房盯着，厨师长（控制器）发现菜没出来就会重做。你的工作从「炒菜」变成了「写菜单」。

## 三、声明式 vs 命令式

| | 命令式（过程式） | 声明式 |
|---|---|---|
| 你说什么 | 先启动 A，再启动 B，然后改配置 | 我要 A 和 B 各 3 个 |
| 失败怎么处理 | 你自己写重试逻辑 | 它自己发现差异再修 |
| 重复执行 | 会出错（启动了两次） | **幂等**，执行一百次结果一样 |
| 谁在盯着 | 你 | 控制器 |

`kubectl create deployment` 和 `kubectl apply -f xxx.yaml` 都是往集群里**写入期望状态**，真正的启动动作不是你触发的。

## 四、概念地图（先记名字，不求全懂）

| 概念 | 一句话 |
|---|---|
| 集群 / 节点 | 集群是一堆机器的总称，节点是其中一台机器 |
| **Pod** | 最小调度单位。装一到多个容器，共享网络和存储。**不是直接跑容器，是跑 Pod** |
| Deployment | 管 Pod 的：副本数、滚动更新、回滚。你几乎不手写 Pod，都写 Deployment 让它去生 |
| Service | Pod 会重建、IP 会变，Service 给一组 Pod 一个固定入口和名字 |
| Ingress | 集群对外的 HTTP 入口，按域名和路径转发 |
| ConfigMap / Secret | 配置和密码，不进镜像 |
| Namespace | 逻辑隔离，像同栋楼里分房间 |
| etcd | 集群的大脑数据库，存所有对象的状态 |

**记住这句：在 K8s 里，一切皆对象；你用 YAML 描述对象，K8s 不断让现实追上描述。**

## 五、动手实验

环境已就绪：Docker Desktop 内置 K8s，单节点 `desktop-control-plane`，v1.36.1。

### 实验 0：看集群

```bash
kubectl get nodes      # 节点 Ready 表示可接收工作
kubectl get ns         # kube-system 跑 K8s 自身组件，default 是你干活的地方
```

### 实验 1：声明 3 个副本

```bash
kubectl create deployment web --image=nginx:alpine --replicas=3
kubectl get deploy,pods -o wide
```

会看到 Pod 先是 `Pending` / `ContainerCreating`，随后变 `Running`，各自拿到 10.244.0.x 的独立 IP。

**要点：** 你只写了「要 3 个」，启动是控制器干的。

### 实验 2：删一个 Pod，看它自愈

```bash
POD=$(kubectl get pod -l app=web -o jsonpath='{.items[0].metadata.name}')
kubectl delete pod $POD
kubectl get pods
```

删掉的那个 Pod 名字消失，**立刻多出一个全新名字的 Pod**。你没让它创建，是它知道「应该有三个」。

### 实验 3：改数字就能扩缩容

```bash
kubectl scale deployment web --replicas=5 && kubectl get pods
kubectl scale deployment web --replicas=2 && kubectl get pods
```

从 3 → 5 补两个，从 5 → 2 删三个。**你的动作只是改了一个数字。**

### 实验 4：让容器进程自己崩

```bash
POD=$(kubectl get pod -l app=web -o jsonpath='{.items[0].metadata.name}')
kubectl exec $POD -- nginx -s quit
kubectl get pods
```

`RESTARTS` 变成 1，**Pod 名字没变**——容器死了，K8s 在同一个 Pod 里把它重新拉起来。这和实验 2 是**两种不同层级的自愈**。

### 实验 5：区分 spec 和 status

```bash
kubectl get deploy web -o yaml    # 完整对象：spec 是你的愿望，status 是现实
kubectl describe deploy web       # 给人看的摘要，事件也在这里
```

## 六、实验对照表

| 你做的事 | K8s 看到的差异 | 它做了什么 |
|---|---|---|
| 删掉一个 Pod | 只有 2 个，要 3 个 | 新建一个，名字是新生成的 |
| `scale --replicas=5` | 只有 3 个，要 5 个 | 补 2 个 |
| `scale --replicas=2` | 有 5 个，要 2 个 | 删 3 个 |
| 容器内进程退出 | 这个容器没有活进程 | 在同一 Pod 内重启容器，`RESTARTS` +1 |

**三种自愈，三个层级：** 容器级（重启容器）、Pod 级（重建 Pod）、节点级（把 Pod 挪到别的节点）。本节演示了前两层。

## 七、要纠正的一个直觉

- ❌ K8s 帮我管理容器
- ✅ K8s 帮我维持**我声明过的状态**

你写 0 副本，它就真的给你 0 个。

## 八、命令式 vs 声明式：一个真实报错

新手第一次一定会撞上这个：

```bash
kubectl create deployment web --image=nginx:alpine --replicas=3
# error: failed to create deployment: deployments.apps "web" already exists
```

**这不是 bug，是语义差异。**

- `create` 是命令式：语义为「从无到有创建一个」，所以它要求目标不存在。它只实现了「创建」这条路径，没有「已存在则更新」。
- `apply` 是声明式：语义为「让集群变成这个文件的样子」，不管现在什么样。存在就更新差异，不存在就创建。

**幂等**（idempotent）是声明式的核心性质：`apply` 执行一百次，结果和第一次一样；`create` 执行两次，第二次报错。

```bash
kubectl apply -f manifests/01-web-deployment.yaml   # 幂等
kubectl diff  -f manifests/01-web-deployment.yaml   # 先看会改什么，再决定
```

日常工作的正确姿势：**清单文件是唯一事实来源，永远 `apply`，不 `create`。**

## 九、清单字段速查（都实测验证过）

下面这些规则不是抄文档，是在 v1.36.1 集群上用 `--dry-run=server` 逐条试出来的。

| 规则 | 实测结果 |
|---|---|
| `selector` 创建后能否修改 | ❌ `spec.selector: Invalid value: field is immutable` |
| `selector` 与 `template.labels` 不匹配 | ❌ `selector does not match template labels` |
| `maxSurge: 0` + `maxUnavailable: 0` | ❌ `may not be 0 when maxSurge is 0` |
| Deployment 用 `restartPolicy: OnFailure` | ❌ `supported values: "Always"` |
| 只写 `limits`，不写 `requests` | ✅ `requests` 被自动设为 `limits` 的值 |
| `image` 用 `:latest` | ✅ `imagePullPolicy` 被强制为 `Always` |
| `requests == limits` | ✅ QoS = `Guaranteed` |
| 只写 `requests` | ✅ QoS = `Burstable` |
| 删除 Deployment | ✅ 其 Pod 级联删除（属主关系） |

三条最容易踩的坑：

1. **`selector` 不可变**。改了就得删了重建，否则线上永远卡在报错。
2. **只写 `limits` 不写 `requests`** 看似省事，实际把 requests 顶到了 limits，会让调度器以为这个 Pod 很吃资源，可能调度不上去。
3. **CPU 超限是限速，内存超限是杀进程**。CPU 是「可压缩资源」，内存不是——这个区别后面讲资源管理时会反复出现。

## 十、课后练习

1. 把副本缩到 0，再缩回 1，观察 Pod 的 `AGE` 和名字变化规律。
2. `kubectl get pods -o wide` 里 `NOMINATED NODE` 和 `READINESS GATES` 都是 `<none>`，猜猜它们是干什么的（提示：调度和就绪判断，后续课会讲）。
3. 删掉整个 Deployment：`kubectl delete deployment web`，看 Pod 是否一起消失，想想为什么。
4. 故意写一个 `selector` 和 `template.labels` 不一致的清单，看看报错长什么样——亲手撞一次比看十遍文档记得牢。

## 十一、下一课

**Pod 到底是什么**：为什么不是直接跑容器？Pod 里那个 `pause` 容器干什么用？为什么一个 Pod 里的容器能用 localhost 互相访问？
