# tools/MtpStage.ps1 (install.ps1's MTP staging) against a folder that stands
# in for the Kindle, reached through a transport with the same interface as
# tools/MtpShell.ps1's Windows Shell one.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\tools\MtpStage.ps1')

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
                param($Plan, $Stage)
                foreach ($s in $Plan) {
                    $target = & $full $s.Path
                    switch ($s.Op) {
                        'rm'    { Remove-Item -LiteralPath $target -Recurse -Force }
                        'mkdir' { New-Item -ItemType Directory -Force -Path $target | Out-Null }
                        'put'   {
                            if (-not ($Drop -and $s.Path -like "*$Drop*")) {
                                Copy-Item -LiteralPath (Join-Path $Stage $s.Path) -Destination $target -Force
                            }
                        }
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

    It 'sends back only what changed' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/settings/history.lua') 'history, merged'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/main.lua') 'simple ui'
        New-Item -ItemType Directory -Force -Path (Join-Path $stage '.books') | Out-Null
        Remove-Item -LiteralPath (Join-Path $stage 'koreader/plugins/rakuyomi.koplugin') -Recurse -Force

        $result = Invoke-StagePush -Transport $transport -State $state

        $result.Sent | Should -Be 2
        Get-Content -LiteralPath (Join-Path $device 'koreader/settings/history.lua') -Raw | Should -Be 'history, merged'
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/main.lua') -Raw | Should -Be 'simple ui'
        Test-Path -LiteralPath (Join-Path $device '.books') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $device 'koreader/plugins/rakuyomi.koplugin') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/other.koplugin/main.lua') -Raw | Should -Be 'other'
        Get-Content -LiteralPath (Join-Path $device 'documents/book.epub') -Raw | Should -Be 'book'
        Get-Content -LiteralPath (Join-Path $device 'koreader/settings/bookinfo_cache.sqlite3') -Raw | Should -Be 'covers'
        Get-Content -LiteralPath (Join-Path $device '.screensavers/mine.png') -Raw | Should -Be 'png'
    }

    It 'sends nothing when nothing changed' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        @(Get-StagePlan -State $state).Count | Should -Be 0
    }

    It 'fails when a file never reaches the Kindle' {
        $transport = Get-FolderTransport $device -Drop 'patches'
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/patches/2-sui-frontlight-min.lua') 'patch'
        { Invoke-StagePush -Transport $transport -State $state } | Should -Throw '*not copied: koreader/patches/2-sui-frontlight-min.lua*'
    }

    It 'fails when a file from the Kindle arrives incomplete' {
        $transport.Get = { param($Rel, $Local) Set-Content -LiteralPath $Local -Value 'x' -NoNewline }
        { Invoke-StagePull -Transport $transport -Stage $stage } | Should -Throw '*koreader/crash.log*'
    }
}
