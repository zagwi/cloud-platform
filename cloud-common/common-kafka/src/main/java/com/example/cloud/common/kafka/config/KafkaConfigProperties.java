package com.example.cloud.common.kafka.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;

import java.util.ArrayList;
import java.util.List;

/**
 * Kafka 公共配置（绑定 cloud.kafka.*）
 * 用于统一控制消息转换器、重试与死信队列等行为，避免各服务重复配置。
 */
@Data
@ConfigurationProperties(prefix = "cloud.kafka")
public class KafkaConfigProperties {

    /** 是否启用 JSON 消息转换器：监听器方法可直接接收反序列化后的对象，无需手动 ObjectMapper */
    private boolean jsonConverterEnabled = true;

    /** 是否启用死信队列（消费失败重试耗尽后转发到 topic + dltSuffix） */
    private boolean dltEnabled = true;

    /** 死信 Topic 后缀 */
    private String dltSuffix = "-dlt";

    /** 消费失败最大重试次数（不含首次消费） */
    private int retryMaxAttempts = 3;

    /** 重试退避间隔(ms) */
    private long retryBackoffMs = 1000;

    /** 应用启动时是否自动创建 Topic（需 Kafka 服务端允许，生产建议使用 Strimzi/Kafka Topic CRD） */
    private boolean autoCreateTopics = false;

    /** 需要自动创建的 Topic 定义 */
    private List<Topic> topics = new ArrayList<>();

    @Data
    public static class Topic {
        private String name;
        private int partitions = 3;
        private short replicas = 1;
    }
}
