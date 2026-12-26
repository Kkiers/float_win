param(
  [int]$Port = 8787,
  [string]$BindHost = '0.0.0.0'
)

$ErrorActionPreference = 'Stop'
$serverDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$dataDir = Join-Path $serverDir 'data'
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null

$tokenFile = Join-Path $dataDir 'token.txt'
if (Test-Path -LiteralPath $tokenFile) {
  $token = (Get-Content -LiteralPath $tokenFile -Raw).Trim()
} else {
  $bytes = New-Object byte[] 32
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  $token = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
  Set-Content -LiteralPath $tokenFile -Value $token -NoNewline
}

if ([string]::IsNullOrWhiteSpace($token)) {
  throw "Sync token file is empty: $tokenFile"
}

$env:FLOAT_SYNC_TOKEN = $token
$env:PORT = "$Port"
$env:HOST = $BindHost
$env:DATA_DIR = $dataDir

Write-Host "Float sync server"
Write-Host "  PC URL (for Windows app): http://127.0.0.1:$Port"
try {
  $addresses = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' }
  foreach ($address in $addresses) {
    Write-Host "  LAN URL (for phone app): http://$($address.IPAddress):$Port"
  }
} catch {
  Write-Host "  Could not list LAN addresses; run ipconfig to find the PC IPv4 address."
}
Write-Host "  Token (same value on both devices, saved in $tokenFile):"
Write-Host "  $token"
Write-Host "Press Ctrl+C to stop the server."
Write-Host ""

$ErrorActionPreference = 'Continue'
& node (Join-Path $serverDir 'sync-server.mjs')
exit $LASTEXITCODE
