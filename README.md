# Smart Bakery Food Waste Reduction System

## 1. Project overview

Smart Bakery helps bakery managers forecast bread demand, plan production around usable ingredient stock, simulate sales, and track donations and waste. Administrators manage the catalogue, accounts, settings and prediction models. The project includes a Flutter app, a Node.js/TypeScript API, a Python forecasting service and a Supabase PostgreSQL database.

## 2. Prerequisites

- Windows PowerShell, Flutter with Dart 3.10.8 or a compatible Dart 3 release, Android SDK tools (including `adb`), and Java 17. Run `flutter doctor` and prepare an Android emulator or USB-connected phone with USB debugging enabled.
- Node.js and npm, Python and pip. Node.js 24 and Python 3.11 were used to verify the project.
- Docker Desktop running, PostgreSQL's `psql` on PATH, and the Supabase CLI through `npx`. A local Supabase stack and the included sample data are enough for the basic demo. The hosted project and its saved report data require access from the author.

## 3. Setup and startup

### 1. Set up Supabase

From the repository root in PowerShell, start a fresh local stack in a short-named temporary folder. Run this once. Keep the setup output private and use its local database password, public/anon key and legacy `SERVICE_ROLE_KEY` where indicated below. To see the local values again, run `npx --yes supabase status -o env` from the temporary folder.

```powershell
$repo = (Get-Location).Path
$local = Join-Path $env:TEMP 'sb-fyp-local'
New-Item -ItemType Directory -Path $local -ErrorAction Stop | Out-Null
Set-Location -LiteralPath $local
npx --yes supabase init
if ($LASTEXITCODE -ne 0) { throw 'Supabase init failed.' }
npx --yes supabase start
if ($LASTEXITCODE -ne 0) { throw 'Supabase start failed.' }
Set-Location -LiteralPath $repo
```

Run the next block in the same window. The archived migrations include a historical replay transfer, a settings backfill and three repairs specific to the original demonstration database. This fresh-install command applies the schema and leaves those historical data changes out. Demo settings are loaded in section 4.

```powershell
$db = @('-X', '-w', '-h', '127.0.0.1', '-p', '54322', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1')
function Set-LocalDbPassword {
    $value = Read-Host 'Local Supabase database password' -AsSecureString
    $env:PGPASSWORD = [System.Net.NetworkCredential]::new('', $value).Password
}
function Invoke-LocalSql([string]$sql) {
    $sql | & psql @db -q -f -
    if ($LASTEXITCODE -ne 0) { throw 'Local SQL failed. Read the first error above.' }
}
Set-LocalDbPassword
try {
    $fresh = & psql @db -qAtc "SELECT to_regclass('public.user_profiles') IS NULL AND to_regclass('auth.users') IS NOT NULL AND to_regclass('storage.buckets') IS NOT NULL"
    if ($LASTEXITCODE -ne 0 -or $fresh -ne 't') { throw 'Use a fresh local Supabase database.' }
    Invoke-LocalSql 'CREATE EXTENSION IF NOT EXISTS pg_cron;'
    foreach ($file in (Get-ChildItem .\supabase\migrations -Filter '*.sql' -File | Sort-Object Name)) {
        $version = $file.BaseName.Split('_')[0]
        if ($version -in @('20261119000600', '20261119000700', '20261119000800')) { continue }
        Write-Host "Applying $($file.Name)"
        if ($version -eq '20261119000100') {
            $sql = Get-Content -LiteralPath $file.FullName -Raw
            $transfer = [regex]'(?ms)^DO \$\$\s*\r?\nDECLARE run_row\b.*?(?=^DROP TRIGGER prevent_experiment_model_activation)'
            if ($transfer.Matches($sql).Count -ne 1) { throw 'Historical migration layout changed.' }
            Invoke-LocalSql ($transfer.Replace($sql, '', 1))
        } elseif ($version -eq '20261119000300') {
            $sql = Get-Content -LiteralPath $file.FullName -Raw
            $parts = [regex]::Split($sql, '(?m)^-- The only intentionally replaced prediction setting')
            if ($parts.Count -ne 2) { throw 'Settings migration layout changed.' }
            Invoke-LocalSql ($parts[0] + "`nCOMMIT;")
        } else {
            & psql @db -q -f $file.FullName
            if ($LASTEXITCODE -ne 0) { throw "Setup stopped at $($file.Name)." }
        }
    }
    Invoke-LocalSql "NOTIFY pgrst, 'reload schema';"
} finally {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
```

### 2. Start the Python forecasting service

In a new PowerShell window at the repository root, run the following. In `ml_service/.env`, replace the example `ML_INTERNAL_TOKEN` with a private random value. Use the same value in the backend.

```powershell
Set-Location .\ml_service
if (!(Test-Path .env)) { Copy-Item .env.example .env }
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
# Save the edited .env before running the next line.
.\.venv\Scripts\python.exe -m uvicorn app.main:app --env-file .env --host 127.0.0.1 --port 8000
```

### 3. Start the Node.js API

In another PowerShell window at the repository root, run the following. In `backend/.env`, set `SUPABASE_URL=http://127.0.0.1:54321`, set `SUPABASE_SERVICE_ROLE_KEY` to the local `SERVICE_ROLE_KEY`, and set the matching `ML_INTERNAL_TOKEN`. Keep `ML_SERVICE_URL=http://127.0.0.1:8000` and `PORT=3000`. Leave `OPENWEATHER_API_KEY` blank for the basic demo.

```powershell
Set-Location .\backend
if (!(Test-Path .env)) { Copy-Item .env.example .env }
npm ci
npm run build
# Save the edited .env before running the next line.
npm start
```

Check `http://127.0.0.1:8000/health` and `http://127.0.0.1:3000/api/health`. To check the API's database connection, run `npm run check:db` from `backend` after the build.

### 4. Run Flutter

From the repository root, start an emulator and replace the key placeholder with the local public/publishable or anon key. On a USB-connected phone, first run the two `adb reverse` commands shown below and change `$hostIp` to `127.0.0.1`.

```powershell
# Phone only
# adb reverse tcp:54321 tcp:54321
# adb reverse tcp:3000 tcp:3000
$hostIp = '10.0.2.2'
$publicKey = 'YOUR_LOCAL_PUBLISHABLE_OR_ANON_KEY'
flutter pub get
flutter run "--dart-define=SUPABASE_URL=http://${hostIp}:54321" "--dart-define=SUPABASE_PUBLISHABLE_KEY=$publicKey" "--dart-define=API_BASE_URL=http://${hostIp}:3000"
```

**Optional credentials.** For live weather and POS, set `OPENWEATHER_API_KEY`, `BAKERY_LATITUDE`, `BAKERY_LONGITUDE` and `BAKERY_HOLIDAY_STATE=KUL` in the backend. AI suggestions need `GEMINI_API_KEY` and `GEMINI_MODEL`. Background push needs a Firebase project, the backend's `FIREBASE_PROJECT_ID` and `GOOGLE_APPLICATION_CREDENTIALS`, `android/app/google-services.json`, and matching Flutter values from [`app_config.dart`](lib/core/config/app_config.dart). To try Google OAuth or password recovery, register `com.example.fyp://auth/google-callback` or `com.example.fyp://auth/reset-password` in Supabase Auth and configure the Google provider or email delivery.

## 4. Try the app

1. Open local Supabase Studio at `http://127.0.0.1:54323`. In **Authentication → Users**, create and confirm two email/password users for the demo. Copy their Auth user IDs. Use the following block in the repository-root window from setup step 1, replacing both UUID placeholders.

```powershell
$admin = [guid]'YOUR_ADMIN_AUTH_UUID'
$manager = [guid]'YOUR_MANAGER_AUTH_UUID'
Set-LocalDbPassword
try {
    Invoke-LocalSql "INSERT INTO public.user_profiles (user_id, full_name, role) VALUES ('$admin', 'Demo Administrator', 'SYSTEM_ADMINISTRATOR'), ('$manager', 'Demo Manager', 'BAKERY_MANAGER');"
    $files = @('initial_bread_categories', 'initial_ingredients', 'initial_recipes',
               'initial_inventory', 'initial_demo_stock', 'initial_system_settings', 'prediction_context_settings')
    foreach ($name in $files) {
        $sql = Get-Content -LiteralPath ".\supabase\setup\$name.sql" -Raw
        Invoke-LocalSql ($sql.Replace('PASTE_ADMIN_USER_ID_HERE', $admin.ToString()))
    }
} finally {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
```

2. Sign in as the demo manager. Open **More → Stock & Expiry** to see the sample stock, then use **Home → Generate prediction** for tomorrow and **Review plan** to see the production recommendations. The sample configuration supports forecasts without a saved model. For an optional POS demo, set up simulation baselines for the active breads, refresh the bakery year's KL public holidays, and confirm today's production plan.

## 5. Run the tests

| Run from | Command | What it needs |
| --- | --- | --- |
| Repository root | `flutter analyze` and `flutter test` | Flutter dependencies |
| `backend` | `npm test` | Node dependencies. The real database cases are skipped by default. |
| `ml_service` | `.\.venv\Scripts\python.exe -m pytest -q` | Python dependencies |

**Chapter 5 database tests.** Use a separate, unseeded local stack. Stop the demo stack with `npx --yes supabase stop` from its temporary folder, then repeat setup step 1 with the folder name `sb-fyp-test`. In the setup window, run this before creating demo accounts or loading sample data.

```powershell
Set-LocalDbPassword
try {
    Invoke-LocalSql 'CREATE TABLE public.smart_bakery_integration_database (local_test_only boolean PRIMARY KEY CHECK (local_test_only));'
} finally {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
Set-Location .\backend
npm run build
if ($LASTEXITCODE -ne 0) { throw 'Backend build failed.' }
$env:SMART_BAKERY_DB_TEST = '1'
try {
    node --test dist/modules/pos-simulation/operational-db.integration.test.js
} finally {
    Remove-Item Env:SMART_BAKERY_DB_TEST
}
```

The runner uses the default local PostgreSQL password and `psql` from PATH. For a custom setup, set `SMART_BAKERY_TEST_PGPASSWORD` privately or set `SMART_BAKERY_TEST_PSQL` to the executable path as needed. The four cases run against the SQL in [`supabase/verification/operational_rpc_integration.sql`](supabase/verification/operational_rpc_integration.sql).

**Optional performance benchmark.** From `backend` after building, `node --test dist/scripts/benchmarkPerformance.test.js` checks the benchmark calculations. For server timings, use the marked local test stack on ports 54321/54322, run Python on 8000, and configure live weather for POS. Set `SMART_BAKERY_PERF=1`, `PERF_SUPABASE_ANON_KEY` and `PERF_SUPABASE_SERVICE_ROLE_KEY` from the local stack, then run `node --env-file=.env dist/scripts/benchmarkPerformance.js`. Android rendering, Google sign-in, password recovery and background push receipt need separate device checks.

**Troubleshooting.** If PowerShell cannot find `psql`, add the PostgreSQL `bin` directory to PATH. For a default PostgreSQL 18 installation, run `$env:Path = "C:\Program Files\PostgreSQL\18\bin;$env:Path"` in the setup window. If Supabase reports a Docker hostname lookup error, check Docker Desktop and rerun `npx --yes supabase start` from the short-named local folder. Confirm the database is listening with `Test-NetConnection 127.0.0.1 -Port 54322 -InformationLevel Quiet`. If Uvicorn reports that port 8000 is already in use, check `http://127.0.0.1:8000/health` and use the running instance if it has the right configuration.
