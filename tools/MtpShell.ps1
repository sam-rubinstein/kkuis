# MtpShell.ps1 - MTP transport for tools/MtpStage.ps1 through the Windows Shell
# (the same route Explorer takes to a phone or an MTP Kindle). Dot-sourced by
# install.ps1. Works in Windows PowerShell 5.1.
#
# How the Shell behaves with an MTP Kindle (tested on a Paperwhite 6):
#   - CopyHere and MoveHere return at once and copy in the background, so
#     every copy is waited for until the file is there at its full size;
#   - FolderItem.Size is always 0: sizes come from System.Size, dates from
#     System.DateModified (ModifyDate is empty);
#   - copying over an existing file or folder asks Replace or Skip, whatever
#     the flags say, and deleting asks to confirm. Moving an item to the PC
#     asks nothing, so old copies are moved to a local trash folder first;
#   - one copy of a whole folder is far faster than its files one by one, so
#     plugin and font folders are replaced whole: the old folder is moved
#     off, any files of it the project doesn't have are kept by merging them
#     into the new one, and the new one is copied over.

$ShellCopyFlags = 0x614   # no progress window, no confirmations, no error UI
$ShellHidden = 0xE0       # FolderItems filter: folders, files and hidden items

function Get-ShellApplication { New-Object -ComObject Shell.Application }

# Finds MTP devices (items of This PC outside the file system) whose storage
# has KOReader. Returns @{ Name; Storage } for each. -Shell: for tests.
function Find-ShellMtpKindle($Shell = (Get-ShellApplication)) {
    foreach ($device in @($Shell.NameSpace(17).Items())) {
        if ($device.IsFileSystem -or -not $device.IsFolder) { continue }
        foreach ($storage in @($device.GetFolder.Items())) {
            if (-not $storage.IsFolder) { continue }
            $ko = $storage.GetFolder.ParseName('koreader')
            if ($ko -and $ko.GetFolder.ParseName('reader.lua') -and $storage.GetFolder.ParseName('documents')) {
                [pscustomobject]@{ Name = $device.Name; Storage = $storage.GetFolder }
            }
        }
    }
}

# Splits a Get-StagePlan plan into what the Shell does in bulk:
#   Remove      items to take off the Kindle,
#   Units       folders on the Kindle whose contents were never read (plugin
#               and font folders) that get new files: replaced whole,
#   NewFolders  folders new on the Kindle: copied whole,
#   Files       the remaining files, sent one by one.
function Split-ShellPlan($Plan) {
    $units = @($Plan | Where-Object { $_.Unit } | ForEach-Object Unit | Sort-Object -Unique)
    $newTops = New-Object System.Collections.Generic.List[string]
    foreach ($s in @($Plan | Where-Object { $_.Op -eq 'mkdir' -and -not $_.Unit })) {
        $under = $false
        foreach ($t in $newTops) { if ($s.Path.StartsWith("$t/")) { $under = $true; break } }
        if (-not $under) { $newTops.Add($s.Path) }
    }
    $isUnderNew = {
        param($path)
        foreach ($t in $newTops) { if ($path.StartsWith("$t/")) { return $true } }
        $false
    }
    [pscustomobject]@{
        Remove     = @($Plan | Where-Object Op -eq 'rm' | ForEach-Object Path)
        Units      = $units
        NewFolders = @($newTops)
        Files      = @($Plan | Where-Object { $_.Op -eq 'put' -and -not $_.Unit -and -not (& $isUnderNew $_.Path) } |
                       ForEach-Object Path)
    }
}

# A transport (see tools/MtpStage.ps1) over the Kindle storage folder
# $Storage. $Work is a local scratch folder (for the trash). -Shell: for tests.
function Get-ShellMtpTransport($Storage, [string]$Work, $Shell = (Get-ShellApplication)) {
    $trash = Join-Path $Work 'trash'
    New-Item -ItemType Directory -Force -Path $trash | Out-Null
    $pending = New-Object System.Collections.Generic.List[object]
    # The scriptblocks below are closures: they only see this function's
    # variables, not the script that dot-sourced this file.
    $copyFlags = $ShellCopyFlags
    $hidden = $ShellHidden
    $splitPlan = ${function:Split-ShellPlan}
    $stageLocal = ${function:Get-StageLocal}

    # The Shell folder for REL, or $null.
    $folderOf = {
        param([string]$Rel)
        $f = $Storage
        if ($Rel) {
            foreach ($part in $Rel -split '/') {
                $item = $f.ParseName($part)
                if (-not $item -or -not $item.IsFolder) { return $null }
                $f = $item.GetFolder
            }
        }
        $f
    }.GetNewClosure()
    $itemOf = {
        param([string]$Rel)
        $i = $Rel.LastIndexOf('/')
        $parent = & $folderOf $(if ($i -ge 0) { $Rel.Substring(0, $i) } else { '' })
        if ($parent) { $parent.ParseName($Rel.Substring($i + 1)) }
    }.GetNewClosure()
    $sizeOf = {
        param($item)
        $s = $item.ExtendedProperty('System.Size')
        if ($null -eq $s) { 0 } else { [int64]$s }
    }
    # Waits until $test returns $true; throws after a timeout that grows
    # with the bytes being copied (MTP manages a few MB/s at least).
    $waitFor = {
        param([scriptblock]$Test, [string]$What, [int64]$Bytes = 0)
        $deadline = (Get-Date).AddSeconds(60 + $Bytes / 1MB)
        while (-not (& $Test)) {
            if ((Get-Date) -gt $deadline) { throw "Timed out: $What" }
            Start-Sleep -Milliseconds 250
        }
    }
    # Moves REL off the Kindle into the trash (deleting would ask to confirm).
    # Returns where it went on the PC, or $null if REL wasn't there.
    $moveOff = {
        param([string]$Rel)
        $item = & $itemOf $Rel
        if (-not $item) { return $null }
        $slot = Join-Path $trash ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $slot | Out-Null
        $Shell.NameSpace($slot).MoveHere($item, $copyFlags)
        # A move deletes the original only once the copy is complete.
        & $waitFor { -not (& $itemOf $Rel) } "removing $Rel from the Kindle"
        Join-Path $slot $item.Name
    }.GetNewClosure()
    # Waits until every file and folder of the local folder ROOT is on the
    # Kindle at REL, files at full size.
    $waitTree = {
        param([string]$Root, [string]$Rel)
        # The same spelling as the entries' FullName (TEMP can be an 8.3 path).
        $Root = (Get-Item -Force -LiteralPath $Root).FullName.TrimEnd('\', '/')
        foreach ($entry in @(Get-ChildItem -LiteralPath $Root -Recurse -Force)) {
            $entryRel = $Rel + '/' + ($entry.FullName.Substring($Root.Length + 1) -replace '\\', '/')
            if ($entry.PSIsContainer) {
                & $waitFor { & $folderOf $entryRel } "creating $entryRel on the Kindle"
            } else {
                $size = $entry.Length
                & $waitFor { $x = & $itemOf $entryRel; $x -and (& $sizeOf $x) -eq $size } "copying $entryRel to the Kindle" $size
            }
        }
    }.GetNewClosure()

    @{
        List = {
            param([string]$Rel)
            $f = & $folderOf $Rel
            if (-not $f) { throw "No folder $Rel on the Kindle" }
            $items = $f.Items()
            $items.Filter($hidden, '*')
            foreach ($item in @($items)) {
                $date = $item.ExtendedProperty('System.DateModified')
                [pscustomobject]@{
                    Type     = $(if ($item.IsFolder) { 'd' } else { 'f' })
                    Size     = $(if ($item.IsFolder) { 0 } else { & $sizeOf $item })
                    Modified = $(if ($date) { ([datetime]$date).ToUniversalTime() } else { $null })
                    Name     = $item.Name
                }
            }
        }.GetNewClosure()

        Get = {
            param([string]$Rel, [string]$Local)
            $item = & $itemOf $Rel
            if (-not $item) { return }   # reported by the size check
            # Copying onto the stand-in would ask Replace or Skip.
            Remove-Item -LiteralPath $Local -Force -ErrorAction SilentlyContinue
            $Shell.NameSpace((Split-Path $Local)).CopyHere($item, $copyFlags)
            $pending.Add([pscustomobject]@{ Local = $Local; Size = (& $sizeOf $item); Rel = $Rel })
        }.GetNewClosure()

        GetDone = {
            foreach ($p in $pending) {
                & $waitFor { (Test-Path -LiteralPath $p.Local -PathType Leaf) -and
                             (Get-Item -Force -LiteralPath $p.Local).Length -eq $p.Size } "copying $($p.Rel) from the Kindle" $p.Size
            }
            $pending.Clear()
        }.GetNewClosure()

        Refresh = {}

        Apply = {
            param($Plan, [string]$Stage)
            $split = & $splitPlan $Plan
            foreach ($rel in $split.Remove) { $null = & $moveOff $rel }

            $sent = 0
            $total = $split.Units.Count + $split.Files.Count + $split.NewFolders.Count
            $progress = {
                param([string]$Rel, [int]$Done)
                Write-Progress -Activity 'Copying to the Kindle' -Status $Rel -PercentComplete (100 * $Done / [Math]::Max(1, $total))
            }
            $send = {
                param([string]$Rel)
                $i = $Rel.LastIndexOf('/')
                $parentRel = $(if ($i -ge 0) { $Rel.Substring(0, $i) } else { '' })
                $parent = & $folderOf $parentRel
                if (-not $parent) { throw "No folder $parentRel on the Kindle" }
                $local = & $stageLocal $Stage $Rel
                $parent.CopyHere($local, $copyFlags)
            }

            # Plugin and font folders: old one off, its extra files merged into
            # the new one (the installer only adds and replaces), new one over.
            foreach ($rel in $split.Units) {
                $root = & $stageLocal $Stage $rel
                $old = & $moveOff $rel
                if ($old -and (Test-Path -LiteralPath $old -PathType Container)) {
                    $old = (Get-Item -Force -LiteralPath $old).FullName.TrimEnd('\', '/')
                    foreach ($f in @(Get-ChildItem -LiteralPath $old -Recurse -File -Force)) {
                        $keep = Join-Path $root $f.FullName.Substring($old.Length + 1)
                        if (-not (Test-Path -LiteralPath $keep)) {
                            New-Item -ItemType Directory -Force -Path (Split-Path $keep) | Out-Null
                            Copy-Item -LiteralPath $f.FullName -Destination $keep
                        }
                    }
                }
                & $send $rel
                & $waitFor { & $folderOf $rel } "creating $rel on the Kindle"
                & $waitTree $root $rel
                $sent++; & $progress $rel $sent
            }

            # New folders whole.
            foreach ($rel in $split.NewFolders) {
                & $send $rel
                & $waitFor { & $folderOf $rel } "creating $rel on the Kindle"
                & $waitTree (& $stageLocal $Stage $rel) $rel
                $sent++; & $progress $rel $sent
            }

            # Other files one by one: old copy off first, then the new one.
            foreach ($rel in $split.Files) {
                $null = & $moveOff $rel
                & $send $rel
                $size = (Get-Item -Force -LiteralPath (& $stageLocal $Stage $rel)).Length
                & $waitFor { $x = & $itemOf $rel; $x -and (& $sizeOf $x) -eq $size } "copying $rel to the Kindle" $size
                $sent++; & $progress $rel $sent
            }
            Write-Progress -Activity 'Copying to the Kindle' -Completed
        }.GetNewClosure()
    }
}
