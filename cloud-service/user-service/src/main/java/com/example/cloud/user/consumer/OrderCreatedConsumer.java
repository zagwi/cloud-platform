package com.example.cloud.user.consumer;

import com.example.cloud.api.order.event.OrderCreatedEvent;
import com.example.cloud.common.redis.core.RedisService;
import com.example.cloud.user.service.UserService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.stereotype.Component;

import java.util.concurrent.TimeUnit;

/**
 * 订阅订单创建事件：累加用户下单数。
 * 借助 common-kafka 的 StringJsonMessageConverter，监听器直接接收反序列化后的对象。
 * <p>
 * 幂等保障：Kafka 至少一次投递 + 消费失败重试/重平衡可能导致同一 orderNo 被重复投递，
 * 这里用 Redis 的 setIfAbsent 做「处理中/已处理」标记，避免重复累加 order_count。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class OrderCreatedConsumer {

    private final UserService userService;
    private final RedisService redisService;

    /** 幂等键前缀；TTL 24h 足够覆盖任意重试窗口，避免无限增长 */
    private static final String IDEMPOTENT_KEY_PREFIX = "user:order-event:";
    private static final long IDEMPOTENT_TTL_SECONDS = 24 * 60 * 60;

    @KafkaListener(topics = OrderCreatedEvent.TOPIC,
            groupId = "user-service",
            containerFactory = "kafkaListenerContainerFactory")
    public void onOrderCreated(OrderCreatedEvent event) {
        String orderNo = event.getOrderNo();
        String key = IDEMPOTENT_KEY_PREFIX + orderNo;
        // 仅当该订单事件未被处理过才执行；setIfAbsent 保证并发/重试下只有一次真正落库
        if (Boolean.FALSE.equals(redisService.setIfAbsent(key, "1", IDEMPOTENT_TTL_SECONDS))) {
            log.warn("订单事件重复投递，已幂等跳过: orderNo={}", orderNo);
            return;
        }
        log.info("收到订单创建事件: orderNo={}, userId={}, amount={}",
                orderNo, event.getUserId(), event.getAmount());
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
