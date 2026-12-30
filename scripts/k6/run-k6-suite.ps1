$ErrorActionPreference = 'Stop'
$k6 = 'C:\Program Files\k6\k6.exe'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

Write-Host "Starting k6 instrumented cluster harness..."
$proc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', 'npx tsx scripts/k6/harness-server.ts' -WorkingDirectory $root -PassThru -WindowStyle Hidden -RedirectStandardOutput "$PSScriptRoot/harness.out.log" -RedirectStandardError "$PSScriptRoot/harness.err.log"

try {
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:4099/__harness/stats' -TimeoutSec 2
            if ($r.StatusCode -eq 200) { $ready = $true; break }
        } catch {}
    }
    if (-not $ready) {
        Write-Error "Harness failed to start. Stderr:`n$(Get-Content "$PSScriptRoot/harness.err.log" -Raw)"
        exit 1
    }

    $scripts = @(
        '03_billing_slot_race_breaker.js',
        '04_auth_security_breaker.js',
        '05_ssrf_dos_quota_breaker.js',
        '01_app_open_1000vu.js',
        '02_render_storm_1000vu.js'
    )

    foreach ($s in $scripts) {
        Write-Host "`n================================================================"
        Write-Host "RUNNING GRAFANA K6: $s"
        Write-Host "================================================================"
        & $k6 run "$PSScriptRoot/$s"
        if ($LASTEXITCODE -ne 0) {
            Write-Error "k6 test FAILED: $s (exit $LASTEXITCODE)"
            exit $LASTEXITCODE
        }
    }
    Write-Host "`nALL 5 GRAFANA K6 STRESS & BREAK SUITES PASSED!"
} finally {
    if ($proc -and -not $proc.HasExited) {
        taskkill /F /T /PID $proc.Id 2>$null | Out-Null
    }
}
