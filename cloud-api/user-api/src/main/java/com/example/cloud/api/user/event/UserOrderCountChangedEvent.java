package com.example.cloud.api.user.event;

import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 用户累计下单数变更事件（Kafka 消息体）
 * 由 user-service 在消费订单事件并累加后发布，order-service 订阅用于演示双向消息流。
 */
@Data
public class UserOrderCountChangedEvent implements Serializable {

    public static final String TOPIC = "user-order-count-changed";

    private Long userId;
    private Integer orderCount;
    private LocalDateTime changedAt;
}
