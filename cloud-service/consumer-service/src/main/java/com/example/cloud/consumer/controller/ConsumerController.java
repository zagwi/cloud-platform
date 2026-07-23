package com.example.cloud.consumer.controller;

import com.example.cloud.consumer.stats.ConsumerStats;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * 消费端可观测端点：查看累计消费统计（仅本地访问，不进网关）。
 */
@RestController
@RequestMapping("/api/consumer")
@RequiredArgsConstructor
public class ConsumerController {

    private final ConsumerStats stats;

    @GetMapping("/stats")
    public Map<String, Object> stats() {
        return Map.of(
                "orderCreatedCount", stats.getOrderCreatedCount().get(),
                "userCountChangedCount", stats.getUserCountChangedCount().get(),
                "deadLetterCount", stats.getDeadLetterCount().get()
        );
    }
}
