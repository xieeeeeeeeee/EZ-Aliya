param(
    [string]$AndroidSdk = 'E:/anzhuo_sdk',
    [string]$JavaHome = 'E:/anzhuo/jbr',
    [string]$Version = '1.0.10'
)
$ErrorActionPreference = 'Stop'
$projectRoot = $PSScriptRoot
$privateDir = Join-Path $projectRoot '.private'
New-Item -ItemType Directory -Path $privateDir -Force | Out-Null
$credentialsFile = Join-Path $privateDir 'signing.json'
$keystore = Join-Path $privateDir 'qingliao-release.jks'
if (!(Test-Path -LiteralPath $credentialsFile)) {
    $randomBytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($randomBytes)
    @{ password = [Convert]::ToBase64String($randomBytes) } | ConvertTo-Json | Set-Content -LiteralPath $credentialsFile
}
$env:QINGLIAO_SIGN_PASSWORD = (Get-Content -LiteralPath $credentialsFile -Raw | ConvertFrom-Json).password
try {
    if (!(Test-Path -LiteralPath $keystore)) {
        & (Join-Path $JavaHome 'bin/keytool.exe') -genkeypair -keystore $keystore -storepass:env QINGLIAO_SIGN_PASSWORD -keypass:env QINGLIAO_SIGN_PASSWORD -alias qingliao -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Qingliao Private Android App' -storetype JKS
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create signing key' }
    }
    $tools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory | Sort-Object Name -Descending | Select-Object -First 1
    $env:JAVA_HOME = $JavaHome
    $dist = Join-Path $projectRoot 'dist'
    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    & (Join-Path $tools.FullName 'apksigner.bat') sign --ks $keystore --ks-key-alias qingliao --ks-pass env:QINGLIAO_SIGN_PASSWORD --out (Join-Path $dist "qingliao-$Version.apk") (Join-Path $projectRoot 'build/app/outputs/flutter-apk/app-release.apk')
    if ($LASTEXITCODE -ne 0) { throw 'Signing failed' }
    & (Join-Path $tools.FullName 'apksigner.bat') verify --verbose --print-certs (Join-Path $dist "qingliao-$Version.apk")
    if ($LASTEXITCODE -ne 0) { throw 'Signature verification failed' }
} finally {
    Remove-Item Env:QINGLIAO_SIGN_PASSWORD -ErrorAction SilentlyContinue
}
