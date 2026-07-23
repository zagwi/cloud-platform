package com.example.cloud.job.task;

import com.example.cloud.api.user.client.UserClient;
import com.example.cloud.api.user.dto.UserDTO;
import com.example.cloud.common.core.result.Result;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * 示例定时任务
 * 生产环境多副本部署时建议引入 ShedLock 或 XXL-Job 保证任务不重复执行
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class UserSyncJob {

    private final UserClient userClient;

    /** 每 5 分钟执行一次：巡检用户服务 */
    @Scheduled(cron = "0 */5 * * * ?")
    public void syncUserStatus() {
        log.info("[定时任务] 用户状态巡检开始");
        Result<UserDTO> result = userClient.getById(1L);
        if (result.getCode() == 0) {
            log.info("[定时任务] user-service 正常, 样本用户: {}", result.getData().getUsername());
        } else {
            log.warn("[定时任务] user-service 异常: {}", result.getMessage());
        }
    }

    /** 每天凌晨 2 点执行：模拟数据归档 */
    @Scheduled(cron = "0 0 2 * * ?")
    public void archiveData() {
        log.info("[定时任务] 数据归档任务执行");
        // TODO: 调用业务服务接口执行归档逻辑
    }

    /** 固定间隔任务：每 30 秒上报一次心跳日志 */
    @Scheduled(fixedRate = 30_000)
    public void heartbeat() {
        log.debug("[定时任务] job 服务心跳正常");
    }
}
