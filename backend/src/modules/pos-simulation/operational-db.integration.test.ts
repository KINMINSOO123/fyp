import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { resolve } from "node:path";
import { test } from "node:test";

const enabled = process.env.SMART_BAKERY_DB_TEST === "1";
const cases = [
  ["SB-DB-01", "POS consumes eligible batches in FEFO order at saved batch prices"],
  ["SB-DB-02", "Insufficient usable stock leaves stock and operational records unchanged"],
  ["SB-DB-03", "A repeated completed POS request does not write again"],
  ["SB-DB-04", "Donation and disposal reconcile leftovers and reject over-allocation"],
] as const;

for (const [id, description] of cases) {
  test(`${id} ${description}`, {
    skip: enabled ? false : "Set SMART_BAKERY_DB_TEST=1 for the isolated local Supabase database",
  }, () => {
    const port = process.env.SMART_BAKERY_TEST_PGPORT ?? "54322";
    assert.match(port, /^\d{1,5}$/);
    const env = { ...process.env };
    for (const name of Object.keys(env)) {
      if (/^PG/i.test(name)) delete env[name];
    }
    env.PGPASSWORD = process.env.SMART_BAKERY_TEST_PGPASSWORD ?? "postgres";
    env.PGCONNECT_TIMEOUT = "5";
    const result = spawnSync(process.env.SMART_BAKERY_TEST_PSQL ?? "psql", [
      "-X", "-w", "-qAt", "-h", "127.0.0.1", "-p", port, "-U", "postgres",
      "-d", "postgres", "-v", "ON_ERROR_STOP=1",
      "-v", `case_id=${id}`, "-f",
      resolve(__dirname, "../../../../supabase/verification/operational_rpc_integration.sql"),
    ], { env, encoding: "utf8", timeout: 30_000 });
    if (result.error) assert.fail(`${id}: psql could not run. Check its path and timeout.`);
    const diagnostic = result.stderr.split(/\r?\n/)
      .find(line => /ERROR:|FATAL:|psql: error:/.test(line))
      ?.replaceAll(env.PGPASSWORD || "\0", "[redacted]");
    assert.equal(result.status, 0, diagnostic ?? `${id}: psql exited unsuccessfully`);
    assert.ok(result.stdout.split(/\r?\n/).includes(`PASS ${id}`));
  });
}
