package com.example.cloud.gateway.config;

import org.springframework.cloud.gateway.filter.ratelimit.KeyResolver;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import reactor.core.publisher.Mono;

/**
 * 网关限流 KeyResolver：按客户端 IP 限流。
 * 配合路由中 RequestRateLimiter 的 keyResolver=#{@remoteAddrKeyResolver} 使用。
 */
@Configuration
public class RateLimitConfig {

    @Bean
    public KeyResolver remoteAddrKeyResolver() {
        return exchange -> Mono.just(
                exchange.getRequest().getRemoteAddress() == null
                        ? "unknown"
                        : exchange.getRequest().getRemoteAddress().getAddress().getHostAddress());
    }
}
