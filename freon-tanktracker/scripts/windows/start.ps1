# Starts Freon TankTracker on this Windows computer for local testing.
# Serves HTTPS with a mkcert certificate so phones on the same Wi-Fi can use
# the camera and GPS. Development SMS: codes are shown on screen, never sent.
#
#   powershell -ExecutionPolicy Bypass -File scripts\windows\start.ps1 [-NoBrowser] [-Port 3000]
param([switch]$NoBrowser, [int]$Port = 3000)
$ErrorActionPreference = 'Stop'

$AppDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

function Fail-Start([string]$msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; Read-Host 'Press Enter to close'; exit 1 }

if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Fail-Start 'Node.js is not installed. Run: winget install OpenJS.NodeJS.22' }
if (-not (Test-Path (Join-Path $AppDir 'node_modules'))) {
  Write-Host 'Installing packages (first run)...'
  Push-Location $AppDir; npm ci --omit=dev; $code = $LASTEXITCODE; Pop-Location
  if ($code -ne 0) { Fail-Start 'npm ci failed.' }
}

# Address of this computer on the local network (the adapter with a default gateway).
$ip = Get-NetIPConfiguration |
  Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
  ForEach-Object { $_.IPv4Address.IPAddress } | Select-Object -First 1
if (-not $ip) { $ip = '127.0.0.1'; Write-Host 'No network connection found: phones cannot connect, this computer still can.' -ForegroundColor Yellow }

$dataDir = if ($env:DATA_DIR) { $env:DATA_DIR } else { Join-Path $AppDir 'data' }
$certDir = Join-Path $AppDir 'certs'
$cert = Join-Path $certDir "lan-$ip.pem"
$key = Join-Path $certDir "lan-$ip-key.pem"

if (-not (Test-Path $cert) -or -not (Test-Path $key)) {
  if (-not (Get-Command mkcert -ErrorAction SilentlyContinue)) { Fail-Start 'mkcert is not installed. Run: winget install FiloSottile.mkcert' }
  New-Item -ItemType Directory -Force $certDir | Out-Null
  Write-Host 'Creating the local HTTPS certificate (Windows may ask you to trust the mkcert authority: choose Yes)...'
  mkcert -install
  mkcert -cert-file $cert -key-file $key $ip localhost 127.0.0.1
  if ($LASTEXITCODE -ne 0) { Fail-Start 'mkcert could not create the certificate.' }
}

$url = "https://localhost:$Port/"
$phoneUrl = "https://${ip}:$Port/"
$listening = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue

if ($listening) {
  Write-Host "Freon TankTracker is already running on port $Port."
} else {
  if (-not (Test-Path (Join-Path $dataDir 'tanktracker.db'))) {
    Write-Host 'No database yet: creating demo accounts and sample sites. Note the passwords below.' -ForegroundColor Yellow
    $env:DATA_DIR = $dataDir
    Push-Location $AppDir; node --disable-warning=ExperimentalWarning scripts\seed.js; Pop-Location
    Read-Host 'Write down the passwords above, then press Enter to start the app'
  }
  $env:DATA_DIR = $dataDir
  $env:PORT = "$Port"
  $env:TLS_CERT = $cert
  $env:TLS_KEY = $key
  $env:PUBLIC_BASE_URL = "https://${ip}:$Port"
  $env:SMS_PROVIDER = 'console'
  $env:NODE_ENV = 'development'
  # The server runs in its own window: close that window to stop it.
  Start-Process -FilePath (Get-Command node).Source -WorkingDirectory $AppDir `
    -ArgumentList '--disable-warning=ExperimentalWarning', 'server\index.js'
  $ok = $false
  for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
    if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) { $ok = $true; break }
  }
  if (-not $ok) { Fail-Start 'The server did not start. See its window for the error.' }
}

Write-Host ''
Write-Host "  On this computer:  $url" -ForegroundColor Green
Write-Host "  On a phone (same Wi-Fi):  $phoneUrl" -ForegroundColor Green
Write-Host '  SMS is in development mode: codes appear on screen and in the server window.'
Write-Host '  To stop the app, close the server window.'
if (-not $NoBrowser) { Start-Process $url }
