package com.example.cloud.api.user.client;

import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.common.core.result.Result;
import org.springframework.cloud.openfeign.FeignClient;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;

/**
 * 用户服务 Feign 客户端（隐式接口调用）
 * 通过注册中心按服务名负载均衡调用，无需感知实例地址
 */
@FeignClient(name = "user-service", path = "/user", fallback = UserClientFallback.class)
public interface UserClient {

    @GetMapping("/{id}")
    Result<UserDTO> getById(@PathVariable("id") Long id);
}
