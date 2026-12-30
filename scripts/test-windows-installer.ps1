# Run on a clean Windows user profile. Refuse to replace existing installations or links.
[CmdletBinding()]
param(
    [string]$Zip = "$PSScriptRoot/../dist/XLMusic-Windows-x64.zip",
    [string]$Installer
)
$ErrorActionPreference = 'Stop'
if (!$Installer) {
    $candidates = @(Get-ChildItem "$PSScriptRoot/../dist/XLMusic-Setup-*-windows-x64.exe")
    if ($candidates.Count -ne 1) { throw 'Expected one installer' }
    $Installer = $candidates[0].FullName
}
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\XLMusic_is1'
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'XLMusic.lnk'
$desktop = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'XLMusic.lnk'
foreach ($path in $key,$menu,$desktop) {
    if (Test-Path -LiteralPath $path) { throw "Already exists: $path" }
}
function Invoke-SetupProcess($Exe, $Options) {
    $p = Start-Process -FilePath $Exe -ArgumentList $Options -WindowStyle Hidden -PassThru -Wait
    if ($p.ExitCode -ne 0) { throw "$Exe failed ($($p.ExitCode))" }
}
$base = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("xl-install-" + [guid]::NewGuid()))).FullName
$app = Join-Path $base 'XLMusic Test'
$player = Join-Path $app 'player'
$silent = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $expected = Join-Path $base 'expected'
    [IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $Zip).Path, $expected)
    Invoke-SetupProcess $Installer "$silent /LANG=zh /TASKS=desktopicon /DIR=`"$app`""
    $registration = Get-ItemProperty -LiteralPath $key
    $version = (Get-Item "$expected/xl_music.exe").VersionInfo.ProductVersion.Split('+')[0]
    if ($registration.InstallLocation.TrimEnd('\') -ne $app -or $registration.DisplayVersion -ne $version) {
        throw 'Incorrect uninstall entry'
    }
    $shell = New-Object -ComObject WScript.Shell
    foreach ($link in $desktop,$menu) {
        if ($shell.CreateShortcut($link).TargetPath -ne "$player\xl_music.exe") { throw "Invalid shortcut $link" }
    }
    function Get-BundleHashes($Folder) {
        Get-ChildItem -LiteralPath $Folder -File -Force -Recurse | ForEach-Object {
            $_.FullName.Substring($Folder.Length) + '=' + (Get-FileHash -LiteralPath $_.FullName).Hash
        }
    }
    if (Compare-Object (Get-BundleHashes $expected) (Get-BundleHashes $player)) {
        throw 'Installed player differs from the update ZIP'
    }
    Invoke-SetupProcess "$player/xl_music.exe" '--verify-package'
} finally {
    if (Test-Path -LiteralPath "$app/unins000.exe") { Invoke-SetupProcess "$app/unins000.exe" $silent }
    if ((Test-Path $key) -or (Test-Path $menu) -or (Test-Path $desktop) -or (Test-Path $player)) {
        throw "Incomplete uninstall in $app"
    }
    Remove-Item -LiteralPath $base -Recurse -Force
}
Write-Host 'Installation, shortcuts, update payload, playback and uninstall passed.'
