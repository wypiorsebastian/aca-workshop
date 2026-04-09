import http from 'k6/http';
import { check, sleep } from 'k6';

// Test skupiony na CPU-intensive endpoincie /inventory/sync
export const options = {
  stages: [
    { duration: '10s', target: 20 },   // ramp-up do 20 VU
    { duration: '90s', target: 20 },   // utrzymaj 20 VU przez 90s (daj czas na scale-up)
    { duration: '10s', target: 0  },   // ramp-down
  ],
  thresholds: {
    http_req_failed: ['rate<0.05'],    // < 5% błędów (sync może zwracać różne kody)
  },
};

export default function () {
  // Mieszaj sync z inventory - bardziej realistyczny scenariusz
  const isSyncRequest = Math.random() < 0.7;  // 30% to heavy sync requests

  if (isSyncRequest) {
    const res = http.post(`https://${__ENV.INVENTORY_URL}/inventory/sync`, null, {
      headers: { 'Content-Type': 'application/json' },
    });
    check(res, { 'sync ok': (r) => r.status === 200 || r.status === 204 });
  } else {
    const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
    check(res, { 'get ok': (r) => r.status === 200 });
  }

  sleep(0.5);
}