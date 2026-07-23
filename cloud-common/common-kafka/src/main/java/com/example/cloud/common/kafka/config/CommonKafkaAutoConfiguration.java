package com.example.cloud.common.kafka.config;

import com.example.cloud.common.kafka.producer.KafkaProducerService;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.extern.slf4j.Slf4j;
import org.apache.kafka.common.TopicPartition;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.boot.autoconfigure.AutoConfiguration;
import org.springframework.boot.autoconfigure.condition.ConditionalOnBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.boot.autoconfigure.kafka.ConcurrentKafkaListenerContainerFactoryConfigurer;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Bean;
import org.springframework.kafka.config.ConcurrentKafkaListenerContainerFactory;
import org.springframework.kafka.core.ConsumerFactory;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.kafka.listener.CommonErrorHandler;
import org.springframework.kafka.listener.DeadLetterPublishingRecoverer;
import org.springframework.kafka.listener.DefaultErrorHandler;
import org.springframework.kafka.support.converter.RecordMessageConverter;
import org.springframework.kafka.support.converter.StringJsonMessageConverter;
import org.springframework.util.backoff.FixedBackOff;

/**
 * Kafka 公共自动装配：
 * 1. 可选注册 JSON 消息转换器（监听器直接收对象，由 Boot 默认 kafkaListenerContainerFactory 自动应用）
 * 2. 统一生产者封装 KafkaProducerService
 * 3. 提供统一错误处理 CommonErrorHandler（重试 + 死信队列），由 Boot 默认工厂自动应用
 */
@Slf4j
@AutoConfiguration(after = org.springframework.boot.autoconfigure.kafka.KafkaAutoConfiguration.class)
@EnableConfigurationProperties(KafkaConfigProperties.class)
public class CommonKafkaAutoConfiguration {

    @Bean
    @ConditionalOnMissingBean
    @ConditionalOnProperty(name = "cloud.kafka.json-converter-enabled", havingValue = "true", matchIfMissing = true)
    public RecordMessageConverter kafkaRecordMessageConverter() {
        // 基于目标监听器方法参数类型反序列化 JSON -> 业务对象
        return new StringJsonMessageConverter();
    }

    @Bean
    @ConditionalOnBean(KafkaTemplate.class)
    @ConditionalOnMissingBean
    public KafkaProducerService kafkaProducerService(KafkaTemplate<String, String> kafkaTemplate,
                                                     ObjectMapper objectMapper) {
        return new KafkaProducerService(kafkaTemplate, objectMapper);
    }

    /**
     * 统一错误处理：默认开启死信队列。
     * DLT 开启：消费失败按 retryBackoffMs/retryMaxAttempts 重试，耗尽后转发 {topic}{dltSuffix}
     * DLT 关闭：记录日志后跳过（提交 offset），避免单条消息阻塞整个分区
     */
    @Bean
    @ConditionalOnBean(KafkaTemplate.class)
    public CommonErrorHandler kafkaErrorHandler(KafkaTemplate<?, ?> template, KafkaConfigProperties props) {
        FixedBackOff backOff = new FixedBackOff(props.getRetryBackoffMs(), props.getRetryMaxAttempts());
        if (props.isDltEnabled()) {
            DeadLetterPublishingRecoverer recoverer = new DeadLetterPublishingRecoverer(template,
                    (record, ex) -> new TopicPartition(record.topic() + props.getDltSuffix(), record.partition()));
            return new DefaultErrorHandler(recoverer, backOff);
        }
        return new DefaultErrorHandler(
                (record, ex) -> log.error("Kafka 消费失败(已跳过): topic={}, key={}",
                        record.topic(), record.key(), ex),
                backOff);
    }
}
