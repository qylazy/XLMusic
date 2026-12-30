# Wrap the exact release ZIP. The player inventory must stay identical for in-app updates.
[CmdletBinding()]
param(
    [string]$Zip = "$PSScriptRoot/../dist/XLMusic-Windows-x64.zip",
    [string]$Compiler = "$env:LOCALAPPDATA/Programs/Inno Setup 6/ISCC.exe"
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/..").Path
$out = (New-Item -ItemType Directory -Force "$root/dist").FullName
$stage = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("xl-setup-" + [guid]::NewGuid()))).FullName
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $bundle = Join-Path $stage 'player'
    [IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $Zip).Path, $bundle)
    foreach ($file in 'xl_music.exe','xl-updater.exe','xl-files.txt','xl_core.dll','data/app.so') {
        if (!(Test-Path -LiteralPath "$bundle/$file" -PathType Leaf)) { throw "Missing $file" }
    }
    $version = (Get-Item "$bundle/xl_music.exe").VersionInfo.ProductVersion
    if ($version -notmatch '^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$') { throw "Invalid product version $version" }
    $semver, $build = $Matches[1], $Matches[2]
    if ("version: $version" -notin (Get-Content "$root/apps/xl_music/pubspec.yaml")) { throw 'ZIP version mismatch' }
    if ($env:GITHUB_SHA -and (Get-Content "$bundle/BUILD.txt" -Raw).Trim() -ne "XLMusic Windows x64 / $env:GITHUB_SHA") {
        throw 'ZIP commit mismatch'
    }
    $language = Join-Path $stage 'ChineseSimplified.isl'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/jrsoftware/issrc/is-6_7_3/Files/Languages/Unofficial/ChineseSimplified.isl' -OutFile $language
    if ((Get-FileHash $language).Hash -ne '7D544B9BB1D142CFA11F2E5D3CC8ABE2E55F8E066C5124E3772675AA236E1278') {
        throw 'Unexpected Inno Setup translation'
    }
    & $Compiler /Qp "/DVersion=$semver" "/DBuild=$build" "/DOutput=$out" "/DBundle=$bundle" "/DChinese=$language" "$root/apps/xl_music/windows/installer/XLMusic.iss"
    if ($LASTEXITCODE) { throw "Installer compilation failed ($LASTEXITCODE)" }
    Get-FileHash "$out/XLMusic-Setup-$semver-windows-x64.exe" | Format-List
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
