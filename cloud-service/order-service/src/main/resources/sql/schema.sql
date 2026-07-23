CREATE DATABASE IF NOT EXISTS cloud_order DEFAULT CHARACTER SET utf8mb4;
USE cloud_order;

CREATE TABLE IF NOT EXISTS t_order (
    id          BIGINT         NOT NULL COMMENT '主键(雪花ID)',
    order_no    VARCHAR(32)    NOT NULL COMMENT '订单号',
    user_id     BIGINT         NOT NULL COMMENT '用户ID',
    amount      DECIMAL(12, 2) NOT NULL COMMENT '订单金额',
    status      TINYINT        NOT NULL DEFAULT 0 COMMENT '0-待支付 1-已支付 2-已取消',
    create_time DATETIME       NOT NULL COMMENT '创建时间',
    update_time DATETIME       NOT NULL COMMENT '更新时间',
    deleted     TINYINT        NOT NULL DEFAULT 0 COMMENT '逻辑删除',
    PRIMARY KEY (id),
    UNIQUE KEY uk_order_no (order_no),
    KEY idx_user_id (user_id)
) ENGINE = InnoDB COMMENT '订单表';
