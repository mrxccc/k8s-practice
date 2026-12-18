# k8s-practice

K8s 从零开始的练习仓库。每节课一个 `lessons/` 文档 + 一组可直接跑的 `manifests/`，实验脚本在 `scripts/`。

配套讲师：k8s bot。课程节奏是**先看现象，再讲原理，最后自己动手**。

## 环境

本仓库的实验都在本地单机集群上跑（Docker Desktop 内置 Kubernetes）。

```bash
# 查看集群状态
kubectl config current-context   # 应为 docker-desktop
kubectl get nodes                # 节点应为 Ready

# 如果没起来：
open -a Docker && docker desktop kubernetes status
```

要求：`kubectl`、`docker`（Docker Desktop 已启用 Kubernetes）；版本 v1.36.1 已验证可跑。

## 目录

```
k8s-practice/
├── README.md
├── .gitignore
├── lessons/                          # 课件，按课次编号
│   ├── 01-k8s-is-a-reconciler.md
│   ├── 02-pod-and-pause.md
│   └── 03-deployment-and-replicaset.md
├── manifests/                        # 可直接 kubectl apply 的清单
│   ├── 01-web-deployment.yaml        # 3 副本 Deployment，全字段注释
│   ├── 02-shared-network-pod.yaml    # 双容器共用 localhost
│   ├── 02-pod-crash-behavior.yaml    # 一个容器崩了会怎样
│   ├── 02-share-process-namespace.yaml  # 进程命名空间共享对比
│   ├── 02-init-container.yaml        # init 容器串行执行
│   └── 03-deployment-rs.yaml         # Deployment → RS → Pod 三层结构
└── scripts/
    ├── setup-env.sh             # 环境自检 + 一键启 K8s
    ├── lesson01-demo.sh         # 第一课全部实验，自动演示
    ├── lesson03-demo.sh         # 第三课 8 个实验，可单独跑某个
    ├── measure-backoff.sh       # 第二课：实测容器重启退避间隔
    └── cleanup.sh               # 清理实验资源（可按课次）
```

## 快速开始

```bash
bash scripts/setup-env.sh        # 自检环境
bash scripts/lesson01-demo.sh    # 跑第一课实验
bash scripts/lesson03-demo.sh    # 跑第三课全部实验
bash scripts/lesson03-demo.sh 7  # 只跑第三课第 7 个实验
bash scripts/cleanup.sh          # 清理
```

## 课程进度

| 课次 | 主题 | 状态 |
|---|---|---|
| 01 | K8s 是什么：声明式与调和循环 | 已完成 |
| 02 | Pod 到底是什么：pause 容器、共享与隔离 | 已完成 |
| 03 | Deployment 与 ReplicaSet：属主关系与回滚 | 已完成 |

## 一条必须记住的主线

在 K8s 里一切皆对象；你用 YAML 描述**期望状态**，K8s 不间断地让**现实**追上这个描述。

它不是保姆，是校对员。你写 0 副本它就真的给你 0 个。
