# Fase 5: crear artefactos de distribución EXCLUSIVAMENTE en el equipo con la llave privada.
# Windows PowerShell 5.1+. No se cargan secretos a GitHub ni se despliega nada automáticamente.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$DefinesFile,
    [Parameter(Mandatory = $true)][string]$ExpectedSignerSha256,
    [switch]$InstallOnDevice
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Run-Tool([string]$Name, [string[]]$Arguments) {
    & $Name @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Falló $Name (código $LASTEXITCODE). Se bloqueó la distribución."
    }
}
$project = (Resolve-Path (Join-Path $PSScriptRoot '../../app')).Path
$defines = (Resolve-Path $DefinesFile).Path
$preflight = (Join-Path $PSScriptRoot 'preflight.py')
$signing = Join-Path $HOME 'FacturaVoz-Signing'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw "Flutter no está instalado o disponible en PATH."
}
if (Get-Command py -ErrorAction SilentlyContinue) {
    & py -3 $preflight --release --project $project --defines $defines --signing-dir $signing
} elseif (Get-Command python -ErrorAction SilentlyContinue) {
    & python $preflight --release --project $project --defines $defines --signing-dir $signing
} else {
    throw "Python 3 es obligatorio para el preflight de firma y defines."
}
if ($LASTEXITCODE -ne 0) { throw "Release bloqueado: preflight falló." }

$androidSdk = if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { $env:ANDROID_HOME }
if (-not $androidSdk -or -not (Test-Path $androidSdk)) {
    throw "Configura ANDROID_SDK_ROOT o ANDROID_HOME antes de compilar."
}
$buildTools = @(Get-ChildItem (Join-Path $androidSdk 'build-tools') -Directory |
    Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending)
if ($buildTools.Count -eq 0) { throw "Faltan Android SDK Build Tools." }
$apksigner = Join-Path $buildTools[0].FullName 'apksigner.bat'
if (-not (Test-Path $apksigner)) { throw "No se encontró apksigner.bat en Android SDK Build Tools." }
if (-not (Get-Command jarsigner -ErrorAction SilentlyContinue) -or
    -not (Get-Command keytool -ErrorAction SilentlyContinue)) {
    throw "Instala un JDK con jarsigner y keytool y agrégalo a PATH."
}

Push-Location $project
try {
    Run-Tool 'flutter' @('pub', 'get')
    Run-Tool 'flutter' @('analyze')
    Run-Tool 'flutter' @('test')
    Run-Tool 'flutter' @('build', 'apk', '--release', "--dart-define-from-file=$defines")
    Run-Tool 'flutter' @('build', 'appbundle', '--release', "--dart-define-from-file=$defines")
} finally {
    Pop-Location
}

$apk = Join-Path $project 'build/app/outputs/flutter-apk/app-release.apk'
$aab = Join-Path $project 'build/app/outputs/bundle/release/app-release.aab'
foreach ($artifact in @($apk, $aab)) {
    if (-not (Test-Path $artifact)) { throw "Falta el artefacto esperado: $artifact" }
    if ((Get-Item $artifact).Length -le 0) { throw "Artefacto de distribución vacío." }
}
# Comprobar validez criptográfica de ambas firmas y continuidad del
# certificado autorizado. Ninguna contraseña se pasa a estos comandos.
# Java recientes escriben avisos («WARNING: A restricted method…») en stderr; con
# ErrorActionPreference=Stop, PowerShell 5.1 los convierte en error y detenía el script aunque la
# herramienta terminara bien. Se capturan como texto y se decide SOLO por el código de salida.
function Invoke-Captured([scriptblock]$Command) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = @(& $Command 2>&1 | ForEach-Object { "$_" })
        return [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $previous
    }
}
$apkRun = Invoke-Captured { & $apksigner 'verify' '--verbose' '--print-certs' $apk }
$apkVerify = $apkRun.Output
if ($apkRun.ExitCode -ne 0) {
    throw "La firma criptográfica del APK no pudo validarse."
}
$aabRun = Invoke-Captured { & jarsigner '-J-Duser.language=en' '-verify' $aab }
$aabVerify = $aabRun.Output
if ($aabRun.ExitCode -ne 0 -or (($aabVerify -join ' ') -notmatch 'jar verified')) {
    throw "La firma JAR del Android App Bundle no pudo validarse."
}
$certRun = Invoke-Captured { & keytool '-J-Duser.language=en' '-printcert' '-jarfile' $aab }
$aabCert = $certRun.Output
if ($certRun.ExitCode -ne 0) {
    throw "No se pudo extraer el certificado de firma del Android App Bundle."
}
$apkLog = Join-Path $project 'build/fase5-apk-signer.tmp'
$aabLog = Join-Path $project 'build/fase5-aab-signer.tmp'
$verifier = Join-Path $PSScriptRoot 'verify_certificate.py'
try {
    ($apkVerify -join [Environment]::NewLine) | Set-Content $apkLog -Encoding UTF8
    ($aabCert -join [Environment]::NewLine) | Set-Content $aabLog -Encoding UTF8
    $fingerprintArgs = @($verifier, '--expected', $ExpectedSignerSha256,
                          '--apk-log', $apkLog, '--aab-log', $aabLog)
    if (Get-Command py -ErrorAction SilentlyContinue) {
        & py -3 @fingerprintArgs
    } else {
        & python @fingerprintArgs
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Firma válida, pero el certificado no coincide con el autorizado. Distribución bloqueada."
    }
} finally {
    Remove-Item $apkLog, $aabLog -Force -ErrorAction SilentlyContinue
}
$approvedSigner = ($ExpectedSignerSha256 -replace ':', '').Trim().ToUpperInvariant()

$versionLine = Get-Content (Join-Path $project 'pubspec.yaml') |
    Where-Object { $_ -match '^version:\s*\d+\.\d+\.\d+\+\d+' } | Select-Object -First 1
if (-not $versionLine) { throw "Versión de publicación no disponible." }
$version = ($versionLine -split ':', 2)[1].Trim()
$releaseManifest = [ordered]@{
    generated_utc = [DateTime]::UtcNow.ToString('o')
    version = $version
    package = 'dev.solvexsoftware.facturavoz'
    apk_sha256 = (Get-FileHash $apk -Algorithm SHA256).Hash
    aab_sha256 = (Get-FileHash $aab -Algorithm SHA256).Hash
    apk_signature_verified = $true
    aab_signature_verified = $true
    signer_sha256 = $approvedSigner
    signer_identity_approved = $true
    physical_tests_complete = $false
    sunat_live_verified = $false
}
$manifestPath = Join-Path $project 'build/fase5-release-evidence.json'
$releaseManifest | ConvertTo-Json -Depth 5 | Set-Content -Path $manifestPath -Encoding UTF8
Write-Host "OK: APK/AAB firmados; ambas firmas coinciden con la huella autorizada. Evidencia: $manifestPath"

if ($InstallOnDevice) {
    if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
        throw "adb no disponible; instalación física pendiente."
    }
    $connected = @(& adb devices | Select-String '\sdevice$')
    if ($connected.Count -ne 1) {
        throw "Se requiere exactamente un teléfono Android autorizado por ADB."
    }
    # Android no instala un número interno menor que el instalado (INSTALL_FAILED_VERSION_DOWNGRADE):
    # se avisa antes, en palabras claras, en vez del error de adb.
    $newCode = [int](($version -split '\+', 2)[1])
    $pkg = Invoke-Captured { & adb shell dumpsys package dev.solvexsoftware.facturavoz }
    $installedCode = $pkg.Output | Select-String 'versionCode=(\d+)' | Select-Object -First 1 |
        ForEach-Object { [int]$_.Matches[0].Groups[1].Value }
    if ($installedCode -and $installedCode -gt $newCode) {
        throw "El celular tiene la versión interna $installedCode y esta es $newCode. Android no instala una versión 'más vieja': sube el número después del + en app/pubspec.yaml por encima de $installedCode y vuelve a compilar."
    }
    Run-Tool 'adb' @('install', '-r', $apk)
    Run-Tool 'adb' @('shell', 'monkey', '-p', 'dev.solvexsoftware.facturavoz',
                      '-c', 'android.intent.category.LAUNCHER', '1')
    Write-Host "Instalación y apertura verificadas en un teléfono. El QA físico y SUNAT siguen pendientes."
}
