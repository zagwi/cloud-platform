package com.example.cloud.gateway.config;

import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.cloud.gateway.filter.GatewayFilter;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.factory.AbstractGatewayFilterFactory;
import org.springframework.cloud.gateway.filter.factory.RequestRateLimiterGatewayFilterFactory;
import org.springframework.cloud.gateway.filter.ratelimit.KeyResolver;
import org.springframework.cloud.gateway.filter.ratelimit.RedisRateLimiter;
import org.springframework.cloud.gateway.route.Route;
import org.springframework.cloud.gateway.support.ServerWebExchangeUtils;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

/**
 * 条件限流过滤器：包装 Spring Cloud Gateway 内置 RequestRateLimiter，参数全部来自
 * 运行时可变的 {@link RateLimitSettings}（经 {@code POST /actuator/ratelimit} 或 Nacos 动态刷新）。
 *
 * <ul>
 *   <li>enabled=true（默认）：按 replenishRate / burstCapacity 限流；</li>
 *   <li>enabled=false：直接放行，不访问 Redis、不返回 429 —— 用于服务压测时放开限流。</li>
 * </ul>
 *
 * 与 YAML 原生 RequestRateLimiter 等价：每个请求按当前路由 id 写入 RedisRateLimiter 的
 * 路由级配置，再交给内置 RequestRateLimiterGatewayFilterFactory.apply(Config)。
 * 由于参数来自 {@link RateLimitSettings}，运行时改写入参即可即时生效，无需重启/重建镜像。
 */
@Component
public class RateLimitGatewayFilterFactory
        extends AbstractGatewayFilterFactory<RateLimitGatewayFilterFactory.Config> {

    private final RequestRateLimiterGatewayFilterFactory delegate;
    private final KeyResolver remoteAddrKeyResolver;
    private final RedisRateLimiter redisRateLimiter;
    private final RateLimitSettings settings;

    public RateLimitGatewayFilterFactory(RequestRateLimiterGatewayFilterFactory delegate,
                                         @Qualifier("remoteAddrKeyResolver") KeyResolver remoteAddrKeyResolver,
                                         RedisRateLimiter redisRateLimiter,
                                         RateLimitSettings settings) {
        super(Config.class);
        this.delegate = delegate;
        this.remoteAddrKeyResolver = remoteAddrKeyResolver;
        this.redisRateLimiter = redisRateLimiter;
        this.settings = settings;
    }

    @Override
    public GatewayFilter apply(Config config) {
        return (ServerWebExchange exchange, GatewayFilterChain chain) -> {
            // 动态开关：enabled=false 直接放行，不访问 Redis、不返 429
            if (!settings.isEnabled()) {
                return chain.filter(exchange);
            }
            // 限流作用在当前路由；按动态阈值配置 Redis 令牌桶（每个请求刷新，改动即时生效）
            Route route = exchange.getAttribute(ServerWebExchangeUtils.GATEWAY_ROUTE_ATTR);
            String routeId = (route != null) ? route.getId() : "default";
            redisRateLimiter.getConfig().put(routeId, new RedisRateLimiter.Config()
                    .setReplenishRate(settings.getReplenishRate())
                    .setBurstCapacity(settings.getBurstCapacity())
                    .setRequestedTokens(settings.getRequestedTokens()));

            RequestRateLimiterGatewayFilterFactory.Config limiterConfig =
                    new RequestRateLimiterGatewayFilterFactory.Config();
            limiterConfig.setKeyResolver(remoteAddrKeyResolver);
            limiterConfig.setRateLimiter(redisRateLimiter);
            return delegate.apply(limiterConfig).filter(exchange, chain);
        };
    }

    /** 动态参数来源 RateLimitSettings，过滤器本身无需声明字段。 */
    public static class Config {
    }
}
