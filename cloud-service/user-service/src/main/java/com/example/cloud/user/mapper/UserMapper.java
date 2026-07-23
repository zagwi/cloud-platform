package com.example.cloud.user.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.example.cloud.user.entity.UserEntity;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

public interface UserMapper extends BaseMapper<UserEntity> {

    @Update("UPDATE t_user SET order_count = order_count + 1 WHERE id = #{userId} AND deleted = 0")
    int increaseOrderCount(@Param("userId") Long userId);
}
