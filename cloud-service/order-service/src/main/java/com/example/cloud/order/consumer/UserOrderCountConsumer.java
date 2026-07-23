package com.example.cloud.order.consumer;

import com.example.cloud.api.user.event.UserOrderCountChangedEvent;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

/**
 * 订阅“用户累计下单数变更”事件（由 user-service 发布）。
 * 演示 order-service 同时具备「发送(order-created)」与「接收(user-order-count-changed)」能力。
 */
@Slf4j
@Component
public class UserOrderCountConsumer {

    @KafkaListener(topics = UserOrderCountChangedEvent.TOPIC,
            groupId = "order-service",
            containerFactory = "kafkaListenerContainerFactory")
    public void onChanged(UserOrderCountChangedEvent event) {
        log.info("收到用户下单数变更事件: userId={}, orderCount={}, changedAt={}",
                event.getUserId(), event.getOrderCount(), event.getChangedAt());
    }
}
