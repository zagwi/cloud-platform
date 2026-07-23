package com.example.cloud.consumer.stats;

import lombok.Getter;
import org.springframework.stereotype.Component;

import java.util.concurrent.atomic.AtomicLong;

/**
 * 消费端累计统计（内存计数器，演示消费端可观测能力）。
 */
@Component
@Getter
public class ConsumerStats {

    private final AtomicLong orderCreatedCount = new AtomicLong();
    private final AtomicLong userCountChangedCount = new AtomicLong();
    private final AtomicLong deadLetterCount = new AtomicLong();

    public void recordOrderCreated() {
        orderCreatedCount.incrementAndGet();
    }

    public void recordUserCountChanged() {
        userCountChangedCount.incrementAndGet();
    }

    public void recordDeadLetter() {
        deadLetterCount.incrementAndGet();
    }
}
