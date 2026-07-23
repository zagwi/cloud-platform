package com.example.cloud.user.consumer;

import com.example.cloud.api.order.event.OrderCreatedEvent;
import com.example.cloud.user.service.UserService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

/**
 * 订阅订单创建事件：累加用户下单数。
 * 借助 common-kafka 的 StringJsonMessageConverter，监听器直接接收反序列化后的对象。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class OrderCreatedConsumer {

    private final UserService userService;

    @KafkaListener(topics = OrderCreatedEvent.TOPIC,
            groupId = "user-service",
            containerFactory = "kafkaListenerContainerFactory")
    public void onOrderCreated(OrderCreatedEvent event) {
        log.info("收到订单创建事件: orderNo={}, userId={}, amount={}",
                event.getOrderNo(), event.getUserId(), event.getAmount());
        userService.increaseOrderCount(event.getUserId());
    }

    /**
     * 死信队列消费者：当主 Topic 消费重试耗尽后，消息转发到 {topic}-dlt，可在此告警/人工处理。
     */
    @KafkaListener(topics = OrderCreatedEvent.TOPIC + "-dlt",
            groupId = "user-service-dlt",
            containerFactory = "kafkaListenerContainerFactory")
    public void onOrderCreatedDeadLetter(OrderCreatedEvent event) {
        log.error("订单事件进入死信队列，需人工介入: orderNo={}, userId={}",
                event.getOrderNo(), event.getUserId());
    }
}
