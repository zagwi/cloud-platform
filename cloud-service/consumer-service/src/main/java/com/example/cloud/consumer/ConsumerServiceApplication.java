package com.example.cloud.consumer;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.autoconfigure.jdbc.DataSourceAutoConfiguration;
import org.springframework.cloud.client.discovery.EnableDiscoveryClient;

/**
 * 纯消费端服务：仅订阅 Kafka 事件，无数据库依赖。
 * 排除 DataSourceAutoConfiguration，避免 common-mybatis 在无数据源时启动失败。
 */
@EnableDiscoveryClient
@SpringBootApplication(scanBasePackages = "com.example.cloud.consumer",
        exclude = DataSourceAutoConfiguration.class)
public class ConsumerServiceApplication {

    public static void main(String[] args) {
        SpringApplication.run(ConsumerServiceApplication.class, args);
    }
}
