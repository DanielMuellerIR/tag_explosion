# Nur für die kurzlebigen x64-Runner von GitHub Actions.
$ErrorActionPreference = 'Stop'
$version = '6.4.4'
# SHA-256 aus dem x64-Manifest von microsoft/winget-pkgs für Swift.Toolchain.
$sha256 = 'EAD2FD8269437D2FBB993F076F05D04824A93B685F0D290D0CEDF4C35A51A525'
$url = "https://download.swift.org/swift-$version-release/windows10/swift-$version-RELEASE/swift-$version-RELEASE-windows10.exe"
$installer = Join-Path $env:RUNNER_TEMP 'swift-x64.exe'
curl.exe --fail --location --retry 3 --silent --show-error --output $installer $url
if ($LASTEXITCODE -ne 0 -or (Get-FileHash $installer -Algorithm SHA256).Hash -ne $sha256) {
    throw 'Download oder Prüfsumme des Swift-Installers fehlerhaft.'
}
$signature = Get-AuthenticodeSignature $installer
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=Apple Inc.,*') {
    throw 'Ungültige Herausgebersignatur des Swift-Installers.'
}
$result = Start-Process $installer -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
if ($result.ExitCode -notin 0, 3010) { throw "Swift-Installation fehlgeschlagen ($($result.ExitCode))." }

# Änderungen des Installers an der Benutzerumgebung erreichen laufende Jobs nicht.
$root = Join-Path $env:LOCALAPPDATA 'Programs\Swift'
$toolchain = @(Get-ChildItem "$root\Toolchains\$version*\usr\bin\swift.exe")
if ($toolchain.Count -ne 1) { throw "Swift $version ist nicht eindeutig installiert." }
$bin = $toolchain[0].DirectoryName
$runtime = "$root\Runtimes\$version\usr\bin"
$env:SDKROOT = "$root\Platforms\$version\Windows.platform\Developer\SDKs\Windows.sdk"
if (!(Test-Path "$runtime\swiftCore.dll") -or !(Test-Path $env:SDKROOT)) {
    throw 'Swift-Laufzeit oder Windows-SDK fehlt.'
}
$env:PATH = "$bin;$runtime;$env:PATH"
swift --version
if ($LASTEXITCODE -ne 0) { throw 'Swift konnte nicht gestartet werden.' }
@($runtime, $bin) | Add-Content $env:GITHUB_PATH
@("SDKROOT=$env:SDKROOT", "SWIFT_RUNTIME=$runtime", 'PYTHONUTF8=1') | Add-Content $env:GITHUB_ENV
