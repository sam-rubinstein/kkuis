# MtpStage.ps1 - dot-sourced by install.ps1. Works in Windows PowerShell 5.1.
#
# Kindles that connect over MTP (the 2024 models, the Scribe) don't get a
# drive letter, so the installer can't change their files in place. Instead:
#   1. Invoke-StagePull copies what the installer reads from the Kindle into a
#      local folder (the stage), with empty stand-ins for files it only looks
#      for, skips or deletes,
#   2. the installer runs on the stage as if it were the Kindle,
#   3. Invoke-StagePush sends back only what the installer changed (new and
#      changed files, new folders, deletions) and checks everything arrived.
#
# A transport (tools/MtpShell.ps1) does the MTP part: a hashtable of
# scriptblocks. Paths are relative to the Kindle's top folder with "/"
# between folders, '' being the top folder itself.
#   List REL         entries of folder REL: objects with Type ('d' or 'f'),
#                    Size, Modified (UTC DateTime or $null) and Name; throws
#                    if the folder can't be read
#   Get REL LOCAL    copy a file to LOCAL (may wait for GetDone)
#   GetDone          finish the copies Get queued
#   Apply PLAN STAGE run the steps of Get-StagePlan: rm (Type d: with all it
#                    holds), mkdir (parents come first), put (from STAGE)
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
    $listed = @{}                  # folders whose contents are all known
    $standinFiles = @{}            # empty stand-ins (not real copies)
    $list = {
        param($Rel)
        $listed[$Rel] = $true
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
                if ($x.Entry.Modified) { (Get-Item -Force -LiteralPath $local).LastWriteTimeUtc = $x.Entry.Modified }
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
        Listed   = $listed
        Standins = $standinFiles
        # Stand-ins written after this go back even when still empty.
        Pulled   = [datetime]::UtcNow
    }
}

# The folder on the Kindle that holds PATH and whose contents were never
# read (a plugin or font folder: only its name was listed), or $null.
function Get-StageUnit($State, [string]$Path) {
    $p = $Path
    while ($p.Contains('/')) {
        $p = $p.Substring(0, $p.LastIndexOf('/'))
        if ($State.Manifest[$p] -eq 'd') {
            if ($State.Listed.ContainsKey($p)) { return $null }
            return $p
        }
    }
    $null
}

# The steps that bring the Kindle in line with the stage, in order:
# deletions, new folders (parents first), then files. Each step's Unit is
# from Get-StageUnit, for transports that replace such folders whole.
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
        $steps.Add([pscustomobject]@{ Op = 'rm'; Type = $was[$path]; Path = $path; Unit = $null })
        if ($was[$path] -eq 'd') { $gone = $path } else { $gone = $null }
    }
    foreach ($path in @($now.Keys | Sort-Object)) {
        if ($now[$path] -eq 'd' -and -not $was.ContainsKey($path)) {
            $steps.Add([pscustomobject]@{ Op = 'mkdir'; Type = 'd'; Path = $path; Unit = (Get-StageUnit $State $path) })
        }
    }
    foreach ($path in @($now.Keys | Sort-Object)) {
        if ($now[$path] -eq 'd') { continue }
        # A real copy goes back when its content changed; a stand-in when
        # anything was written over it.
        $changed = -not $was.ContainsKey($path) -or $was[$path] -ne $now[$path] -or
            ($State.Standins.ContainsKey($path) -and
             (Get-Item -Force -LiteralPath (Get-StageLocal $State.Stage $path)).LastWriteTimeUtc -gt $State.Pulled)
        if ($changed) { $steps.Add([pscustomobject]@{ Op = 'put'; Type = 'f'; Path = $path; Unit = (Get-StageUnit $State $path) }) }
    }
    $steps.ToArray()
}

# Sends the changes to the Kindle and checks they all arrived. Returns the
# counts; throws with the list of what didn't make it.
function Invoke-StagePush {
    param([Parameter(Mandatory)] [hashtable]$Transport, [Parameter(Mandatory)] $State)
    $plan = @(Get-StagePlan -State $State)
    if ($plan.Count -gt 0) { & $Transport.Apply $plan $State.Stage }
    & $Transport.Refresh

    # Fresh listings of every folder the plan touched.
    $listed = @{}
    foreach ($s in $plan) {
        $parent = if ($s.Path.Contains('/')) { $s.Path.Substring(0, $s.Path.LastIndexOf('/')) } else { '' }
        if ($listed.ContainsKey($parent)) { continue }
        $entries = @{}
        try { foreach ($e in @(& $Transport.List $parent)) { $entries[$e.Name] = $e } }
        catch { Write-Verbose "Couldn't list ${parent}: $_" }   # its steps are reported below
        $listed[$parent] = $entries
    }
    $bad = @(foreach ($s in $plan) {
        $parent = if ($s.Path.Contains('/')) { $s.Path.Substring(0, $s.Path.LastIndexOf('/')) } else { '' }
        $e = $listed[$parent][($s.Path -split '/')[-1]]
        switch ($s.Op) {
            'put'   { $size = (Get-Item -Force -LiteralPath (Get-StageLocal $State.Stage $s.Path)).Length
                      if (-not $e -or $e.Type -ne 'f' -or $e.Size -ne $size) { "not copied: $($s.Path)" } }
            'mkdir' { if (-not $e -or $e.Type -ne 'd') { "folder not created: $($s.Path)" } }
            'rm'    { if ($e) { "not deleted: $($s.Path)" } }
        }
    })
    if ($bad.Count -gt 0) { throw "Not everything reached the Kindle:`n  $($bad -join "`n  ")" }
    [pscustomobject]@{
        Sent    = @($plan | Where-Object Op -eq 'put').Count
        Created = @($plan | Where-Object Op -eq 'mkdir').Count
        Deleted = @($plan | Where-Object Op -eq 'rm').Count
    }
}
