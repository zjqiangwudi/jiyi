param(
    [string]$BuildDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'jiyi-android-build'),
    [string]$FlutterSdk = ''
)
$ErrorActionPreference = 'Stop'
$sourceDirectory = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$buildPath = [IO.Path]::GetFullPath($BuildDirectory)
if ($buildPath.ToCharArray() | Where-Object { [int]$_ -gt 127 }) {
    throw 'Android AOT 编译的临时目录需使用英文路径，请指定 -BuildDirectory。'
}
if ([string]::IsNullOrWhiteSpace($FlutterSdk)) {
    $FlutterSdk = Split-Path (Split-Path (Get-Command flutter -ErrorAction Stop).Source)
}
$dartExecutable = Join-Path $FlutterSdk 'bin\cache\dart-sdk\bin\dart.exe'
$flutterTool = Join-Path $FlutterSdk 'bin\cache\flutter_tools.snapshot'
if (-not (Test-Path -LiteralPath $dartExecutable)) { throw '没有找到 Flutter 自带 Dart。' }
New-Item -ItemType Directory -Path $buildPath -Force | Out-Null
function Copy-DemoSource([string]$from, [string]$to) {
    New-Item -ItemType Directory -Path $to -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $from -Force) {
        if ($item.Name -in @('build','.gradle','.dart_tool','.git','.idea','.local','amap.properties','local.properties')) { continue }
        $destination = Join-Path $to $item.Name
        if ($item.PSIsContainer) { Copy-DemoSource $item.FullName $destination }
        else { Copy-Item -LiteralPath $item.FullName -Destination $destination -Force }
    }
}
foreach ($directoryName in @('lib','assets','android')) {
    Copy-DemoSource (Join-Path $sourceDirectory $directoryName) (Join-Path $buildPath $directoryName)
}
foreach ($fileName in @('pubspec.yaml','pubspec.lock','analysis_options.yaml')) {
    Copy-Item -LiteralPath (Join-Path $sourceDirectory $fileName) -Destination (Join-Path $buildPath $fileName) -Force
}
Push-Location $buildPath
try {
    & $dartExecutable $flutterTool --no-version-check --suppress-analytics pub get
    if ($LASTEXITCODE -ne 0) { throw '依赖安装失败。' }
    & $dartExecutable $flutterTool --no-version-check --suppress-analytics build apk --release --no-pub --target-platform android-arm,android-arm64
    if ($LASTEXITCODE -ne 0) { throw '安装包编译失败。' }
    $outputDirectory = Join-Path $sourceDirectory '交付'
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    $versionLine = Get-Content -LiteralPath (Join-Path $sourceDirectory 'pubspec.yaml') | Where-Object { $_ -match '^version:' } | Select-Object -First 1
    if ($versionLine -notmatch '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)') { throw '无法读取版本号。' }
    $apkPath = Join-Path $outputDirectory ('jiyi-android-v' + $Matches[1] + '.apk')
    Copy-Item -LiteralPath (Join-Path $buildPath 'build\app\outputs\flutter-apk\app-release.apk') -Destination $apkPath -Force
    Get-Item -LiteralPath $apkPath | Select-Object FullName,Length
    Get-FileHash -LiteralPath $apkPath -Algorithm SHA256
} finally { Pop-Location }
