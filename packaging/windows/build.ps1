# Builds the Kinora setup for Windows on this PC:
#   dist\kinora-<version>-windows-x64-setup.exe
# Run from a normal PowerShell in the repo:  powershell -ExecutionPolicy Bypass -File packaging\windows\build.ps1
# Qt and libmpv are downloaded into build\windows-deps (once). Tools it cannot
# fetch itself are listed with the winget command that installs them.
$ErrorActionPreference = 'Stop'

$QtVersion = '6.12.1'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Crate = "$Repo\crates\kinora"
$Deps = "$Repo\build\windows-deps"
$Stage = "$Repo\dist\kinora-windows"

function Run {
    # PowerShell does not stop on a failing native command by itself.
    & $args[0] @($args | Select-Object -Skip 1)
    if ($LASTEXITCODE -ne 0) { throw "failed ($LASTEXITCODE): $args" }
}
function Find-Tool($name, $paths) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in $paths) { if (Test-Path $p) { return $p } }
    return $null
}

# --- Prerequisites ------------------------------------------------------------
$missing = @()
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = if (Test-Path $vswhere) {
    & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
}
if (-not $vs) {
    $missing += 'winget install Microsoft.VisualStudio.2022.BuildTools --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"'
}
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    $missing += 'winget install Rustlang.Rustup   (then: rustup default stable-msvc)'
}
if (-not (Get-Command go -ErrorAction SilentlyContinue)) { $missing += 'winget install GoLang.Go' }
$python = Find-Tool 'python' @()
if (-not $python -or $python -like '*WindowsApps*') { $missing += 'winget install Python.Python.3.12' }
$sevenZip = Find-Tool '7z' @("$env:ProgramFiles\7-Zip\7z.exe")
if (-not $sevenZip) { $missing += 'winget install 7zip.7zip' }
$iscc = Find-Tool 'iscc' @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")
if (-not $iscc) { $missing += 'winget install JRSoftware.InnoSetup' }
if ($missing) {
    Write-Host "Install these first, then open a new PowerShell and run this script again:"
    $missing | ForEach-Object { Write-Host "  $_" }
    exit 1
}
if ((& rustc -vV | Select-String '^host:').ToString() -notmatch 'msvc') {
    throw 'Rust must use the MSVC toolchain: rustup default stable-msvc'
}

# MSVC compiler, linker and lib.exe, as in a "x64 Native Tools" prompt.
cmd /c "`"$vs\VC\Auxiliary\Build\vcvars64.bat`" >nul && set" | ForEach-Object {
    if ($_ -match '^([^=]+)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] }
}

# --- Qt -----------------------------------------------------------------------
# Must exist for $QtVersion: `aqt list-qt windows desktop --arch <version>` lists them.
$QtArch = 'win64_msvc2022_64'
$Qt = "$Deps\Qt\$QtVersion\$($QtArch -replace '^win64_', '')"
if (-not (Test-Path "$Qt\bin\qmake.exe")) {
    Run $python -m venv "$Deps\aqt"
    # Pinned to an exact commit (immutable): Qt 6.12 moved its Windows packages
    # into one folder per compiler, and only aqtinstall after 3.3.0 (PR #1048)
    # reads that layout. Switch back to a release (aqtinstall==3.4 or newer) once
    # one is out. aqt itself checks every Qt archive against Qt's published hashes.
    Run "$Deps\aqt\Scripts\pip.exe" install --quiet "aqtinstall @ git+https://github.com/miurahr/aqtinstall@4c759852b1108cc801d8e24979136b895b5155d4"
    # The base package holds qtbase, qtdeclarative and qtsvg: all the app uses.
    Run "$Deps\aqt\Scripts\aqt.exe" install-qt -O "$Deps\Qt" windows desktop $QtVersion $QtArch
}
$env:QMAKE = "$Qt\bin\qmake.exe"

# --- libmpv (shinchiro's mpv-winbuild-cmake dev package) -----------------------
$Mpv = "$Deps\mpv"
if (-not (Test-Path "$Mpv\mpv.lib")) {
    # A pinned third-party build, checked by hash: a newer or replaced file must
    # never end up inside the app unnoticed. To update, change both lines and
    # take the sha256 from the release page (GitHub lists a digest per asset).
    # The plain x86_64 build; the -v3 one needs AVX2 CPUs.
    $MpvUrl = 'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261111/mpv-dev-x86_64-20261111-git-bcde6b93cc.7z'
    $MpvSha256 = '273c079b11ea5575822f972756f4c9a71149a5c10130353abeb8586738938452'
    New-Item -ItemType Directory -Force $Mpv | Out-Null
    Invoke-WebRequest $MpvUrl -OutFile "$Deps\mpv-dev.7z"
    $hash = (Get-FileHash -Algorithm SHA256 "$Deps\mpv-dev.7z").Hash.ToLower()
    if ($hash -ne $MpvSha256) {
        Remove-Item "$Deps\mpv-dev.7z"
        throw "mpv-dev.7z has sha256 $hash, expected $MpvSha256. Not using it."
    }
    Run $sevenZip x -y "-o$Mpv" "$Deps\mpv-dev.7z"
    # The package is built with MinGW and ships no .def; MSVC needs an import
    # library, so list the DLL's exports and make one from them.
    $exports = & dumpbin /nologo /exports "$Mpv\libmpv-2.dll" |
        Select-String '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(mpv_\w+)' | ForEach-Object { $_.Matches[0].Groups[1].Value }
    if (-not ($exports -contains 'mpv_create')) { throw "could not read the exports of libmpv-2.dll" }
    Set-Content "$Mpv\mpv.def" (@('LIBRARY libmpv-2.dll', 'EXPORTS') + $exports)
    Run lib /nologo "/def:$Mpv\mpv.def" "/out:$Mpv\mpv.lib" /machine:x64
}
# --- ffmpeg.exe for Compress (the same project's FFmpeg build) --------------------
$Ffmpeg = "$Deps\ffmpeg"
if (-not (Test-Path "$Ffmpeg\ffmpeg.exe")) {
    # Pinned and checked by hash, like libmpv above.
    $FfmpegUrl = 'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/ffmpeg-x86_64-git-a08586ab6.7z'
    $FfmpegSha256 = '88538a10a86184e29afbeae821af0939fef3bcbd4e704c018876a3c2d24a8cee'
    New-Item -ItemType Directory -Force $Ffmpeg | Out-Null
    Invoke-WebRequest $FfmpegUrl -OutFile "$Deps\ffmpeg.7z"
    $hash = (Get-FileHash -Algorithm SHA256 "$Deps\ffmpeg.7z").Hash.ToLower()
    if ($hash -ne $FfmpegSha256) {
        Remove-Item "$Deps\ffmpeg.7z"
        throw "ffmpeg.7z has sha256 $hash, expected $FfmpegSha256. Not using it."
    }
    Run $sevenZip e -y "-o$Ffmpeg" "$Deps\ffmpeg.7z" ffmpeg.exe -r
    if (-not (Test-Path "$Ffmpeg\ffmpeg.exe")) { throw "ffmpeg.7z has no ffmpeg.exe" }
}

# libmpv2-sys links "mpv" (mpv.lib via LIB); the C++ player item includes <mpv/...>.
$env:LIB = "$Mpv;$env:LIB"
$env:INCLUDE = "$Mpv\include;$env:INCLUDE"
# Tests and windeployqt need the DLLs on PATH.
$env:PATH = "$Qt\bin;$Mpv;$env:PATH"

# --- Build and test -------------------------------------------------------------
$Version = (Select-String -Path "$Repo\Cargo.toml" -Pattern '^version\s*=\s*"(.+)"' | Select-Object -First 1).Matches[0].Groups[1].Value
Push-Location $Repo
try {
    Run cargo build --release -p kinora
    # The shared logic is what has the tests. The app crate's own test binary needs the Qt and mpv DLLs on PATH and
    # fails to start on a clean CI runner, so it is left out here (CI and the other builds run it).
    Run cargo test -p kinora-core
} finally { Pop-Location }

# --- Stage the app folder -----------------------------------------------------------
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force $Stage | Out-Null
$Target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { "$Repo\target" }
Copy-Item "$Target\release\kinora.exe" $Stage
Push-Location "$Repo\helpers\torrent"
try { Run go build -trimpath -ldflags '-s -w' -o "$Stage\kinora-torrent.exe" . } finally { Pop-Location }
Run windeployqt --release --no-translations --qmldir "$Crate\qml" --dir $Stage "$Stage\kinora.exe"
# The icons are SVG files loaded through Image, which windeployqt does not see.
if (-not (Test-Path "$Stage\imageformats\qsvg.dll")) {
    New-Item -ItemType Directory -Force "$Stage\imageformats" | Out-Null
    Copy-Item "$Qt\plugins\imageformats\qsvg.dll" "$Stage\imageformats"
    Copy-Item "$Qt\bin\Qt6Svg.dll" $Stage
}
Copy-Item "$Mpv\libmpv-2.dll" $Stage
Copy-Item "$Ffmpeg\ffmpeg.exe" $Stage
Copy-Item "$Repo\LICENSE" "$Stage\LICENSE.txt"

# --- Installer -------------------------------------------------------------------
Run $iscc /Q "/DAppVersion=$Version" "/DSourceDir=$Stage" "$PSScriptRoot\kinora.iss"
Write-Host "Built $Repo\dist\kinora-$Version-windows-x64-setup.exe"
