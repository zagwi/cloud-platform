package com.example.cloud.common.redis.config;

import com.example.cloud.common.redis.core.RedisService;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.boot.autoconfigure.AutoConfiguration;
import org.springframework.boot.autoconfigure.condition.ConditionalOnBean;
import org.springframework.boot.autoconfigure.condition.ConditionalOnClass;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.context.annotation.Bean;
import org.springframework.data.redis.connection.RedisConnectionFactory;
import org.springframework.data.redis.core.RedisTemplate;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.serializer.GenericJackson2JsonRedisSerializer;
import org.springframework.data.redis.serializer.StringRedisSerializer;

/**
 * Redis 公共自动装配：
 * 1. 注册 JSON 序列化（带类型信息）的 RedisTemplate<String, Object>（名为 objectRedisTemplate）
 * 2. 注册统一封装的 RedisService（读写/过期/计数等便捷方法）
 * 仅当配置了 spring.data.redis（存在 RedisConnectionFactory）时生效，未配置不创建 bean，不影响启动。
 */
@AutoConfiguration(after = org.springframework.boot.autoconfigure.data.redis.RedisAutoConfiguration.class)
@ConditionalOnClass(RedisTemplate.class)
public class CommonRedisAutoConfiguration {

    @Bean
    @ConditionalOnBean(RedisConnectionFactory.class)
    @ConditionalOnMissingBean(name = "objectRedisTemplate")
    public RedisTemplate<String, Object> objectRedisTemplate(RedisConnectionFactory factory) {
        RedisTemplate<String, Object> template = new RedisTemplate<>();
        template.setConnectionFactory(factory);
        GenericJackson2JsonRedisSerializer json = new GenericJackson2JsonRedisSerializer();
        StringRedisSerializer string = new StringRedisSerializer();
        template.setKeySerializer(string);
        template.setHashKeySerializer(string);
        template.setValueSerializer(json);
        template.setHashValueSerializer(json);
        template.afterPropertiesSet();
        return template;
    }

    @Bean
    @ConditionalOnBean(RedisConnectionFactory.class)
    @ConditionalOnMissingBean
    public RedisService redisService(@Qualifier("objectRedisTemplate") RedisTemplate<String, Object> redisTemplate,
                                     StringRedisTemplate stringRedisTemplate,
                                     ObjectMapper objectMapper) {
        return new RedisService(redisTemplate, stringRedisTemplate, objectMapper);
    }
}
