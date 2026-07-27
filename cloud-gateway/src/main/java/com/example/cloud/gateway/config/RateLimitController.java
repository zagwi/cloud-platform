package com.example.cloud.gateway.config;

import org.springframework.boot.actuate.endpoint.web.annotation.RestControllerEndpoint;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.stereotype.Component;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 网关限流动态开关端点：/actuator/ratelimit
 *
 * <ul>
 *   <li>GET  /actuator/ratelimit        -> 当前限流配置</li>
 *   <li>POST /actuator/ratelimit        -> 运行时改写（部分字段即可），无需重启/重建镜像</li>
 * </ul>
 *
 * 示例（压测放开限流）：
 *   curl -X POST http://localhost:8080/actuator/ratelimit \
 *        -H 'Content-Type: application/json' -d '{"enabled":false}'
 *
 * 需在 application.yml 的 management.endpoints.web.exposure.include 暴露 ratelimit。
 */
@RestControllerEndpoint(id = "ratelimit")
@Component
public class RateLimitController {

    private final RateLimitSettings settings;

    public RateLimitController(RateLimitSettings settings) {
        this.settings = settings;
    }

    @GetMapping
    public Map<String, Object> get() {
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("enabled", settings.isEnabled());
        result.put("replenishRate", settings.getReplenishRate());
        result.put("burstCapacity", settings.getBurstCapacity());
        result.put("requestedTokens", settings.getRequestedTokens());
        return result;
    }

    @PostMapping
    public Map<String, Object> update(@RequestBody Map<String, Object> body) {
        if (body.containsKey("enabled")) {
            settings.setEnabled(Boolean.parseBoolean(String.valueOf(body.get("enabled"))));
        }
        if (body.containsKey("replenishRate")) {
            settings.setReplenishRate(((Number) body.get("replenishRate")).intValue());
        }
        if (body.containsKey("burstCapacity")) {
            int burst = ((Number) body.get("burstCapacity")).intValue();
            // RedisRateLimiter 要求 burstCapacity >= replenishRate，否则启动时校验失败
            if (burst < settings.getReplenishRate()) {
                burst = settings.getReplenishRate();
            }
            settings.setBurstCapacity(burst);
        }
        if (body.containsKey("requestedTokens")) {
            settings.setRequestedTokens(((Number) body.get("requestedTokens")).intValue());
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("enabled", settings.isEnabled());
        result.put("replenishRate", settings.getReplenishRate());
        result.put("burstCapacity", settings.getBurstCapacity());
        result.put("requestedTokens", settings.getRequestedTokens());
        return result;
    }
}
