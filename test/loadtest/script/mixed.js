// 混合场景：80% 读 (user-read) / 20% 写 (order-create)，按 name 标签区分接口
// constant-arrival-rate：RATE 直接决定目标 rps，VU 池按需扩容；sleep 已移除避免人为限速。
import http from 'k6/http';
import { check } from 'k6';
import { BASE_URL, RATE, VUS, MAXVUS, DURATION } from './config.js';

export const options = {
  scenarios: {
    mixed: {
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
  },
};

export default function () {
  if (Math.random() < 0.8) {
    const id = Math.floor(Math.random() * 100) + 1;
    const res = http.get(`${BASE_URL}/api/user/${id}`, { tags: { name: 'user-read' } });
    check(res, { 'user ok': (r) => r.status < 400 });
  } else {
    const userId = Math.floor(Math.random() * 100) + 1;
    const amount = Math.round(Math.random() * 10000) / 100;
    const res = http.post(
      `${BASE_URL}/api/order`,
      JSON.stringify({ userId: userId, amount: amount }),
      { headers: { 'Content-Type': 'application/json' }, tags: { name: 'order-create' } }
    );
    check(res, { 'order ok': (r) => r.status < 400 });
  }
}
