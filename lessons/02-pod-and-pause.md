# 第二课：Pod 到底是什么

> 目标：搞清楚为什么 K8s 的最小单位是 Pod，而不是容器。
> 学完你能回答：
> 1. Pod 里为什么要塞一个什么都不干的 `pause` 容器？
> 2. 同一个 Pod 里的容器为什么能用 `localhost` 互访？
> 3. 为什么它们又能看到各自独立的进程？
> 4. 一个容器崩了，会拖垮整个 Pod 吗？

---

## 一、先破除一个误解

新手最容易以为：

> Pod = 容器的包装盒，一个 Pod 装一个容器

这只对了一半。**Pod 是「一组共享网络和存储的容器」**，一个 Pod 可以装多个容器。但更重要的问题是：**K8s 为什么不直接调度容器，非要中间加一层 Pod？**

答案是：**有些东西必须住在一起，才能共享。**

## 二、为什么不能直接调度容器

假设 K8s 直接管容器，你想让「日志收集器」读「应用」的日志文件。两个容器在**两台不同机器**上怎么办？

- 网络不通（IP 不同、端口隔离）
- 文件不通（各自的文件系统）
- 要通信就得走网络，慢且复杂

于是只能想别的办法：给每个服务配一个日志收集器、把日志写到共享存储……全都变复杂了。

K8s 的答案是：**把必须协作的容器打包成一个逻辑单元，让它们共享网络和存储，然后整体调度。**

这个单元就是 Pod。所以：

> **Pod 不是「容器的包装盒」，而是「共享环境的最小单元」。**

调度器调度的单位是 Pod，不是容器。这个区别很关键——同一 Pod 里的容器**一定**在同一台机器上，**一定**共享网络。

## 三、Pod 里的容器共享什么

| 共享的 | 效果 |
|---|---|
| **网络命名空间** | 同一个 IP、同一个端口空间 → 可用 `localhost` 互访 |
| **IPC 命名空间** | 可用共享内存通信 |
| **Volume** | 可交换文件 |
| **生命周期** | 一起被创建、一起被删除 |

| 不共享的 | 效果 |
|---|---|
| **文件系统** | 各自独立的根文件系统（镜像不同） |
| **进程命名空间** | 各自看不到对方的进程（除非开 `shareProcessNamespace`） |

**记住这条：同 Pod 内，网络共享，进程隔离。**

## 四、那个神秘的 pause 容器

每个 Pod 里都藏着一个你看不见的容器，镜像叫 `registry.k8s.io/pause`，只有 268KB。它做的事简单到荒谬：**启动后什么都不干，就一直 sleep。**

你 `kubectl get pods` 看不到它，`kubectl logs` 也看不了。但它是一切的基础。

### 它到底解决什么问题

Pod 要求「所有容器共享同一个网络」。但 Linux 的网络命名空间需要一个**进程**来持有。容器结束，进程结束，网络命名空间就没了。

如果让业务容器持有网络：

- nginx 崩了 → 网络命名空间消失 → 同 Pod 的其他容器网络全断
- 业务容器重启 → 新容器是新的网络命名空间 → IP 变了

所以需要一个**永不退出的进程**来持有网络命名空间。这就是 pause：它是 Pod 的「锚」，网络、IPC 命名空间都挂在它身上。只要 pause 活着，Pod 的网络就在，其他容器随便重启，IP 不变。

### 实证：PID 1 就是 pause

先看一个普通 Pod 里的进程：

```bash
kubectl exec two-containers -c client -- ps aux
# PID 1 是 sh，看不到 nginx
```

再打开 `shareProcessNamespace: true` 看：

```bash
kubectl exec shared-pid -c client -- ps aux
```

实测输出：

```
PID   USER     TIME  COMMAND
    1 65535     0:00 /pause          ← 这就是被藏起来的 pause！
    7 root      0:00 nginx: master process nginx -g daemon off;
   40 101       0:00 nginx: worker process
   ...
```

**Pod 的 1 号进程不是你的应用，是 pause。** 你的 nginx 是 7 号。

### 实证：三个进程共用同一个网络命名空间

在节点上看，一个 2 容器 Pod 实际有三个进程：

```bash
pause  (115367): netns -> net:[4026533119]
web    (115393): netns -> net:[4026533119]   ← 同一个！
client (115491): netns -> net:[4026533119]   ← 同一个！
```

**网络命名空间（netns）全部相同** —— 所以共享 IP、能用 localhost。

但进程命名空间各不相同：

```bash
pause  (115367): pid -> pid:[4026533665]
web    (115393): pid -> pid:[4026533667]   ← 不同
client (115491): pid -> pid:[4026533673]   ← 不同
```

**进程命名空间（pid ns）各自独立** —— 所以看不到对方进程，各自有自己的 PID 1。

挂载命名空间（mnt ns）同样各自独立，所以文件系统互不可见。

这一组数据把「共享什么、不共享什么」讲清楚了。

## 五、动手实验

### 实验 1：两个容器用 localhost 互访

```bash
kubectl apply -f manifests/02-shared-network-pod.yaml
kubectl wait --for=condition=Ready pod/two-containers --timeout=120s
kubectl get pod two-containers -o wide       # READY 显示 2/2，一个 IP
kubectl logs two-containers -c client
```

client 容器里用 `localhost:80` 直接打到了 web 容器的 nginx。

验证两件事：

```bash
# 主机名一样
kubectl exec two-containers -c web -- hostname      # two-containers
kubectl exec two-containers -c client -- hostname   # two-containers

# IP 一样
kubectl exec two-containers -c web -- hostname -i      # 10.244.0.23
kubectl exec two-containers -c client -- hostname -i   # 10.244.0.23
```

但进程互相看不见：

```bash
kubectl exec two-containers -c client -- ps aux   # 只有 sh
kubectl exec two-containers -c web -- ps aux      # 只有 nginx
```

### 实验 2：一个容器崩了，Pod 会怎样

```bash
kubectl apply -f manifests/02-pod-crash-behavior.yaml
kubectl get pod crash-demo -o jsonpath='IP={.status.podIP} UID={.metadata.uid}{"\n"}'
```

`crasher` 容器 20 秒后主动 `exit 1`。等一会儿再看：

```bash
kubectl get pod crash-demo -o wide
kubectl get pod crash-demo -o jsonpath='{range .status.containerStatuses[*]}{.name}: restarts={.restartCount}{"\n"}{end}'
kubectl get pod crash-demo -o jsonpath='IP={.status.podIP} UID={.metadata.uid}{"\n"}'
```

实测结果：

| 项目 | 变化 |
|---|---|
| Pod 名字 | **没变** `crash-demo` |
| Pod IP | **没变** `10.244.0.24` |
| Pod UID | **没变** `fae0f3b3-...` |
| `crasher` restarts | 1 → 3 → 5… 一直涨 |
| `main` restarts | **始终 0** |

**关键结论：**

1. **容器崩了不等于 Pod 崩了。** Pod 一直健在，IP/UID 不变，只是某个容器反复重启。
2. **一个容器崩不会拖垮同 Pod 的其他容器。** `main` 从头到尾 0 次重启——因为进程隔离，crasher 的崩溃影响不到它。
3. **`restartPolicy` 是 Pod 级别的**，但作用于每个容器：`Always` 意味着谁退出就重启谁。
4. `RESTARTS` 会持续增长，**重启间隔按指数退避**。实测（每 2 秒采样一次）：

   ```
   14:55:10  restarts=0    ← 首次启动
   14:55:33  restarts=1    ← 间隔 23 秒
   14:56:06  restarts=2    ← 间隔 33 秒
   14:56:49  restarts=3    ← 间隔 43 秒
   14:58:00  restarts=4    ← 间隔 71 秒
   ```

   **K8s 的规则是**：从 10 秒开始，每次失败翻倍，上限 5 分钟（10s → 20s → 40s → 80s → 160s → 300s）。

   我的观测间隔比理论值略大，因为里面还包含「容器重新创建 + 启动」的耗时，加上 2 秒的采样误差。想自己精确测量，用仓库里的 `scripts/measure-backoff.sh`。

   还有一个容易忽略的细节：**容器如果能稳定运行超过 10 分钟，退避计时器会重置**回 10 秒。所以偶发崩溃不会被越罚越久。

   看到 `CrashLoopBackOff` 就是这个状态：不是崩得太快，而是**重启被故意放慢**了，避免疯狂重启把节点拖垮。

> ⚠️ 这跟第一课实验 4 的结论一致：容器级自愈只重启容器，不动 Pod。**Pod 的 IP 在整个过程中稳定不变**，这正是 pause 容器死守网络命名空间的功劳。

### 实验 3：进程隔离可以被打破

```bash
kubectl apply -f manifests/02-share-process-namespace.yaml
kubectl exec shared-pid -c client -- ps aux
```

这次能看见 nginx 的进程，还能看见 `/pause` 是 PID 1。因为 `shareProcessNamespace: true` 关掉了进程隔离。

### 实验 4：init 容器严格串行

```bash
kubectl apply -f manifests/02-init-container.yaml
kubectl get pod init-demo          # STATUS 显示 Init:0/2
kubectl get pod init-demo -w       # 一直盯着，能看到阶段变化
```

跑完后分别看三个容器的日志：

```bash
kubectl logs init-demo -c wait-deps
kubectl logs init-demo -c prepare-files
kubectl logs init-demo              # 主容器
```

实测时间戳：

```
[init-1] 开始：06:51:23
[init-1] 依赖已就绪：06:51:28
[init-2] 开始准备文件：06:51:29
[init-2] 完成
[main] 我终于启动了：06:51:32
```

**init-1 结束（28 秒）后 init-2 才开始（29 秒），全部完成后 main 才启动（32 秒）。** 严格串行，一个失败后面全等着。

主容器还成功读到了 init 容器写进 `emptyDir` 的文件——这证明 Pod 内共享 Volume 是真实可用的。

## 六、三种容器组合模式

Pod 能装多个容器，于是有了几种经典用法。这些名字面试常问。

### 1. Sidecar（边车）

**主容器干活，边车帮忙。** 最常用。

- 日志收集：应用写日志到文件，边车 `tail -f` 并推送到日志系统
- 网络代理：边车跑 Envoy/Istio，拦截所有流量（Service Mesh 的原理）
- 配置同步：边车监听配置变更，更新共享 Volume 里的文件

```
┌──────────── Pod ────────────┐
│  ┌─────────┐  ┌──────────┐  │
│  │  app    │  │  sidecar │  │
│  │ 业务    │  │ 日志收集  │  │
│  └────┬────┘  └────┬─────┘  │
│       └──emptyDir──┘        │
└─────────────────────────────┘
```

### 2. Init Container（初始化容器）

**主容器启动前，先跑完的容器。** 顺序执行，全部成功才启动主容器。

典型用途：

- 等数据库就绪（`until nc -z db 5432; do sleep 1; done`）
- 下载配置、克隆代码到共享 Volume
- 修改文件权限

特点：跑完就退出，**不占运行资源**。如果 init 失败，Pod 会一直重试，主容器根本不会启动。

```yaml
spec:
  initContainers:
    - name: wait-for-db
      image: busybox
      command: ['sh', '-c', 'until nc -z db 5432; do echo waiting; sleep 2; done']
  containers:
    - name: app
      image: myapp
```

### 3. Ambassador / Adapter

比较少见，了解即可。

- **Ambassador**：代理对外连接（应用连 localhost，边车转发到真实服务）
- **Adapter**：转换输出格式（应用输出自己的指标格式，边车转成 Prometheus 格式）

### 什么时候该用多个容器

**判断标准：它们是否必须共享网络或文件，且生命周期必须绑定？**

- ✅ 日志边车：必须读到主容器的日志文件 → 同 Pod
- ❌ 前端和后端：只是通过 HTTP 通信，各自独立扩缩容 → **不同 Pod**，用 Service 连

**新手最大的错误是把所有服务塞进一个 Pod。** 那样它们就没法独立扩缩容、独立发版、独立重启了。**一个 Pod 通常只跑一个业务容器 + 若干辅助容器。**

## 七、Pod 的生命周期

```
Pending  →  ContainerCreating  →  Running  →  Succeeded / Failed
   ↑                                      ↓
   └────────── 重启（restartPolicy）────────┘
```

| 阶段 | 含义 |
|---|---|
| `Pending` | Pod 已创建，但还没调度到节点，或在拉镜像 |
| `Running` | 至少一个容器在运行 |
| `Succeeded` | 所有容器正常退出（`exit 0`），不会重启 |
| `Failed` | 至少一个容器异常退出 |
| `CrashLoopBackOff` | 反复崩溃重启，kubelet 在退避等待 |
| `ImagePullBackOff` | 拉不到镜像 |

排查顺序：`kubectl describe pod <name>` 看 Events，`kubectl logs <name> --previous` 看上次崩溃的日志。

## 八、几个必须记住的点

1. **Pod 是最小调度单位，不是容器。** 同 Pod 的容器一定在同一节点。
2. **Pod 里有个隐藏的 pause 容器**，持有网络命名空间，让 Pod 的 IP 在容器重启时保持稳定。它是 Pod 的「锚」。
3. **同 Pod 内网络共享、进程隔离。** 所以能用 `localhost`，但不能 `ps` 到对方。
4. **容器崩了 Pod 不死。** IP/UID 不变，只有 `RESTARTS` 增长。
5. **生产环境不要直接写 Pod**，用 Deployment / StatefulSet / DaemonSet 去管理。Pod 本身是「一次性」的，删了就没了，没人帮你重建。
6. **一个 Pod 里塞多个业务服务是反模式。** 该分开就分开，用 Service 连接。

## 九、课后练习

1. 跑通实验 1，然后试着在 client 容器里访问 `http://<Pod IP>:80`（而不是 localhost），结果一样吗？为什么？
2. 跑通实验 2，等到 `crasher` 重启到第 5 次，观察重启间隔是不是在变长。查一下 `kubectl describe pod crash-demo` 里的 Events，看看退避规律。
3. 写一个带 `initContainer` 的 Pod：init 容器 `sleep 5` 后退出，主容器打印当前时间。观察 `kubectl get pod` 时 `STATUS` 先显示 `Init:0/1`（1 个 init 容器未完成）。

   仓库里已经有现成的 `manifests/02-init-container.yaml`，它放了 **2 个** init 容器，所以状态显示 `Init:0/2`。实测输出：

   ```
   NAME        READY   STATUS     RESTARTS   AGE
   init-demo   0/1     Init:0/2   0          0s
   ```

   跑完后：

   ```
   [init-1] 开始：06:51:23
   [init-1] 依赖已就绪：06:51:28
   [init-2] 开始准备文件：06:51:29
   [init-2] 完成
   [main] 我终于启动了：06:51:32
   ```

   **时间戳证明它是严格串行的**：init-1 结束（28 秒）后 init-2 才开始（29 秒），全部完成后 main 才启动（32 秒）。这就是 init 容器「一个一个来」的本质。

4. 思考：如果 pause 容器挂了，Pod 会怎样？（提示：kubelet 会重建整个 Pod 沙箱，包括所有容器，IP 会变）

## 十、下一课

**Deployment 与 ReplicaSet**：为什么删了 Deployment，Pod 也跟着没了？那个「属主关系」到底怎么建立的？滚动更新时新旧 Pod 是怎么交替的？
