package com.example.cloud.gateway.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.cloud.context.config.annotation.RefreshScope;
import org.springframework.stereotype.Component;

import jakarta.annotation.PostConstruct;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;

/**
 * 网关限流动态配置：作为运行时开关/阈值的数据源。
 *
 * <ul>
 *   <li>初始值来自 {@code gateway.ratelimit.*}（可被 {@code GATEWAY_RATELIMIT_*} 环境变量覆盖，
 *       即镜像/进程启动默认值）；</li>
 *   <li>运行时经 Actuator 端点 {@code POST /actuator/ratelimit} 改写，无需重启/重建镜像；</li>
 *   <li>{@code @RefreshScope} 使其也能被 Nacos 配置中心动态推送刷新；</li>
 *   <li>{@link RateLimitGatewayFilterFactory} 每个请求实时读取本 bean，因此改动即时生效。</li>
 * </ul>
 */
@Component
@RefreshScope
@ConfigurationProperties(prefix = "gateway.ratelimit")
public class RateLimitSettings {

    private static final Logger log = LoggerFactory.getLogger(RateLimitSettings.class);

    /** 总开关：false 时直接放行（不访问 Redis、不返 429） */
    private boolean enabled = true;
    /** 令牌桶 replenishRate（每 IP 每秒补充令牌数） */
    private int replenishRate = 100;
    /** 令牌桶 burstCapacity（突发容量，须 >= replenishRate） */
    private int burstCapacity = 200;
    /** 每次请求消耗的令牌数 */
    private int requestedTokens = 1;

    public boolean isEnabled() {
        return enabled;
    }

    public void setEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    public int getReplenishRate() {
        return replenishRate;
    }

    public void setReplenishRate(int replenishRate) {
        this.replenishRate = replenishRate;
    }

    public int getBurstCapacity() {
        return burstCapacity;
    }

    public void setBurstCapacity(int burstCapacity) {
        this.burstCapacity = burstCapacity;
    }

    public int getRequestedTokens() {
        return requestedTokens;
    }

    public void setRequestedTokens(int requestedTokens) {
        this.requestedTokens = requestedTokens;
    }

    /**
     * @RefreshScope bean 在每次 refresh（含 Nacos 推送触发）被销毁后重新创建时都会执行，
     * 因此本日志可证明 Nacos 推送确实触发了 rebind 并已生效（无需重启 / 不重建镜像）。
     */
    @PostConstruct
    public void logOnBind() {
        log.info("[ratelimit] RateLimitSettings (re)bound -> enabled={}, replenishRate={}, burstCapacity={}, requestedTokens={}",
                enabled, replenishRate, burstCapacity, requestedTokens);
    }
}
