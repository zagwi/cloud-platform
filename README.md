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
    ├── docker/Dockerfile        通用镜像（ARG JAR_FILE）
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

> 构建要求 JDK 17（`run-services.sh` 已 `export JAVA_HOME=/usr/lib/jvm/java-17-openjdk`；手动跑若误用 JDK 21+，Lombok 会触发 `TypeTag.UNKNOWN` 编译失败）。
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

> 也可一键启动中间件：`bash deploy/docker/middleware/start-middleware.sh`（含 Redis），再用 `bash deploy/docker/middleware/run-services.sh` 完成构建/启动/端到端验证（含 Redis 缓存检查）。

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
bash deploy/docker/middleware/run-services.sh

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

```bash
# 一键打包 + 构建镜像
./build.sh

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

## 7. 配置中心用法

各服务启动时通过 `spring.config.import: optional:nacos:<服务名>.yaml` 拉取 Nacos 配置。
在 Nacos 控制台创建 Data ID 为 `user-service.yaml`（group: DEFAULT_GROUP，格式 yaml）即可覆盖本地配置，支持动态刷新（`@RefreshScope`）。

## 8. 生产化建议（已落地 / 待办）

- **安全（已落地网关 JWT）**：`cloud-gateway` 新增 `AuthGlobalFilter` 全局鉴权过滤器（HS256），默认 `gateway.security.enabled=false` 关闭以保持演示可用；生产置 `true` 并指定强密钥 `gateway.security.secret`，建议认证服务签发、网关只验签（RS256）。Nacos 鉴权当前仍关闭（`NACOS_AUTH_ENABLE=false`），生产务必开启。
- **指标 + 看板（已落地 Prometheus）**：各服务引入 `micrometer-registry-prometheus`，暴露 `/actuator/prometheus`；配套 `deploy/docker/observability` 提供 Prometheus(9090) + Grafana(3000)，`prometheus.yml` 已配 5 个服务抓取目标。Grafana 数据源（Prometheus/Loki）已 provisioning。
- **集中日志（已提供 Loki/Promtail）**：`observability` 栈含 Loki(3100) + Promtail，Promtail 读取宿主机 `/tmp/*-service.log` 推送到 Loki，Grafana 中切换 Loki 数据源即可检索。
- **链路追踪存储（建议）**：本地 Zipkin 用内存存储（演示级），生产建议 `STORAGE_TYPE=elasticsearch` 并独立部署。
- **熔断限流（已引入 Sentinel）**：各服务引入 `spring-cloud-starter-alibaba-sentinel`，启动 `observability` 中的 Sentinel Dashboard(8858) 后可视化配置规则；与既有 Resilience4j（Feign/网关）互补。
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
| Prometheus 指标 | 各服务 `micrometer-registry-prometheus` + `/actuator/prometheus` | 启动 observability 栈：`cd deploy/docker/observability && docker compose up -d`；访问 `http://localhost:9090` |
| Grafana 看板 | observability 栈 | `http://localhost:3000`（admin/admin） |
| SpringDoc 文档 | 各服务 `springdoc-openapi-*` | 各服务 `/swagger-ui.html`（如 `http://localhost:8081/swagger-ui.html`）；网关发现路由 `http://localhost:8080/user-service/v3/api-docs` |
| Kafka 消费幂等 | `user-service/.../OrderCreatedConsumer` | 默认生效（依赖 Redis） |
| Sentinel 规则 | `spring-cloud-starter-alibaba-sentinel` | 启动 Sentinel Dashboard(8858) 并配置 `spring.cloud.sentinel.transport.dashboard=127.0.0.1:8858` 后服务自动注册，可视化配流控/降级（未配置则在本地默认规则下运行） |
| 集中日志 | Loki + Promtail（observability） | 启动后到 Grafana 切 Loki 数据源查 `/tmp/*-service.log` |
| CICD | `.github/workflows/ci.yml` | 推送到 main/master 触发：JDK17 + `mvn package` + 上传 jar 产物 |

```bash
# 一键拉起可观测性与治理配套（Prometheus/Grafana/Loki/Promtail/Sentinel Dashboard）
cd deploy/docker/observability && docker compose up -d

# 启用网关鉴权（本地临时，生产写入 Nacos 配置）
java -jar cloud-gateway.jar --gateway.security.enabled=true --gateway.security.secret=你的强密钥
```

