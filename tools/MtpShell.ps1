# MtpShell.ps1 - MTP transport for tools/MtpStage.ps1 through the Windows Shell
# (the same route Explorer takes to a phone or an MTP Kindle). Dot-sourced by
# install.ps1. Works in Windows PowerShell 5.1.
#
# How the Shell behaves with an MTP Kindle (tested on a Paperwhite 6):
#   - CopyHere and MoveHere return at once and copy in the background, so
#     every copy is waited for until the file is there at its full size;
#   - FolderItem.Size is always 0: sizes come from System.Size, dates from
#     System.DateModified (ModifyDate is empty);
#   - copying over an existing file asks Replace or Skip, whatever the flags
#     say, and deleting asks to confirm. Moving an item to the PC asks
#     nothing, so an old copy is moved to a local trash folder first.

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
    # The parent folder's REL and the name, for REL.
    $split = {
        param([string]$Rel)
        $i = $Rel.LastIndexOf('/')
        if ($i -ge 0) { $Rel.Substring(0, $i), $Rel.Substring($i + 1) } else { '', $Rel }
    }
    $itemOf = {
        param([string]$Rel)
        $parentRel, $name = & $split $Rel
        $parent = & $folderOf $parentRel
        if ($parent) { $parent.ParseName($name) }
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
    $moveOff = {
        param([string]$Rel)
        $item = & $itemOf $Rel
        if (-not $item) { return }
        $slot = Join-Path $trash ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $slot | Out-Null
        $Shell.NameSpace($slot).MoveHere($item, $copyFlags)
        # A move deletes the original only once the copy is complete.
        & $waitFor { -not (& $itemOf $Rel) } "removing $Rel from the Kindle"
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
            param($Steps, [string]$Stage)
            foreach ($s in @($Steps | Where-Object Op -eq 'mkdir')) {
                if (& $folderOf $s.Path) { continue }
                $parentRel, $name = & $split $s.Path
                $parent = & $folderOf $parentRel
                if (-not $parent) { throw "No folder $parentRel on the Kindle" }
                $parent.NewFolder($name)
                & $waitFor { & $folderOf $s.Path } "creating $($s.Path) on the Kindle"
            }
            foreach ($s in @($Steps | Where-Object Op -eq 'put')) {
                $parentRel, $name = & $split $s.Path
                $parent = & $folderOf $parentRel
                if (-not $parent) { throw "No folder $parentRel on the Kindle" }
                & $moveOff $s.Path
                $local = & $stageLocal $Stage $s.Path
                $size = (Get-Item -Force -LiteralPath $local).Length
                Write-Progress -Activity 'Copying to the Kindle' -Status $s.Path
                $parent.CopyHere($local, $copyFlags)
                & $waitFor { $x = & $itemOf $s.Path; $x -and (& $sizeOf $x) -eq $size } "copying $($s.Path) to the Kindle" $size
            }
            Write-Progress -Activity 'Copying to the Kindle' -Completed
        }.GetNewClosure()
    }
}
