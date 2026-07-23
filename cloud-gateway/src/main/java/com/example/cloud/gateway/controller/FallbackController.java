package com.example.cloud.gateway.controller;

import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * 网关熔断降级端点：路由熔断打开时转发至此，返回友好提示。
 */
@RestController
public class FallbackController {

    @RequestMapping("/fallback")
    public Map<String, Object> fallback() {
        return Map.of(
                "code", 503,
                "message", "服务暂时不可用，已触发熔断降级，请稍后重试"
        );
    }
}
