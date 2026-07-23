package com.example.cloud.api.order.dto;

import lombok.Data;

import java.io.Serializable;
import java.math.BigDecimal;

@Data
public class OrderDTO implements Serializable {

    private Long id;
    private String orderNo;
    private Long userId;
    private String username;
    private BigDecimal amount;
    private Integer status;
}
