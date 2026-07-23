package com.example.cloud.user.controller;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.common.core.result.Result;
import com.example.cloud.user.service.UserService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/user")
@RequiredArgsConstructor
public class UserController {

    private final UserService userService;

    @GetMapping("/{id}")
    public Result<UserDTO> getById(@PathVariable Long id) {
        return Result.ok(userService.getById(id));
    }

    @GetMapping("/page")
    public Result<Page<UserDTO>> page(@RequestParam(defaultValue = "1") long pageNum,
                                      @RequestParam(defaultValue = "10") long pageSize) {
        return Result.ok(userService.page(pageNum, pageSize));
    }

    @PostMapping
    public Result<UserDTO> create(@RequestBody UserDTO dto) {
        return Result.ok(userService.create(dto));
    }
}
