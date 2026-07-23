package com.example.cloud.order.service.impl;

import com.example.cloud.api.order.dto.OrderDTO;
import com.example.cloud.api.order.event.OrderCreatedEvent;
import com.example.cloud.api.user.client.UserClient;
import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.common.core.exception.BusinessException;
import com.example.cloud.common.core.result.Result;
import com.example.cloud.common.core.result.ResultCode;
import com.example.cloud.common.kafka.producer.KafkaProducerService;
import com.example.cloud.order.entity.OrderEntity;
import com.example.cloud.order.mapper.OrderMapper;
import com.example.cloud.order.service.OrderService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.UUID;

@Slf4j
@Service
@RequiredArgsConstructor
public class OrderServiceImpl implements OrderService {

    private final OrderMapper orderMapper;
    private final UserClient userClient;
    private final KafkaProducerService kafkaProducerService;

    @Override
    public OrderDTO getById(Long id) {
        OrderEntity entity = orderMapper.selectById(id);
        if (entity == null) {
            throw new BusinessException(ResultCode.NOT_FOUND, "订单不存在: " + id);
        }
        OrderDTO dto = toDTO(entity);
        // 隐式接口调用：通过 Feign 按服务名调用 user-service
        Result<UserDTO> userResult = userClient.getById(entity.getUserId());
        if (userResult.getCode() == 0 && userResult.getData() != null) {
            dto.setUsername(userResult.getData().getUsername());
        }
        return dto;
    }

    @Override
    @Transactional(rollbackFor = Exception.class)
    public OrderDTO create(Long userId, BigDecimal amount) {
        // 1. Feign 校验用户存在
        Result<UserDTO> userResult = userClient.getById(userId);
        if (userResult.getCode() != 0 || userResult.getData() == null) {
            throw new BusinessException(ResultCode.BAD_REQUEST, "用户不存在或用户服务不可用: " + userId);
        }

        // 2. 落库
        OrderEntity entity = new OrderEntity();
        entity.setOrderNo("ORD" + UUID.randomUUID().toString().replace("-", "").substring(0, 16).toUpperCase());
        entity.setUserId(userId);
        entity.setAmount(amount);
        entity.setStatus(0);
        orderMapper.insert(entity);

        // 3. 发送 Kafka 事件
        OrderCreatedEvent event = new OrderCreatedEvent();
        event.setOrderId(entity.getId());
        event.setOrderNo(entity.getOrderNo());
        event.setUserId(userId);
        event.setAmount(amount);
        event.setCreatedAt(LocalDateTime.now());
        kafkaProducerService.send(OrderCreatedEvent.TOPIC, String.valueOf(userId), event);

        OrderDTO dto = toDTO(entity);
        dto.setUsername(userResult.getData().getUsername());
        return dto;
    }

    private OrderDTO toDTO(OrderEntity entity) {
        OrderDTO dto = new OrderDTO();
        dto.setId(entity.getId());
        dto.setOrderNo(entity.getOrderNo());
        dto.setUserId(entity.getUserId());
        dto.setAmount(entity.getAmount());
        dto.setStatus(entity.getStatus());
        return dto;
    }
}
