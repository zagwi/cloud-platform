package com.example.cloud.api.order.event;

import lombok.Data;

import java.io.Serializable;
import java.math.BigDecimal;
import java.time.LocalDateTime;

/**
 * 订单创建事件（Kafka 消息体）
 */
@Data
public class OrderCreatedEvent implements Serializable {

    public static final String TOPIC = "order-created";

    private Long orderId;
    private String orderNo;
    private Long userId;
    private BigDecimal amount;
    private LocalDateTime createdAt;
}
