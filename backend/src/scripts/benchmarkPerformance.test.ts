import assert from "node:assert/strict";
import { test } from "node:test";
import { summarize } from "./benchmarkPerformance.js";

test("uses nearest-rank p95 and counts failures against the 95% target", () => {
  const samples = Array.from({ length: 29 }, (_, i) => ({ ms: i + 1 }));
  const result = summarize([...samples, { ms: 2, failure: "HTTP 503" }], 3000, .95);
  assert.equal(result.p95, 28);
  assert.equal(result.average, 15);
  assert.equal(result.rate, 29 / 30);
  assert.equal(result.failed, 1);
  assert.equal(result.status, "Pass");
});

test("requires every attempt for an all-attempt SLA and marks short runs unverified", () => {
  const samples = Array.from({ length: 29 }, () => ({ ms: 100 }));
  assert.equal(summarize(samples, 15000, 1).status, "Not Verified");
  assert.equal(summarize([...samples, { ms: 15000 }], 15000, 1).status, "Pass");
  assert.equal(summarize([...samples, { ms: 15001 }], 15000, 1).status, "Fail");
  assert.equal(summarize([], 15000, 1).rate, null);
});
