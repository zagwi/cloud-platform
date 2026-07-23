package com.example.cloud.gateway.security;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.cloud.gateway.filter.GatewayFilterChain;
import org.springframework.cloud.gateway.filter.GlobalFilter;
import org.springframework.core.Ordered;
import org.springframework.http.HttpStatus;
import org.springframework.http.server.reactive.ServerHttpRequest;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ServerWebExchange;
import reactor.core.publisher.Mono;

import java.util.List;

/**
 * 网关全局鉴权过滤器（默认关闭）。
 * <p>开启后：要求请求携带 {@code Authorization: Bearer <token>}，校验失败返回 401。
 * 白名单：/fallback、/actuator/**、/swagger-ui/**、/v3/api-docs/**、/webjars/**（便于探活与文档）。</p>
 * <p>默认 {@code gateway.security.enabled=false}，保持本地演示环境无需 token 即可访问；
 * 生产启用后建议配合认证服务（如 Spring Authorization Server / Keycloak）签发 token。</p>
 */
@Component
public class AuthGlobalFilter implements GlobalFilter, Ordered {

    @Value("${gateway.security.enabled:false}")
    private boolean enabled;

    private final JwtUtil jwtUtil;
    private final List<String> skipPrefixes = List.of(
            "/fallback", "/actuator", "/swagger-ui", "/v3/api-docs", "/webjars");

    public AuthGlobalFilter(JwtUtil jwtUtil) {
        this.jwtUtil = jwtUtil;
    }

    @Override
    public Mono<Void> filter(ServerWebExchange exchange, GatewayFilterChain chain) {
        if (!enabled) {
            return chain.filter(exchange);
        }
        ServerHttpRequest request = exchange.getRequest();
        String path = request.getURI().getPath();
        if (isSkip(path)) {
            return chain.filter(exchange);
        }
        String auth = request.getHeaders().getFirst("Authorization");
        if (auth == null || !auth.startsWith("Bearer ")
                || !jwtUtil.validate(auth.substring(7))) {
            exchange.getResponse().setStatusCode(HttpStatus.UNAUTHORIZED);
            return exchange.getResponse().setComplete();
        }
        return chain.filter(exchange);
    }

    private boolean isSkip(String path) {
        return skipPrefixes.stream().anyMatch(path::startsWith);
    }

    @Override
    public int getOrder() {
        return -100; // 在路由匹配之前执行
    }
}
