# tools/MtpStage.ps1 (install.ps1's MTP staging) against a folder that stands
# in for the Kindle, reached through a transport with the same interface as
# tools/MtpShell.ps1's Windows Shell one. Over MTP the installer sends one zip
# that KOReader unpacks when it next starts; Start-FakeKoreader does that.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\tools\MtpStage.ps1')
    . (Join-Path $PSScriptRoot 'fakes\StartKoreader.ps1')

    # A transport over a plain folder. -Drop: sends to paths matching it are
    # "lost" (reported done, nothing copied), like a flaky MTP transfer.
    function Get-FolderTransport([string]$Root, [string]$Drop = '') {
        $full = { param($rel) if ($rel) { Join-Path $Root $rel } else { $Root } }.GetNewClosure()
        @{
            List    = {
                param($Rel)
                $dir = & $full $Rel
                if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "no folder $Rel" }
                Get-ChildItem -LiteralPath $dir -Force | ForEach-Object {
                    [pscustomobject]@{
                        Type     = $(if ($_.PSIsContainer) { 'd' } else { 'f' })
                        Size     = $(if ($_.PSIsContainer) { 0 } else { $_.Length })
                        Modified = $_.LastWriteTimeUtc
                        Name     = $_.Name
                    }
                }
            }.GetNewClosure()
            Get     = { param($Rel, $Local) Copy-Item -LiteralPath (& $full $Rel) -Destination $Local }.GetNewClosure()
            GetDone = {}
            Refresh = {}
            Apply   = {
                param($Steps, $Stage)
                foreach ($s in $Steps) {
                    $target = & $full $s.Path
                    if ($s.Op -eq 'mkdir') { New-Item -ItemType Directory -Force -Path $target | Out-Null }
                    elseif (-not ($Drop -and $s.Path -like "*$Drop*")) {
                        Copy-Item -LiteralPath (Join-Path $Stage $s.Path) -Destination $target -Force
                    }
                }
            }.GetNewClosure()
        }
    }

    function Write-TestFile([string]$Path, [string]$Text) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        Set-Content -LiteralPath $Path -Value $Text -NoNewline
    }
}

Describe 'MTP staging' {
    BeforeEach {
        $work   = Join-Path ([IO.Path]::GetTempPath()) ("kui_pester_" + [guid]::NewGuid())
        $device = Join-Path $work 'device'
        $stage  = Join-Path $work 'stage'
        Write-TestFile (Join-Path $device 'koreader/reader.lua') ''
        Write-TestFile (Join-Path $device 'koreader/crash.log') 'initializing for device KindlePaperWhite6'
        Write-TestFile (Join-Path $device 'koreader/settings/history.lua') 'history'
        Write-TestFile (Join-Path $device 'koreader/settings/bookinfo_cache.sqlite3') 'covers'
        Write-TestFile (Join-Path $device 'koreader/plugins/other.koplugin/main.lua') 'other'
        Write-TestFile (Join-Path $device 'koreader/plugins/rakuyomi.koplugin/sub/main.lua') 'retired'
        Write-TestFile (Join-Path $device 'documents/book.epub') 'book'
        Write-TestFile (Join-Path $device '.screensavers/mine.png') 'png'
        (Get-Item -LiteralPath (Join-Path $device '.screensavers/mine.png')).LastWriteTimeUtc = [datetime]'2021-03-04T05:06:07Z'
        $transport = Get-FolderTransport $device
    }
    AfterEach { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

    It 'copies what the installer reads and stands in for the rest' {
        $null = Invoke-StagePull -Transport $transport -Stage $stage
        Get-Content -LiteralPath (Join-Path $stage 'koreader/crash.log') -Raw | Should -Be 'initializing for device KindlePaperWhite6'
        Get-Content -LiteralPath (Join-Path $stage 'koreader/settings/history.lua') -Raw | Should -Be 'history'
        Test-Path -LiteralPath (Join-Path $stage 'koreader/settings/bookinfo_cache.sqlite3') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stage 'koreader/plugins/other.koplugin') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stage 'koreader/plugins/other.koplugin/main.lua') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $stage 'documents') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $stage 'documents/book.epub') | Should -BeFalse
    }

    It 'gives stand-ins the date of the file on the Kindle' {
        $null = Invoke-StagePull -Transport $transport -Stage $stage
        $standin = Get-Item -LiteralPath (Join-Path $stage '.screensavers/mine.png')
        $standin.Length | Should -Be 0
        $standin.LastWriteTimeUtc | Should -Be ([datetime]'2021-03-04T05:06:07Z')
    }

    It 'sends one archive and the patch that unpacks it' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/patches/1-kui-unpack.lua') 'unpacker'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/main.lua') 'simple ui'

        $result = Invoke-StagePush -Transport $transport -State $state

        $result.Sent | Should -Be 2
        Get-Content -LiteralPath (Join-Path $device 'koreader/patches/1-kui-unpack.lua') -Raw | Should -Be 'unpacker'
        Test-Path -LiteralPath (Join-Path $device 'koreader/kindle_ui_update.archive') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin') | Should -BeFalse
    }

    It 'puts only what changed in place when KOReader starts' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/settings/history.lua') 'history, merged'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/main.lua') 'simple ui'
        New-Item -ItemType Directory -Force -Path (Join-Path $stage '.books') | Out-Null
        Remove-Item -LiteralPath (Join-Path $stage 'koreader/plugins/rakuyomi.koplugin') -Recurse -Force

        $null = Invoke-StagePush -Transport $transport -State $state
        Start-FakeKoreader $device

        Test-Path -LiteralPath (Join-Path $device 'koreader/kindle_ui_update.archive') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $device 'koreader/settings/history.lua') -Raw | Should -Be 'history, merged'
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/main.lua') -Raw | Should -Be 'simple ui'
        Test-Path -LiteralPath (Join-Path $device '.books') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $device 'koreader/plugins/rakuyomi.koplugin') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/other.koplugin/main.lua') -Raw | Should -Be 'other'
        Get-Content -LiteralPath (Join-Path $device 'documents/book.epub') -Raw | Should -Be 'book'
        Get-Content -LiteralPath (Join-Path $device 'koreader/settings/bookinfo_cache.sqlite3') -Raw | Should -Be 'covers'
        Get-Content -LiteralPath (Join-Path $device '.screensavers/mine.png') -Raw | Should -Be 'png'
    }

    It 'writes a zip that the real unpack patch unpacks with libarchive' {
        $lua = Get-Command lua5.5, lua5.4, lua5.3, lua -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not (Get-Command bsdtar -ErrorAction SilentlyContinue) -or -not $lua) {
            Set-ItResult -Skipped -Because 'needs lua and bsdtar (libarchive, as in KOReader)'
            return
        }
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        New-Item -ItemType Directory -Force -Path (Join-Path $stage 'koreader/patches') | Out-Null
        Copy-Item (Join-Path $PSScriptRoot '../kindle/patches/1-kui-unpack.lua') (Join-Path $stage 'koreader/patches/')
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/screens/bar.lua') 'bar'
        New-Item -ItemType Directory -Force -Path (Join-Path $stage '.books') | Out-Null
        Remove-Item -LiteralPath (Join-Path $stage 'koreader/plugins/rakuyomi.koplugin') -Recurse -Force
        $null = Invoke-StagePush -Transport $transport -State $state

        $env:KUI_TAR = 'bsdtar'
        try { & $lua.Source (Join-Path $PSScriptRoot 'fakes/start_koreader.lua') $device | Out-Null }
        finally { Remove-Item env:KUI_TAR }

        Test-Path -LiteralPath (Join-Path $device 'koreader/kindle_ui_update.archive') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/screens/bar.lua') -Raw | Should -Be 'bar'
        Test-Path -LiteralPath (Join-Path $device '.books') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $device 'koreader/plugins/rakuyomi.koplugin') | Should -BeFalse
    }

    It 'does not send back stand-ins for files dated in the future' {
        # The Kindle stamps files in UTC and Windows reads them as local time,
        # so files changed on it in the last hours look like they're from later.
        $future = [datetime]::UtcNow.AddHours(4)
        Write-TestFile (Join-Path $device '.screensavers/new.png') 'png'
        Write-TestFile (Join-Path $device 'koreader/defaults.custom.lua') 'return {}'
        foreach ($f in '.screensavers/new.png', 'koreader/defaults.custom.lua') {
            (Get-Item -LiteralPath (Join-Path $device $f)).LastWriteTimeUtc = $future
        }
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        @(Get-StagePlan -State $state).Count | Should -Be 0
        (Get-Item -LiteralPath (Join-Path $stage '.screensavers/new.png')).LastWriteTimeUtc | Should -BeLessThan $state.Pulled
    }

    It 'sends nothing when nothing changed' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        @(Get-StagePlan -State $state).Count | Should -Be 0
        $null = Invoke-StagePush -Transport $transport -State $state
        Test-Path -LiteralPath (Join-Path $device 'koreader/kindle_ui_update.archive') | Should -BeFalse
    }

    It 'notices an archive KOReader has not unpacked yet' {
        Write-TestFile (Join-Path $device 'koreader/kindle_ui_update.archive') 'old update'
        (Invoke-StagePull -Transport $transport -Stage $stage).Pending | Should -BeTrue
    }

    It 'fails when the archive never reaches the Kindle' {
        $transport = Get-FolderTransport $device -Drop 'kindle_ui_update'
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/patches/2-sui-frontlight-min.lua') 'patch'
        { Invoke-StagePush -Transport $transport -State $state } | Should -Throw '*not copied: koreader/kindle_ui_update.archive*'
    }

    It 'fails when a file from the Kindle arrives incomplete' {
        $transport.Get = { param($Rel, $Local) Set-Content -LiteralPath $Local -Value 'x' -NoNewline }
        { Invoke-StagePull -Transport $transport -Stage $stage } | Should -Throw '*koreader/crash.log*'
    }
}
