package com.example.cloud.consumer.consumer;

import com.example.cloud.api.order.event.OrderCreatedEvent;
import com.example.cloud.api.user.event.UserOrderCountChangedEvent;
import com.example.cloud.consumer.stats.ConsumerStats;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

/**
 * 消费端 Kafka 监听器：
 * 1. 订阅 order-created
 * 2. 订阅 user-order-count-changed
 * 3. 订阅两个主 Topic 的 {topic}-dlt 死信队列，统一告警
 * 借助 common-kafka 的 StringJsonMessageConverter，监听器直接接收反序列化后的对象。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class KafkaEventConsumer {

    private final ConsumerStats stats;

    @KafkaListener(topics = OrderCreatedEvent.TOPIC,
            groupId = "consumer-service",
            containerFactory = "kafkaListenerContainerFactory")
    public void onOrderCreated(OrderCreatedEvent event) {
        log.info("[consumer-service] 收到订单创建事件: orderNo={}, userId={}, amount={}",
                event.getOrderNo(), event.getUserId(), event.getAmount());
        stats.recordOrderCreated();
    }

    @KafkaListener(topics = UserOrderCountChangedEvent.TOPIC,
            groupId = "consumer-service",
            containerFactory = "kafkaListenerContainerFactory")
    public void onUserOrderCountChanged(UserOrderCountChangedEvent event) {
        log.info("[consumer-service] 收到用户下单数变更事件: userId={}, orderCount={}",
                event.getUserId(), event.getOrderCount());
        stats.recordUserCountChanged();
    }

    /**
     * 死信消费者：主 Topic 消费重试耗尽后，消息转发到 {topic}-dlt，可在此告警/人工处理。
     */
    @KafkaListener(topics = {OrderCreatedEvent.TOPIC + "-dlt", UserOrderCountChangedEvent.TOPIC + "-dlt"},
            groupId = "consumer-service-dlt",
            containerFactory = "kafkaListenerContainerFactory")
    public void onDeadLetter(Object event) {
        log.error("[consumer-service] 收到死信消息(需人工介入): {}", event);
        stats.recordDeadLetter();
    }
}
