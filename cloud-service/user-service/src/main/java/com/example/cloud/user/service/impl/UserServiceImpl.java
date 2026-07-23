package com.example.cloud.user.service.impl;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.api.user.event.UserOrderCountChangedEvent;
import com.example.cloud.common.core.exception.BusinessException;
import com.example.cloud.common.core.result.ResultCode;
import com.example.cloud.common.kafka.producer.KafkaProducerService;
import com.example.cloud.common.redis.core.RedisService;
import com.example.cloud.user.entity.UserEntity;
import com.example.cloud.user.mapper.UserMapper;
import com.example.cloud.user.service.UserService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.BeanUtils;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;

@Slf4j
@Service
@RequiredArgsConstructor
public class UserServiceImpl implements UserService {

    /** 用户缓存 key 前缀（user:{id}） */
    private static final String USER_CACHE_KEY_PREFIX = "user:";
    /** 用户缓存过期时间(秒) */
    private static final long USER_CACHE_TTL = 300;

    private final UserMapper userMapper;
    private final KafkaProducerService kafkaProducerService;
    private final RedisService redisService;

    @Override
    public UserDTO getById(Long id) {
        String key = USER_CACHE_KEY_PREFIX + id;
        // 1) 优先读缓存
        UserDTO cached = redisService.get(key, UserDTO.class);
        if (cached != null) {
            return cached;
        }
        // 2) 缓存未命中读 DB
        UserEntity entity = userMapper.selectById(id);
        if (entity == null) {
            throw new BusinessException(ResultCode.NOT_FOUND, "用户不存在: " + id);
        }
        UserDTO dto = toDTO(entity);
        // 3) 回写缓存
        redisService.set(key, dto, USER_CACHE_TTL);
        return dto;
    }

    @Override
    public Page<UserDTO> page(long pageNum, long pageSize) {
        Page<UserEntity> page = userMapper.selectPage(new Page<>(pageNum, pageSize), null);
        Page<UserDTO> result = new Page<>(page.getCurrent(), page.getSize(), page.getTotal());
        result.setRecords(page.getRecords().stream().map(this::toDTO).toList());
        return result;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public UserDTO create(UserDTO dto) {
        UserEntity entity = new UserEntity();
        BeanUtils.copyProperties(dto, entity, "id");
        entity.setStatus(1);
        entity.setOrderCount(0);
        userMapper.insert(entity);
        UserDTO saved = toDTO(entity);
        // 写入缓存，供后续读取命中
        redisService.set(USER_CACHE_KEY_PREFIX + entity.getId(), saved, USER_CACHE_TTL);
        return saved;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public void increaseOrderCount(Long userId) {
        userMapper.increaseOrderCount(userId);
        // 发布“用户累计下单数变更”事件，演示消息发送（与本地事务同库，演示场景可接受）
        UserOrderCountChangedEvent event = new UserOrderCountChangedEvent();
        event.setUserId(userId);
        event.setOrderCount(userMapper.selectById(userId).getOrderCount());
        event.setChangedAt(LocalDateTime.now());
        kafkaProducerService.send(UserOrderCountChangedEvent.TOPIC, String.valueOf(userId), event);
        // 失效用户缓存，下次读取从 DB 加载最新下单数
        redisService.delete(USER_CACHE_KEY_PREFIX + userId);
    }

    private UserDTO toDTO(UserEntity entity) {
        UserDTO dto = new UserDTO();
        BeanUtils.copyProperties(entity, dto);
        return dto;
    }
}
