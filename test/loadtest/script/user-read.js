// 用户查询场景：GET /api/user/{id}（首次走 DB，之后命中 Redis 缓存）
import http from 'k6/http';
import { check } from 'k6';
import { BASE_URL, RATE, VUS, MAXVUS, DURATION } from './config.js';

export const options = {
  scenarios: {
    user: {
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
    http_req_duration: ['p(95)<300'],
  },
};

export default function () {
  const id = Math.floor(Math.random() * 100) + 1;
  const res = http.get(`${BASE_URL}/api/user/${id}`, { tags: { name: 'user-read' } });
  check(res, { 'user ok (2xx)': (r) => r.status >= 200 && r.status < 300 });
}
