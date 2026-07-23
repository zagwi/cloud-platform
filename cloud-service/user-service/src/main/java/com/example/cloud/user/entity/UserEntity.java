package com.example.cloud.user.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import com.example.cloud.common.mybatis.entity.BaseEntity;
import lombok.Data;
import lombok.EqualsAndHashCode;

@Data
@EqualsAndHashCode(callSuper = true)
@TableName("t_user")
public class UserEntity extends BaseEntity {

    private String username;
    private String nickname;
    private String email;
    /** 0-禁用 1-正常 */
    private Integer status;
    /** 累计下单数（Kafka 消费更新） */
    private Integer orderCount;
}
