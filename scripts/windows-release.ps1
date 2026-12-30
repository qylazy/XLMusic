# PowerShell 7, Visual Studio Desktop development with C++, Flutter and Rust.
# Produces an app-local, self-contained Windows x64 ZIP. No installer or upload.
[CmdletBinding()]
param([ValidateSet('All','Build','Verify','Test')][string]$Stage = 'All')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$app = Join-Path $root 'apps/xl_music'
$bundle = Join-Path $app 'build/windows/x64/runner/Release'
$dist = Join-Path $root 'dist'
$zip = Join-Path $dist 'XLMusic-Windows-x64.zip'

function Invoke-Checked([string]$Command, [string[]]$Options) {
    $tail = [Collections.Generic.Queue[string]]::new()
    $issues = [Collections.Generic.List[string]]::new()
    $failedTests = [Collections.Generic.List[string]]::new()
    $context = 0
    & $Command @Options 2>&1 | ForEach-Object {
        $line = "$_"
        if ($line -match '\[E\]$') {
            if ($failedTests.Count -lt 60) { $failedTests.Add($line) }
            $context = 4
        }
        if ($tail.Count -ge 14) { [void]$tail.Dequeue() }
        $tail.Enqueue($line)
        if ($issues.Count -lt 160 -and ($context -gt 0 -or $line -match 'error [A-Z]+[0-9]+|fatal error|^Error:|\[E\]|^Expected:|^  Actual:|^The following|^  Which:|^Bad state:|^TimeoutException|^Exception:|^FileSystemException:|CMake Error|: Error:')) {
            $issues.Add($line.Substring(0,[Math]::Min(512,$line.Length)))
        }
        if ($context -gt 0) { $context-- }
        Write-Host $line
    }
    if ($LASTEXITCODE -ne 0) {
        if ($env:GITHUB_ACTIONS) {
            $details = @(($failedTests.ToArray() + $issues.ToArray() + $tail.ToArray()) | Select-Object -Unique)
            for ($offset = 0; $offset -lt $details.Count -and $offset -lt 144; $offset += 16) {
                $summary = ($details | Select-Object -Skip $offset -First 16) -join ' | '
                $summary = $summary.Replace('%','%25').Replace("`r",' ').Replace("`n",' ')
                Write-Host "::error title=Windows ${Stage}::$($summary.Substring(0,[Math]::Min($summary.Length,7400)))"
            }
        }
        throw "$Command failed with exit code $LASTEXITCODE"
    }
}

function Test-Application {
    $report = "build/windows-tests-$([guid]::NewGuid()).jsonl"
    try {
        Invoke-Checked flutter @('test','--no-pub','--reporter','expanded',
            "--file-reporter=json:$report",'--concurrency=2','test','tool/layout_test.dart')
        if ($env:GITHUB_ACTIONS) {
            $passed = $skipped = 0
            foreach ($row in [IO.File]::ReadLines((Resolve-Path $report).Path)) {
                if ($row -notmatch '"type":"testDone"') { continue }
                $event = $row | ConvertFrom-Json -AsHashtable
                if ($event.skipped) { $skipped++ }
                elseif (!$event.hidden -and $event.result -eq 'success') { $passed++ }
            }
            Write-Host "::notice title=Windows application tests::$passed passed, $skipped skipped"
            "Windows Flutter application and layout tests — $passed passed, $skipped skipped." >> $env:GITHUB_STEP_SUMMARY
        }
    } catch {
        if ($env:GITHUB_ACTIONS -and (Test-Path $report)) {
            # Log only failing test events. Keep the JSON file off the artifact.
            $cases = @{}
            $displayed = 0
            foreach ($row in [IO.File]::ReadLines((Resolve-Path $report).Path)) {
                if ($row -notmatch '"type":"(error|testStart)"') { continue }
                $event = $row | ConvertFrom-Json -AsHashtable
                if ($event.type -eq 'testStart') {
                    $cases[[string]$event.test.id] = $event.test.name
                } elseif ($event.type -eq 'error' -and $displayed++ -lt 20) {
                    $detail = "$($cases[[string]$event.testID]) | $($event.error) | $($event.stackTrace)"
                    $detail = $detail.Replace('%','%25').Replace("`r",'').Replace("`n",'%0A')
                    Write-Host "::error title=Flutter test::$($detail.Substring(0,[Math]::Min(2600,$detail.Length)))"
                }
            }
        }
        throw
    } finally {
        if (Test-Path $report) { Remove-Item -LiteralPath $report }
    }
}

function Copy-AppRuntime([string]$Directory) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $install = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$install) { throw 'Install Visual Studio Desktop development with C++.' }
    $crt = Get-ChildItem (Join-Path $install 'VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT') -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName 'vcruntime140_1.dll') } |
        Sort-Object FullName -Descending | Select-Object -First 1
    if (!$crt) { throw 'The Visual C++ x64 redistributable is missing from Visual Studio.' }
    Copy-Item (Join-Path $crt.FullName '*.dll') -Destination $Directory -Force
}

function Assert-Bundle([string]$Directory) {
    $binaries = 'xl_music.exe','xl-updater.exe','xl-source-worker.exe','xl_core.dll','flutter_windows.dll','libmpv-2.dll',
        'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','WebView2Loader.dll'
    foreach ($name in $binaries) {
        $file = Join-Path $Directory $name
        if (!(Test-Path $file -PathType Leaf)) { throw "Missing binary $name" }
        $inputFile = [IO.BinaryReader]::new([IO.File]::OpenRead($file))
        try {
            if ($inputFile.ReadUInt16() -ne 0x5a4d) { throw "Invalid PE $name" }
            $inputFile.BaseStream.Position = 0x3c
            $inputFile.BaseStream.Position = $inputFile.ReadUInt32()
            if ($inputFile.ReadUInt32() -ne 0x4550 -or $inputFile.ReadUInt16() -ne 0x8664) {
                throw "$name is not Windows x64"
            }
        } finally { $inputFile.Dispose() }
    }
    # The per-file playback options and the decoder matrix target this pinned audio build.
    $mpv = Get-FileHash -Algorithm SHA256 -Path (Join-Path $Directory 'libmpv-2.dll')
    if ($mpv.Hash -ne '0a5a0b476866c91a639a4e511e8153968f8fa23564461b0aa09acdba816164a4') {
        throw 'Unexpected libmpv-2.dll. Verify the pinned media_kit audio library and supported formats.'
    }
    foreach ($asset in 'WebView2-LICENSE.txt','WebView2-NOTICE.txt',
             'data/app.so','data/icudtl.dat','data/flutter_assets/assets/plugins/sense.xlplugin',
             'data/flutter_assets/assets/licenses/rustfft.txt','data/flutter_assets/assets/licenses/mpl-2.0.txt',
             'data/flutter_assets/assets/skills/xl-music-portrait/SKILL.md',
             'data/flutter_assets/assets/pinyin.tsv.gz','data/flutter_assets/assets/jyutping.tsv.gz') {
        if ((Get-Item (Join-Path $Directory $asset)).Length -eq 0) { throw "Empty asset $asset" }
    }
}

function Test-PackedPlayer([string]$Directory) {
    $exe = Join-Path $Directory 'xl_music.exe'
    # Own all temporary stores, including native and worker files, so they
    # can be removed even after a crash. Do not share the user's TEMP tree.
    $probe = Join-Path ([IO.Path]::GetTempPath()) ('xl-verify-' + [guid]::NewGuid())
    [void](New-Item -ItemType Directory -Path $probe)
    $oldTemp, $oldTmp = $env:TEMP, $env:TMP
    $process = $null
    try {
        try {
            $env:TEMP = $env:TMP = $probe
            $process = Start-Process -FilePath $exe -ArgumentList '--verify-package' -WorkingDirectory $probe -PassThru
        } finally {
            $env:TEMP = $oldTemp
            $env:TMP = $oldTmp
        }
        if (!$process.WaitForExit(100000)) {
            $process.Kill($true)
            $process.WaitForExit()
            throw 'Timed out starting the packaged player'
        }
        $code = $process.ExitCode
    } finally {
        if ($process) { $process.Dispose() }
        Remove-Item -LiteralPath $probe -Recurse -Force
    }
    if ($code -ne 0) {
        $checks = @{21='native channel';22='Rust library import';23='audio features, artwork and SQLite';
            24='XL Sense worker';25='Windows credential storage';26='libmpv playback and seek';
            27='queue restoration';28='Flutter workspace';29='temporary directory cleanup';
            30='desktop lyrics and island';31='XL Sense mix and music memory restoration';
            32='single player relaunch signal';33='closing the restored player';34='restored player shutdown timeout';
            35='temporary file access denied';36='temporary file still in use';37='temporary directory still receiving writes';
            38='application exit listeners'}
        $what = $checks[$code]
        throw "Packaged player failed ($code) $what"
    }
    Write-Host 'Release app launched. Rust import, audio, artwork, worker, credentials, silent playback, restoration and UI passed.'
}

function Invoke-VerificationGroup([string]$Title, [scriptblock]$Check) {
    Write-Host "::group::$Title"
    try {
        & $Check
        if ($env:GITHUB_STEP_SUMMARY) { "- Passed — $Title" >> $env:GITHUB_STEP_SUMMARY }
    } catch {
        $verificationFailures.Add($Title)
        $reason = $_.Exception.Message.Replace('%','%25').Replace("`r",' ').Replace("`n",' ')
        Write-Host "::error title=${Title}::$reason"
    } finally {
        Write-Host '::endgroup::'
    }
}

$before = $env:XL_TEST_BUNDLE_DIR
Push-Location $app
try {
    if ($Stage -in 'All','Build') {
        Invoke-Checked flutter @('pub','get','--enforce-lockfile')
        Invoke-Checked flutter @('build','windows','--release','--no-pub','--dart-define-from-file=windows/updates.json')
        $oldReader = $env:XL_WEB_READER
        try {
            $env:XL_WEB_READER = Join-Path $app 'build/windows/x64/runner/xl_qq_reader.js'
            Invoke-Checked node @('--test',(Join-Path $root 'scripts/test-windows-website.mjs'))
        } finally { $env:XL_WEB_READER = $oldReader }
        # Stage only app files. Do not ship developer symbols or any previous ZIP.
        $stageRoot = Join-Path ([IO.Path]::GetTempPath()) ('xl-stage-' + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $stageRoot | Out-Null
        try {
            Copy-Item (Join-Path $bundle 'data') -Destination $stageRoot -Recurse
            Copy-Item (Join-Path $bundle '*.dll') -Destination $stageRoot
            Copy-Item (Join-Path $bundle 'WebView2-*.txt') -Destination $stageRoot
            foreach ($exe in 'xl_music.exe','xl-source-worker.exe') {
                Copy-Item (Join-Path $bundle $exe) -Destination $stageRoot
            }
            Copy-AppRuntime $stageRoot
            Copy-Item (Join-Path $root 'LICENSE'),(Join-Path $root 'THIRD_PARTY_NOTICES.md') -Destination $stageRoot
            Copy-Item (Join-Path $root 'docs/windows.md') -Destination (Join-Path $stageRoot 'README-Windows.md')
            if ($env:GITHUB_SHA -match '^[0-9a-f]{40}$') {
                "XLMusic Windows x64 / $env:GITHUB_SHA" | Set-Content (Join-Path $stageRoot 'BUILD.txt') -Encoding utf8
            }
            $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
            Invoke-Checked $compiler @('/nologo','/target:winexe','/platform:x64','/r:System.IO.Compression.dll',
                "/out:$stageRoot\xl-updater.exe", (Join-Path $app 'windows/updater/Program.cs'))
            $testExe = Join-Path $stageRoot 'updater-tests.exe'
            Invoke-Checked $compiler @('/nologo','/target:exe','/define:TEST','/platform:x64','/r:System.IO.Compression.dll',
                "/out:$testExe", (Join-Path $app 'windows/updater/Program.cs'), (Join-Path $app 'windows/updater/UpdaterTests.cs'))
            & $testExe
            if ($LASTEXITCODE -ne 0) { throw 'Windows updater checks failed' }
            Remove-Item -LiteralPath $testExe
            $inventory = Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Force |
                ForEach-Object { $_.FullName.Substring($stageRoot.Length + 1) }
            $inventory | Set-Content (Join-Path $stageRoot 'xl-files.txt') -Encoding utf8
            Assert-Bundle $stageRoot
            New-Item -ItemType Directory -Path $dist -Force | Out-Null
            $candidate = "$zip.$([guid]::NewGuid()).tmp"
            [IO.Compression.ZipFile]::CreateFromDirectory($stageRoot, $candidate)
            Move-Item -LiteralPath $candidate -Destination $zip -Force
        } finally { Remove-Item -LiteralPath $stageRoot -Recurse -Force }
        Get-FileHash $zip -Algorithm SHA256 | Format-List
    }
    if ($Stage -eq 'Test' -and !(Test-Path $zip)) {
        # A runner compiler error should not hide unrelated Flutter failures.
        # This diagnostic path never builds or uploads an unverified ZIP.
        Invoke-Checked cargo @('build','--locked','-p','xl_core','-p','xl-source-worker')
        $env:XL_TEST_BUNDLE_DIR = Join-Path $root 'target/debug'
        Test-Application
    } elseif ($Stage -in 'All','Verify','Test') {
        $unpacked = Join-Path ([IO.Path]::GetTempPath()) ('XLMusic 发行验证 ' + [guid]::NewGuid())
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$unpacked)
        try {
            Assert-Bundle $unpacked
            $env:XL_TEST_BUNDLE_DIR = $unpacked
            if ($Stage -in 'All','Verify') {
                # Report every independent failure, but never upload unless all pass.
                $verificationFailures = [Collections.Generic.List[string]]::new()
                Invoke-VerificationGroup 'Unpacked app startup, playback, memory and shutdown' {
                    Test-PackedPlayer $unpacked
                    Test-PackedPlayer $unpacked
                }
                Invoke-VerificationGroup 'Native audio compatibility' {
                    Get-Command ffmpeg,ffprobe -CommandType Application -ErrorAction Stop | Out-Null
                    Invoke-Checked dart @('tool/mac_audio_fallback_test.dart','--windows')
                }
                Invoke-VerificationGroup 'Bundled libmpv, 20 direct audio formats' {
                    Invoke-Checked dart @('tool/check_decoder.dart')
                }
                Invoke-VerificationGroup 'Silent playlist, CAF PCM, E-AC-3 and simulated 127-track QQ library' {
                    Invoke-Checked flutter @('test','--no-pub','-j1','-r','expanded','tool/deck_test.dart','tool/mac_cloud_playback_test.dart')
                }
                foreach ($package in 'core_bridge','lyrics') {
                    Invoke-VerificationGroup "Dart package $package" {
                        Push-Location (Join-Path $root "packages/$package")
                        try { Invoke-Checked dart @('test','--reporter','expanded') } finally { Pop-Location }
                    }
                }
                Invoke-VerificationGroup 'Rust workspace including FFmpeg integration' {
                    Push-Location $root
                    try {
                        Invoke-Checked cargo @('test','--locked','--workspace','--','--include-ignored')
                    } finally { Pop-Location }
                }
                if ($verificationFailures.Count) {
                    throw "Verification failed: $($verificationFailures -join ' / ')"
                }
            }
            if ($Stage -in 'All','Test') {
                Test-Application
            }
        } finally { Remove-Item -LiteralPath $unpacked -Recurse -Force }
    }
} catch {
    if ($env:GITHUB_ACTIONS) {
        $reason = $_.Exception.Message.Replace('%','%25').Replace("`r",' ').Replace("`n",' ')
        Write-Host "::error title=Windows ${Stage}::$reason"
    }
    throw
} finally {
    Pop-Location
    $env:XL_TEST_BUNDLE_DIR = $before
}
