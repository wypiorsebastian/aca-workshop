import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  stages: [
    { duration: '15s', target: 50 },  // ramp-up do 50 VU
    { duration: '60s', target: 50 },  // utrzymaj 50 VU przez 60s
    { duration: '10s', target: 0  },  // ramp-down
  ],
  thresholds: {
    http_req_failed:   ['rate<0.01'],   // < 1% błędów
    http_req_duration: ['p(95)<2000'],  // 95% requestów < 2s
  },
};

export default function () {
  const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
  check(res, { 'status 200': (r) => r.status === 200 });
  sleep(0.1);
}