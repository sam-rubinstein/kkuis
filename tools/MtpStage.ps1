# MtpStage.ps1 - dot-sourced by install.ps1. Works in Windows PowerShell 5.1.
#
# Kindles that connect over MTP (the 2024 models, the Scribe) don't get a
# drive letter, so the installer can't change their files in place. Instead:
#   1. Invoke-StagePull copies what the installer reads from the Kindle into a
#      local folder (the stage), with empty stand-ins for files it only looks
#      for, skips or deletes,
#   2. the installer runs on the stage as if it were the Kindle,
#   3. Invoke-StagePush packs what the installer changed (new and changed
#      files, new folders, a list of what to delete) into one zip and sends
#      it, with the patch that unpacks it (kindle/patches/1-kui-unpack.lua)
#      the next time KOReader starts. Copying ~1,300 files one by one over
#      MTP isn't reliable; two files are. It checks both arrived whole.
#
# A transport (tools/MtpShell.ps1) does the MTP part: a hashtable of
# scriptblocks. Paths are relative to the Kindle's top folder with "/"
# between folders, '' being the top folder itself.
#   List REL         entries of folder REL: objects with Type ('d' or 'f'),
#                    Size, Modified (UTC DateTime or $null) and Name; throws
#                    if the folder can't be read
#   Get REL LOCAL    copy a file to LOCAL (may wait for GetDone)
#   GetDone          finish the copies Get queued
#   Apply STEPS STAGE  run mkdir steps (parents first), then put steps
#                    (replace or create the file from STAGE)
#   Refresh          forget anything cached about the Kindle's files

# Folders whose entries become empty stand-ins: the installer only checks
# them for names, dates (screensavers) or deletes retired ones.
$StageListDirs = @('koreader', 'koreader/plugins', 'koreader/patches', 'koreader/cache',
                   'koreader/fonts', 'koreader/icons', '.screensavers', '.books')
# Files the installer reads.
$StageFiles = @('koreader/crash.log', 'koreader/luajit', 'koreader/git-rev',
                'koreader/settings.reader.lua', 'emergency.sh')
# Folders copied in full: settings are read, merged and backed up. The cover
# cache is left out, as in the backup: it is large and never changed.
$StageTrees = @('koreader/settings')
# The update archive and its delete list (names kindle/patches/1-kui-unpack.lua
# looks for), and the patch itself, which must already be there to unpack it.
$StageArchive = 'koreader/kindle_ui_update.archive'
$StageDeleteList = 'kindle_ui_delete.txt'
$StageUnpacker = 'koreader/patches/1-kui-unpack.lua'

function Join-StageRel([string]$Rel, [string]$Name) {
    if ($Rel) { "$Rel/$Name" } else { $Name }
}

function Get-StageLocal([string]$Stage, [string]$Rel) {
    if (-not $Rel) { return $Stage }
    Join-Path $Stage ($Rel -replace '/', [IO.Path]::DirectorySeparatorChar)
}

# Every folder and file in the stage: path -> 'd', or the file's SHA-256.
function Get-StageSnapshot([string]$Stage) {
    $snap = @{}
    $root = (Get-Item -Force -LiteralPath $Stage).FullName.TrimEnd('\', '/')
    foreach ($item in Get-ChildItem -LiteralPath $Stage -Recurse -Force) {
        $rel = $item.FullName.Substring($root.Length + 1) -replace '\\', '/'
        if ($item.PSIsContainer) { $snap[$rel] = 'd' }
        else { $snap[$rel] = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash }
    }
    $snap
}

function Invoke-StagePull {
    param([Parameter(Mandatory)] [hashtable]$Transport, [Parameter(Mandatory)] [string]$Stage)

    New-Item -ItemType Directory -Force -Path $Stage | Out-Null
    $seen = @{}                    # path -> entry, for everything listed
    $expected = @{}                # path -> size, for every real copy
    $standinFiles = @{}            # empty stand-ins (not real copies)
    # Stand-ins never get a date later than a moment ago: the Kindle stamps
    # files in UTC and Windows reads that as local time, hours ahead, and a
    # stand-in newer than the pull is sent back to the Kindle (empty).
    $latest = [datetime]::UtcNow.AddSeconds(-2)
    $list = {
        param($Rel)
        foreach ($e in @(& $Transport.List $Rel)) {
            $path = Join-StageRel $Rel $e.Name
            $seen[$path] = $e
            [pscustomobject]@{ Path = $path; Entry = $e }
        }
    }
    $standins = {
        param($Rel)
        foreach ($x in @(& $list $Rel)) {
            $local = Get-StageLocal $Stage $x.Path
            if ($x.Entry.Type -eq 'd') {
                New-Item -ItemType Directory -Force -Path $local | Out-Null
            } else {
                [IO.File]::WriteAllBytes($local, [byte[]]@())
                if ($x.Entry.Modified) {
                    $item = Get-Item -Force -LiteralPath $local
                    $item.LastWriteTimeUtc = $x.Entry.Modified
                    # Checked on the file itself, whatever kind of date the Shell gave.
                    $item.Refresh()
                    if ($item.LastWriteTimeUtc -gt $latest) { $item.LastWriteTimeUtc = $latest }
                }
                $standinFiles[$x.Path] = $true
            }
        }
    }
    $get = {
        param($Path, $Size)
        $expected[$Path] = $Size
        $standinFiles.Remove($Path)
        & $Transport.Get $Path (Get-StageLocal $Stage $Path)
    }
    $tree = {
        param($Rel)
        New-Item -ItemType Directory -Force -Path (Get-StageLocal $Stage $Rel) | Out-Null
        foreach ($x in @(& $list $Rel)) {
            if ($x.Entry.Type -eq 'd') { & $tree $x.Path }
            elseif ($x.Entry.Name -notlike 'bookinfo_cache.sqlite3*') { & $get $x.Path $x.Entry.Size }
        }
    }

    & $standins ''
    foreach ($d in $StageListDirs) {
        if ($seen[$d] -and $seen[$d].Type -eq 'd') { & $standins $d }
    }
    foreach ($d in $StageTrees) {
        if ($seen[$d] -and $seen[$d].Type -eq 'd') { & $tree $d }
    }
    foreach ($f in $StageFiles) {
        if ($seen[$f] -and $seen[$f].Type -eq 'f') { & $get $f $seen[$f].Size }
    }
    & $Transport.GetDone

    $bad = @(foreach ($path in $expected.Keys) {
        $local = Get-StageLocal $Stage $path
        $got = if (Test-Path -LiteralPath $local -PathType Leaf) { (Get-Item -Force -LiteralPath $local).Length } else { 0 }
        if ($got -ne $expected[$path]) { "${path}: got $got of $($expected[$path]) bytes" }
    })
    if ($bad.Count -gt 0) { throw "Couldn't copy from the Kindle:`n  $($bad -join "`n  ")" }

    [pscustomobject]@{
        Stage    = $Stage
        Manifest = Get-StageSnapshot $Stage
        Standins = $standinFiles
        # An archive from an earlier run that KOReader hasn't unpacked yet.
        Pending  = [bool]($seen[$StageArchive] -and $seen[$StageArchive].Type -eq 'f')
        # Stand-ins written after this go back even when still empty.
        Pulled   = [datetime]::UtcNow
    }
}

# The changes in the stage since Invoke-StagePull, in order: deletions,
# new folders (parents first), then new and changed files.
function Get-StagePlan {
    param([Parameter(Mandatory)] $State)
    $was = $State.Manifest
    $now = Get-StageSnapshot $State.Stage
    $steps = New-Object System.Collections.Generic.List[object]
    $gone = $null
    foreach ($path in @($was.Keys | Sort-Object)) {
        if ($now.ContainsKey($path)) { continue }
        # Inside a folder that is deleted anyway.
        if ($gone -and $path.StartsWith("$gone/")) { continue }
        $steps.Add([pscustomobject]@{ Op = 'rm'; Path = $path })
        if ($was[$path] -eq 'd') { $gone = $path } else { $gone = $null }
    }
    foreach ($path in @($now.Keys | Sort-Object)) {
        if ($now[$path] -eq 'd' -and -not $was.ContainsKey($path)) {
            $steps.Add([pscustomobject]@{ Op = 'mkdir'; Path = $path })
        }
    }
    foreach ($path in @($now.Keys | Sort-Object)) {
        if ($now[$path] -eq 'd') { continue }
        # A real copy goes back when its content changed; a stand-in when
        # anything was written over it.
        $changed = -not $was.ContainsKey($path) -or $was[$path] -ne $now[$path] -or
            ($State.Standins.ContainsKey($path) -and
             (Get-Item -Force -LiteralPath (Get-StageLocal $State.Stage $path)).LastWriteTimeUtc -gt $State.Pulled)
        if ($changed) { $steps.Add([pscustomobject]@{ Op = 'put'; Path = $path }) }
    }
    $steps.ToArray()
}

# Packs PLAN into the stage's update archive (a zip, the delete list first)
# and returns what goes over MTP: the unpack patch (with any new folders it
# needs) when it changed, then the archive when there is one.
function Compress-StagePlan {
    param([Parameter(Mandatory)] $State, [AllowEmptyCollection()] [object[]]$Plan)
    $send = New-Object System.Collections.Generic.List[object]
    foreach ($s in $Plan) {
        if (($s.Op -eq 'mkdir' -and $StageUnpacker.StartsWith("$($s.Path)/")) -or
            ($s.Op -eq 'put' -and $s.Path -eq $StageUnpacker)) { $send.Add($s) }
    }
    $removed = @($Plan | Where-Object Op -eq 'rm' | ForEach-Object Path)
    $packed = @($Plan | Where-Object { $_.Op -ne 'rm' -and $_.Path -ne $StageUnpacker })
    if ($removed.Count + $packed.Count -eq 0) { return $send.ToArray() }

    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $zipPath = Get-StageLocal $State.Stage $StageArchive
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    $zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        if ($removed.Count -gt 0) {
            $writer = New-Object System.IO.StreamWriter($zip.CreateEntry($StageDeleteList).Open())
            try { $writer.Write(($removed -join "`n") + "`n") } finally { $writer.Dispose() }
        }
        foreach ($s in $packed) {
            if ($s.Op -eq 'mkdir') {
                $null = $zip.CreateEntry("$($s.Path)/")
            } else {
                # Stored, not compressed: unpacking then needs nothing beyond
                # libarchive itself on the Kindle (like the plain tar of install.sh).
                $null = [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $zip, (Get-StageLocal $State.Stage $s.Path), $s.Path,
                    [System.IO.Compression.CompressionLevel]::NoCompression)
            }
        }
    } finally { $zip.Dispose() }
    $send.Add([pscustomobject]@{ Op = 'put'; Path = $StageArchive })
    $send.ToArray()
}

# Sends the changes to the Kindle and checks they arrived. Returns the counts
# of what was packed; throws with the list of what didn't make it.
function Invoke-StagePush {
    param([Parameter(Mandatory)] [hashtable]$Transport, [Parameter(Mandatory)] $State)
    $plan = @(Get-StagePlan -State $State)
    $send = @(Compress-StagePlan -State $State -Plan $plan)
    if ($send.Count -gt 0) {
        & $Transport.Apply $send $State.Stage
        & $Transport.Refresh
    }

    # Fresh listings of every folder the sending touched.
    $listed = @{}
    foreach ($s in $send) {
        $parent = if ($s.Path.Contains('/')) { $s.Path.Substring(0, $s.Path.LastIndexOf('/')) } else { '' }
        if ($listed.ContainsKey($parent)) { continue }
        $entries = @{}
        try { foreach ($e in @(& $Transport.List $parent)) { $entries[$e.Name] = $e } }
        catch { Write-Verbose "Couldn't list ${parent}: $_" }   # its steps are reported below
        $listed[$parent] = $entries
    }
    $bad = @(foreach ($s in $send) {
        $parent = if ($s.Path.Contains('/')) { $s.Path.Substring(0, $s.Path.LastIndexOf('/')) } else { '' }
        $e = $listed[$parent][($s.Path -split '/')[-1]]
        if ($s.Op -eq 'put') {
            $size = (Get-Item -Force -LiteralPath (Get-StageLocal $State.Stage $s.Path)).Length
            if (-not $e -or $e.Type -ne 'f' -or $e.Size -ne $size) { "not copied: $($s.Path)" }
        } elseif (-not $e -or $e.Type -ne 'd') { "folder not created: $($s.Path)" }
    })
    if ($bad.Count -gt 0) { throw "Not everything reached the Kindle:`n  $($bad -join "`n  ")" }
    [pscustomobject]@{
        Sent    = @($plan | Where-Object Op -eq 'put').Count
        Created = @($plan | Where-Object Op -eq 'mkdir').Count
        Deleted = @($plan | Where-Object Op -eq 'rm').Count
    }
}
