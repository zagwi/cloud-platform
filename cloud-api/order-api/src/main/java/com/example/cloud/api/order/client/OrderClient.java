package com.example.cloud.api.order.client;

import com.example.cloud.api.order.dto.OrderDTO;
import com.example.cloud.common.core.result.Result;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;

/**
 * 订单服务 Feign 客户端
 */
@FeignClient(name = "order-service", path = "/order", fallback = OrderClientFallback.class)
public interface OrderClient {

    @GetMapping("/{id}")
    Result<OrderDTO> getById(@PathVariable("id") Long id);
}
