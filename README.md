# cloud-platform — Spring Cloud 微服务平台

基于 Spring Boot 3.2 / Spring Cloud 2023 / Spring Cloud Alibaba（Nacos）的多模块微服务工程，支持模块单独打包、整体打包及 Kubernetes 部署。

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
├── cloud-job       :8084        定时任务服务（@Scheduled + Feign）
└── deploy
    ├── docker/
    │   ├── Dockerfile           通用镜像（ARG JAR_FILE）
    │   ├── build.sh             一键打包 + 构建 5 个业务镜像（供镜像模式 / K8s）
    │   ├── middleware/          start-middleware.sh + docker-compose.yml（MySQL/Kafka/Nacos/Redis/Zipkin）
    │   ├── services/            start-services.sh + docker-compose.yml（业务服务，双模式）
    │   └── observability/       start-observability.sh + docker-compose.yml（Prometheus/Grafana/Loki/Promtail）
    └── kubernetes/*.yaml        K8s 清单（中间件 + 业务服务）
```

### 架构图（字符画）

```
                              ┌──────────────┐
                              │   Client     │
                              └──────┬───────┘
                                     │ HTTP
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

1. 客户端 → 网关 `POST /api/order`：网关先做 **熔断 + 限流** 防护（Redis 限流、Resilience4j 熔断），再转发
2. order-service 通过 **Feign 隐式调用** user-service 校验用户（Feign 层熔断降级，user-service 不可用时走 `UserClientFallback`）
3. 订单落库后发送 Kafka 事件 `order-created`
4. user-service 消费事件，累加用户下单数
5. user-service 读取/写入用户时走 **Redis 缓存**（`user:{id}`，TTL 300s，`increaseOrderCount` 后删除缓存保证一致）
6. cloud-job 定时巡检 / 归档（Feign 调用业务服务）
7. **全链路追踪**：请求自网关进入即生成 `traceId`，经 Feign / WebClient 调用时通过 B3 头跨进程传播；各服务的 Span 采样后上报 Zipkin，可在 Zipkin UI 按 `traceId` 查看完整调用链与耗时

## 4. 打包

```bash
# 整体打包（所有模块）
mvn clean package -DskipTests

# 单模块打包（-am 自动构建其依赖）
mvn clean package -pl cloud-service/user-service -am -DskipTests
mvn clean package -pl cloud-gateway -am -DskipTests
```

> 构建要求 JDK 17（`start-services.sh` 已 `export JAVA_HOME=/usr/lib/jvm/java-17-openjdk`；手动跑若误用 JDK 21+，Lombok 会触发 `TypeTag.UNKNOWN` 编译失败，实测系统默认 JDK 26 即报 `com.sun.tools.javac.code.TypeTag :: UNKNOWN`）。
>
> 链路追踪依赖封装在 `common-tracing`（Micrometer Tracing 的 Brave 桥接 + `io.zipkin.brave:brave` + `zipkin-reporter-brave` + `context-propagation`）。bridge 将 brave 标为 optional、reporter 将其标为 provided，均不向业务服务传递，故 `common-tracing` 已显式以 compile 声明这些依赖确保打进运行 jar。各服务 `application.yml` 已开全量采样（`management.tracing.sampling.probability=1.0`）并指向 `http://localhost:9411/api/v2/spans`。

可执行 jar 产物：
- `cloud-gateway/target/cloud-gateway.jar`
- `cloud-service/user-service/target/user-service.jar`
- `cloud-service/order-service/target/order-service.jar`
- `cloud-job/target/cloud-job.jar`

## 5. 本地运行

前置：本地启动 Nacos(8848，控制台 UI 在 **8849**)、Kafka(9092)、MySQL(3306)、Redis(6379)、Zipkin(9411)，并执行两个 `schema.sql`。

> Nacos 3.x 把控制台端口从 API 端口(8848)拆出，默认跑在容器内 8080，compose 已映射为宿主机 `8849`；浏览器访问 **http://localhost:8849/** 看服务列表/实例健康，而非 `8848/nacos/`（后者只会提示控制台在 8080）。

> 也可一键启动中间件：`bash deploy/docker/middleware/start-middleware.sh`（含 Redis），再用 `bash deploy/docker/services/start-services.sh` 完成构建/启动/端到端验证（含 Redis 缓存检查）。

```bash
java -jar cloud-gateway/target/cloud-gateway.jar
java -jar cloud-service/user-service/target/user-service.jar
java -jar cloud-service/order-service/target/order-service.jar
java -jar cloud-job/target/cloud-job.jar
```

可用环境变量覆盖：`NACOS_ADDR`、`KAFKA_SERVERS`、`MYSQL_HOST/PORT/USER/PASSWORD`。

验证：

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

熔断 / 限流验证（网关层）：

```bash
# 限流：1 秒内连发 12 次订单请求，超出 5 次/秒的部分返回 429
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
# 一键脚本自带 [7] 链路验证：创建订单后查询 Zipkin 已注册服务与 gateway 最近 trace
bash deploy/docker/services/start-services.sh

# 手动查 Zipkin 已注册的服务名
curl -s http://localhost:9411/api/v2/services
# => ["cloud-gateway","cloud-job","consumer-service","order-service","user-service"]

# 按服务名查最近 trace（traceId 在跨服务调用中保持一致，parentId 串联上下游）
curl -s "http://localhost:9411/api/v2/traces?serviceName=cloud-gateway&limit=3" | head -c 800
```

浏览器打开 **http://localhost:9411**（Zipkin UI），按 `serviceName` 或 `traceId` 即可看到完整调用链火焰图。

### 服务接口与访问方式

两种访问方式：
1. **经网关（推荐，自动负载均衡）**：`http://localhost:8080/api/<svc>/...`，网关 `StripPrefix=1` 去掉 `/api` 前缀后转发到 `lb://<svc>`，由 Spring Cloud LoadBalancer 轮询到各实例。
2. **直连实例（绕过网关）**：`http://localhost:<port>/<svc>/...`，直接打具体实例端口。

> 当前每服务 3 实例：user-service `8081/8085/8086`，order-service `8082/8087/8088`。

#### 用户服务 user-service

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

#### 订单服务 order-service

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

> 网关对 `user-service` / `order-service` 路由挂了 Resilience4j 熔断，实例全不可用时 fallback 到 `/fallback`；限流为 5 次/秒（令牌桶）。

## 6. 镜像构建与 K8s 部署

业务服务支持**两种运行形态**：① 宿主机直接 `java -jar`（进程模式）；② 打包成 Docker 镜像后以容器运行（镜像模式）。两种方式共用同一份代码与配置，镜像由通用 `Dockerfile`（`ARG JAR_FILE` 指定产物）构建。

```bash
# 一键打包 + 构建全部业务镜像 (5 个: cloud-gateway / user-service / order-service / consumer-service / cloud-job)
./build.sh
# 等价于逐模块: docker build -f deploy/docker/Dockerfile \
#   --build-arg JAR_FILE=cloud-service/user-service/target/user-service.jar \
#   -t cloud/user-service:1.0.0 .

# 部署（先中间件后业务）
kubectl apply -f deploy/kubernetes/00-namespace.yaml
kubectl apply -f deploy/kubernetes/01-configmap.yaml
kubectl apply -f deploy/kubernetes/02-middleware.yaml
kubectl apply -f deploy/kubernetes/10-gateway.yaml \
              -f deploy/kubernetes/11-user-service.yaml \
              -f deploy/kubernetes/12-order-service.yaml \
              -f deploy/kubernetes/13-job.yaml

# 访问入口：NodePort 30080
curl http://<node-ip>:30080/api/user/1
```

> 镜像模式下 `services/start-services.sh` 会先用 `build.sh` 构建镜像，再以 `docker compose -f deploy/docker/services/docker-compose.yml up -d` 启动各容器（`network_mode: host` 使其通过 `localhost` 连通已在宿主发布端口的中间件，与应用配置默认的 `127.0.0.1` 一致，无需改动任何配置）。

## 7. 配置中心用法

各服务启动时通过 `spring.config.import: optional:nacos:<服务名>.yaml` 拉取 Nacos 配置。
在 Nacos 控制台创建 Data ID 为 `user-service.yaml`（group: DEFAULT_GROUP，格式 yaml）即可覆盖本地配置，支持动态刷新（`@RefreshScope`）。

## 8. 生产化建议（已落地 / 待办）

- **安全（已落地网关 JWT）**：`cloud-gateway` 新增 `AuthGlobalFilter` 全局鉴权过滤器（HS256），默认 `gateway.security.enabled=false` 关闭以保持演示可用；生产置 `true` 并指定强密钥 `gateway.security.secret`，建议认证服务签发、网关只验签（RS256）。Nacos 鉴权当前仍关闭（`NACOS_AUTH_ENABLE=false`），生产务必开启。
- **指标 + 看板（已落地并实际拉起）**：各服务引入 `micrometer-registry-prometheus`（user/order/consumer 三服务已在各自 pom 显式声明——父 `cloud-service` pom 的 `<dependencies>` 不被子模块继承）；暴露 `/actuator/prometheus`。配套 `deploy/docker/observability` 以 **host 网络模式**提供 Prometheus(9090)+Grafana(3000)+Loki(3100)+Promtail，已实测 9 个实例（gateway + user×3 + order×3 + consumer + job）抓取目标全部 `up`。Grafana 数据源（Prometheus/Loki，均 `localhost`）与 JVM/HTTP 概览看板已 provisioning。
- **集中日志（已实际拉起 Loki/Promtail）**：`observability` 栈含 Loki(3100) + Promtail，Promtail 挂载宿主 `/tmp` 并采集 `/tmp/*.log`（如 `user-service-8081.log`、`cloud-gateway.log`、`order-service-8088.log` 等）推送到 Loki；Grafana 切 Loki 数据源查 `{job="cloud-platform"}` 即可检索，已实测 `query_range` 返回真实业务日志。
- **链路追踪存储（建议）**：本地 Zipkin 用内存存储（演示级），生产建议 `STORAGE_TYPE=elasticsearch` 并独立部署。
- **熔断限流（Sentinel 依赖已引入，Dashboard 未实际拉起）**：各服务引入 `spring-cloud-starter-alibaba-sentinel`；`observability` 栈的 `sentinel-dashboard` 已声明（镜像 `bladex/sentinel-dashboard:1.8.6`），但本地未拉取、未实际运行，需 `docker pull bladex/sentinel-dashboard:1.8.6` 后再 `docker compose up -d sentinel-dashboard`，并在服务配 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858` 方可可视化配规则；与既有 Resilience4j（Feign/网关）互补。
- **Kafka 幂等（已落地）**：`user-service` 消费 `order-created` 时按 `orderNo` 用 Redis `setIfAbsent` 去重，避免重试/重平衡导致 `order_count` 重复累加。Kafka 生产端已开 `enable.idempotence=true`、消费端 `ack-mode=record` + 死信队列。
- **优雅上下线（已落地）**：所有服务 `server.shutdown=graceful` + `spring.lifecycle.timeout-per-shutdown-phase=30s`，滚动发布/K8s preStop 时不再接收新请求、等待在途请求完成。
- **API 文档（已落地 SpringDoc）**：各服务引入 SpringDoc，直访各服务 `/swagger-ui.html`（如 `http://localhost:8081/swagger-ui.html`）；经网关发现路由也可直达各服务 docs（如 `http://localhost:8080/user-service/v3/api-docs`）。
- **多环境（配置已支持）**：通过 `NACOS_NAMESPACE`（dev/test/prod）隔离配置与注册；Nacos 控制台建对应 namespace 即可。
- **定时任务多副本（待办）**：建议引入 ShedLock 或迁移至 XXL-Job。
- **中间件高可用（待办）**：生产使用 Operator / 云托管，当前 K8s 清单中间件为演示级单副本。
- **分布式事务（待办）**：跨服务强一致场景（扣库存/扣余额）建议引入 Seata（AT/TCC）或 Saga；当前订单/用户一致性靠 Kafka 最终一致。
- **去 Nacos 化（可选）**：可替换为 `spring-cloud-starter-kubernetes-client-all`，用 K8s Service 做发现、ConfigMap 做配置。

## 9. 已落地的工程化增强（如何启用）

| 能力 | 代码位置 | 启用方式 |
|---|---|---|
| 网关 JWT 鉴权 | `cloud-gateway/.../security/AuthGlobalFilter` + `JwtUtil` | `gateway.security.enabled=true`（yml/env），并提供 `gateway.security.secret` |
| Prometheus 指标 | 各服务 `micrometer-registry-prometheus` + `/actuator/prometheus`（服务须用 **JDK17** 构建，默认 JDK26 编译报错） | 启动 observability 栈：`cd deploy/docker/observability && docker compose up -d prometheus grafana loki promtail`（host 网络模式，不含未拉取的 Sentinel）；访问 `http://localhost:9090` 看 targets 全 `up` |
| Grafana 看板 | observability 栈 | `http://localhost:3000`（admin/admin） |
| SpringDoc 文档 | 各服务 `springdoc-openapi-*` | 各服务 `/swagger-ui.html`（如 `http://localhost:8081/swagger-ui.html`）；网关发现路由 `http://localhost:8080/user-service/v3/api-docs` |
| Kafka 消费幂等 | `user-service/.../OrderCreatedConsumer` | 默认生效（依赖 Redis） |
| Sentinel 规则 | `spring-cloud-starter-alibaba-sentinel` | 启动 Sentinel Dashboard(8858) 并配置 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858` 后服务自动注册，可视化配流控/降级（未配置则在本地默认规则下运行） |
| 集中日志 | Loki + Promtail（observability，host 网络） | 启动后到 Grafana 切 Loki 数据源查 `{job="cloud-platform"}`；Promtail 采集宿主 `/tmp/*.log`（含 `user-service-8081.log`、`cloud-gateway.log` 等） |
| CICD | `.github/workflows/ci.yml` | 推送到 main/master 触发：JDK17 + `mvn package` + 上传 jar 产物 |

### 一键拉起（命令）

一键拉起**可观测性栈**（`Prometheus/Grafana/Loki/Promtail`，均已实际拉起并验证；三者为指标/看板/日志的完整闭环）。**治理配套**的 `Sentinel Dashboard` 与前四者不同类、也未实际落地——它仅在本 compose 中声明 service、镜像从未拉取，需另行 `docker pull bladex/sentinel-dashboard:1.8.6` 后再 `docker compose up -d sentinel-dashboard` 方可使用。注意：

1. `observability` 栈使用 `network_mode: host`，容器共享宿主网络，可直接回连宿主上的 Java 服务；
2. Prometheus 镜像标签以本地实际为准（如 `prom/prometheus:main-distroless`）；
3. 服务须用 **JDK17** 构建（mvn 默认可能指向 JDK26 导致编译失败）。

```bash
cd deploy/docker/observability && docker compose up -d prometheus grafana loki promtail

# 启用网关鉴权（本地临时，生产写入 Nacos 配置）
java -jar cloud-gateway.jar --gateway.security.enabled=true --gateway.security.secret=你的强密钥
```

## 10. 一键拉起全流程（中间件 + 服务 + 可观测）

启动脚本统一命名为 `start-<组件>.sh`，由 `start-all.sh` 编排。三类组件各一个脚本，紧挨各自栈放置：

| 脚本 | 位置 | 职责 |
|---|---|---|
| `start-middleware.sh` | `deploy/docker/middleware/` | 启动 MySQL / Kafka / Nacos / Redis / Zipkin 并执行 `schema.sql` 初始化库表 |
| `start-services.sh` | `deploy/docker/services/` | 用 **JDK17** 构建并启动 gateway / user / order / consumer / job（每服务 1 实例），随后跑端到端验证（建单、Kafka 事件、Redis 缓存、Zipkin 链路）。支持 `MODE=process`(默认, `java -jar`) 与 `MODE=image`(先 `build.sh` 建镜像再 `docker compose` 起 `services/docker-compose.yml`, host 网络) 两种运行形态 |
| `start-observability.sh` | `deploy/docker/observability/` | `docker compose up -d prometheus grafana loki promtail`（host 网络，已实测 9 个实例 target 全 `up`、Loki 查到真实日志） |
| `start-all.sh` | `deploy/docker/` | 依次调用上面三个脚本，一键拉起整套环境 |

```bash
# 一键拉起全部（中间件 -> 服务 -> 可观测）
bash deploy/docker/start-all.sh

# 或分阶段单独拉起
bash deploy/docker/middleware/start-middleware.sh
bash deploy/docker/services/start-services.sh
bash deploy/docker/observability/start-observability.sh
```

> 说明：
> - 业务服务支持两种运行形态，通过环境变量 `MODE` 切换（对 `start-all.sh` 同样生效，会被透传）：
>   - `MODE=process`（`services/start-services.sh` 默认）：宿主机 `java -jar`，日志在 `/tmp/<name>.log`；
>   - `MODE=image`：先 `build.sh` 把 5 个服务打成 `cloud/<name>:$VERSION` 镜像（默认 `1.0.0`），再以 `docker compose -f deploy/docker/services/docker-compose.yml up -d` 启动容器（host 网络），日志用 `docker compose -f deploy/docker/services/docker-compose.yml logs -f`。镜像模式借助 host 网络通过 `localhost` 直连中间件，无需改配置。
>   - 示例：`MODE=image bash deploy/docker/services/start-services.sh` 或 `MODE=image VERSION=1.1.0 bash deploy/docker/start-all.sh`。
> - 业务服务默认每服务 **1 实例**；如需 3 实例负载均衡（user 8081/8085/8086、order 8082/8087/8088）：
>   - 进程模式：在 `start-services.sh` 启动后手动以 `--server.port` 再起副本；
>   - 镜像模式：`docker run --network host -e JAVA_OPTS="-Dserver.port=8085" --name user-service-2 cloud/user-service:1.0.0` 再起副本，由 Nacos 自动发现。
> - Prometheus 镜像标签以本地实际为准（如 `prom/prometheus:main-distroless`）。
> - **Sentinel Dashboard 不在本一键流程内**（治理配套，与前四类不等效）：需另行 `docker pull bladex/sentinel-dashboard:1.8.6` 后 `docker compose up -d sentinel-dashboard`。

拉起后访问入口：

| 组件 | 地址 | 说明 |
|---|---|---|
| 网关 | http://localhost:8080 | 业务统一入口 |
| Nacos 控制台 | http://localhost:8849 | 服务列表 / 实例健康（API 在 8848） |
| Zipkin | http://localhost:9411 | 链路追踪 UI |
| Prometheus | http://localhost:9090 | 指标抓取，targets 应全 `up` |
| Grafana | http://localhost:3000 | 看板（admin/admin，已配 Prometheus/Loki 数据源 + 概览面板） |
| Loki | http://localhost:3100 | 日志存储（供 Grafana 数据源） |

