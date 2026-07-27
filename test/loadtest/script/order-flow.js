// 主场景：下单全链路
// POST /api/order -> order-service -> Feign 调 user-service 校验 + 发 Kafka 事件 -> MySQL 写 + Redis
import http from 'k6/http';
import { check } from 'k6';
import { BASE_URL, RATE, VUS, MAXVUS, DURATION } from './config.js';

export const options = {
  scenarios: {
    order: {
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: VUS,
      maxVUs: MAXVUS,
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(95)<500'],
  },
};

export default function () {
  const userId = Math.floor(Math.random() * 100) + 1;
  const amount = Math.round(Math.random() * 10000) / 100;
  const res = http.post(
    `${BASE_URL}/api/order`,
    JSON.stringify({ userId: userId, amount: amount }),
    { headers: { 'Content-Type': 'application/json' }, tags: { name: 'order-create' } }
  );
  check(res, { 'order created (2xx)': (r) => r.status >= 200 && r.status < 300 });
}
