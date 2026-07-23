package com.example.cloud.api.user.client;

import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.common.core.result.Result;
import com.example.cloud.common.core.result.ResultCode;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

/**
 * 用户服务降级实现（配合 Resilience4j 熔断）
 */
@Slf4j
@Component
public class UserClientFallback implements UserClient {

    @Override
    public Result<UserDTO> getById(Long id) {
        log.warn("user-service 调用失败，触发降级, id={}", id);
        return Result.fail(ResultCode.SERVICE_UNAVAILABLE, "用户服务暂不可用，请稍后重试");
    }
}
