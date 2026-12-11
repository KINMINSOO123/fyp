import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { resolve } from "node:path";
import { createClient } from "@supabase/supabase-js";

type Json = Record<string, unknown>;
type Sample = { ms: number; failure?: string };
type Status = "Pass" | "Fail" | "Not Verified";
type Operation = {
  name: string; limit: number; fraction: number; workload: string;
  samples: Sample[]; note?: string;
};

export function summarize(samples: Sample[], limit: number, fraction: number, applicable = true) {
  const good = samples.filter(s => s.failure === undefined).map(s => s.ms).sort((a, b) => a - b);
  const within = good.filter(ms => ms <= limit).length;
  const rate = samples.length ? within / samples.length : null;
  const status: Status = !applicable || samples.length < 30 ? "Not Verified"
    : rate! >= fraction ? "Pass" : "Fail";
  return { attempts: samples.length, min: good[0], max: good.at(-1),
    average: good.length ? good.reduce((sum, ms) => sum + ms, 0) / good.length : undefined,
    p95: good[Math.ceil(good.length * 0.95) - 1], rate,
    failed: samples.filter(s => s.failure !== undefined).length, status };
}

const fixtureEmail = "smart-bakery-performance@example.invalid";
const supabase = "http://127.0.0.1:54321";
const operations: Operation[] = [
  { name: "Login + profile", limit: 3000, fraction: .95, workload: "1 isolated manager", samples: [] },
  { name: "Dashboard API", limit: 3000, fraction: .95, workload: "20 category results, 1 day", samples: [] },
  { name: "Prediction history", limit: 3000, fraction: .95, workload: "20 predictions, 1 day", samples: [] },
  { name: "Inventory list", limit: 3000, fraction: .95, workload: "24 ingredient rows", samples: [] },
  { name: "Report list page 1", limit: 3000, fraction: .95, workload: "25 of 140 rows", samples: [] },
  { name: "Notification list page 1", limit: 3000, fraction: .95, workload: "50 of 60 notifications", samples: [] },
  { name: "Generate next-day predictions", limit: 15000, fraction: 1, workload: "20 x 365, real ML cold-start", samples: [] },
  { name: "Production recommendations", limit: 15000, fraction: 1, workload: "20 categories, 100 recipes, 48 batches", samples: [] },
  { name: "12-hour POS", limit: 30000, fraction: 1, workload: "20 categories, 06:00–18:00, 1,300 units", samples: [] },
  { name: "Seven-day report", limit: 30000, fraction: 1, workload: "7 dates x 20 = 140 completed rows", samples: [] },
];

function psql(args: string[]): string {
  // Explicit loopback connection. An inherited PG setting cannot retarget this run.
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^PG/i.test(key)));
  env.PGPASSWORD = process.env.SMART_BAKERY_TEST_PGPASSWORD ?? "postgres";
  env.PGCONNECT_TIMEOUT = "5";
  const result = spawnSync(process.env.SMART_BAKERY_TEST_PSQL ?? "psql",
    ["-X", "-w", "-qAt", "-h", "127.0.0.1", "-p", "54322", "-U", "postgres",
      "-d", "postgres", "-v", "ON_ERROR_STOP=1", ...args],
    { env, encoding: "utf8", timeout: 30_000 });
  if (result.error || result.status !== 0) {
    const diagnostic = result.stderr?.match(/(?:ERROR:|FATAL:|psql: error:)[^\r\n]*/)?.[0]
      ?.replaceAll(env.PGPASSWORD || "\0", "[redacted]");
    throw new Error(diagnostic ?? "Cannot run psql against local Supabase at 127.0.0.1:54322.");
  }
  return result.stdout.trim();
}

class RequestFailure extends Error {}

function object(value: unknown): Json {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new RequestFailure("unexpected response shape");
  }
  return value as Json;
}

function rows(value: unknown, expected: number, maximum = expected): unknown[] {
  if (!Array.isArray(value)) throw new RequestFailure("missing results array");
  if (value.length < expected || value.length > maximum) {
    throw new RequestFailure(`returned ${value.length} rows, expected ${expected}–${maximum}`);
  }
  return value;
}

async function request(url: string, headers: Record<string, string>, body?: Json, expected = 200) {
  const response = await fetch(url, {
    method: body === undefined ? "GET" : "POST",
    headers: { ...headers, ...(body === undefined ? {} : { "Content-Type": "application/json" }) },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(90_000),
  });
  const payload: unknown = await response.json().catch(() => null);
  if (response.status !== expected) {
    const code = payload && typeof payload === "object" && "error" in payload
      ? (payload.error as Json | null)?.code : undefined;
    throw new RequestFailure(`HTTP ${response.status}${typeof code === "string" &&
      /^[A-Z0-9_]+$/.test(code) ? ` ${code}` : ""}`);
  }
  return object(payload);
}

type Completion = () => void;

async function measure(op: Operation, attempts: number, call: () => Promise<Completion>,
    prepare?: () => void) {
  console.log(`Measuring ${op.name} (${attempts} sequential attempts)`);
  for (let i = 0; i < attempts; i++) {
    prepare?.();
    const started = performance.now();
    try {
      const verify = await call();
      const ms = performance.now() - started;
      verify();
      op.samples.push({ ms });
    } catch (error) {
      const failure = error instanceof RequestFailure ? error.message
        : error instanceof Error && error.name === "TimeoutError" ? "request timed out" : "network or client error";
      op.samples.push({ ms: performance.now() - started, failure });
      // The server may still be processing a timed-out write.
      if (prepare && !(error instanceof RequestFailure)) {
        op.note = "Stopped after an uncertain write. Do not rerun until the API has stopped.";
        throw new Error(op.note);
      }
    }
  }
}

async function main() {
  if (process.env.SMART_BAKERY_PERF !== "1") {
    throw new Error("Opt in with SMART_BAKERY_PERF=1 on the dedicated local Supabase stack.");
  }
  const limit = Number(process.env.SMART_BAKERY_PERF_ATTEMPTS ?? "30");
  if (!Number.isInteger(limit) || limit < 1 || limit > 100) throw new Error("Attempts must be 1–100.");
  const publicKey = process.env.PERF_SUPABASE_ANON_KEY?.trim();
  const serviceKey = process.env.PERF_SUPABASE_SERVICE_ROLE_KEY?.trim();
  if (!publicKey || !serviceKey) throw new Error("Set PERF_SUPABASE_ANON_KEY and PERF_SUPABASE_SERVICE_ROLE_KEY from local Supabase.");
  const marker = psql(["-c", "select to_regclass('public.smart_bakery_integration_database') is not null"]);
  if (marker !== "t") throw new Error("The dedicated local integration marker is missing.");
  const dateSql = "select (now() at time zone timezone)::date from public.bakery_settings where singleton_guard";
  const today = psql(["-c", dateSql]);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(today)) throw new Error("Bakery date unavailable.");
  const daysFromToday = (n: number) => new Date(Date.parse(today) + n * 86_400_000).toISOString().slice(0, 10);
  const reportQuery = `period=CUSTOM&fromDate=${daysFromToday(-7)}&toDate=${daysFromToday(-1)}`;
  const tomorrow = daysFromToday(1);
  const password = `Aa2!${randomBytes(24).toString("hex")}`;
  const knownUser = psql(["-c", `select id from auth.users where email = '${fixtureEmail}'`]);
  const fixtureOnly = psql(["-c", `select not exists (select from public.user_profiles p
    join auth.users u on u.id = p.user_id where u.email is distinct from '${fixtureEmail}')
    and not exists (select from public.bread_categories where name !~ '^PERF Bread [0-9]+$')
    and not exists (select from public.ingredients where name !~ '^PERF Ingredient [0-9]+$')
    and not exists (select from public.fcm_tokens)`]);
  if (fixtureOnly !== "t") throw new Error("Existing users, catalogue or push tokens prevent fixture setup.");

  const local = createClient(supabase, serviceKey, { auth: { persistSession: false } });
  const credentials = knownUser
    ? await local.auth.admin.updateUserById(knownUser, { password })
    : await local.auth.admin.createUser({ email: fixtureEmail, password, email_confirm: true });
  if (credentials.error || !credentials.data.user) throw new Error("Local Supabase could not provision the test account.");
  const actor = credentials.data.user.id;
  const fixture = (action: string) => psql(["-v", `actor=${actor}`, "-v", `action=${action}`,
    "-v", `date=${today}`,
    "-f", resolve(__dirname, "../../../supabase/verification/performance_fixture.sql")]);
  fixture("seed");

  process.env.SUPABASE_URL = supabase;
  process.env.SUPABASE_SERVICE_ROLE_KEY = serviceKey;
  process.env.ML_SERVICE_URL = "http://127.0.0.1:8000";
  delete process.env.GOOGLE_APPLICATION_CREDENTIALS;
  delete process.env.FIREBASE_PROJECT_ID;
  const { default: app } = require("../app.js") as typeof import("../app.js");
  const server = app.listen(0, "127.0.0.1");
  try {
    await once(server, "listening");
    const address = server.address();
    if (!address || typeof address === "string") throw new Error("Unable to start the isolated API.");
    const base = `http://127.0.0.1:${address.port}`;
    const login = async () => {
      const session = await request(`${supabase}/auth/v1/token?grant_type=password`,
        { apikey: publicKey }, { email: fixtureEmail, password });
      const token = session.access_token;
      if (typeof token !== "string") throw new RequestFailure("no login session");
      const profile = await request(`${base}/api/profile/me`, { Authorization: `Bearer ${token}` });
      return { token, verify: () => {
        if (object(profile.data).role !== "BAKERY_MANAGER") throw new RequestFailure("wrong account role");
      } };
    };
    const auth = await login(); // Untimed setup request for reuse by authenticated operations.
    auth.verify();
    const headers = { Authorization: `Bearer ${auth.token}` };
    const path = async (route: string, body?: Json) =>
      (await request(base + route, headers, body, body ? 201 : 200)).data;
    const exactly = (op: number, route: string, count: number, key?: string) =>
      measure(operations[op]!, limit, async () => {
        const data = await path(route);
        return () => { rows(key ? object(data)[key] : data, count); };
      });

    console.log(`Isolated API benchmark | ${today} | ${process.platform} ${process.arch} | Node ${process.version}`);
    console.log("Timing includes request and response parsing. Fixture setup and resets are outside the timer.");
    await measure(operations[0]!, limit, async () => (await login()).verify);
    await exactly(1, `/api/dashboard?date=${daysFromToday(-1)}`, 20, "rows");
    await exactly(2, `/api/predictions/${daysFromToday(-1)}`, 20);
    await exactly(3, "/api/inventory/ingredients", 24);
    await exactly(4, `/api/reports/daily-records?${reportQuery}&page=1`, 25, "rows");
    await measure(operations[5]!, limit, async () => {
      const data = object(await path("/api/notifications?page=1&unreadOnly=false"));
      return () => {
        rows(data.items, 50);
        if (data.total !== 60) throw new RequestFailure("expected 60 notification records");
      };
    });
    let mlReady = false;
    try { await request("http://127.0.0.1:8000/health", process.env.ML_INTERNAL_TOKEN
      ? { Authorization: `Bearer ${process.env.ML_INTERNAL_TOKEN}` } : {}); mlReady = true; } catch { /* reported below */ }
    if (mlReady) {
      await measure(operations[6]!, limit, async () => {
        const data = object(await path("/api/predictions", { targetDate: tomorrow }));
        return () => {
          for (const entry of rows(data.predictions, 20)) {
            const prediction = object(entry);
            if (prediction.predictionMode !== "COLD_START" ||
                object(prediction.context).selectedHistoryDayCount !== 365) {
              throw new RequestFailure("expected cold-start prediction with 365 selected dates");
            }
          }
        };
      }, () => { fixture("prediction"); });
    } else operations[6]!.note = "ML service is unavailable at 127.0.0.1:8000.";
    fixture("planning");
    await exactly(7, `/api/recommendations/${tomorrow}`, 20, "entries");
    if (process.env.OPENWEATHER_API_KEY && process.env.BAKERY_LATITUDE && process.env.BAKERY_LONGITUDE) {
      await measure(operations[8]!, limit, async () => {
        const data = object(await path("/api/simulations", { date: today }));
        return () => {
          const items = rows(data.items, 20);
          if (!items.every(item => object(item).produced === 65)) {
            throw new RequestFailure("POS did not produce 65 units per category");
          }
        };
      }, () => { fixture("pos"); });
      fixture("pos");
    } else operations[8]!.note = "Live OpenWeather key and coordinates were not supplied.";
    await exactly(9, `/api/reports?${reportQuery}`, 140, "rows");
  } finally {
    server.closeAllConnections();
    server.close();
  }
}

function printSummary() {
  const ms = (value?: number) => value === undefined ? "—" : value.toFixed(1);
  console.table(operations.map(op => {
    const result = summarize(op.samples, op.limit, op.fraction);
    return { operation: op.name, n: result.attempts,
      "min ms": ms(result.min), "avg ms": ms(result.average), "max ms": ms(result.max),
      "p95 ms": ms(result.p95), "limit ms": op.limit,
      "within %": result.rate === null ? "—" : (result.rate * 100).toFixed(1),
      failed: result.failed, status: result.status };
  }));
  for (const op of operations) {
    const failures = [...new Set(op.samples.flatMap(s => s.failure ? [s.failure] : []))];
    if (op.samples.length || op.note || failures.length) {
      console.log(`${op.name} — ${[op.workload, op.note, ...failures].filter(Boolean).join(" | ")}`);
    }
  }
}

if (require.main === module) {
  main().catch(error => {
    console.error(error instanceof RequestFailure ? error.message
      : error instanceof Error ? error.message : "Benchmark setup failed.");
    process.exitCode = 1;
  }).finally(() => {
    printSummary();
    if (operations.some(op => summarize(op.samples, op.limit, op.fraction).status !== "Pass")) {
      process.exitCode = 1;
    }
  });
}
