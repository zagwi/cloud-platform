package com.example.cloud.common.kafka.producer;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.core.KafkaTemplate;

import java.util.concurrent.CompletableFuture;

/**
 * Kafka 消息发送封装：对象自动序列化为 JSON，异步回调记录日志
 */
@Slf4j
@RequiredArgsConstructor
public class KafkaProducerService {

    private final KafkaTemplate<String, String> kafkaTemplate;
    private final ObjectMapper objectMapper;

    public void send(String topic, Object payload) {
        send(topic, null, payload);
    }

    public CompletableFuture<Void> send(String topic, String key, Object payload) {
        try {
            String message = objectMapper.writeValueAsString(payload);
            return kafkaTemplate.send(topic, key, message)
                    .thenAccept(r -> log.info("Kafka 发送成功 topic={}, partition={}, offset={}",
                            topic, r.getRecordMetadata().partition(), r.getRecordMetadata().offset()))
                    .exceptionally(ex -> {
                        log.error("Kafka 发送失败 topic={}, payload={}", topic, message, ex);
                        return null;
                    });
        } catch (JsonProcessingException e) {
            throw new IllegalArgumentException("Kafka 消息序列化失败", e);
        }
    }
}
