CREATE DATABASE IF NOT EXISTS cloud_user DEFAULT CHARACTER SET utf8mb4;
USE cloud_user;

CREATE TABLE IF NOT EXISTS t_user (
    id          BIGINT       NOT NULL COMMENT '主键(雪花ID)',
    username    VARCHAR(64)  NOT NULL COMMENT '用户名',
    nickname    VARCHAR(64)  DEFAULT NULL COMMENT '昵称',
    email       VARCHAR(128) DEFAULT NULL COMMENT '邮箱',
    status      TINYINT      NOT NULL DEFAULT 1 COMMENT '0-禁用 1-正常',
    order_count INT          NOT NULL DEFAULT 0 COMMENT '累计下单数',
    create_time DATETIME     NOT NULL COMMENT '创建时间',
    update_time DATETIME     NOT NULL COMMENT '更新时间',
    deleted     TINYINT      NOT NULL DEFAULT 0 COMMENT '逻辑删除',
    PRIMARY KEY (id),
    UNIQUE KEY uk_username (username)
) ENGINE = InnoDB COMMENT '用户表';

INSERT INTO t_user (id, username, nickname, email, status, order_count, create_time, update_time, deleted)
VALUES (1, 'admin', '管理员', 'admin@example.com', 1, 0, NOW(), NOW(), 0)
ON DUPLICATE KEY UPDATE update_time = NOW();
