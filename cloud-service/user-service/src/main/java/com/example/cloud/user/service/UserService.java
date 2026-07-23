package com.example.cloud.user.service;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.example.cloud.api.user.dto.UserDTO;

public interface UserService {

    UserDTO getById(Long id);

    Page<UserDTO> page(long pageNum, long pageSize);

    UserDTO create(UserDTO dto);

    void increaseOrderCount(Long userId);
}
