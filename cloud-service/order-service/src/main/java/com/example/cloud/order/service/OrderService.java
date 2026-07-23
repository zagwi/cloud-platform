package com.example.cloud.order.service;

import com.example.cloud.api.order.dto.OrderDTO;

import java.math.BigDecimal;

public interface OrderService {

    OrderDTO getById(Long id);

    OrderDTO create(Long userId, BigDecimal amount);
}
