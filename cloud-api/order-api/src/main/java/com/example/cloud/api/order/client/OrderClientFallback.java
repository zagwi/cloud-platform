package com.example.cloud.api.order.client;

import com.example.cloud.api.order.dto.OrderDTO;
import com.example.cloud.common.core.result.Result;
import com.example.cloud.common.core.result.ResultCode;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * 订单服务降级实现（配合 Resilience4j 熔断）
 */
@Slf4j
@Component
public class OrderClientFallback implements OrderClient {

    @Override
    public Result<OrderDTO> getById(Long id) {
        log.warn("order-service 调用失败，触发降级, id={}", id);
        return Result.fail(ResultCode.SERVICE_UNAVAILABLE, "订单服务暂不可用，请稍后重试");
    }
}
