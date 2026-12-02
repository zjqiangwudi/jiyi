param([int]$Port = 8788, [string]$PublicUrl = '')
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$pythonPath = Join-Path $projectRoot '.local\pc-venv\Scripts\python.exe'
Set-Location -LiteralPath $projectRoot
if (-not (Test-Path -LiteralPath $pythonPath)) {
    & python -m venv (Join-Path $projectRoot '.local\pc-venv')
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.11+ is required.' }
}
$requirementsPath = Join-Path $PSScriptRoot 'requirements-lock.txt'
$stampPath = Join-Path $projectRoot '.local\pc-venv\requirements.sha256'
$requirementsHash = (Get-FileHash -LiteralPath $requirementsPath -Algorithm SHA256).Hash
if (-not (Test-Path -LiteralPath $stampPath) -or (Get-Content -LiteralPath $stampPath -Raw).Trim() -ne $requirementsHash) {
    & $pythonPath -m pip install -r $requirementsPath
    if ($LASTEXITCODE -ne 0) { throw 'Could not install server dependencies.' }
    Set-Content -LiteralPath $stampPath -Value $requirementsHash -Encoding ASCII
}
$lanUrl = ''
try {
    $lanIp = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | ForEach-Object { $_.IPv4Address.IPAddress } | Select-Object -First 1
    if ($lanIp) { $lanUrl = 'http://{0}:{1}' -f $lanIp,$Port }
} catch { }
Write-Host ('Computer browser: http://127.0.0.1:{0}' -f $Port)
if ($lanUrl) { Write-Host ('Phone address (same Wi-Fi): ' + $lanUrl) }
Write-Host 'Keep this window open. Press Ctrl+C to stop. No firewall rule is changed automatically.'
$serverArguments = @('-m','desktop_server.app','--host','0.0.0.0','--port',"$Port",'--open-browser')
if ($lanUrl) { $serverArguments += @('--lan-url',$lanUrl) }
if ($PublicUrl) { $serverArguments += @('--public-url',$PublicUrl) }
& $pythonPath @serverArguments
