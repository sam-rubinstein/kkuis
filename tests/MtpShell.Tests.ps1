# tools/MtpShell.ps1 against a stand-in for the Windows Shell over a folder.
# The stand-in behaves like the Shell did with a real MTP Kindle: sizes only
# through System.Size (FolderItem.Size is 0), and copying onto an existing
# file or folder fails (the Shell would ask Replace or Skip).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\tools\MtpStage.ps1')
    . (Join-Path $PSScriptRoot '..\tools\MtpShell.ps1')

    function Get-FakeShellItem([string]$Path) {
        $item = [pscustomobject]@{
            Name         = Split-Path $Path -Leaf
            Path         = $Path
            IsFolder     = (Test-Path -LiteralPath $Path -PathType Container)
            IsFileSystem = $false
            Size         = 0
        }
        $item | Add-Member ScriptProperty GetFolder { Get-FakeShellFolder $this.Path }
        $item | Add-Member ScriptMethod ExtendedProperty {
            param($name)
            $f = Get-Item -LiteralPath $this.Path -Force
            switch ($name) {
                'System.Size'         { if ($f.PSIsContainer) { $null } else { [uint64]$f.Length } }
                'System.DateModified' { $f.LastWriteTime }
            }
        }
        $item
    }

    function Get-FakeShellFolder([string]$Path) {
        $folder = [pscustomobject]@{ Path = $Path }
        $folder | Add-Member ScriptMethod ParseName {
            param($name)
            $p = Join-Path $this.Path $name
            if (Test-Path -LiteralPath $p) { Get-FakeShellItem $p }
        }
        $folder | Add-Member ScriptMethod Items {
            $list = New-Object System.Collections.ArrayList
            foreach ($c in @(Get-ChildItem -LiteralPath $this.Path -Force)) { [void]$list.Add((Get-FakeShellItem $c.FullName)) }
            $list | Add-Member ScriptMethod Filter { param($flags, $spec) } -PassThru
        }
        $folder | Add-Member ScriptMethod CopyHere {
            param($source, $flags)
            $from = if ($source -is [string]) { $source } else { $source.Path }
            $to = Join-Path $this.Path (Split-Path $from -Leaf)
            if (Test-Path -LiteralPath $to) { throw "Replace or Skip: $to" }
            Copy-Item -LiteralPath $from -Destination $to -Recurse
        }
        $folder | Add-Member ScriptMethod MoveHere {
            param($source, $flags)
            Move-Item -LiteralPath $source.Path -Destination (Join-Path $this.Path $source.Name)
        }
        $folder
    }

    # NameSpace(17) is This PC with one MTP device; anything else a local folder.
    function Get-FakeShell([string]$Devices) {
        $shell = [pscustomobject]@{ Devices = $Devices }
        $shell | Add-Member ScriptMethod NameSpace {
            param($where)
            if ($where -eq 17) { Get-FakeShellFolder $this.Devices } else { Get-FakeShellFolder $where }
        }
        $shell
    }

    function Write-TestFile([string]$Path, [string]$Text) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        Set-Content -LiteralPath $Path -Value $Text -NoNewline
    }
}

Describe 'Windows Shell MTP transport' {
    BeforeEach {
        $work    = Join-Path ([IO.Path]::GetTempPath()) ("kui_pester_" + [guid]::NewGuid())
        $devices = Join-Path $work 'This PC'
        $device  = Join-Path $devices 'Kindle Paperwhite/Internal Storage'
        $stage   = Join-Path $work 'stage'
        Write-TestFile (Join-Path $device 'koreader/reader.lua') ''
        Write-TestFile (Join-Path $device 'koreader/crash.log') 'log'
        Write-TestFile (Join-Path $device 'koreader/patches/2-sui-frontlight-min.lua') 'old patch'
        Write-TestFile (Join-Path $device 'koreader/settings/history.lua') 'history'
        Write-TestFile (Join-Path $device 'koreader/plugins/rakuyomi.koplugin/main.lua') 'retired'
        Write-TestFile (Join-Path $device 'documents/book.epub') 'book'
        $shell = Get-FakeShell $devices
        $storage = Get-FakeShellFolder $device
        $transport = Get-ShellMtpTransport -Storage $storage -Work (Join-Path $work 'scratch') -Shell $shell
    }
    AfterEach { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

    It 'finds the Kindle storage that has KOReader' {
        $found = @(Find-ShellMtpKindle -Shell $shell)
        $found.Count | Should -Be 1
        $found[0].Name | Should -Be 'Kindle Paperwhite'
        $found[0].Storage.Path | Should -Be $device
    }

    It 'lists with sizes from System.Size' {
        $log = @(& $transport.List 'koreader') | Where-Object Name -eq 'crash.log'
        $log.Type | Should -Be 'f'
        $log.Size | Should -Be 3
    }

    It 'pulls files over their stand-ins without a Replace prompt' {
        $null = Invoke-StagePull -Transport $transport -Stage $stage
        Get-Content -LiteralPath (Join-Path $stage 'koreader/crash.log') -Raw | Should -Be 'log'
        Get-Content -LiteralPath (Join-Path $stage 'koreader/settings/history.lua') -Raw | Should -Be 'history'
    }

    It 'replaces files, adds new folders whole and moves retired ones off' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/patches/2-sui-frontlight-min.lua') 'new patch'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/screens/bar.lua') 'bar'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/main.lua') 'main'
        New-Item -ItemType Directory -Force -Path (Join-Path $stage '.books') | Out-Null
        Remove-Item -LiteralPath (Join-Path $stage 'koreader/plugins/rakuyomi.koplugin') -Recurse -Force

        $result = Invoke-StagePush -Transport $transport -State $state

        $result.Sent | Should -Be 3
        Get-Content -LiteralPath (Join-Path $device 'koreader/patches/2-sui-frontlight-min.lua') -Raw | Should -Be 'new patch'
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/screens/bar.lua') -Raw | Should -Be 'bar'
        Test-Path -LiteralPath (Join-Path $device '.books') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $device 'koreader/plugins/rakuyomi.koplugin') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $device 'documents/book.epub') -Raw | Should -Be 'book'
    }

    It 'replaces a plugin folder whole and keeps its files the project lacks' {
        Write-TestFile (Join-Path $device 'koreader/plugins/simpleui.koplugin/main.lua') 'old main'
        Write-TestFile (Join-Path $device 'koreader/plugins/simpleui.koplugin/data/cache.lua') 'plugin data'
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/main.lua') 'new main'
        Write-TestFile (Join-Path $stage 'koreader/plugins/simpleui.koplugin/screens/bar.lua') 'bar'

        $null = Invoke-StagePush -Transport $transport -State $state

        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/main.lua') -Raw | Should -Be 'new main'
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/screens/bar.lua') -Raw | Should -Be 'bar'
        Get-Content -LiteralPath (Join-Path $device 'koreader/plugins/simpleui.koplugin/data/cache.lua') -Raw | Should -Be 'plugin data'
    }

    It 'returns only the counts from a push' {
        $state = Invoke-StagePull -Transport $transport -Stage $stage
        Remove-Item -LiteralPath (Join-Path $stage 'koreader/plugins/rakuyomi.koplugin') -Recurse -Force
        $out = @(Invoke-StagePush -Transport $transport -State $state)
        $out.Count | Should -Be 1
        $out[0].Deleted | Should -Be 1
    }

    It 'groups a plan into removals, replaced folders, new folders and single files' {
        $plan = @(
            [pscustomobject]@{ Op = 'rm';    Type = 'd'; Path = 'koreader/plugins/old.koplugin'; Unit = $null }
            [pscustomobject]@{ Op = 'mkdir'; Type = 'd'; Path = 'koreader/plugins/new.koplugin'; Unit = $null }
            [pscustomobject]@{ Op = 'mkdir'; Type = 'd'; Path = 'koreader/plugins/new.koplugin/sub'; Unit = $null }
            [pscustomobject]@{ Op = 'put';   Type = 'f'; Path = 'koreader/plugins/new.koplugin/sub/a.lua'; Unit = $null }
            [pscustomobject]@{ Op = 'mkdir'; Type = 'd'; Path = 'koreader/plugins/ui.koplugin/sub'; Unit = 'koreader/plugins/ui.koplugin' }
            [pscustomobject]@{ Op = 'put';   Type = 'f'; Path = 'koreader/plugins/ui.koplugin/sub/b.lua'; Unit = 'koreader/plugins/ui.koplugin' }
            [pscustomobject]@{ Op = 'put';   Type = 'f'; Path = 'koreader/plugins/ui.koplugin/main.lua'; Unit = 'koreader/plugins/ui.koplugin' }
            [pscustomobject]@{ Op = 'put';   Type = 'f'; Path = 'koreader/patches/p.lua'; Unit = $null }
        )
        $split = Split-ShellPlan $plan
        $split.Remove | Should -Be @('koreader/plugins/old.koplugin')
        $split.Units | Should -Be @('koreader/plugins/ui.koplugin')
        $split.NewFolders | Should -Be @('koreader/plugins/new.koplugin')
        $split.Files | Should -Be @('koreader/patches/p.lua')
    }
}
