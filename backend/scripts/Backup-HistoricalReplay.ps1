param(
    [string] $BackupRoot = (Join-Path $PSScriptRoot '..\..\backups')
)

$ErrorActionPreference = 'Stop'
$bakeryPgTools = 'C:\Program Files\PostgreSQL\18\bin'
$bakeryDump = Join-Path $bakeryPgTools 'pg_dump.exe'
$bakeryRestore = Join-Path $bakeryPgTools 'pg_restore.exe'
foreach ($bakeryTool in @($bakeryDump, $bakeryRestore)) {
    if (-not (Test-Path -LiteralPath $bakeryTool)) {
        throw "PostgreSQL client tool is missing: $bakeryTool"
    }
}
foreach ($bakeryVariable in @('PGHOST', 'PGPORT', 'PGDATABASE', 'PGUSER', 'PGPASSWORD')) {
    if (-not [Environment]::GetEnvironmentVariable($bakeryVariable)) {
        throw "Set $bakeryVariable before backing up the database."
    }
}

$bakeryRoot = [IO.Path]::GetFullPath($BackupRoot)
New-Item -ItemType Directory -Path $bakeryRoot -Force | Out-Null
$bakeryStamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$bakeryDestination = Join-Path $bakeryRoot "historical-replay-$bakeryStamp"
New-Item -ItemType Directory -Path $bakeryDestination -ErrorAction Stop | Out-Null
$bakeryArchive = Join-Path $bakeryDestination 'database.dump'

& $bakeryDump --format=custom --no-owner --no-privileges --file=$bakeryArchive
if ($LASTEXITCODE -ne 0) {
    throw 'pg_dump failed. The partial backup is unusable.'
}
& $bakeryRestore --list $bakeryArchive | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw 'The PostgreSQL backup archive could not be listed.'
}

$bakeryArtifactSource = [IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '..\..\ml_service\artifacts')
)
if (-not (Test-Path -LiteralPath $bakeryArtifactSource)) {
    throw 'The ML artifact directory is missing; database archive was saved but the backup is incomplete.'
}
$bakeryArtifactDestination = Join-Path $bakeryDestination 'artifacts'
Copy-Item -LiteralPath $bakeryArtifactSource -Destination $bakeryArtifactDestination -Recurse
$bakeryArtifactHashes = @(
    Get-ChildItem -LiteralPath $bakeryArtifactDestination -Recurse -File |
        Sort-Object FullName |
        ForEach-Object {
            [pscustomobject]@{
                path = $_.FullName.Substring($bakeryArtifactDestination.Length).TrimStart([IO.Path]::DirectorySeparatorChar)
                sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            }
        }
)
$bakeryManifest = [pscustomobject]@{
    createdAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    databaseArchive = 'database.dump'
    databaseSha256 = (Get-FileHash -LiteralPath $bakeryArchive -Algorithm SHA256).Hash.ToLowerInvariant()
    artifacts = $bakeryArtifactHashes
}
$bakeryManifest | ConvertTo-Json -Depth 6 |
    Set-Content -LiteralPath (Join-Path $bakeryDestination 'manifest.json') -Encoding utf8
Write-Host "Backup created: $bakeryDestination"
Write-Host "ML artifacts copied: $($bakeryArtifactHashes.Count)"
