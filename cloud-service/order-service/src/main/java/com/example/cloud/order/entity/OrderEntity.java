package com.example.cloud.order.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import com.example.cloud.common.mybatis.entity.BaseEntity;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.math.BigDecimal;

@Data
@EqualsAndHashCode(callSuper = true)
@TableName("t_order")
public class OrderEntity extends BaseEntity {

    private String orderNo;
    private Long userId;
    private BigDecimal amount;
    /** 0-待支付 1-已支付 2-已取消 */
    private Integer status;
}
