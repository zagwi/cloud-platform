package com.example.cloud.gateway.config;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.cloud.endpoint.event.RefreshEvent;
import org.springframework.context.ApplicationListener;
import org.springframework.stereotype.Component;

/**
 * 监听 Spring Cloud 的 {@link RefreshEvent}，用于确认 Nacos 配置推送确实触发了动态刷新。
 *
 * <p>Nacos 配置中心变更 → {@code NacosContextRefresher} 发布 {@link RefreshEvent}
 * → Spring Cloud {@code ContextRefresher} 重新绑定所有 {@code @RefreshScope} bean
 * （含 {@link RateLimitSettings}）。本监听器通过访问 {@code settings}（@RefreshScope 代理）
 * 拿到 rebind 后的最新实例，打印当前限流值，作为"推送已生效"的可观测证据。
 *
 * <p>网关日志中搜索 {@code [ratelimit-refresh]} 即可看到每次 Nacos 推送后的最新限流配置；
 * 若改了 Nacos 却看不到该日志，说明推送未到达网关（namespace / dataId / 网络问题）。
 */
@Component
public class RateLimitRefreshLogger implements ApplicationListener<RefreshEvent> {

    private static final Logger log = LoggerFactory.getLogger(RateLimitRefreshLogger.class);
    private final RateLimitSettings settings;

    public RateLimitRefreshLogger(RateLimitSettings settings) {
        this.settings = settings;
    }

    @Override
    public void onApplicationEvent(RefreshEvent event) {
        // settings 为 @RefreshScope，此处访问会触发 rebind 后的新实例，日志反映最新值
        log.info("[ratelimit-refresh] RefreshEvent received (source={}); rebound gateway.ratelimit -> "
                        + "enabled={}, replenishRate={}, burstCapacity={}, requestedTokens={}",
                event.getSource().getClass().getSimpleName(),
                settings.isEnabled(), settings.getReplenishRate(), settings.getBurstCapacity(), settings.getRequestedTokens());
    }
}
