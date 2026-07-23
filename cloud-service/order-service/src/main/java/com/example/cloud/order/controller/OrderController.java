package com.example.cloud.order.controller;

import com.example.cloud.api.order.dto.OrderDTO;
import com.example.cloud.common.core.result.Result;
import com.example.cloud.order.service.OrderService;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotNull;
import lombok.Data;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.validation.annotation.Validated;

import java.math.BigDecimal;

@RestController
@RequestMapping("/order")
@RequiredArgsConstructor
public class OrderController {

    private final OrderService orderService;

    @GetMapping("/{id}")
    public Result<OrderDTO> getById(@PathVariable Long id) {
        return Result.ok(orderService.getById(id));
    }

    @PostMapping
    public Result<OrderDTO> create(@Validated @RequestBody CreateOrderRequest request) {
        return Result.ok(orderService.create(request.getUserId(), request.getAmount()));
    }

    @Data
    public static class CreateOrderRequest {
        @NotNull(message = "userId 不能为空")
        private Long userId;
        @NotNull(message = "amount 不能为空")
        @DecimalMin(value = "0.01", message = "金额必须大于 0")
        private BigDecimal amount;
    }
}
