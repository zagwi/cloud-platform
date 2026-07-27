# cloud-platform — Spring Cloud 微服务平台

基于 Spring Boot 3.2 / Spring Cloud 2023 / Spring Cloud Alibaba（Nacos）的多模块微服务工程，支持模块单独打包、整体打包及 Kubernetes 部署。

## 0. 环境准备

构建与运行对环境有硬性要求，提前备齐可避免反复踩坑（尤其是 JDK 版本，详见 §0.1）。

### 0.1 JDK 17（必须）

- 项目目标字节码为 **Java 17**，且使用 **Lombok 1.18.34**，该版本**不支持 JDK 21+**。在更高 JDK（如某些环境默认的 26）上编译会直接崩溃：`com.sun.tools.javac.code.TypeTag :: UNKNOWN`。
- 仓库已通过 **Maven Toolchains** 从工具链层面锁死 JDK 17，不再依赖你环境里的默认 JDK：
  - `.mvn/toolchains.xml` 声明使用 JDK 17；
  - `.mvn/maven.config` 让每次 `mvn` 自动加载它（无需手动 `-t`）；
  - 根 `pom.xml` 的 `maven-toolchains-plugin`（`require JDK 17`）在**找不到 JDK 17 时直接构建失败**，而非悄悄退回错误版本。
- 因此只要 `jdkHome` 指向有效的 JDK 17，无论 `mvn` 自身跑在哪个 JDK 上，编译都用 JDK 17 的 `javac`，产物字节码恒为 17（`major version 61`）。
- 换机器时只需把 `.mvn/toolchains.xml` 里的 `<jdkHome>` 改成该机的 JDK 17 路径即可（绝对路径、跟机器绑定，是 toolchains 机制本身的限制）。
- 此外，`build-images.sh` 仍会 `export JAVA_HOME=/usr/lib/jvm/java-17-openjdk` 作为兜底（覆盖 `java -jar` 进程模式等非 toolchain 场景），二者一致不冲突。

```bash
# 安装 JDK 17（示例，按本机包管理器调整）；随后确认 .mvn/toolchains.xml 的 jdkHome 指向它
sudo apt install openjdk-17-jdk        # Debian/Ubuntu
# 或手动下载解压后修改 .mvn/toolchains.xml 的 <jdkHome>
```

### 0.2 Maven

- Maven **3.8+**（推荐 3.9.x）。Maven 运行时用哪个 JDK 不限，toolchains 会强制使用 17 的编译器。

### 0.3 Docker / Docker Compose（Docker 部署栈需要）

- Docker 24+；
- Docker Compose **v2**（注意是子命令 `docker compose`，不是独立的 `docker-compose`）。

```bash
docker --version
docker compose version
```

### 0.4 k3d + kubectl（Kubernetes 部署栈需要）

- `k3d`：本地轻量 K8s 集群；
- `kubectl`：与 k3d 集群交互。

```bash
k3d --version
kubectl version --client
```

### 0.5 快速自检

```bash
java -version 2>&1 | head -1    # 仅参考；真正生效的是 toolchain 里的 JDK 17
mvn -version                    # 看 Maven 与运行时 JDK（编译仍走 17 的 javac）
docker info >/dev/null && echo "docker OK"
k3d --version && kubectl version --client
```

> 环境齐备后即可继续 §4 构建、§5 的 Docker 栈，或 §5 下的 k3d 栈部署。

## 1. 技术栈

| 能力 | 组件 |
|---|---|
| 网关 | Spring Cloud Gateway |
| 注册发现 / 配置中心 | Nacos |
| 隐式接口调用 | OpenFeign + LoadBalancer + Resilience4j（熔断降级） |
| 网关防护 | Spring Cloud CircuitBreaker(Resilience4j) 路由级熔断 + 基于 Redis 的 RequestRateLimiter 限流 |
| 缓存 | Redis（common-redis 统一封装，JSON 序列化模板 + RedisService） |
| 消息 | Spring Kafka（common-kafka 统一封装） |
| 链路追踪 | Micrometer Tracing（Brave 桥接）+ Zipkin 上报（common-tracing 统一封装） |
| SQL 数据访问 | MyBatis-Plus + MySQL（分页、逻辑删除、字段自动填充） |
| 定时任务 | Spring Scheduling（cloud-job 独立服务） |
| 部署 | Docker + Kubernetes（探针、ConfigMap/Secret） |

## 2. 模块结构

```
cloud-platform
├── cloud-common                 公共库
│   ├── common-core              统一返回 Result / 业务异常
│   ├── common-web               全局异常处理（自动装配）
│   ├── common-kafka             Kafka 生产者封装（自动装配）
│   ├── common-mybatis           MyBatis-Plus 插件/填充（自动装配）
│   ├── common-redis             Redis 访问封装（JSON RedisTemplate + RedisService，自动装配）
│   └── common-tracing           链路追踪封装（Micrometer Tracing + Brave + Zipkin，不绑 servlet/webflux）
├── cloud-api                    Feign 接口契约层
│   ├── user-api                 UserClient + UserDTO + 降级
│   └── order-api                OrderClient + OrderDTO + OrderCreatedEvent + 降级
├── cloud-gateway   :8080        网关（路由 /api/user/**、/api/order/**；路由熔断 + 限流）
├── cloud-service
│   ├── user-service  :8081      用户服务（MySQL + Redis 缓存 + 消费 Kafka）
│   ├── order-service :8082      订单服务（MySQL + Feign 调用用户 + 发送 Kafka）
│   └── consumer-service :8083   纯消费端（订阅 Kafka 主/死信 Topic，内存累计统计，无数据库）
├── build-images.sh             一键打包 + 构建 5 个业务镜像（供镜像模式 / K8s）
├── cloud-job       :8084        定时任务服务（@Scheduled + Feign）
├── deploy
│   ├── docker/
│   │   ├── Dockerfile           通用镜像（ARG JAR_FILE）
│   │   ├── middleware/          start-middleware.sh + docker-compose.yml（MySQL/Kafka/Nacos/Redis/Zipkin）
│   │   ├── services/            start-services.sh + docker-compose.yml（业务服务，双模式）
│   │   ├── edge/                start-edge.sh + docker-compose.yml + nginx.conf（独立 Nginx 边缘网关，host 网络 80 -> gateway:8080）
│   │   ├── observability/       start-observability.sh + docker-compose.yml（Prometheus/Grafana/Loki/Promtail/Sentinel Dashboard）
│   │   └── loadtest/            docker-compose.yml（k6 部署：拉镜像 / bridge+extra_hosts 经宿主地址打网关，非 loopback；由 --with-k6 选项部署）
│   ├── kubernetes/*.yaml        K8s 清单（按编号分层：0x 基础 / 1x 业务 / 2x 可观测治理 / 3x 测试工具；见 §5.5.1）
│   │   ├── 30-loadtest-k6.yaml  k6 部署（k8s Job；由 --with-k6 选项部署，测试/工具层）
│   │   ├── 31-k6-operator.yaml  k6-operator（CRD + RBAC + 控制器；由 --with-k6-operator 选项部署，测试/工具层）
│   │   ├── 40-hpa.yaml          HPA（gateway/user/order/consumer，CPU 70%，2-4 副本；由 --with-governance 部署）
│   │   ├── 41-metrics-server.yaml  metrics-server（HPA 指标来源；由 --with-governance 部署）
│   │   ├── 42-pdb.yaml          PodDisruptionBudget（各服务至少 1 副本可用；由 --with-governance 部署）
│   │   ├── 43-resourcequota.yaml  ResourceQuota（Pod 数上限 40；CPU 12/32 核、内存 20/32Gi 配额；由 --with-governance 部署）
│   │   └── 44-limitrange.yaml  LimitRange（自动给临时/未声明 Pod 补默认 requests/limits；由 --with-governance 部署）
└── test/loadtest/                k6 压测（测试环境准备 + 测试逻辑；k6 部署清单在 deploy/）
    ├── script/                  config.js / mixed.js / user-read.js / order-flow.js（k6 场景脚本，唯一真源）
    ├── loadtest-common.sh       三种形态共用的测试逻辑（参数默认值 / 场景映射 / 限流开关）
    ├── proc/                    start-loadtest-proc.sh（宿主直接跑 k6，需本机 k6）
    ├── docker/                  start-loadtest-docker.sh（引用 deploy/docker/loadtest 的 compose，run 时挂卷跑 k6）
    ├── k8s/                     start-loadtest-k8s.sh（引用 deploy/kubernetes/30-loadtest-k6.yaml，建 ConfigMap + 跑 Job）；start-loadtest-operator.sh（k6-operator：生成 TestRun 并 apply）；testrun-template.yaml（TestRun 模板）
    ├── k6-operator/             testrun-example.yaml（Headlamp / kubectl 直接触发的 TestRun 示例）
    ├── run-loadtest.sh         业务服务 1-4 节点梯度压测统一入口（纯测量，不扩副本）：读实际副本 + 校验 + 梯度加压 + 保存每档日志/汇总（单档/全量同一脚本，见 §6.2）
    └── results/                 压测过程与结果（每档 k6 日志 + INDEX.md 汇总表，见 §6.2）
```

### 2.1 架构图

```
                              ┌──────────────┐
                              │   Client     │
                              └──────┬───────┘
                                     │ HTTP :80
                          ┌──────────▼──────────┐
                          │   Nginx 边缘网关     │ :80
                          │  反向代理（无 rate limit）   │
                          └──────────┬──────────┘
                                     │ HTTP :8080
                          ┌──────────▼──────────┐
                          │   cloud-gateway      │ :8080
                          │  熔断 + Redis 限流   │
                          └──────────┬──────────┘
                                     │  lb:// (LoadBalancer 轮询实例)
        ┌────────────────────────────┼────────────────────────────┐
        ▼                            ▼                             ▼
┌───────────────┐          ┌───────────────┐          ┌──────────────────┐
│ user-service  │          │ order-service │          │  consumer-service│
│ 8081/8085/8086│          │ 8082/8087/8088│          │      :8083       │
└───────┬───────┘          └───────┬───────┘          └─────────┬────────┘
        │ Feign(降级)               │ Feign 校验用户             │ 订阅 Kafka
        │ └──────────┬──────────────┘                          │ (主/死信 Topic)
        │            │ Kafka 生产 order-created                │
        │            ▼                                          │
        │     ┌──────────────┐                                 │
        │     │  Kafka 9092  │◀────────────────────────────────┘
        │     └──────────────┘
        │ 消费事件 → 累加 order_count
        ▼
┌──────────┐   ┌──────────┐
│ MySQL3306│   │ Redis 6379│  ← user 缓存 user:{id}
│cloud_user│   └──────────┘
│cloud_order│
└──────────┘

  注册/发现/配置中心：Nacos    API 8848 / 控制台 8849
  链路追踪上报：          Zipkin 9411
  定时巡检：              cloud-job :8084 (Feign 调用业务服务)
```

> 当前本地每服务起 3 实例做负载均衡：user-service(8081/8085/8086)、order-service(8082/8087/8088)；
> 网关经 `lb://` 由 Spring Cloud LoadBalancer 轮询转发，实例宕机后 Nacos 约 30s 自动剔除。

## 3. 核心链路

1. 客户端 →（经 Nginx 边缘网关 `:80` 转发）→ 网关 `POST /api/order`：网关先做 **熔断 + 限流** 防护（Redis 限流、Resilience4j 熔断），再转发
2. order-service 通过 **Feign 隐式调用** user-service 校验用户（Feign 层熔断降级，user-service 不可用时走 `UserClientFallback`）
3. 订单落库后发送 Kafka 事件 `order-created`
4. user-service 消费事件，累加用户下单数
5. user-service 读取/写入用户时走 **Redis 缓存**（`user:{id}`，TTL 300s，`increaseOrderCount` 后删除缓存保证一致）
6. cloud-job 定时巡检 / 归档（Feign 调用业务服务）
7. **全链路追踪**：请求自网关进入即生成 `traceId`，经 Feign / WebClient 调用时通过 B3 头跨进程传播；各服务的 Span 采样后上报 Zipkin，可在 Zipkin UI 按 `traceId` 查看完整调用链与耗时

## 4. 构建

业务服务支持**两种运行形态**：① 进程模式-宿主机直接 `java -jar`；② 镜像模式-打包成 Docker 镜像后以容器运行。两种方式共用同一份代码与配置。

### 4.1 源码打包（jar）

```bash
# 整体打包（所有模块）
mvn clean package -DskipTests

# 单模块打包（-am 自动构建其依赖）
mvn clean package -pl cloud-service/user-service -am -DskipTests
mvn clean package -pl cloud-gateway -am -DskipTests
```

> **构建注意：**
> - **JDK 版本**：构建要求 JDK 17（`start-services.sh` 已 `export JAVA_HOME=/usr/lib/jvm/java-17-openjdk`）。手动跑若误用 JDK 21+，Lombok 会触发 `TypeTag.UNKNOWN` 编译失败，实测系统默认 JDK 26 即报 `com.sun.tools.javac.code.TypeTag :: UNKNOWN`。
> - **依赖作用域**：链路追踪依赖封装在 `common-tracing`（Micrometer Tracing 的 Brave 桥接 + `io.zipkin.brave:brave` + `zipkin-reporter-brave` + `context-propagation`）。其中 Micrometer 的 Brave bridge 把 `brave` 标为 `optional`、Zipkin reporter 把它标为 `provided`，二者都**不会向业务服务传递**；因此 `common-tracing` 必须**显式以 `compile` 作用域重新声明**这些依赖，才能把它们打进最终的业务运行 jar（否则运行时报 `ClassNotFoundException: brave...`）。

可执行 jar 产物：
- `cloud-gateway/target/cloud-gateway.jar`
- `cloud-service/user-service/target/user-service.jar`
- `cloud-service/order-service/target/order-service.jar`
- `cloud-service/consumer-service/target/consumer-service.jar`
- `cloud-job/target/cloud-job.jar`

### 4.2 镜像构建

镜像由通用 `Dockerfile`（`ARG JAR_FILE` 指定产物）构建，5 个业务服务各打一个 `cloud/<name>:$VERSION` 镜像（默认 `1.0.0`）：

```bash
# 一键打包 + 构建全部业务镜像 (5 个: cloud-gateway / user-service / order-service / consumer-service / cloud-job)
./build-images.sh
```

> 镜像模式下 `services/start-services.sh` 会先用 `build-images.sh` 构建镜像，再以 `docker compose -f deploy/docker/services/docker-compose.yml up -d` 启动各容器（`network_mode: host` 使其通过 `localhost` 连通已在宿主发布端口的中间件，与应用配置默认的 `127.0.0.1` 一致，无需改动任何配置）。镜像运行形态由 `build-images.sh` 顶部的 `MODE` 变量控制（`process` | `image`），详见 §5.2。

## 5. 部署与运行

### 5.1 第一步：启动中间件（必须，最先执行）

业务服务强依赖 5 个中间件，缺一不可：

- **Nacos**（8848 API / 8849 控制台）：注册发现 + 配置中心。服务启动时连不上 Nacos 会直接启动失败。
- **MySQL**（3306）：业务库（`cloud_user` / `cloud_order`）。
- **Redis**（6379）：缓存 + 网关限流。
- **Kafka**（9092）：订单事件。
- **Zipkin**（9411）：链路追踪上报。

> **中间件仅提供 Docker 一键方式，无裸机安装脚本。** 不先启动中间件就直接跑业务 `java -jar`，会因连不上 Nacos / 数据库而启动失败。

```bash
bash deploy/docker/middleware/start-middleware.sh
```

该脚本启动上述 5 个中间件，并执行两个 `schema.sql`（user-service / order-service 各一）初始化库表。

> Nacos 3.x 把控制台端口从 API 端口(8848)拆出，跑在容器内 8080，compose 已映射为宿主机 `8849`；浏览器访问 **http://localhost:8849/** 看服务列表/实例健康，而非 `8848/nacos/`（后者只会提示控制台在 8080）。

就绪校验：端口 `8848 / 9092 / 3306 / 6379` 监听即中间件已起；Nacos 控制台（8849）此时无业务服务，启动服务后才会出现实例。

### 5.2 第二步：启动业务服务（两种形态，二选一）

前置：**① 中间件已起（§5.1）；② 已打包**（`mvn clean package -DskipTests`，产物见 §4.1）。

两种形态都由 `build-images.sh` 顶部的 `MODE` 变量统一控制（`process` | `image`），`start-services.sh` 与 `start-docker.sh` 均 `source build-images.sh` 复用该变量，无需环境变量。

#### 5.2.1 进程模式（MODE=process，默认）：宿主机 java -jar

```bash
java -jar cloud-gateway/target/cloud-gateway.jar
java -jar cloud-service/user-service/target/user-service.jar
java -jar cloud-service/order-service/target/order-service.jar
java -jar cloud-service/consumer-service/target/consumer-service.jar
java -jar cloud-job/target/cloud-job.jar
```

- 业务 jar 跑在宿主，**中间件仍在 Docker 容器里**；两者经 `localhost` 互通（应用配置默认 `127.0.0.1`）。
- 日志在 `/tmp/<name>.log`。
- 可用环境变量覆盖：`NACOS_ADDR`、`KAFKA_SERVERS`、`MYSQL_HOST/PORT/USER/PASSWORD`。

#### 5.2.2 镜像模式（MODE=image）：先构建镜像，再 docker compose 起容器

```bash
# 先构建 5 个业务镜像（cloud/<name>:$VERSION，默认 1.0.0）
./build-images.sh
# 起容器（host 网络，经 localhost 直连已在运行的中间件）
docker compose -f deploy/docker/services/docker-compose.yml up -d
```

- 日志：logback 直接落盘到宿主 `/home/zw/cloud-logs/<name>.log`（`docker logs` 可能为空，以文件为准）；集中查询见 §5.4.1（Promtail → Loki → Grafana）。

#### 5.2.3 切换方式

编辑 `build-images.sh` 将 `MODE=process` 改为 `MODE=image`，再运行 `bash deploy/docker/services/start-services.sh`（或 `bash deploy/docker/start-docker.sh`）。`VERSION` 仍可用环境变量覆盖（如 `VERSION=1.1.0 bash deploy/docker/start-docker.sh`）。

#### 5.2.4 服务接口与访问方式

两种访问方式：
1. **经网关（推荐，自动负载均衡）**：`http://localhost:8080/api/<svc>/...`，网关 `StripPrefix=1` 去掉 `/api` 前缀后转发到 `lb://<svc>`，由 Spring Cloud LoadBalancer 轮询到各实例。
2. **直连实例（绕过网关）**：`http://localhost:<port>/<svc>/...`，直接打具体实例端口。

> 当前每服务 3 实例：user-service `8081/8085/8086`，order-service `8082/8087/8088`。

**用户服务 user-service**

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/user/{id}` | 查询用户 |
| GET | `/user/page?pageNum=1&pageSize=10` | 分页列表 |
| POST | `/user` | 创建用户（body: `username`,`nickname`,`email`,...） |

```bash
# 经网关
curl http://localhost:8080/api/user/1
curl "http://localhost:8080/api/user/page?pageNum=1&pageSize=10"
curl -X POST http://localhost:8080/api/user -H 'Content-Type: application/json' \
     -d '{"username":"tom","nickname":"Tom","email":"tom@example.com"}'

# 直连实例（以 8081 为例，8085/8086 同理）
curl http://localhost:8081/user/1
```

**订单服务 order-service**

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/order/{id}` | 查询订单 |
| POST | `/order` | 创建订单（body: `userId`,`amount`）；触发 Feign 调 user-service 校验用户 + 发送 Kafka `order-created` 事件 |

```bash
# 经网关
curl http://localhost:8080/api/order/1
curl -X POST http://localhost:8080/api/order -H 'Content-Type: application/json' \
     -d '{"userId":1,"amount":99.99}'

# 直连实例（以 8082 为例，8087/8088 同理）
curl http://localhost:8082/order/1
```

> 网关对 `user-service` / `order-service` 路由挂了 Resilience4j 熔断，实例全不可用时 fallback 到 `/fallback`；`order` 路由限流默认 100 次/秒、突发 200（基于 Redis 的令牌桶，按 IP 维度，运行时动态开关 + 调参见 §7.1）。

### 5.3 配置中心用法（Nacos）

各服务启动时通过 `spring.config.import: optional:nacos:<服务名>.yaml` 拉取 Nacos 配置。
在 Nacos 控制台创建 Data ID 为 `user-service.yaml`（group: DEFAULT_GROUP，格式 yaml）即可覆盖本地配置，支持动态刷新（`@RefreshScope`）。

### 5.4 一键拉起全流程（Docker）

启动脚本统一命名为 `start-<组件>.sh`，由 `start-docker.sh` 编排。三类组件各一个脚本，紧挨各自栈放置：

| 脚本 | 位置 | 职责 |
|---|---|---|
| `start-middleware.sh` | `deploy/docker/middleware/` | 启动 MySQL / Kafka / Nacos / Redis / Zipkin 并执行两个 `schema.sql`（user-service / order-service 各一）初始化库表 |
| `start-services.sh` | `deploy/docker/services/` | **仅启动业务服务（不含中间件）**：用 **JDK17** 构建并启动 gateway / user / order / consumer / job（每服务 1 实例），随后跑端到端验证。运行形态由 `build-images.sh` 的 `MODE` 变量控制：`process`(`java -jar`) / `image`(先 `build-images.sh` 建镜像再 `docker compose` 起 `services/docker-compose.yml`, host 网络)。**前置：中间件已起（§5.1）。** |
| `start-observability.sh` | `deploy/docker/observability/` | `docker compose up -d`（host 网络，Prometheus / Grafana / Loki / Promtail / Sentinel Dashboard；已在 3 实例负载均衡规模下实测 9 个 target 全 `up`、Loki 查到真实日志） |
| `start-docker.sh` | `deploy/docker/` | 依次调用 `start-middleware.sh` → `start-services.sh` → `start-edge.sh` → `start-observability.sh`，**一条命令拉起整套环境（含中间件）** |

```bash
# 推荐：一条命令拉起全部（中间件 -> 服务 -> 可观测）
bash deploy/docker/start-docker.sh

# 或分阶段单独拉起（注意 start-services.sh 前需先起中间件）
bash deploy/docker/middleware/start-middleware.sh
bash deploy/docker/services/start-services.sh
bash deploy/docker/edge/start-edge.sh
bash deploy/docker/observability/start-observability.sh
```

> **说明**：
> - 业务服务支持两种运行形态，由 **`build-images.sh` 顶部的 `MODE` 变量**统一控制（`process` | `image`），`start-services.sh` 与 `start-docker.sh` 均 `source build-images.sh` 复用该变量，无需环境变量：
>   - `MODE=process`（`build-images.sh` 默认）：宿主机 `java -jar`，日志在 `/tmp/<name>.log`；
>   - `MODE=image`：先 `build-images.sh` 把 5 个服务打成 `cloud/<name>:$VERSION` 镜像（默认 `1.0.0`），再以 `docker compose -f deploy/docker/services/docker-compose.yml up -d` 启动容器（host 网络）。日志由 logback 经 `LOGGING_FILE_NAME` 落盘到宿主 `/home/zw/cloud-logs/<name>.log`（`docker logs` 可能为空）；统一经 Promtail 推送进 Loki，在 Grafana 查询（见 §5.4.1）。镜像模式借助 host 网络通过 `localhost` 直连中间件，无需改配置。
>   - 切换方式：编辑 `build-images.sh` 将 `MODE=process` 改为 `MODE=image`，再运行 `bash deploy/docker/services/start-services.sh`（或 `bash deploy/docker/start-docker.sh`）。`VERSION` 仍可用环境变量覆盖（如 `VERSION=1.1.0 bash deploy/docker/start-docker.sh`）。
> - 业务服务默认每服务 **1 实例**；如需 3 实例负载均衡（user 8081/8085/8086、order 8082/8087/8088）：
>   - 进程模式：在 `start-services.sh` 启动后手动以 `--server.port` 再起副本；
>   - 镜像模式：`docker run --network host -e JAVA_OPTS="-Dserver.port=8085" --name user-service-2 cloud/user-service:1.0.0` 再起副本，由 Nacos 自动发现。
> - Prometheus 镜像标签以本地实际为准（如 `prom/prometheus:main-distroless`）。
> - **Sentinel Dashboard 已纳入一键流程**（`bladex/sentinel-dashboard:1.8.6`，host 网络），随 `start-observability.sh` / `start-docker.sh` 自动拉起，控制台 http://localhost:8858（sentinel/sentinel）。
> - **k6 压测为独立工具**：`test/loadtest/docker/start-loadtest-docker.sh` 不在上述三类组件内；k6 部署（拉镜像 / Job）在 `deploy/`（`deploy/docker/loadtest/docker-compose.yml`、`deploy/kubernetes/30-loadtest-k6.yaml`），由 `start-docker.sh --with-k6` / `start-k3d.sh --with-k6` 部署，不随主流程默认启动。实际压测需业务 + 可观测栈已起后，由 `test/loadtest/` 下的脚本单独执行（见 §6.1）。

拉起后访问入口：

| 组件 | 地址 | 说明 |
|---|---|---|
| 网关 | http://localhost:8080 | 业务统一入口 |
| Nacos 控制台 | http://localhost:8849 | 服务列表 / 实例健康（API 在 8848） |
| Zipkin | http://localhost:9411 | 链路追踪 UI |
| Prometheus | http://localhost:9090 | 指标抓取，targets 应全 `up` |
| Grafana | http://localhost:3000 | 看板（admin/admin，已配 Prometheus/Loki 数据源 + 概览面板） |
| Loki | http://localhost:3100 | 日志存储后端，**无 Web UI**（根路径返回 404 属正常）；Promtail 采集 `/home/zw/cloud-logs/*.log` 推送进来，统一标签 `job="cloud-platform"`。在 Grafana Explore 中查询 `{job="cloud-platform"}`，按服务过滤 `|= "[user-service]"`（见 §5.4.1） |
| Sentinel 控制台 | http://localhost:8858 | 流控 / 熔断降级规则实时监控（sentinel/sentinel） |

#### 5.4.1 日志集中查询（Loki + Promtail）

> **日志目录可配置**：默认宿主日志目录为 `/home/zw/cloud-logs`，可用环境变量 `CLOUD_LOG_DIR` 覆盖；改动后需同步更新 `services/` `edge/` `observability/` 三个 compose 的 `volumes` 挂载（已参数化为 `${CLOUD_LOG_DIR:-/home/zw/cloud-logs}`）。

业务日志统一经 **Promtail** 推送进 **Loki**，在 Grafana 中集中查询，实现多服务 / 多实例日志聚合（替代逐个 `docker logs`）。这是 Loki 相对 `docker logs` 的核心价值：多节点日志一处查、跨服务按 `traceId` 串链。

**采集链路**
```
各服务 logback 写 /home/zw/cloud-logs/<name>.log
        │  (Promtail 只读挂载 /home/zw/cloud-logs:/tmp/logs)
        ▼
   Promtail   tail 追加 + 打标签 job="cloud-platform"
        │
        ▼
      Loki 存储  ← Grafana Explore / 面板查询
```

**落盘机制（镜像模式 `MODE=image`）**
- 每个服务通过 Spring 环境变量 `LOGGING_FILE_NAME=/tmp/logs/<name>.log` 让 logback **直接写挂载文件**（容器内路径即宿主 `/home/zw/cloud-logs/<name>.log`），由 FileAppender 行刷，实时可见。
- 早期尝试用 `tee` / `awk` 把 stdout 双写落盘失败：**JVM 对「管道」stdout 是块缓冲**，`fd1` 写入偏移恒为 `0`，一条都不刷，Loki 永远 0 行；故绕开 stdout，改由 logback 直接落文件。
- 落盘目录必须落在宿主**普通目录**（当前 `/home/zw/cloud-logs`）。**勿用 `/tmp`**：宿主 `/tmp` 是 tmpfs，rootless 模式下容器写不进。

**各服务日志文件（宿主落盘路径）**
| 服务 | 路径 |
|---|---|
| cloud-gateway | `/home/zw/cloud-logs/cloud-gateway.log` |
| user-service | `/home/zw/cloud-logs/user-service.log` |
| order-service | `/home/zw/cloud-logs/order-service.log` |
| consumer-service | `/home/zw/cloud-logs/consumer-service.log` |
| cloud-job | `/home/zw/cloud-logs/cloud-job.log` |

> 进程模式（`MODE=process`）日志在宿主 `/tmp/<name>.log`。当前 Promtail 只挂载了 `/home/zw/cloud-logs`，故进程模式日志**不会**自动进 Loki；如要让进程模式也进 Loki，把 `/tmp` 也挂给 Promtail 即可。

**Promtail 配置要点**（`deploy/docker/observability/promtail/promtail-config.yml`）
- 挂载：`/home/zw/cloud-logs:/tmp/logs:ro`（只读）
- 采集：`__path__: /tmp/logs/*.log`（通配全部服务）
- 标签：统一 `job: cloud-platform`

**查询示例（Grafana Explore / Loki）**
```
{job="cloud-platform"}                       # 全部服务
{job="cloud-platform"} |= "[user-service]"   # 只看某服务
{job="cloud-platform"} |= "error"            # 按关键字过滤
{job="cloud-platform"} |= "traceId"          # 跨服务串链
```
> 日志行内 `--- [应用名]` 的应用名与服务同名（如 `[user-service]`），可直接用 `|=` 过滤区分来源。
> 按节点 / 文件精确过滤用标签 **`filename`**（即 Promtail 配置里的 `__path__`，进 Loki 后改名）：`{job="cloud-platform", filename="/tmp/logs/user-service.log"}`。

**注意事项**
- 镜像模式下 `docker logs <容器>` 可能为空（日志走文件不 stdout），**以 `/home/zw/cloud-logs/*.log` + Loki 为准**。
- 新增服务后若 Loki 无数据：Promtail 启动时目标文件尚不存在可能未纳入 glob，重启 `cloud-promtail` 容器重新发现即可。
- 持久化：落盘目录在宿主家目录，宿主重启仍在；Promtail 的 `positions` 文件默认在容器内 `/tmp`，重建 Promtail 会重导历史产生重复行，如需避免可挂到宿主持久目录。
- **多实例按节点/实例区分（K8s）**：K8s 下每个副本是独立 Pod（stdout 由 Promtail 经 `kubernetes_sd` 采集，应用未设 `LOGGING_FILE_NAME` 故不踩 docker 那条同文件坑）。`22-logging.yaml` 的 Promtail 已为每行打 `namespace` / `pod` / `node` / `app` / `container` 标签——多副本天然靠 `pod` 区分实例，多节点（如 `AGENTS=2`）靠 `node` 区分来源；Grafana Explore 里 `>{namespace="cloud-platform", node="k3d-..."}` 即可按节点定位、配合 `pod` 精确锁定某副本。docker 镜像模式日志走文件（`LOGGING_FILE_NAME` 相同会写同一文件、`filename` 标签退化成单流）的同类问题，可在 `deploy/docker/` 给各副本不同落盘文件名规避（docker 侧待办，按需处理）。

#### 5.4.2 边缘网关（Nginx）

在 Spring Cloud Gateway 之前再垫一层**独立 Nginx** 作为边缘入口，负责 TLS 卸载与反向代理；限流等细粒度治理（服务发现、熔断、JWT、按业务限流）仍由内部 SCG 承担。即「Nginx（边缘）→ SCG（应用层）→ 微服务」双层结构；边缘 Nginx 不做 rate limit（避免与 SCG 限流重复且过粗，详见 §5.5 表）。

**部署位置与文件**
```
deploy/docker/edge/
├── docker-compose.yml   # 独立 Nginx 编排（host 网络，80 -> gateway:8080）
├── nginx.conf           # 反向代理 + 日志落盘（不含 rate limit，限流由 SCG 负责）
└── start-edge.sh        # 一键启动脚本（风格对齐其他 start-*.sh）
```
- 当前业务栈（`services/`）用 `network_mode: host`，gateway 在宿主 `8080`，故 Nginx 同样 `host` 网络，`proxy_pass http://127.0.0.1:8080` 直连，无需 bridge 跨网。
- 启动：`bash deploy/docker/edge/start-edge.sh`（或随 `bash deploy/docker/start-docker.sh` 第 `[3/4]` 步自动拉起）。

**职责边界**
| 层 | 组件 | 负责 |
|---|---|---|
| 边缘 | Nginx | 反向代理、透传 `X-Forwarded-*`、TLS 卸载（待配）；**不做 rate limit**（限流由 SCG 按业务维度负责） |
| 应用层 | Spring Cloud Gateway | 服务发现（`lb://`）、Resilience4j 熔断、JWT 鉴权、按业务维度限流（Nacos 动态开关） |
| 后端 | 各微服务 | 业务处理 |

> 即 Nginx 只做「粗」的边缘防护与转发，「细」的治理全在 SCG。两者分工，不重叠。

**路径与端口**
| 项 | 值 |
|---|---|
| 监听端口 | `80`（宿主，host 网络） |
| 转发目标 | `127.0.0.1:8080`（cloud-gateway） |
| 边缘健康检查 | `http://localhost/nginx-health` → `nginx ok` |
| 业务入口 | `http://localhost/`（等价经 Nginx 到 `http://localhost:8080`） |
| 配置挂载 | `./nginx.conf:/etc/nginx/nginx.conf:ro` |
| 日志落盘 | `/home/zw/cloud-logs/nginx-access.log`、`/home/zw/cloud-logs/nginx-error.log` |

**查询方式**
- **访问验证**：`curl http://localhost/nginx-health`、`curl http://localhost/api/user/1`（经 Nginx → Gateway → user-service）。
- **边缘日志进 Loki**：Nginx access/error 落盘到 `/home/zw/cloud-logs/`，由 Promtail 通配 `*.log` 自动采集（与业务日志同一 `job`）。查询：
  ```
  {job="cloud-platform", filename="/tmp/logs/nginx-access.log"}   # 边缘访问日志
  {job="cloud-platform", filename="/tmp/logs/nginx-error.log"}    # 边缘错误日志
  ```

**注意事项**
- 当前仅 `80`，**未配 HTTPS/证书**；上公网需补 `443` + 证书（见 `nginx.conf` 加 `listen 443 ssl`）。
- **K8s 不适用本独立 Nginx**：若部署到 K8s，应改用 `nginx-ingress controller` + `Ingress` 资源（当前 `deploy/kubernetes/*.yaml` 尚未定义 Ingress）。本 `edge/` 仅适用于 Docker / VM 场景。
- Nginx 启动不依赖 gateway 已就绪（转发是运行时行为）；但若 gateway 未起，经 Nginx 的请求会返回 `502`。

#### 5.4.3 停止整套环境与优雅停机

与启动对称，停止脚本统一命名为 `stop-<组件>.sh`，由 `stop-docker.sh` 编排。关闭顺序 = 启动顺序**反向（反向依赖序）**，原则：先断入口流量（边缘 Nginx），再停业务（给优雅窗口），中间件作为基础依赖最后停，保证业务关闭全过程 DB/Kafka/Redis/Nacos 始终在线，避免在关闭期报 `Communications link failure` / `Connection refused` / Nacos 掉线。

| 脚本 | 位置 | 职责 |
|---|---|---|
| `stop-middleware.sh` | `deploy/docker/middleware/` | `docker compose down`（基础依赖**最后**停） |
| `stop-services.sh` | `deploy/docker/services/` | 兼容镜像/进程双形态：镜像 `down -t 35`；进程 `SIGTERM` 后等待、超时 `SIGKILL` 兜底 |
| `stop-edge.sh` | `deploy/docker/edge/` | `docker compose down`（入口**最先**停） |
| `stop-observability.sh` | `deploy/docker/observability/` | `docker compose down` |
| `stop-docker.sh` | `deploy/docker/` | 依次 `stop-edge` → `stop-services` → `stop-observability` → `stop-middleware`（反向依赖序，默认保留卷） |
| `reset-docker.sh` | `deploy/docker/` | **破坏性重置**：四栈 `down -v` 连命名卷一并清空（`CLEAN_IMAGES=1` 额外删业务镜像）；与 `stop` 职责分离 |

```bash
bash deploy/docker/stop-docker.sh   # 停止整套（默认保留中间件数据卷，不丢数据）
```

**优雅停机链路（应用侧 + 脚本侧闭环）**

| 层 | 配置 | 值 | 说明 |
|---|---|---|---|
| 应用（5 服务 `application.yml`） | `server.shutdown` | `graceful` | 收 SIGTERM 后停止接新请求、排空在途 |
| 应用（同上） | `spring.lifecycle.timeout-per-shutdown-phase` | `30s` | 优雅窗口（gateway 同配，其余 4 服务已显式写出与脚本对齐） |
| 脚本 `stop-services.sh` | `docker compose down -t` | `35s` | 比应用 30s 多 5s 余量，避免被提前 SIGKILL |
| 脚本 `stop-docker.sh` | 关闭顺序 | 边缘 → 业务 → 可观测 → 中间件 | 中间件最后停，业务关闭时依赖始终在线 |
| 脚本 `stop-docker.sh` | `DRAIN_WAIT` | `3s`（默认，可覆盖） | 断边缘后等在途请求排空，再关业务 |

> - **数据卷默认保留**：`down` 不带 `-v`，MySQL/Redis/Kafka/ZK/Prometheus/Loki 等命名卷全部保留；`stop-docker.sh` 已移除 `--volumes`，日常停止永不删卷。彻底重置用独立脚本 `bash deploy/docker/reset-docker.sh`（停机 + 连四栈命名卷一并清空，破坏性），设 `CLEAN_IMAGES=1` 可额外删业务镜像。
> - **生效需重建**：配置在源码 `application.yml`，改后须 `bash build-images.sh`（镜像模式）或 `mvn package`（进程模式）重新构建；即便不重建，Spring Boot 默认 30s 优雅窗口也已生效。
> - **K8s 侧对齐**：网关 `application.yml` 已注超时 `<= K8s terminationGracePeriodSeconds`；滚动发布配合 `preStop` 平滑下线。

### 5.5 Kubernetes 部署

提供 `start-k3d.sh` / `stop-k3d.sh` 一键拉起 / 销毁整套 K8s 环境（k3d 单机集群；中间件在集群内部署，业务镜像本地导入）。

#### 5.5.1 清单编号规则

`deploy/kubernetes/*.yaml` 按**部署层级**用文件名前缀的十位数分块，确保 apply 顺序（数字升序）与依赖顺序一致，也让每种性质的清单各归其段：

| 前缀 | 层级 | 含义 | 清单 |
|------|------|------|------|
| `00~02` | 平台基础 | namespace / 全局 ConfigMap / 中间件 | `00-namespace`、`01-configmap`、`02-middleware` |
| `10~14` | 业务服务 | 网关 + 业务微服务（不应放入非业务类清单） | `10-gateway`、`11-user-service`、`12-order-service`、`13-consumer-service`、`14-job` |
| `21~24` | 可观测性 / 治理 / 边缘 | 监控、日志、边缘网关、流控治理 | `21-observability`、`22-logging`、`23-edge`、`24-sentinel` |
| `30~39` | 测试 / 工具 | 压测等非业务、可独立部署的辅助工具 | `30-loadtest-k6`（k6 Job，由 `--with-k6` 部署）、`31-k6-operator`（k6-operator CRD+控制器，由 `--with-k6-operator` 部署，支持 Headlamp UI 触发 TestRun） |
| `40~49` | 弹性 / 治理 | HPA 自动伸缩、PDB 高可用、ResourceQuota 配额、LimitRange 兜底、metrics-server | `40-hpa`、`41-metrics-server`、`42-pdb`、`43-resourcequota`、`44-limitrange`（均由 `--with-governance` 部署；默认不装，避免与“手动扩副本测量”冲突） |

> 规则要点：
> - 十位数 = 部署层级，个位数 = 同层内的次序；新增清单时**必须归入对应层段**，不要把测试/工具塞进 `1x`（业务服务段）。
> - 编号仅用于排序与归类，不表示强依赖；真正依赖（如业务服务依赖中间件）由 K8s 自身就绪探针 + `rollout status` 保证。
> - k6 压测属 `3x` 测试/工具层：它打集群内 `cloud-gateway:8080`，但本身不是业务服务，故不占用 `1x`。

```bash
# 拉起整套：构建镜像 -> 建 k3d 集群 -> 导本地镜像 -> 按序 apply
bash deploy/kubernetes/start-k3d.sh

# 访问入口：NodePort 30080（经 k3d loadbalancer 映射到宿主）
curl http://localhost:30080/api/user/1

# 销毁整套（删除 k3d 集群，含集群内中间件；演示级无 PVC，数据一并丢失）
bash deploy/kubernetes/stop-k3d.sh
```

> 要点：
> - 业务镜像 `cloud/*` 为本地镜像，`start-k3d.sh` 自动 `k3d image import` 导入节点（k3s 默认拉不到本地镜像）；离线环境中间件镜像（nacos/kafka/mysql/redis/zipkin）也需提前导入。
> - 镜像版本默认 `1.0.0`，须与 `build-images.sh` 的 `VERSION`、K8s 清单硬编码版本一致，否则 Pod `ImagePullBackOff`。
> - 入口为 `cloud-gateway` 的 NodePort `30080`；K8s 版边缘 Nginx 已通过 `23-edge.yaml` 复现（Docker 版 `edge/` 的等价物，80→gateway，含健康检查、不做 rate limit），用 `kubectl -n cloud-platform port-forward svc/edge 8080:80` 访问。
> - `consumer-service` 已上 K8s（业务档 `13-consumer-service.yaml`，与 gateway/user/order/job 同属 `10~14`），无需再补。
> - 中间件为演示级单副本、无 PVC，Pod 重建数据丢失；生产用 Operator / 云托管。

### 5.6 k3d 运维管理（日常管理整套微服务）

本小节汇总如何通过 k3d / kubectl 对整套微服务做日常管理、发布、扩缩容与排障。
集群名默认 `cloud-platform`，命名空间 `cloud-platform`，所有命令默认带 `-n cloud-platform`。

#### 5.6.1 集群构成（k3d 启动几个实例）

`start-k3d.sh` 用 `k3d cluster create cloud-platform -p 30080:30080@loadbalancer`（未指定 `--servers/--agents`），
故为**单节点（all-in-one）k3s**：

| 组件 | 实例 | 容器名 | 说明 |
|------|------|--------|------|
| server（控制面 + 工作节点一体） | 1 | `k3d-cloud-platform-server-0` | 承载全部 Pod |
| agent（纯工作节点） | 0 | — | 单节点场景无需 |
| loadbalancer | 1 | `k3d-cloud-platform-serverlb` | 由 `-p` 自动创建，把宿主 `30080` 转发进网关 |

即 k3d 实际只起 `server-0` 与 `serverlb` 两个容器；所有业务与中间件 Pod 都调度在唯一节点 `server-0` 上（Pod IP 均为 `10.42.0.x`）。
若要模拟多节点调度，可改为 `--servers 1 --agents 2`（注意随之需导入更多镜像、占用更多宿主资源）。

#### 5.6.2 日常查看

```bash
kubectl -n cloud-platform get pods -o wide          # 所有 Pod 状态 / 重启次数 / 所在节点 IP
kubectl -n cloud-platform get deploy                # 4 个业务 Deployment（gateway/user/order/job）
kubectl -n cloud-platform get rs                    # 各 Deployment 的 ReplicaSet（旧 RS 应 DESIRED=0）
kubectl -n cloud-platform get svc                   # Service（含 cloud-gateway 的 NodePort 30080）
kubectl -n cloud-platform get events --sort-by=.lastTimestamp   # 集群事件，排障首选
kubectl config use-context k3d-cloud-platform       # 切到本集群（start-k3d.sh 已自动切）
```

#### 5.6.3 镜像管理（离线导入 / 更新业务镜像）

节点（server-0）自带的 containerd 命名空间是 `k8s.io`，**不读宿主 docker 的 `daemon.json`**，离线时所有镜像须预置：

```bash
# 新构建业务镜像后，重新导入节点（官方通道，脚本 [3/5] 同款）
k3d image import cloud/cloud-gateway:1.0.0 cloud/user-service:1.0.0 \
  cloud/order-service:1.0.0 cloud/cloud-job:1.0.0 -c cloud-platform

# 可靠回退通道（官方导入损坏时的救急：docker save -> cp -> ctr import）
NODE=k3d-cloud-platform-server-0
docker save cloud/user-service:1.0.0 -o /tmp/user.tar
docker cp /tmp/user.tar $NODE:/tmp/user.tar
docker exec $NODE ctr -n k8s.io images import /tmp/user.tar

# 查节点里已有哪些镜像
docker exec $NODE ctr -n k8s.io images ls
```

注意：本地 `daemon.json` 镜像加速只对宿主 docker 生效；k3d 节点是独立 containerd，**离线环境必须预先把 pause / coredns / 中间件镜像都导入节点**，否则会卡 `ContainerCreating` 或集群 DNS 死。脚本已内置「优先官方导入 + 校验 pause + 失败回退 ctr」的自愈逻辑。

#### 5.6.4 发布与重启（滚动更新）

```bash
# 改了业务镜像后触发滚动发布（Deployment 会新建 RS，旧 Pod 自动 Terminating）
kubectl -n cloud-platform rollout restart deploy/user-service

# 等价做法：直接更新镜像（VERSION 变了时用）
kubectl -n cloud-platform set image deploy/order-service order-service=cloud/order-service:1.0.1

# 观察发布进度（超时 180s）
kubectl -n cloud-platform rollout status deploy/cloud-gateway --timeout=180s

# 发布出问题，回滚到上一个 ReplicaSet
kubectl -n cloud-platform rollout undo deploy/user-service
```

> 发布期间会短暂出现多个 RS（新旧并存），属正常；稳定后旧 RS 应 `DESIRED=0`。若旧 Pod 一直 `RESTARTS` 高并 `Error`，多为发布前就崩的老副本，待新 RS 接管即可。

#### 5.6.5 扩缩容

```bash
kubectl -n cloud-platform scale deploy/user-service --replicas=3   # 扩到 3 副本
kubectl -n cloud-platform scale deploy/cloud-gateway --replicas=1  # 缩回单副本
```

#### 5.6.6 日志与排障

```bash
kubectl -n cloud-platform logs deploy/user-service --tail=100 -f   # 跟踪某 Deployment 日志
kubectl -n cloud-platform logs <pod-name> --previous              # 看上一次崩溃的日志（CrashLoop 必看）
kubectl -n cloud-platform describe pod <pod-name>                 # 事件 / 镜像 / 拉取失败原因
kubectl -n cloud-platform exec -it <pod-name> -- sh               # 进容器排障（如查 /etc/resolv.conf 看 DNS）
kubectl -n cloud-platform top pod                                 # 资源占用（需 metrics-server，演示集群可能未装）
```

常见故障速查：

| 现象 | 根因 | 处理 |
|------|------|------|
| 全集群 `ContainerCreating` | 节点缺 pause 沙箱镜像（`rancher/mirrored-pause:3.6`） | `ctr import` 补 pause 后重建 Pod |
| 业务 `UnknownHostException: nacos` / `CrashLoopBackOff` | CoreDNS 镜像缺失 → 集群 DNS 死 | `ctr import coredns` 后 `kubectl -n kube-system rollout restart deploy/coredns` |
| `ImagePullBackOff` | 镜像未导入节点 / 版本号与清单不一致 | 按 5.6.3 导入；核对 `VERSION` 与清单硬编码版本 |
| `k3d image import` 报 `content digest ... not found` 却假成功 | k3d 5.9.0 导出 tar 损坏（已知 bug） | 用 5.6.3 的 `ctr import` 回退通道；脚本已自动回退 |
| 导入日志显示 `imported (ctr) -> ...` 成功，脚本却 `FATAL: pause image still missing on ...` 中止 | `node_has_image` 用精确名匹配，但 containerd 把镜像存为带 `docker.io/` 前缀（无 org 的镜像如 `redis:7.2` 还会存成 `docker.io/library/redis:7.2`），精确 `grep` 对不上 → 误判缺失 | 脚本已修复验证函数（兼容 `docker.io/` 与 `docker.io/library/` 前缀），重跑即可；**镜像实际已成功导入，无需重新导**，可直接续跑 5.6.4 的 apply 与 rollout |

#### 5.6.7 启停与重建

```bash
bash deploy/kubernetes/stop-k3d.sh                 # 软停止（默认）：容器暂停、状态全保留，不删除任何东西
k3d cluster start cloud-platform                   # 随时恢复，Pod 原样回来（重新 start-k3d.sh 也会自动 resume）
DELETE=1 bash deploy/kubernetes/stop-k3d.sh        # 硬删除：销毁集群、释放宿主机端口 30080（无 PVC，数据丢失）
k3d cluster list                                   # 看当前有哪些 k3d 集群及其运行状态

# 软停止后恢复集群，无需重建；只有硬删除后才需要重新拉起整套（节点全新、镜像全空）
BUILD_MODE=skip bash deploy/kubernetes/start-k3d.sh        # 复用本地镜像、跳过构建，快速重建/恢复
# BUILD_MODE=rebuild 全量重构建；BUILD_MODE=incremental（默认）缺镜像/源码更新才构建
```

> 注：web-console 是独立的 Docker 容器，修改它的代码只需重建并重启 web-console 容器，
> 与 k3d 集群生命周期无关，不必停止/重启集群。

> 仅更新业务代码时**不要**删集群：用 5.6.3 重新导入镜像 + 5.6.4 `rollout restart` 即可，省去重建与重导镜像的耗时。

#### 5.6.8 k8s 压测（k6 以 Job 形式跑进集群）

docker 版压测的 k6 容器走 **bridge + extra_hosts(host.docker.internal:host-gateway)**，以"宿主地址" `http://host.docker.internal:8080` 打宿主上的网关（非容器自身 loopback，不再用 `network_mode: host`）。k8s 版不改脚本，把 k6 作为 **Job** 跑进 `cloud-platform` 命名空间，通过集群内 Service DNS `http://cloud-gateway:8080` 打网关——这才是生产姿态（独立加压机寻址真实服务，绝不打 loopback）。

```bash
bash test/loadtest/k8s/start-loadtest-k8s.sh mixed            # order | user | mixed
RATE=500 VUS=200 DURATION=120s bash test/loadtest/k8s/start-loadtest-k8s.sh mixed
# 若集群内已部署 Prometheus（开启 --web.enable-remote-write-receiver），可推指标：
K6_PROMETHEUS_RW_SERVER_URL=http://prometheus:9090/api/v1/write bash test/loadtest/k8s/start-loadtest-k8s.sh mixed
```

##### 标准测试手段（梯度加压 + 判读）

脚本采用 `constant-arrival-rate` 执行器，由 `RATE` 直接指定目标 rps（不再受 `VUS×1/sleep` 钉死）。**不要单跑一次看吞吐**，应按梯度加压找到后端真实拐点：

```bash
# 1) 确认网关限流已放开（压测脚本会前置放开，这里仅用于核验）
kubectl -n cloud-platform exec deploy/cloud-gateway -- \
  curl -s http://localhost:8080/actuator/ratelimit   # 应返回 enabled:false

# 2) 梯度加压：每档 DURATION=120s，RATE 翻倍，记录 http_reqs / p95 时延 / 失败率
for r in 200 500 1000 2000; do
  echo "===== RATE=$r ====="
  RATE=$r VUS=500 DURATION=120s bash test/loadtest/k8s/start-loadtest-k8s.sh mixed
  kubectl -n cloud-platform logs job/k6-loadtest
  kubectl -n cloud-platform delete job k6-loadtest
done
```

判读方法：
- **吞吐跟随 `RATE` 线性上升**（200→500→1000→2000 实际 `http_reqs` 同步增长）→ 说明此前 ~160 rps 仅是脚本侧 `sleep` 天花板，后端仍有余量，继续加压。
- **提到某档 `RATE` 后 `http_reqs` 上不去、`http_req_failed` 飙升、`p(95)` 陡增** → 即后端/网关真实瓶颈。此时先 `GET /actuator/ratelimit` 确认 `enabled:false` 排除限流干扰；若仍瓶颈，结合 Grafana（k6 + 业务仪表盘）定位是网关、某个微服务、还是 MySQL/Redis/Kafka 下游。
- 关注阈值：`http_req_failed < 0.01`，`user-read` p(95) < 300ms，`order-create` p(95) < 500ms（见 `test/loadtest/script/` 内 thresholds）。

要点：
- 压测脚本（`config.js / mixed.js / user-read.js / order-flow.js`）位于 **`test/loadtest/script/`**（proc / docker / k8s 三种形态共用的唯一真源）；k8s 由 `test/loadtest/k8s/start-loadtest-k8s.sh` 从该目录生成 ConfigMap `k6-scripts`，docker 由 `deploy/docker/loadtest/docker-compose.yml` 在 `run` 时挂卷（`-v`；脚本在 `test/loadtest/docker/` 调用），proc 由宿主 k6 直接读取，无需重打镜像即可换场景/加压。三种形态的启动脚本（`proc / docker / k8s`）共用 **`test/loadtest/loadtest-common.sh`** 的测试逻辑（参数默认值、场景→脚本名映射、限流开关+`trap` 恢复），仅部署动作（宿主 k6 / docker compose / kubectl）不同；k6 基础设施（镜像 / Job 清单）统一在 **`deploy/`**，由 `start-docker.sh --with-k6` / `start-k3d.sh --with-k6` 部署。
- 加压参数 `RATE`（目标 rps，默认 200）/ `VUS`（VU 预分配，默认 100）/ `MAXVUS`（VU 上限，默认 1000）/ `DURATION` / `BASE_URL` 经 env 注入；`BASE_URL` 默认 `http://cloud-gateway:8080`（集群内服务名）。脚本已去除 `sleep`，吞吐由 `RATE` 直接决定，不再被 `VUS×1/sleep` 钉死在 ~160 rps。
- Job 名 `k6-loadtest`：`start-k3d.sh` 已把 `grafana/k6:0.52.0` 一并离线导入各节点；运行完自动保留日志（`ttlSecondsAfterFinished: 3600`）。
- 与 docker 版一致：开始前自动关闭网关限流（Actuator `POST /actuator/ratelimit {"enabled":false}`），结束后 `trap` 恢复，避免 429 淹没真实吞吐。
- 看结果：`kubectl -n cloud-platform logs job/k6-loadtest -f`；清理：`kubectl -n cloud-platform delete job k6-loadtest`。

#### 5.6.9 k8s 可观测性（Prometheus + Grafana）

把 docker 版可观测栈（`deploy/docker/observability/`，host 网络）镜像成 k8s 清单 `21-observability.yaml`，改为集群内 Service DNS 抓取，并为 k6 压测开启 Prometheus Remote Write。

```bash
kubectl -n cloud-platform apply -f deploy/kubernetes/21-observability.yaml
```

包含：
- **Prometheus**（`prom/prometheus:main-distroless`，Service `prometheus:9090`）：抓取 `cloud-gateway:8080 / cloud-job` 等 `/actuator/prometheus`；启动参数带 `--web.enable-remote-write-receiver`，接收 k6 推送的压测指标。
- **Grafana**（`grafana/grafana:11.1.0`，Service `grafana:3000`，admin/admin）：通过 provisioning 自动挂载 Prometheus 数据源 + 两个仪表盘（`k6-load-test`、`cloud-platform-overview`）。
- **补一个 `cloud-job` Service**（8084）：`cloud-job` 原只有 Deployment 无 Service，这里补上供 Prometheus 抓取。

访问（非侵入式，不改 k3d 端口映射，避免重建集群）：
```bash
kubectl -n cloud-platform port-forward svc/grafana 3000:3000     # 浏览器 http://localhost:3000
kubectl -n cloud-platform port-forward svc/prometheus 9090:9090    # http://localhost:9090
```
> 若想用 k3d 宿主端口（如 `30909`/`30090`）直接访问，可在 `start-k3d.sh` 的 `CREATE_ARGS` 加 `-p "30909:9090@loadbalancer" -p "30090:3000@loadbalancer"` 后重建集群；否则用上面的 port-forward 即可。

压测联动：k6 把指标推给集群内 Prometheus：
```bash
K6_PROMETHEUS_RW_SERVER_URL=http://prometheus:9090/api/v1/write bash test/loadtest/k8s/start-loadtest-k8s.sh mixed
```
推完后 Grafana 的 `k6-load-test` 仪表盘即可看到 VU/QPS/延迟/错误率曲线。

> 镜像离线：Prometheus/Grafana 已加入 `start-k3d.sh` 导入清单（与业务镜像一起离线导入各节点）；本机缺镜像时仅提示 skip，不影响业务集群。



#### 5.6.10 docker 与 k8s 组件对照（功能全复现）

docker 全栈（`start-docker.sh`：中间件 + 业务 + 边缘 Nginx + 可观测/治理）已在 k8s 逐一复现：

| docker 组件 | k8s 等价 | 清单 / 脚本 |
|------|------|------|
| 中间件 MySQL/Kafka/Nacos/Redis/Zipkin | 同名 Deployment+Service | `02-middleware.yaml` |
| 业务 gateway/user/order/consumer/job | 同名 Deployment+Service（stdout 日志） | `10~14`（含 `13-consumer-service.yaml`） |
| 边缘 Nginx（80→gateway，健康检查；不做 rate limit） | `edge` Deployment+Service（端口 80，ClusterIP） | `23-edge.yaml` |
| 压测 k6（docker: bridge+host.docker.internal 经宿主地址，非 loopback；k8s: Job 打 Service DNS） | k6 作为 Job 跑进集群，打 `cloud-gateway:8080`（Service DNS，生产姿态） | `test/loadtest/k8s/start-loadtest-k8s.sh`（从 `test/loadtest/script/` 生成 `k6-scripts` ConfigMap，并 apply `deploy/kubernetes/30-loadtest-k6.yaml`） |
| Prometheus（抓 `/actuator/prometheus`） | Prometheus（抓集群内 Service DNS，开 remote-write-receiver） | `21-observability.yaml` |
| Grafana（admin/admin + 仪表盘） | Grafana（provisioning 挂载数据源与 2 个仪表盘） | `21-observability.yaml` |
| Loki + Promtail（落盘文件采集） | Loki + Promtail（kubernetes_sd 采容器日志，CRI 解析） | `22-logging.yaml` |
| Sentinel Dashboard（8858） | 同名 Deployment+Service；业务服务经 `platform-config` 自动注册 | `24-sentinel.yaml` + `01-configmap.yaml` |

访问（均非侵入式，不改 k3d 端口映射，避免重建集群）：
```bash
kubectl -n cloud-platform port-forward svc/edge 8080:80        # 边缘入口，等价 http://localhost/
kubectl -n cloud-platform port-forward svc/grafana 3000:3000   # admin/admin
kubectl -n cloud-platform port-forward svc/prometheus 9090:9090
kubectl -n cloud-platform port-forward svc/loki 3100:3100
kubectl -n cloud-platform port-forward svc/sentinel 8858:8858  # sentinel/sentinel
```
> 日志视图：Grafana → Explore → 选 Loki 数据源，查询 `{namespace="cloud-platform"}`；Prometheus 指标同理在 Explore 选 Prometheus。
> 若要用 k3d 宿主端口直接暴露（如边缘 30070、grafana 30090、prometheus 30909、sentinel 30858），在 `start-k3d.sh` 的 `CREATE_ARGS` 加对应 `-p "宿主:集群@loadbalancer"` 后重建集群即可。

### 5.7 Kubernetes Web UI（Headlamp，管理集群）

> 官方 Kubernetes Dashboard 已 **deprecated / 不再维护**，且 v3 起仅支持 Helm 安装；官方推荐改用 **Headlamp**（CNCF 项目，持续维护、单镜像、`kubectl apply` 即可、自带 in-cluster 鉴权）。本工程以 Headlamp 作为“管理 k8s”的 Web 控制台。

- 部署（一键流程加 `--with-webui`，或单独跑）：
  ```bash
  bash deploy/kubernetes/start-webui.sh                 # Headlamp
  bash deploy/kubernetes/start-webui.sh --with-metrics  # 同时部署 metrics-server（CPU/内存图表需要）
  # 或起集群时一并部署： bash deploy/kubernetes/start-k3d.sh --with-webui
  ```
- 访问：
  ```bash
  kubectl -n headlamp port-forward svc/headlamp 8080:80
  # 浏览器打开 http://localhost:8080
  ```
- 鉴权：Headlamp in-cluster 模式用 ServiceAccount 自动鉴权，**打开即用，无需手动 token**；脚本已为 `headlamp` SA 绑定 `cluster-admin`，可完整管理（deploy / edit / exec / logs / 查看资源）。
- 能力：工作负载、服务、配置、事件、日志、终端（exec）、资源拓扑；配合 `--with-metrics` 显示 CPU/内存图表。
- 离线：脚本 apply 后会打印实际镜像 tag，执行 `docker pull <tag> && k3d image import <tag> -c cloud-platform` 即可离线运行；也可把官方清单缓存为 `deploy/kubernetes/25-webui.yaml`（脚本优先用本地文件，apply 时不再依赖外网）。
- **在 Headlamp 里触发 k6 压测**：装了 k6-operator（`start-k3d.sh --with-k6-operator`）后，左侧 **Custom Resources → k6.io / TestRun → [+ Create]**，把 `test/loadtest/k6-operator/testrun-example.yaml` 贴进 YAML 编辑器点 **Create** 即可（等价于 `kubectl apply`）。测试在集群内自托管运行、数据不出集群，跑完在 **Grafana → k6 Load Test** 面板看曲线。**扩/缩业务副本**仍走 Headlamp 的 `Workloads → Deployments → Scale`（k6 Operator 只跑压测，不碰副本）。整条“扩副本 + 触发压测 + 看指标”闭环全在 UI 里完成，无需上 Grafana Cloud。

### 5.8 弹性与高可用（HPA / PDB / ResourceQuota / 启动探针）

> 默认**不部署**：本工程压测哲学是“纯测量、手动 `kubectl`/Headlamp 扩副本”（§6.2），HPA 自动伸缩会与手动 `scale` 互相覆盖。要启用生产级弹性，起集群时加 **`--with-governance`**，它一次性装好 `metrics-server + HPA + PDB + ResourceQuota + LimitRange`（`40~44` 清单）。测量期间若需固定副本：先 `kubectl delete hpa --all -n cloud-platform` 释放手动控制，或不加该 flag。

- **启动探针（startupProbe，已默认生效）**：`gateway/user/order/consumer/cloud-job` 五个 Deployment 均已加 `startupProbe`（`/actuator/health/liveness`，宽限 300s = 10s×30）。Spring Boot 冷启动慢，避免 readiness/liveness 在启动期误杀 Pod（已有的 readiness/liveness 探针保持不变）。
- **HPA（`40-hpa.yaml`）**：对 `gateway / user-service / order-service / consumer-service` 四无状态服务按 **CPU 平均利用率 70%** 自动伸缩，`minReplicas=2`、`maxReplicas=4`（与 Deployment 默认副本、压测 1-4 上限一致）；`cloud-job` 为单副本定时任务不纳入。`scaleDown` 稳定窗口 300s 避免抖动。依赖 metrics-server。
- **PDB（`42-pdb.yaml`）**：四个无状态服务各设 `PodDisruptionBudget`（`minAvailable: 1`），节点维护/驱逐（drain）时至少保 1 个 Pod 可用；`cloud-job` 单副本不设置（否则完全阻止驱逐）。
- **ResourceQuota（`43-resourcequota.yaml`）+ LimitRange（`44-limitrange.yaml`）**：`cloud-platform` 命名空间 `pods` 上限 40，并启用 cpu/memory 配额（`requests.cpu=12` / `limits.cpu=32`、`requests.memory=20Gi` / `limits.memory=32Gi`，为演示级头部余量，生产可按真实容量收紧）。K8s 在启用 cpu/memory 配额后要求「每个容器都声明 requests/limits」，中间件（`02`）、edge（`23`）、业务（`10~14`）、可观测（`21~24`）均已补 `resources`；k6 Job（`30`）、k6-operator runner/starter（`31`）等临时 Pod 由 `44-limitrange.yaml` 自动补默认 `requests/limits`（cpu 100m/512Mi、memory 128Mi/512Mi）——既满足配额准入，又不改 vendored 的 `31` 清单。

## 6. 验证与测试

前置（已按 §5 拉起服务）后，逐层验证业务链路：

```bash
# 创建用户
curl -X POST http://localhost:8080/api/user -H 'Content-Type: application/json' \
     -d '{"username":"tom","nickname":"Tom","email":"tom@example.com"}'
# 创建订单（触发 Feign 调用 + Kafka 事件）
curl -X POST http://localhost:8080/api/order -H 'Content-Type: application/json' \
     -d '{"userId":1,"amount":99.99}'
# 查询用户（order_count 已 +1）
curl http://localhost:8080/api/user/1
```

Redis 缓存验证：

```bash
# 访问用户后，user-service 已将 user:1 写入 Redis（JSON）
docker exec cloud-redis redis-cli get user:1   # 返回用户 JSON
```

熔断 / 限流验证（网关层；以下示例以 image / 容器模式为例，进程模式需改为 `kill` 对应 java 进程）：

```bash
# 限流：1 秒内连发 120 次订单请求，超出 100 次/秒（突发 200 内部分放行）的部分返回 429
for i in $(seq 1 12); do
  curl -s -o /dev/null -w "%{http_code} " -X POST http://localhost:8080/api/order \
    -H 'Content-Type: application/json' -d '{"userId":1,"amount":9.9}'
done; echo

# 熔断：停止 user-service 后，order-service 调用走 UserClientFallback 降级
docker stop cloud-user-service
curl -s -X POST http://localhost:8080/api/order -H 'Content-Type: application/json' \
  -d '{"userId":1,"amount":9.9}'     # 返回 SERVICE_UNAVAILABLE（降级结果）
docker start cloud-user-service
```

链路追踪验证（Zipkin）：

```bash
# 一键脚本自带端到端验证 [7]：创建订单后查询 Zipkin 已注册服务与 gateway 最近 trace
bash deploy/docker/services/start-services.sh

# 手动查 Zipkin 已注册的服务名
curl -s http://localhost:9411/api/v2/services
# => ["cloud-gateway","cloud-job","consumer-service","order-service","user-service"]

# 按服务名查最近 trace（traceId 在跨服务调用中保持一致，parentId 串联上下游）
curl -s "http://localhost:9411/api/v2/traces?serviceName=cloud-gateway&limit=3" | head -c 800
```

浏览器打开 **http://localhost:9411**（Zipkin UI），按 `serviceName` 或 `traceId` 即可看到完整调用链火焰图。

### 6.1 服务压测（k6）

`test/loadtest/docker/` 提供基于 k6 的压测，指标经 k6 的 `experimental-prometheus-rw` 输出，通过 **Prometheus Remote Write** 直接推送进现有 Prometheus（docker 形态 k6 经 `host.docker.internal:9090/api/v1/write`、k8s 形态经集群内 `prometheus:9090/api/v1/write`），在 Grafana **k6 Load Test** 面板统一观察——**无需新增基建**，复用 §5.4 的可观测栈（Prometheus 已开 `--web.enable-remote-write-receiver`）。

**k6 镜像部署**：k6 以官方镜像 `grafana/k6:0.52.0` 容器化运行（无需在宿主安装 k6 二进制）。`start-loadtest-docker.sh` 通过 `docker compose -f deploy/docker/loadtest/docker-compose.yml run --rm k6 ...` 临时拉起容器跑压测，`run` 完即退出（**非常驻服务**）；容器走 bridge + `extra_hosts(host.docker.internal:host-gateway)`，以"宿主地址" `http://host.docker.internal:8080` 打网关（非容器自身 loopback，不再用 `network_mode: host`）。首次运行 `docker compose run` 会自动拉取镜像，需预拉可执行 `docker pull grafana/k6:0.52.0`。k6 是**独立的 ad-hoc 压测工具**，不随 `start-docker.sh` 主流程启动、也不在可观测栈中常驻——须先按 §5 / §5.4 拉起业务服务与可观测栈后，再单独执行本压测。

> **寻址与生产姿态（重要）**：压测的本质是"独立加压机打真实入口，绝不打自身 loopback"。三种形态的 `BASE_URL` 寻址：
> - **proc** → `http://localhost:8080`：k6 与被测网关**同机**，只能取宿主 loopback，属**单主机 dev/demo 形态**（生产应避免同机争抢资源）。
> - **docker** → `http://host.docker.internal:8080`：k6 容器（bridge + `host.docker.internal:host-gateway`）以**宿主地址**访问宿主上的网关——模拟"独立加压机打宿主服务"，**非容器自身 loopback**。
> - **k8s** → `http://cloud-gateway:8080`：k6 作为 Job 跑进集群，以**集群内 Service DNS** 打真实服务——这是**生产参考姿态**。
> 真实多主机生产环境：k6 跑在独立加压机，把 `BASE_URL` / `K6_PROMETHEUS_RW_SERVER_URL` 覆盖为 **Ingress / LB 域名**（docker 默认 `host.docker.internal`、k8s 默认 Service DNS 都只是单集群就近寻址，并非生产公网入口）。

前提：① 业务服务已起（§5，网关 `:8080` 可访问）；② 可观测性栈已起（§5.4，Prometheus 开启 Remote Write Receiver）。

```bash
# 下单全链路（POST /api/order -> Feign 调 user / Kafka 事件 / MySQL 写 / Redis）
bash test/loadtest/docker/start-loadtest-docker.sh order
# 用户查询（GET /api/user/{id}，首次走 DB、之后命中 Redis 缓存）
bash test/loadtest/docker/start-loadtest-docker.sh user
# 混合 80% 读 / 20% 写
bash test/loadtest/docker/start-loadtest-docker.sh mixed

# 梯度加压：调大 VUs / 时长
VUS=200 DURATION=120s bash test/loadtest/docker/start-loadtest-docker.sh mixed
```

脚本（`test/loadtest/script/`，proc / docker / k8s 三种形态共用唯一真源）：`order-flow.js`（下单链路）、`user-read.js`（用户查询）、`mixed.js`（混合，按 `name` 标签区分接口）。加压参数通过环境变量 `RATE`(目标 rps) / `VUS` / `MAXVUS` / `DURATION` / `BASE_URL` 覆盖（默认 `RATE=200` / `VUS=100` / `MAXVUS=1000` / `120s` / `http://localhost:8080`）；采用 `constant-arrival-rate`，吞吐由 `RATE` 直接决定，不再受 `VUS×1/sleep` 限制。

观察与闭环：
- Grafana → **k6 Load Test** 面板：VUs / QPS / p95·p99 延迟 / 错误率 / 各接口 QPS。
- 同时看 §8.1 的 JVM·HTTP 概览面板观察被压服务资源占用；结合 Zipkin（上节）定位慢调用、Loki 看错误日志（`{job="cloud-platform"}`）。
- **建议对比单实例（默认）与多实例（§5.2 扩展副本）下的 p99 与吞吐**，验证负载均衡收益。

> k6 指标走 Remote Write 推送（非抓取），因此 Prometheus 里**没有** `k6` 抓取 target；仅压测运行期间才能在 Grafana「k6 Load Test」面板看到数据，空闲时面板为空属正常。
> 注：k6 `0.52.0` 的 Prometheus 输出仅暴露**预聚合指标**——延迟只有 `p99`（无 p95 直方图，面板延迟图即 p99，单位秒），QPS/迭代为 `*_total` 计数器（面板已按此对齐）；指标带 `name`/`status`/`expected_response` 等标签，错误率由 `k6_http_reqs_total{expected_response="false"}` 占比推导。
> **压测放开限流（推荐）**：网关限流是**运行时动态开关**，压测前需放开，否则 `order` 路由 100/s 的限制会把真实吞吐淹没在 429 里。两种方式（详情见 §7.1）：
> - **首选 Nacos 配置项（§7.1.3）**：Nacos 控制台把 `cloud-gateway.yaml` 的 `gateway.ratelimit.enabled` 改为 `false` 并「发布」即放开（无需重启 / 不重建镜像），压测完改回 `true`。Nacos 是限流参数的权威源，生产化压测建议走这条。
> - **脚本自动（§7.1.4）**：`bash test/loadtest/docker/start-loadtest-docker.sh mixed`——脚本跑 k6 **前自动** `POST /actuator/ratelimit {"enabled":false}` 放开，`trap EXIT` 保证跑完（含异常）**自动恢复** `true`；镜像 / 进程模式走同一 HTTP 端点，无需区分、无需重启网关。

### 6.2 容量压测：业务服务 1-4 节点梯度压测与限流参数推导

容量规划的科学闭环是：**部署 → 梯度压测取得真实拐点 → 按实测容量留安全余量设限流 → 重压验证**。本节能直接用脚本跑出数据，并把"怎么从数据算出限流值"固化下来，避免拍脑袋。

#### 6.2.1 拓扑前提

- 压测从 **k6 Job（单 Pod = 单源 IP）** 经网关 `cloud-gateway`（默认 2 副本，Service LB）打到业务服务。
- 业务服务 `user-service` / `order-service` / `consumer-service` 默认各 **2 副本**，均可 `kubectl scale` 到 1-4。
- **关键陷阱**：SCG 限流是 **Redis 集中式 per-IP 令牌桶（100/s burst 200）**。k6 是单 Pod → 单客户端 IP，若压测时**不放开限流**，整轮会被钉死在 100/s，永远测不到真实容量。故压测脚本（`start-loadtest-k8s.sh`）已在跑前自动 `enabled:false`、跑完 `trap` 自动恢复。

#### 6.2.2 压测脚本与参数（已保存）

| 脚本 | 作用 |
|---|---|
| `test/loadtest/run-loadtest.sh <service...> <replicas(期望)...> [--scenario S] [--rates R...] [--vus N] [--maxvus N] [--duration S]` | **纯测量，不扩容，服务是纯参数**：`<service>` 是任意业务 Deployment 名（如 `user-service`，脚本不认识具体服务、无写死列表），读其实际副本数、校验与声明 `<replicas>` 一致后，对网关跑 RATE 梯度加压；逐档保存 k6 日志 + 追加汇总行。扩容交 Headlamp UI / `kubectl scale`（编排层，见下）。**单档与全量同一入口**：`<replicas>` 给多个即逐档测（每档需先扩好）。**Grafana 实时可见**：检测到集群内 `prometheus` Service 时自动开启 k6→Prometheus Remote Write，压测进行中即可在 Grafana「k6 Load Test」面板看 VU/QPS/延迟/错误率曲线（不可用时自动退化，仅落本地日志）。**后端自动探测**：装了 k6-operator（`start-k3d.sh --with-k6-operator`）时改用 **TestRun**（自托管、可 Headlamp UI 触发 `Custom Resources → TestRun → Create`），否则回退到手写 k8s Job；用 `K6_BACKEND=operator|job` 可强制。 |
| `test/loadtest/results/` | 每档完整 k6 日志 `<svc>-r<实际副本>-<scenario>-R<rate>-<ts>.log` + `INDEX.md` 汇总表 |

**默认参数（可被环境变量或 `--flags` 覆盖）**：

| 参数 | 默认 | 含义 |
|---|---|---|
| `RATE` 梯度 | `200 500 1000 2000` | 每档目标稳态 RPS（乘 VUS 前）；`--rates 500 1000 1500` 覆盖 |
| `VUS` | 500 | 稳态并发虚拟用户；`--vus N` 覆盖 |
| `MAXVUS` | 2000 | 爬坡峰值并发；`--maxvus N` 覆盖 |
| `DURATION` | 120s | 每档持续时长；`--duration S` 覆盖 |
| `service` | 必填 | 任意业务 Deployment 名（如 `user-service`），可给多个（空格分隔）；脚本**不校验业务语义**，仅作 `kubectl get deploy/$service` 目标，不存在即报错。新增/改名服务无需改脚本 |
| `replicas`（期望） | 必填 | `1-4`，可给多个（空格分隔）；脚本**只读实际副本并校验是否等于此值**，不匹配则报错退出（提示先用 Headlamp / kubectl scale）。不再主动扩容 |

**扩容外置（重要，落实 §6.2 职责分离）**：本脚本**只测量、不扩容**。每档期望副本数请先用 Headlamp UI（`Workloads → Deployments → $service → Scale`）或 `kubectl scale` 设好；脚本读实际副本并校验一致后才压测，避免测错档、且跑完不留拓扑尾巴。多档全量用下面 for 循环（编排层）逐档扩 + 测。

**运行示例**：

```bash
bash test/loadtest/run-loadtest.sh --help          # 查看完整用法

# 单档：先用 Headlamp/kubectl 把 user-service 扩到 3 副本，再测（脚本校验实际=3 后才跑）
kubectl -n cloud-platform scale deploy/user-service --replicas=3
bash test/loadtest/run-loadtest.sh user-service 3

# 子集：只跑 order-service 在 2 副本下、RATE 梯度 500 1000 1500（先扩到 2）
kubectl -n cloud-platform scale deploy/order-service --replicas=2
bash test/loadtest/run-loadtest.sh order-service 2 --rates 500 1000 1500

# 全量完整压测：user/order 各 1-4 副本（扩容在编排层，脚本保持纯净；服务名即 Deployment 名）
for svc in user-service order-service; do
  for r in 1 2 3 4; do
    kubectl -n cloud-platform scale deploy/$svc --replicas=$r
    kubectl -n cloud-platform rollout status deploy/$svc
    bash test/loadtest/run-loadtest.sh $svc $r
  done
done
```

每跑完一档，`results/INDEX.md` 追加一行（见下模板）；每档完整 k6 输出落盘到 `results/*.log`，过程可审计、可复现。

**结果汇总表模板（实跑后填充）**：

| timestamp | service | replicas | scenario | RATE | measured_rps | failed% | p95 | p99 | notes |
|---|---|---|---|---|---|---|---|---|---|
| 2026-07-26T10:00:00 | user | 1 | user | 200 | 190/s | 0.00% | p(95)=120ms | p(99)=210ms | |
| 2026-07-26T10:05:00 | user | 1 | user | 500 | 210/s | 1.80% | p(95)=480ms | p(99)=900ms | 拐点：>200 开始失败 |
| 2026-07-26T10:20:00 | user | 2 | user | 1000 | 980/s | 0.10% | p(95)=150ms | p(99)=300ms | |
| … | | | | | | | | | |

> 判读：对给定副本数 r，**failed%<0.01 且 p95 在 SLO 内（user<300ms / order<500ms）的“最大 RATE”即该副本数下的可持续容量 C(r)**。

#### 6.2.3 Kafka 异步消费端（如 consumer-service）

脚本对所有服务一视同仁（服务是纯参数），业务特性由调用方把握。`consumer-service` 不直接接 HTTP，扩副本改变的是 **Kafka 消费吞吐**而非网关 RPS——测法上用 `--scenario order` 制造 Kafka 写入负载、在 Grafana 看消费 lag，而非盯网关 RPS。示例：

```bash
# 扩 consumer 到 N 副本（Headlamp UI 或 kubectl；脚本纯测量，不代劳）
kubectl -n cloud-platform scale deploy/consumer-service --replicas=N
kubectl -n cloud-platform rollout status deploy/consumer-service
# 用 order 链路制造 Kafka 写入负载（默认梯度），脚本校验实际=N 后测量
bash test/loadtest/run-loadtest.sh consumer N
```

判读指标改为 **Kafka 消费滞后（lag）与 consumer Pod CPU**：在 Grafana 看 `kafka_consumergroup_lag` / consumer 容器 CPU；在峰值 order 速率下 lag 应收敛（不持续增长）即为该副本数足够。这条不进 `INDEX.md` 的 RPS 列，单独记 notes。

#### 6.2.4 由压测结果推导限流参数（核心）

记 **C(r)** = 服务在 r 副本下的可持续容量（§6.2.2 判读所得，单位 RPS，聚合值）。推导分五步：

**① 找拐点** —— 已得 C(r)（梯度里 failed%<1% 且 p95 达标的最大 RATE）。

**② 看扩展效率** —— `eff = C(2r) / C(r)`：

- `eff ≈ 2`：该服务是瓶颈，**扩副本线性有效**；限流阈值应随副本数**等比放大**（见④）。
- `eff << 2`（如 1.1）：瓶颈在**下游**（MySQL / Redis / Kafka / 网关自身），继续扩该服务无意义；先扩容或优化下游，限流上限直接按当前 C(r) 钉死。

**③ 设 SCG 路由限流（per-IP，Redis 令牌桶）** —— 目的=防单客户端刷爆 + 给下游留余量：

```
replenishRate ≈ C(r) / N_clients × 安全系数
```

- `N_clients`：预期并发不同客户端数（估算 10~50）。例：C(2)=980，N_clients=20 → 49/s/IP，取 50；下限保底（如 ≥20/s）避免误杀正常重客户端。
- **务必**：压测时 `enabled:false`（脚本已自动），否则单 k6 IP 被钉 100/s，C(r) 测不出来。
- 套用：`POST /actuator/ratelimit {"replenishRate":50,"burstCapacity":100}` 或 Nacos `gateway.ratelimit.*` 热推（无需重启，`@RefreshScope`）。

**④ 设 edge 全局限流（若恢复，见 §5.5 讨论）** —— edge 在 SCG 之前，阈值必须落在：

```
Σ_route C(r)  ≤  edge_global  ≤  gateway_tier_capacity
```

- 下界：≥ 各业务 C(r) 之和，避免误杀合法聚合流量。
- 上界：`gateway_tier_capacity` = 网关副本数 × 单网关实例容量（另测；本工程网关默认 2 副本）。即 edge 保护 SCG 处理层不被淹没，但放行能力不超过 SCG 能处理的聚合量。
- edge 限流是**聚合**限流、SCG 是 **per-IP** 限流，二者维度不同、不冲突：edge 守总量，SCG 守单体。

**⑤ 安全系数与闭环验证** —— 运行阈值取第③④步上限的 **70%~80%**（留 GC / 网络抖动 / 副本重排余量）；套用后**重跑压测且限流 `enabled:true`**，确认 `failed%<1%`、p95 达标，形成闭环。

**示例（填入上表实测值后）**：设 user-service 各副本实测 C(1)=210、C(2)=980、C(4)=1900（eff≈2，说明 user 是瓶颈、扩副本有效）。

- SCG per-IP：`C(2)/20 × 0.8 = 980/20×0.8 ≈ 39 → 取 50/s`（burst 100）。
- edge 全局（若恢复）：下界 `Σ C(r)` 取当前峰值业务聚合 ≈ 1900（user 4 副本）+ order 聚合，上界 `gateway_tier_capacity`（假设 2 副本网关各 1500 → 3000）；取 `edge_global = 2500r/s burst 5000`（聚合上限 80% 安全），且 `2500 ≥ 1900` 不误杀。
- 验证：`enabled:true` 重跑 `RATE=1900` 的 user 档，failed% 应 <1%。

> 注意：本工程当前 edge **未设限流**（§5.5 决定限流由 SCG 负责）；若按 §5.5 结论在 edge 加回全局限流，阈值即按 ④ 取值，并同步 docker `nginx.conf` 与 k8s `23-edge.yaml`。

## 7. 防护与治理组件

网关 / 服务的防护与治理能力各自独立成节，便于持续补充（后续可加 Sentinel、灰度、防刷等小节）。**单一信息源**：本节的组件用法为权威描述，其它章节仅做引用。

### 7.1 网关限流（运行时动态开关）

> **核心目标**：压测 / 演练 / 应急时**随时放开或调高限流，无需重启网关、更不重建镜像**。

网关 `order` 路由的 Redis 令牌桶限流被设计为**运行时可改写**的开关：参数来自一个可变 bean，过滤器每个请求实时读取，因此改动即时生效。

#### 7.1.1 默认阈值与维度

- 默认 **每 IP 每秒 100 次、突发 200**（`replenishRate=100` / `burstCapacity=200` / `requestedTokens=1`）——演示级合理值，生产按容量收紧。
- 维度：`KeyResolver=remoteAddrKeyResolver`（按客户端 IP 限流）。
- `enabled=true`（默认）按阈值限流；`enabled=false` 直接放行（不访问 Redis、不返 429）。

#### 7.1.2 实现组成（代码位置）

| 类 / 文件 | 职责 |
|---|---|
| `cloud-gateway/.../config/RateLimitSettings` | 动态配置 bean：`@Component @RefreshScope @ConfigurationProperties("gateway.ratelimit")`，字段 `enabled` / `replenishRate` / `burstCapacity` / `requestedTokens`（默认值写在 Java 字段里，**不要用 `${ENV:default}` 占位符**，否则 `@RefreshScope` rebind 时占位符不重新解析，Nacos 推送失效）；`@RefreshScope` 使其能被 Nacos 配置中心动态推送刷新 |
| `cloud-gateway/.../config/RateLimitController` | Actuator 端点 `/actuator/ratelimit`（`@RestControllerEndpoint(id="ratelimit")`）：`GET` 查当前配置，`POST` 运行时改写 |
| `cloud-gateway/.../config/RateLimitGatewayFilterFactory` | 重写的限流过滤器，包装内置 `RequestRateLimiter`：**每个请求实时读 `RateLimitSettings`**，`enabled=false` 直接放行；`true` 时按当前路由 id 写入 Redis 令牌桶配置后委托内置限流器，与 YAML 原生等价 |

配置（`cloud-gateway/src/main/resources/application.yml` 仅暴露端点；`gateway.ratelimit.*` **不写在此处**，避免与 Nacos 同前缀竞争优先级，Nacos 才是权威源）：

```yaml
# application.yml 中 gateway 段只保留 security 等，ratelimit 不写死：
# gateway:
#   ratelimit:        # ← 故意不在此出现，默认值由 RateLimitSettings.java 字段提供
#     enabled: true
#     ...

management:
  endpoints:
    web:
      exposure:
        include: health,info,gateway,prometheus,ratelimit   # 必须暴露 ratelimit 端点
```

#### 7.1.3 通过 Nacos 配置中心管理（首选）

网关已接入 Nacos 配置中心（`spring.config.import: optional:nacos:cloud-gateway.yaml`），`RateLimitSettings` 是 `@RefreshScope @ConfigurationProperties("gateway.ratelimit")`，因此**把限流开关作为 `cloud-gateway.yaml` 的一个配置项，在 Nacos 控制台修改并发布即动态生效，无需重启 / 不重建镜像**——无需依赖 Actuator 端点。

在 Nacos 控制台（http://localhost:8849）创建 / 编辑 **Data ID = `cloud-gateway.yaml`**、**Group = `DEFAULT_GROUP`**、**格式 = `yaml`**，加入限流段：

```yaml
gateway:
  ratelimit:
    enabled: false          # 改为 false 并"发布"→ 立即放开限流（不访问 Redis、不返 429）
    replenishRate: 100      # 每 IP 每秒补充令牌数
    burstCapacity: 200      # 突发容量（须 ≥ replenishRate）
    requestedTokens: 1
```

- 修改任意字段后点「发布」，Nacos 推送 `@RefreshEvent` → Spring Cloud `ConfigurationPropertiesRebinder` 重新绑定 `RateLimitSettings`，**下一个请求即生效**。
- **如何确认推送真的生效（日志）**：网关日志会打印两处标记，按此排查——
  - `RefreshEvent` 到达网关：`[ratelimit-refresh] RefreshEvent received (source=...)；rebound gateway.ratelimit -> enabled=..., replenishRate=..., burstCapacity=..., requestedTokens=...`（由 `RateLimitRefreshLogger` 监听 `org.springframework.cloud.endpoint.event.RefreshEvent` 输出）。**改了 Nacos 却看不到这行 = 推送没到网关**（检查 namespace / dataId / 网络 / `refresh-enabled`）。
  - `RateLimitSettings` 被重建绑定：`[ratelimit] RateLimitSettings (re)bound -> enabled=...`（每次 `@RefreshScope` rebind 都会打印，含启动首绑）。
  - 之后 `GET /actuator/ratelimit` 也会返回新值，与日志一致。
- **生效前提（重要）**：`application.yml` 里**不要写 `gateway.ratelimit.*` 字面值，也不要用 `${ENV:default}` 占位符**，更不能向容器/进程注入 `GATEWAY_RATELIMIT_*` 环境变量——`@RefreshScope` rebind 时，这些同名分量都会以 `gateway.ratelimit.*` 的来源参与解析并**优先级胜出**，表现为"RefreshEvent 触发了、日志也打了，但值仍是本地/环境变量旧值（永远 true）"。当前 `application.yml` 已不写该段、docker-compose 也已移除 `GATEWAY_RATELIMIT_*`，默认值由 `RateLimitSettings` 的 Java 字段提供；Nacos 推送才始终是权威值。
- **优先级（权威源）**：Nacos 配置 > Actuator 端点临时修改 > `RateLimitSettings` 的 Java 字段默认值。即 Nacos 推送会覆盖端点设的值；Actuator 端点适合本地无 Nacos 控制台或应急临时调整，但下次 Nacos 推送会把它覆盖回 Nacos 的值。
- 若 Nacos 中尚未建 `cloud-gateway.yaml`，则回退到 `RateLimitSettings` 的 Java 字段默认值（`enabled=true` 等，`optional:` 保证不报错）；此时可用 Actuator 端点（§7.1.4）做动态开关。

#### 7.1.4 运行时操作（Actuator 端点，便捷 / 应急）

```bash
# 查当前配置
curl http://localhost:8080/actuator/ratelimit
# => {"enabled":true,"replenishRate":100,"burstCapacity":200,"requestedTokens":1}

# 放开限流（压测 / 演练）：直接放行，不访问 Redis、不返 429
curl -X POST http://localhost:8080/actuator/ratelimit \
     -H 'Content-Type: application/json' -d '{"enabled":false}'

# 恢复限流
curl -X POST http://localhost:8080/actuator/ratelimit \
     -H 'Content-Type: application/json' -d '{"enabled":true}'

# 仅调高阈值（不关开关）：每 IP 200/s、突发 400
curl -X POST http://localhost:8080/actuator/ratelimit \
     -H 'Content-Type: application/json' -d '{"replenishRate":200,"burstCapacity":400}'
```

> **约束**：`burstCapacity` 必须 ≥ `replenishRate`，否则 RedisRateLimiter 启动校验失败报错。端点已做兜底——若传入 `burstCapacity < replenishRate`，自动取 `burstCapacity = replenishRate`，不会让网关挂掉。
> 端点与 Nacos 写的是同一个 `RateLimitSettings` bean，只是便捷 / 应急通道；**正式限流参数以 Nacos 配置为准（§7.1.3）**，端点的临时改动会被后续 Nacos 推送覆盖。注意不要向容器/进程注入 `GATEWAY_RATELIMIT_*` 环境变量，它会以同名分量覆盖 Nacos（见 §7.1.3 生效前提）。

#### 7.1.5 与压测脚本集成（推荐，自动放开 + 恢复）

压测脚本 `test/loadtest/docker/start-loadtest-docker.sh` 在跑 k6 **前自动** `POST /actuator/ratelimit {"enabled":false}` 放开限流；`trap EXIT` 保证跑完（含异常）**自动** `{"enabled":true}` 恢复。镜像 / 进程模式走同一 HTTP 端点，**无需区分部署形态、无需重启网关**。

```bash
bash test/loadtest/docker/start-loadtest-docker.sh mixed   # 脚本自动放开→压测→自动恢复
```

> 端点不可用时脚本会告警并继续（此时仍可能被限流）。让动态开关生效的前提：网关用**本改动后的代码重新构建/启动一次**（一次性构建，之后运行期随便切，不再构建）。
> 若限流已由 Nacos 托管（§7.1.3），压测也可直接在 Nacos 控制台把 `gateway.ratelimit.enabled` 改为 `false` 放开、完事改回；脚本用端点放开属临时调整，会被后续 Nacos 推送覆盖回 Nacos 的值。

### 7.2 网关熔断（Resilience4j）

`user-service` / `order-service` 路由挂 Resilience4j 路由级熔断（`name: order-service`，`fallbackUri: forward:/fallback`）：被路由的实例**全部不可用**时，网关直接 fallback，不再穿透到已宕机的下游，避免雪崩。

- 触发：下游无健康实例（如 `docker stop cloud-user-service`）→ `POST /api/order` 命中 `/fallback`，返回降级结果（`SERVICE_UNAVAILABLE`）。
- 恢复：下游实例恢复注册（Nacos 约 30s 重新发现）后，熔断自动半开→闭合，恢复正常转发。
- 与 §7.1 限流配合：限流在熔断之前（先限流后熔断），两者串行作用于 `order` 路由。

### 7.3 网关鉴权（JWT）

`cloud-gateway` 的 `AuthGlobalFilter` 全局鉴权过滤器（HS256），默认 `gateway.security.enabled=false` 关闭以保持演示可用。

- 生产启用：`--gateway.security.enabled=true --gateway.security.secret=<强密钥>`，或写入 Nacos 配置。
- 建议认证服务签发、网关只验签（RS256）。
- 详细启用方式见 §8.1 工程化增强表（JWT 鉴权行）。

### 7.4 （预留）Sentinel / 其它治理能力

- Sentinel 依赖已引入、Dashboard 随可观测栈一键拉起（§8.2），可在本节补充「Sentinel 规则可视化配置」小节。
- 后续可扩展：灰度路由、防刷、热点参数限流等——每类治理能力按 §7.1~§7.3 的「代码位置 + 配置 + 运行时操作」结构补一节即可。

## 8. 工程化增强与生产化建议

### 8.1 已落地的工程化增强（如何启用）

| 能力 | 代码位置 | 启用方式 |
|---|---|---|
| 网关 JWT 鉴权 | `cloud-gateway/.../security/AuthGlobalFilter` + `JwtUtil` | `gateway.security.enabled=true`（yml/env），并提供 `gateway.security.secret` |
| Prometheus 指标 | 各服务 `micrometer-registry-prometheus` + `/actuator/prometheus`（服务须用 **JDK17** 构建，默认 JDK26 编译报错） | 启动 observability 栈：`cd deploy/docker/observability && docker compose up -d prometheus grafana loki promtail`（host 网络模式，不含未拉取的 Sentinel）；访问 `http://localhost:9090` 看 targets 全 `up` |
| Grafana 看板 | observability 栈 | `http://localhost:3000`（admin/admin） |
| SpringDoc 文档 | 各服务 `springdoc-openapi-*` | 各服务 `/swagger-ui.html`（如 `http://localhost:8081/swagger-ui.html`）；网关发现路由 `http://localhost:8080/user-service/v3/api-docs` |
| Kafka 消费幂等 | `user-service/.../OrderCreatedConsumer` | 默认生效（依赖 Redis） |
| Sentinel 规则（仅预留，未落地） | `spring-cloud-starter-alibaba-sentinel`（依赖已引入，但无 `@SentinelResource` 埋点、未配 `spring.cloud.sentinel.transport.dashboard`、Dashboard 未拉起） | 完整落地需：①业务方法加 `@SentinelResource`；②各服务 yml 配 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858`；Dashboard 镜像已随可观测栈一键拉起（见 §5.4）。详见 §8.2 |
| 集中日志 | Loki + Promtail（observability，host 网络） | 启动后到 Grafana 切 Loki 数据源查 `{job="cloud-platform"}`；Promtail 采集宿主 `/tmp/*.log`（含 `user-service-8081.log`、`cloud-gateway.log` 等） |
| 链路追踪 | `common-tracing`（Micrometer Tracing + Brave + Zipkin reporter，不绑 servlet/webflux） | 各服务 `application.yml` 已开全量采样（`management.tracing.sampling.probability=1.0`）并上报 `http://localhost:9411/api/v2/spans`；**前置：Zipkin 中间件已起（§5.1）**，浏览器 `http://localhost:9411` 看调用链 |
| CICD | `.github/workflows/ci.yml` | 推送到 main/master 触发：JDK17 + `mvn package` + 上传 jar 产物 |

> **补充说明（表中若干能力的命令级细节）：**
> - **可观测性栈**（Prometheus / Grafana / Loki / Promtail，定义于 `deploy/docker/observability/docker-compose.yml`）：已实际拉起并验证（9 个实例 target 全 `up`、Loki 查到真实日志）。启动：`cd deploy/docker/observability && docker compose up -d prometheus grafana loki promtail`。注意：`network_mode: host`（容器直连宿主 Java 服务）、Prometheus 镜像标签以本地实际为准（如 `prom/prometheus:main-distroless`）、被观测服务须用 **JDK17** 构建（mvn 默认可能指向 JDK26 导致编译失败）。
> - **Sentinel Dashboard**（治理配套，与可观测性栈同在该 compose 中声明 service，已随 `start-observability.sh` / `start-docker.sh` 一键拉起）：服务配 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858` 即可可视化配流控/降级，控制台 http://localhost:8858（sentinel/sentinel）。
> - **网关 JWT 鉴权**：本地临时启用 `java -jar cloud-gateway.jar --gateway.security.enabled=true --gateway.security.secret=你的强密钥`（生产应写入 Nacos 配置）。

### 8.2 生产化建议（已落地 / 待办）

- **安全（已落地网关 JWT）**：`cloud-gateway` 新增 `AuthGlobalFilter` 全局鉴权过滤器（HS256），默认 `gateway.security.enabled=false` 关闭以保持演示可用；生产置 `true` 并指定强密钥 `gateway.security.secret`，建议认证服务签发、网关只验签（RS256）。Nacos 鉴权当前仍关闭（`NACOS_AUTH_ENABLE=false`），生产务必开启。
- **指标 + 看板（已落地并实际拉起）**：各服务引入 `micrometer-registry-prometheus`（由父 `cloud-service` 的 `<dependencies>` 声明并被子模块继承，各服务 pom 也显式重声明以锁定版本）；暴露 `/actuator/prometheus`。配套 `deploy/docker/observability` 以 **host 网络模式**提供 Prometheus(9090)+Grafana(3000)+Loki(3100)+Promtail，已实测 9 个实例（gateway + user×3 + order×3 + consumer + job，即 3 实例负载均衡规模下）抓取目标全部 `up`。Grafana 数据源（Prometheus/Loki，均 `localhost`）与 JVM/HTTP 概览看板已 provisioning。
- **集中日志（已实际拉起 Loki/Promtail）**：`observability` 栈含 Loki(3100) + Promtail，Promtail 挂载宿主 `/tmp` 并采集 `/tmp/*.log`（如 `user-service-8081.log`、`cloud-gateway.log`、`order-service-8088.log` 等）推送到 Loki；Grafana 切 Loki 数据源查 `{job="cloud-platform"}` 即可检索，已实测 `query_range` 返回真实业务日志。
- **链路追踪存储（建议）**：本地 Zipkin 用内存存储（演示级），生产建议 `STORAGE_TYPE=elasticsearch` 并独立部署。
- **熔断限流（Sentinel 依赖已引入，Dashboard 已随可观测栈拉起）**：各服务引入 `spring-cloud-starter-alibaba-sentinel`；`observability` 栈的 `sentinel-dashboard` 已声明并随 `start-observability.sh` / `start-docker.sh` 一键拉起（镜像 `bladex/sentinel-dashboard:1.8.6`，控制台 http://localhost:8858 sentinel/sentinel）。业务方法加 `@SentinelResource` 并配 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858` 即可可视化配流控/降级；与既有 Resilience4j（Feign/网关）互补。
- **Kafka 幂等（已落地）**：`user-service` 消费 `order-created` 时按 `orderNo` 用 Redis `setIfAbsent` 去重，避免重试/重平衡导致 `order_count` 重复累加。Kafka 生产端已开 `enable.idempotence=true`、消费端 `ack-mode=record` + 死信队列。
- **优雅上下线（已落地）**：所有服务 `server.shutdown=graceful` + `spring.lifecycle.timeout-per-shutdown-phase=30s`，滚动发布/K8s preStop 时不再接收新请求、等待在途请求完成。配合 `stop-docker.sh` 反向依赖序关闭（边缘→业务→可观测→中间件，中间件最后停）与 `down -t 35`（比应用 30s 多 5s 余量）形成完整优雅停机链路（详见 §5.4.3）；K8s 侧 `terminationGracePeriodSeconds` 须 ≥ 应用 30s。
- **API 文档（已落地 SpringDoc）**：各服务引入 SpringDoc，直访各服务 `/swagger-ui.html`（如 `http://localhost:8081/swagger-ui.html`）；经网关发现路由也可直达各服务 docs（如 `http://localhost:8080/user-service/v3/api-docs`）。
- **多环境（配置已支持）**：通过 `NACOS_NAMESPACE`（dev/test/prod）隔离配置与注册；Nacos 控制台建对应 namespace 即可。
- **定时任务多副本（待办）**：建议引入 ShedLock 或迁移至 XXL-Job。
- **中间件高可用（待办）**：生产使用 Operator / 云托管，当前 K8s 清单中间件为演示级单副本。
- **分布式事务（待办）**：跨服务强一致场景（扣库存/扣余额）建议引入 Seata（AT/TCC）或 Saga；当前订单/用户一致性靠 Kafka 最终一致。
- **去 Nacos 化（可选）**：可替换为 `spring-cloud-starter-kubernetes-client-all`，用 K8s Service 做发现、ConfigMap 做配置。

### 8.3 容灾方案（DR）

按「堵数据丢失(P0) → 去入口单点(P1) → 中间件高可用(P2) → 跨区多活(P3)」分层推进。

**P0 已落地（数据不丢，已实测）**
- **中间件持久化卷**：MySQL（原有 `mysql-data`）、Redis（`redis-data` + `appendonly yes` AOF）、Kafka（`kafka-data:/bitnami/kafka`）、Zookeeper（`zk-data:/bitnami/zookeeper`）均已挂命名卷；容器重建/重启不再丢数据（改动见 `deploy/docker/middleware/docker-compose.yml`）。`docker inspect` 已确认三卷挂载生效。
- **MySQL 定时备份**：`deploy/docker/middleware/backup-mysql.sh` 复用 `cloud-mysql` 容器做 `mysqldump` 压缩落盘 `./backups/`、保留 7 天，可接入 crontab 每日执行（脚本内附示例）。已实测生成 841K 备份。
- ⚠️ 代价说明：首次重建 `redis/zk/kafka` 会清空原容器内的演示数据（Redis 缓存、Kafka 历史消息），业务服务自动回源/重连，属可接受范围。

**P1 / P2 / P3（计划，待办，未实施）**
- **P1 去入口单点**：Gateway 在镜像模式为单容器（`network_mode: host` 下同机无法多实例，需改 bridge + 不同端口或走 K8s `replicas:2`）；Nginx `upstream` 挂多网关 + `health_check` 自动剔除；Nginx 自身单点靠 keepalived / 云 LB 做 VIP 漂移。
- **P2 中间件高可用**：Nacos 集群（≥3 节点）、MySQL 主从、Redis 哨兵、Kafka 多 broker + 副本因子 ≥2 + `min.insync.replicas`；单机 Docker 难做真集群，生产建议云托管 / K8s Operator（当前 K8s 清单中间件仍为演示级单副本）。
- **P3 跨区多活**：多可用区 K8s + `podAntiAffinity` 打散实例、数据跨区复制、定期恢复演练，并定义 RTO/RPO。

## 9. 项目特色

本工程在「多形态部署」「可移植性」「一体化编排」上做了系统性设计，是区别于一般 Demo、可直接作为落地参考的关键。

### 9.1 多形态部署（proc / docker / k8s）

同一份代码与配置，可在三种形态间切换，**无需为部署改业务代码**（仅 `MODE` / 启动脚本不同）：

| 形态 | 运行方式 | 中间件 | 外部入口 | 适用场景 |
|---|---|---|---|---|
| 进程 proc | 宿主 `java -jar` | Docker 容器（localhost 互通） | gateway :8080 | 本地调试、快速验证 |
| 镜像 docker | `docker compose` 容器（host 网络） | Docker 容器 | Nginx :80 → gateway | 单机完整栈、演示 |
| K8s k3d | k3d 集群 Pod（本地镜像 import） | 集群内 Pod（演示级无 PVC） | NodePort 30080 | 贴近生产、探针/ConfigMap 验证 |

- 三者共用 `build-images.sh` 构建的 `cloud/<name>` 镜像与同一套 `application.yml`；
- 进程 / 镜像靠 `MODE` 变量切换（§5.2）；K8s 走 `start-k3d.sh`（§5.5），`stop-k3d.sh` 即销毁重建，`start`+`stop` 循环等价于 reset（无需独立 reset 脚本）。

### 9.2 可移植性

本工程把"换机器即可复现、不被环境问题卡住"作为一等目标，在多处做了显式设计：

- **构建 JDK 锁版本（核心）**：根 pom 用 `maven-toolchains-plugin`（`require JDK 17`）+ 仓库内置 `.mvn/toolchains.xml` + `.mvn/maven.config`，让 `mvn` 自动用 JDK 17 的 `javac` 编译，**与运行 `mvn` 的 JDK 无关**。即使环境默认 JDK 是 26，编译依旧走 17，从根本上消除 Lombok 在更高 JDK 上的 `TypeTag :: UNKNOWN` 崩溃。JDK 17 缺失时构建**直接失败**而非悄悄退回错误版本；换机器只需改 `.mvn/toolchains.xml` 的 `<jdkHome>`。
- **统一构建入口**：`build-images.sh` 是所有镜像/打包的唯一入口，内部钉死 `JAVA_HOME`（进程模式 `java -jar`、非 toolchain 场景的兜底），与 toolchains 一致不冲突。
- **双运行形态零改配置**：业务服务同时支持「进程模式 `java -jar`」与「镜像模式 Docker 容器」，靠 `MODE` 变量切换，**同一份代码与配置**，容器用 `host` 网络直连宿主中间件，无需为不同部署改任何 `application.yml`。
- **Docker / K8s 双栈同源**：Docker 栈（`docker compose`）与 K8s 栈（`k3d` + 清单）共用同一套镜像与配置；k3d 栈的 `stop-k3d.sh` 即销毁重建（含数据），`start`+`stop` 循环即等价重置，无需独立 reset 脚本。
- **环境自检可预期**：§0 给出「环境准备」清单与一键自检命令，配合 CI（`.github/workflows/ci.yml`，JDK17 + `mvn package`）保证本地与流水线行为一致。

> 唯一与机器绑定的点：`.mvn/toolchains.xml` 的 `<jdkHome>` 是绝对路径（toolchains 机制本身限制）。这是"显式声明、失败可见"的取舍——宁可换机器改一行路径，也不要静默用错 JDK。

### 9.3 一体化编排与优雅停机

- 启动/停止脚本统一命名 `start-*.sh` / `stop-*.sh`，由 `start-docker.sh` / `stop-docker.sh` 按**依赖序**编排：中间件 → 业务 → 边缘 → 可观测；
- 停止按**反向依赖序**（先断入口流量，再停业务，中间件最后停），配合应用 `server.shutdown=graceful` + `lifecycle.timeout-per-shutdown-phase=30s` 与 `docker compose down -t 35`（多 5s 余量）形成完整优雅停机链路（§5.4.3），关闭期 DB/Kafka/Redis/Nacos 始终在线，避免 `Communications link failure` / Nacos 掉线。

### 9.4 构建与运行形态解耦

- `build-images.sh` 是唯一构建入口，钉死 `JAVA_HOME` 作兜底，镜像/进程双模式复用，避免"构建用的是哪个 JDK"这类隐性问题；
- 容器采用 `host` 网络直连宿主中间件，与应用配置默认的 `127.0.0.1` 一致，**同一份 `application.yml` 通吃三种形态**。

### 9.5 内置可观测与防护治理

- **可观测**：Prometheus / Grafana / Loki / Promtail 一键拉起，实测 9 实例 target 全 `up`、Loki 查到真实日志（§5.4、§8.1）；
- **防护治理**：网关 Resilience4j 路由级熔断 + Redis 限流、Feign 层降级、Kafka 消费幂等（§7）；
- **CICD**：`.github/workflows/ci.yml`（JDK17 + `mvn package` + 上传 jar）保证本地与流水线行为一致。
