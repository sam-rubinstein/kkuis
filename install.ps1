<#
.SYNOPSIS
    Installs the kindle_ui KOReader setup on a Kindle connected over USB.

.DESCRIPTION
    The Kindle must be jailbroken with KOReader installed and started at least
    once. Close KOReader before connecting the Kindle.

    Run the installer twice:
      1. First run copies the plugins, patches, fonts and icons.
         Then eject the Kindle, start KOReader once and let it finish starting
         (Simple UI sets itself up), close KOReader and connect the Kindle again.
      2. Second run applies the settings, sized for this Kindle's screen.

    Running it again later is safe: files are updated and the settings are
    merged in again. Settings files are backed up to Backups\ before changes.

    The model, screen size and dpi come from KOReader's own log (crash.log).

    The settings step asks for the server addresses (Shelfmark, Suwayomi,
    Grimmory; remembered in servers.local) and for this Kindle's logins:
    Shelfmark, Suwayomi, Grimmory's OPDS catalog and Grimmory's progress
    sync. Logins go straight onto the Kindle and are not stored on this PC.
    Leave a username empty to keep the login the Kindle already has.

.PARAMETER Drive
    Kindle drive, e.g. G: (found automatically when only one Kindle is connected).

.PARAMETER DryRun
    Show what would be copied and changed without writing anything.

.PARAMETER Scale
    Home screen scale between 0.5 and 1.0, instead of the one worked out from
    the screen size (0.85 suits a 6" 1072x1448 screen).

.PARAMETER UseFsMe
    Install locally supplied FS Me fonts and use FS Me for the UI, Bookshelf,
    and Reading Insights. Place the eight OTF files in kindle\fonts\fs_me.

.PARAMETER NoAutostart
    Don't install the KOReader autostart (emergency.sh). Without this, KOReader
    starts by itself after the Kindle reboots; delete emergency.sh from the
    Kindle's root folder to turn that off.

.PARAMETER SkipLogins
    Don't ask anything: keep the logins already on the Kindle and use the
    server addresses saved in servers.local by an earlier run.

.EXAMPLE
    .\install.ps1
.EXAMPLE
    .\install.ps1 -Drive G: -DryRun
#>
[CmdletBinding()]
param(
    [string]$Drive,
    [switch]$DryRun,
    [double]$Scale = 0,
    [switch]$UseFsMe,
    [switch]$NoAutostart,
    [switch]$SkipLogins
)

$ErrorActionPreference = 'Stop'
$Root   = $PSScriptRoot
$Kindle = Join-Path $Root 'kindle'   # everything that goes onto the Kindle
$Lua    = Join-Path $Root 'tools\lua\lua55.exe'
$Apply  = Join-Path $Root 'tools\apply_settings.lua'
$MtpStageLib = Join-Path $Root 'tools\MtpStage.ps1'
$MtpShellLib = Join-Path $Root 'tools\MtpShell.ps1'
$FsMeDir = Join-Path $Kindle 'fonts\fs_me'
$FsMeFiles = @('FS Me-Regular.otf', 'FS Me-Bold.otf', 'FS Me-Heavy.otf',
               'FS Me-Light.otf', 'FS Me-Italic.otf', 'FS Me-Bold Italic.otf',
               'FS Me-Heavy Italic.otf', 'FS Me-Light Italic.otf')

# KOReader version this setup was built and tested on.
$TestedKOReader = 'v2026.07.2'
# Screen the original Reddit setup was designed for (1264x1680 @ 300 dpi), in inches.
$DesignWidthIn  = 1264 / 300
$DesignHeightIn = 1680 / 300

function Step($text)  { Write-Host "`n== $text" -ForegroundColor Cyan }
function Info($text)  { Write-Host "   $text" }
function Warn($text)  { Write-Host "   ! $text" -ForegroundColor Yellow; $script:Warnings += $text }
function Fail($text)  {
    Write-Host "`n$text" -ForegroundColor Red
    # Logins typed this run must not stay in the PowerShell session.
    foreach ($v in $script:LoginVars) { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
    exit 1
}
$script:Warnings = @()

if ($UseFsMe) {
    foreach ($name in $FsMeFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $FsMeDir $name) -PathType Leaf)) {
            Fail "FS Me font missing: $FsMeDir\$name. Place your licensed OTF files there, or omit -UseFsMe."
        }
    }
}

# ── Find the Kindle ─────────────────────────────────────────────────────────

function Find-Kindle {
    if ($Drive) {
        $d = $Drive.TrimEnd('\', '/')
        if ($d -notmatch ':$') { $d += ':' }
        if (-not (Test-Path "$d\koreader\reader.lua")) { Fail "No KOReader found on $d (expected $d\koreader\reader.lua)." }
        return $d
    }
    $found = @(Get-PSDrive -PSProvider FileSystem | Where-Object {
        $_.Root -and (Test-Path (Join-Path $_.Root 'koreader\reader.lua')) -and (Test-Path (Join-Path $_.Root 'documents'))
    } | ForEach-Object { $_.Root.TrimEnd('\') })
    # None with a drive letter: the caller looks for a Kindle over MTP.
    if ($found.Count -eq 0) { return $null }
    if ($found.Count -gt 1) { Fail "Several Kindles connected ($($found -join ', ')). Pick one with -Drive." }
    return $found[0]
}

foreach ($tool in @($Lua, $Apply, $MtpStageLib, $MtpShellLib)) {
    if (-not (Test-Path $tool)) { Fail "Missing $tool" }
}
. $MtpStageLib
. $MtpShellLib

# Kindles that connect over MTP (the 2024 models, the Scribe) get no drive
# letter. The installer then works on a local copy of what it needs from the
# Kindle and sends the changes back at the end (tools\MtpStage.ps1).
$MtpState = $null
$K = Find-Kindle
if (-not $K) {
    $kindles = @(Find-ShellMtpKindle)
    if ($kindles.Count -eq 0) { Fail "No Kindle with KOReader found. Connect it over USB (close KOReader first) or pass -Drive G:" }
    if ($kindles.Count -gt 1) { Fail "Several Kindles connected over MTP ($(($kindles | ForEach-Object Name) -join ', ')). Connect only one." }
    Step "Kindle $($kindles[0].Name) (over MTP)"
    Info 'Close KOReader on the Kindle first: it saves its settings when it closes.'
    $MtpWork = Join-Path ([IO.Path]::GetTempPath()) "kindle_ui_mtp_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
    $MtpTransport = Get-ShellMtpTransport -Storage $kindles[0].Storage -Work $MtpWork
    Info 'Reading the Kindle...'
    try { $MtpState = Invoke-StagePull -Transport $MtpTransport -Stage (Join-Path $MtpWork 'kindle') }
    catch {
        Remove-Item -LiteralPath $MtpWork -Recurse -Force -ErrorAction SilentlyContinue
        Fail "Couldn't read the Kindle over MTP. Nothing was changed on it.`n$_"
    }
    if ($MtpState.Pending) {
        Warn "KOReader hasn't started since the last install, so it hasn't unpacked that update yet. This run replaces it."
    }
    $K = $MtpState.Stage
}
$KO = "$K\koreader"

# Over MTP: sends what changed in the local copy to the Kindle.
function Send-ToKindle {
    if (-not $MtpState) { return }
    if (-not $DryRun) {
        Step 'Copying to the Kindle over MTP'
        try { $sent = Invoke-StagePush -Transport $MtpTransport -State $MtpState }
        catch {
            Fail "Not everything reached the Kindle. Run the installer again.`n$_"
        }
        Info "$($sent.Sent) files and $($sent.Created) folders added or updated, $($sent.Deleted) to delete: sent as one archive"
        Info 'KOReader unpacks the update the next time it starts.'
    }
    Remove-Item -LiteralPath $MtpWork -Recurse -Force -ErrorAction SilentlyContinue
}

# ── Identify the device ─────────────────────────────────────────────────────

if (-not $MtpState) { Step "Kindle on $K" }
$log = Join-Path $KO 'crash.log'
if (-not (Test-Path $log)) { Fail "No $log yet. Start KOReader on this Kindle once, close it, then run this again." }
$logText = Get-Content $log -Raw

function Last-Match($pattern) {
    $m = [regex]::Matches($logText, $pattern)
    if ($m.Count -eq 0) { return $null }
    return $m[$m.Count - 1]
}
$mModel = Last-Match 'initializing for device (\S+)'
$mRes   = Last-Match 'framebuffer resolution: \{\s*h = (\d+),\s*w = (\d+)'
$mDpi   = Last-Match 'Screen density set to (\d+) dpi'
$Model  = if ($mModel) { $mModel.Groups[1].Value } else { 'Kindle' }
# KOReader logs the density only in some cases (not on a Paperwhite 6), so
# otherwise take the model's display_dpi from KOReader's Kindle device list.
$ModelDpi = @{
    'KindlePaperWhite' = 212; 'KindlePaperWhite2' = 212
    'KindleVoyage' = 300; 'KindlePaperWhite3' = 300; 'KindleOasis' = 300; 'KindleOasis2' = 300
    'KindleOasis3' = 300; 'KindlePaperWhite4' = 300; 'KindlePaperWhite5' = 300
    'KindlePaperWhite5SE' = 300; 'KindlePaperWhite6' = 300; 'KindleBasic4' = 300; 'KindleBasic5' = 300
    'KindleScribe' = 300; 'KindleScribe3' = 300; 'KindleColorSoft' = 300; 'KindleScribeColorSoft' = 300
}
$Dpi = if ($mDpi) { [int]$mDpi.Groups[1].Value } elseif ($ModelDpi.ContainsKey($Model)) { $ModelDpi[$Model] } else { 0 }
if (-not $mRes -or -not $Dpi) { Fail "Couldn't read the screen size from $log. Start KOReader once, close it, then run this again." }

$Height = [int]$mRes.Groups[1].Value
$Width  = [int]$mRes.Groups[2].Value
# Portrait sizes
if ($Width -gt $Height) { $Width, $Height = $Height, $Width }

# Hard-float KOReader (kindlehf, firmware 5.16.3+) links against ld-linux-armhf.
$bytes = [System.IO.File]::ReadAllBytes("$KO\luajit")
$head  = [System.Text.Encoding]::ASCII.GetString($bytes, 0, [Math]::Min(8192, $bytes.Length))
$HardFloat = $head.Contains('ld-linux-armhf')

$KOVersion = if (Test-Path "$KO\git-rev") { (Get-Content "$KO\git-rev" -Raw).Trim() } else { 'unknown' }

Info "Model:    $Model"
Info "Screen:   ${Width}x${Height} @ $Dpi dpi"
Info "KOReader: $KOVersion ($(if ($HardFloat) { 'kindlehf' } else { 'kindle, soft-float' }))"
# Models KOReader drives a warm light on (hasNaturalLight in its Kindle device
# list); Simple UI's quick settings then show a Warmth row under Frontlight.
$WarmLightModels = @('KindleOasis3', 'KindlePaperWhite5', 'KindlePaperWhite5SE', 'KindlePaperWhite6',
                     'KindleScribe', 'KindleScribe3', 'KindleColorSoft', 'KindleScribeColorSoft')
Info "Warm light: $(if ($WarmLightModels -contains $Model) { 'yes' } else { 'no' })"
if ($KOVersion -ne $TestedKOReader) {
    Warn "This setup was tested on KOReader $TestedKOReader. Update KOReader if plugins misbehave."
}

# Home screen scale: the design screen at 1.0, smaller screens shrink to fit.
if ($Scale -le 0) {
    $ratio = [Math]::Min(($Height / $Dpi) / $DesignHeightIn, ($Width / $Dpi) / $DesignWidthIn)
    $Scale = [Math]::Round([Math]::Min(1.0, [Math]::Max(0.5, $ratio)) * 20) / 20
}
if ($Scale -lt 0.5 -or $Scale -gt 1.0) { Fail "-Scale must be between 0.5 and 1.0." }
Info ("Home screen scale: {0:0.00}" -f $Scale)

if ($DryRun) { Write-Host "`n   DRY RUN: nothing will be written." -ForegroundColor Magenta }

# ── Back up settings ────────────────────────────────────────────────────────

$stamp  = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$Backup = Join-Path $Root "Backups\${Model}_$stamp"
if (-not $DryRun) {
    Step "Backing up settings to $Backup"
    New-Item -ItemType Directory -Force $Backup | Out-Null
    if (Test-Path "$KO\settings.reader.lua") { Copy-Item "$KO\settings.reader.lua" $Backup }
    if (Test-Path "$KO\settings") {
        # bookinfo_cache is only a cover cache and can be large.
        robocopy "$KO\settings" "$Backup\settings" /E /XF 'bookinfo_cache.sqlite3*' /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) { Fail "Backup failed (robocopy code $LASTEXITCODE)." }
    }
    Get-ChildItem "$KO\plugins" -Directory | Select-Object -ExpandProperty Name | Set-Content "$Backup\plugins_before.txt"
}

# ── Copy files ──────────────────────────────────────────────────────────────

function Copy-Dir($from, $to) {
    if (-not (Test-Path $from)) { Warn "Missing: $from"; return }
    $flags = @('/E', '/XD', '.git', '.github', '/XF', '.gitignore', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/R:1', '/W:1')
    if ($DryRun) { $flags += '/L' }
    robocopy $from $to @flags | Out-Null
    if ($LASTEXITCODE -ge 8) { Fail "Copy failed: $from -> $to (robocopy code $LASTEXITCODE)" }
}

function Copy-Files($fromDir, $pattern, $toDir, [scriptblock]$rename) {
    $files = @(Get-ChildItem -Path $fromDir -Filter $pattern -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { Warn "Nothing matches $fromDir\$pattern"; return }
    if (-not $DryRun) { New-Item -ItemType Directory -Force $toDir | Out-Null }
    foreach ($f in $files) {
        $name = if ($rename) { & $rename $f.Name } else { $f.Name }
        if (-not $DryRun) { Copy-Item $f.FullName (Join-Path $toDir $name) -Force }
    }
    return $files.Count
}

Step 'Plugins'
# Every plugin in kindle\plugins, under the same folder name.
foreach ($plugin in @(Get-ChildItem "$Kindle\plugins" -Directory -Filter '*.koplugin' | Sort-Object Name)) {
    Copy-Dir $plugin.FullName "$KO\plugins\$($plugin.Name)"
    Info ($plugin.Name -replace '\.koplugin$', '')
}
# Replaced by manga.koplugin (manga is downloaded by the home server now).
$retired = @(
    "$KO\plugins\rakuyomi.koplugin",
    "$KO\rakuyomi",
    "$KO\settings\suwayomi_thumbnails",
    "$KO\plugins\suwayomi.koplugin",
    "$KO\patches\2-ignore-rakuyomi-history.lua",
    "$KO\settings\suwayomi.lua"
)
foreach ($old in $retired) {
    if (Test-Path $old) {
        if (-not $DryRun) { Remove-Item $old -Recurse -Force }
        Info "removed $(Split-Path $old -Leaf)"
    }
}

Step 'Patches'
$n = Copy-Files "$Kindle\patches" '*.lua' "$KO\patches"
Info "$n patches"

Step 'Fonts'
# Each folder in kindle\fonts becomes koreader\fonts\<folder>.
$families = @(Get-ChildItem "$Kindle\fonts" -Directory |
    Where-Object { $UseFsMe -or $_.Name -ne 'fs_me' } | Sort-Object Name)
foreach ($family in $families) {
    $fonts = @(Get-ChildItem $family.FullName -File | Where-Object { $_.Extension -match '^\.(ttf|otf)$' })
    if ($fonts.Count -eq 0) { Warn "No fonts in $($family.FullName)"; continue }
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force "$KO\fonts\$($family.Name)" | Out-Null
        foreach ($f in $fonts) { Copy-Item $f.FullName "$KO\fonts\$($family.Name)\$($f.Name)" -Force }
    }
}
# KOReader caches its font list; drop it so the new fonts are picked up.
if (-not $DryRun -and (Test-Path "$KO\cache\fontlist")) { Remove-Item "$KO\cache\fontlist" -Recurse -Force }
Info (($families | ForEach-Object Name) -join ', ')

Step 'Icons'
$I = "$Kindle\icons"
$null = Copy-Files "$I\stroke10" '*.svg' "$KO\settings\simpleui\sui_icons" { param($n) "hg-$n" }
$null = Copy-Files "$I\stroke15" '*.svg' "$KO\icons\hugeicons15"
$null = Copy-Files "$I\white15"  '*.svg' "$KO\icons\hugeicons15w"
# KOReader's own toolbar/menu icons replaced by Hugeicons.
$systemIcons = [ordered]@{
    'appbar.filebrowser' = 'bookshelf-02';    'appbar.menu'   = 'menu-07'
    'appbar.navigation'  = 'book-bookmark-02'; 'appbar.search' = 'search-02'
    'appbar.settings'    = 'settings-02';     'appbar.tools'  = 'tools'
    'appbar.typeset'     = 'edge-style';      'back.top.rtl'  = 'arrow-up-01'
    'back.top'           = 'arrow-up-from-dot'; 'book.opened' = 'book-open-02'
    'bookmark'           = 'bookmark-02';     'cancel'        = 'cancel-01'
    'close'              = 'cancel-01';       'exit'          = 'cancel-01'
    'chevron.first'      = 'arrow-left-double'; 'chevron.last' = 'arrow-right-double'
    'chevron.left'       = 'arrow-left-01';   'chevron.right' = 'arrow-right-01'
    'chevron.up'         = 'arrow-up-01';     'home'          = 'home-12'
}
foreach ($target in $systemIcons.Keys) {
    $src = "$I\stroke10\$($systemIcons[$target]).svg"
    if (-not (Test-Path $src)) { Warn "Missing icon $src"; continue }
    if (-not $DryRun) { Copy-Item $src "$KO\icons\$target.svg" -Force }
}
Info 'Simple UI, toolbar, power menu and system icons'

Step 'Folders'
foreach ($d in @("$K\.books", "$K\.screensavers")) {
    if (-not $DryRun) { New-Item -ItemType Directory -Force $d | Out-Null }
    Info $d
}

# Sleep screen images, resized to this screen: KOReader stretches them to the
# screen anyway, and decoding a huge image at sleep is slow and can run the
# Kindle out of memory. Images already on the Kindle are skipped unless the
# source is newer.
Step 'Screensavers'
$ssFiles = @(Get-ChildItem "$Kindle\screensavers" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -match '^\.(png|jpe?g)$' })
if ($ssFiles.Count -eq 0) {
    Info 'None in kindle\screensavers'
} else {
    Add-Type -AssemblyName System.Drawing
    $copied = 0; $skipped = 0
    foreach ($f in $ssFiles) {
        $dst = Join-Path "$K\.screensavers" ([IO.Path]::ChangeExtension($f.Name, '.png'))
        if ((Test-Path $dst) -and (Get-Item $dst).LastWriteTime -ge $f.LastWriteTime) { $skipped++; continue }
        $copied++
        if ($DryRun) { continue }
        $img = [System.Drawing.Image]::FromFile($f.FullName)
        try {
            # Landscape images stay landscape (KOReader can rotate them).
            $w, $h = if ($img.Width -gt $img.Height) { $Height, $Width } else { $Width, $Height }
            $bmp = New-Object System.Drawing.Bitmap $w, $h
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $g.InterpolationMode  = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.PixelOffsetMode    = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
                $g.DrawImage($img, 0, 0, $w, $h)
                $bmp.Save($dst, [System.Drawing.Imaging.ImageFormat]::Png)
            } finally { $g.Dispose(); $bmp.Dispose() }
        } finally { $img.Dispose() }
    }
    Info "$copied copied at ${Width}x${Height}, $skipped already there"
}

# KOReader autostart: the jailbreak runs /mnt/us/emergency.sh on every boot.
Step 'Autostart'
$autostartSrc = "$Kindle\autostart\emergency.sh"
$autostartDst = "$K\emergency.sh"
if ($NoAutostart) {
    Info 'Skipped (-NoAutostart)'
} elseif ((Test-Path $autostartDst) -and -not (Select-String -Path $autostartDst -Pattern 'KOReader autostart' -SimpleMatch -Quiet)) {
    Warn "Autostart skipped: $autostartDst is someone else's emergency script. Leaving it alone."
} else {
    if (-not $DryRun) { Copy-Item $autostartSrc $autostartDst -Force }
    Info 'KOReader starts after a reboot (delete emergency.sh on the Kindle to turn off)'
}

# ── Settings ────────────────────────────────────────────────────────────────

$SUI    = "$KO\settings\simpleui\sui_settings.lua"
$Marker = "$KO\settings\kindle_ui_installed.txt"

if (-not (Test-Path $SUI)) {
    Send-ToKindle
    Step 'Next step'
    Write-Host @"
   Files are in place. Simple UI hasn't run on this Kindle yet, so its
   settings can't be applied safely yet.

     1. Eject the Kindle and start KOReader.
     2. Wait for the Simple UI home screen (finish or skip its welcome screens).
     3. Close KOReader (Exit), connect the Kindle again and run:
          .\install.ps1
"@ -ForegroundColor Green
    exit 0
}

function Apply-Recipe($file, $recipe, [switch]$Merge) {
    $luaArgs = @($Apply, $file, $recipe)
    if ($Merge)  { $luaArgs += '--merge' }
    if ($DryRun) { $luaArgs += '--dry-run' }
    $out = & $Lua @luaArgs 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "Applying $recipe failed:`n$out" }
    $summary = ($out | Select-Object -Last 1) -replace '^.*: ', ''
    Info ("{0,-28} {1}" -f (Split-Path $recipe -Leaf), $summary)
}

# ── Logins ──────────────────────────────────────────────────────────────────
# Passed to the recipes as KUI_* environment variables of this process only,
# so they end up in the Kindle's settings and nowhere on this PC.
$LoginVars = @()
function Read-Login($name, $what) {
    $user = Read-Host "   $what username"
    if (-not $user) { Info "(keeping the Kindle's $what login)"; return $null }
    $secure = Read-Host "   $what password" -AsSecureString
    $pass = [System.Net.NetworkCredential]::new('', $secure).Password
    if (-not $pass) { Info "(no password: keeping the Kindle's $what login)"; return $null }
    Set-Item "env:KUI_${name}_USER" $user
    $script:LoginVars += "KUI_${name}_USER"
    return $pass
}
function Set-LoginVar($name, $value) {
    Set-Item "env:$name" $value
    $script:LoginVars += $name
}
$Interactive = -not ($SkipLogins -or $DryRun -or [Console]::IsInputRedirected)

# ── Server addresses ────────────────────────────────────────────────────────
# Shelfmark, Suwayomi and Grimmory are asked for here so they never live in
# the repo. They're remembered (addresses only, no logins) in servers.local
# next to this script, which git ignores, so later runs just confirm them.
$ServersFile = Join-Path $Root 'servers.local'
$Servers = [ordered]@{ SHELFMARK = ''; SUWAYOMI = ''; GRIMMORY = '' }
$ServerNames = @{ SHELFMARK = 'Shelfmark'; SUWAYOMI = 'Suwayomi'; GRIMMORY = 'Grimmory' }
if (Test-Path $ServersFile) {
    foreach ($line in Get-Content $ServersFile) {
        if ($line -match '^\s*(SHELFMARK|SUWAYOMI|GRIMMORY)_URL\s*=\s*(\S*)\s*$') { $Servers[$Matches[1]] = $Matches[2] }
    }
}
if ($Interactive) {
    Step 'Server addresses (Enter keeps the one in brackets)'
    foreach ($k in @($Servers.Keys)) {
        $answer = (Read-Host "   $($ServerNames[$k]) address, e.g. https://$($k.ToLower()).example.com [$($Servers[$k])]").Trim()
        if ($answer) {
            if ($answer -notmatch '^https?://') { $answer = "https://$answer" }
            $Servers[$k] = $answer.TrimEnd('/')
        }
    }
    ($Servers.Keys | ForEach-Object { "${_}_URL=$($Servers[$_])" }) | Set-Content $ServersFile -Encoding ASCII
}
foreach ($k in $Servers.Keys) {
    if ($Servers[$k]) { Set-LoginVar "KUI_${k}_URL" $Servers[$k] }
    else { Info "No $($ServerNames[$k]) address: keeping the Kindle's" }
}

if (-not $Interactive) {
    Step 'Logins: skipped, keeping the ones on the Kindle'
} else {
    Step 'Logins (Enter on a username keeps what the Kindle has)'
    $p = Read-Login 'SHELFMARK' 'Shelfmark'
    if ($p) { Set-LoginVar 'KUI_SHELFMARK_PASS' $p }
    $p = Read-Login 'SUWAYOMI' 'Suwayomi'
    if ($p) { Set-LoginVar 'KUI_SUWAYOMI_PASS' $p }
    $p = Read-Login 'OPDS' 'Grimmory OPDS'
    if ($p) { Set-LoginVar 'KUI_OPDS_PASS' $p }
    $p = Read-Login 'SYNC' 'Grimmory progress sync'
    if ($p) {
        # KOReader stores the MD5 of the sync password, not the password.
        $md5 = [System.Security.Cryptography.MD5]::Create()
        $key = -join ($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($p)) | ForEach-Object { $_.ToString('x2') })
        Set-LoginVar 'KUI_SYNC_KEY' $key
    }
    $p = $null
}

# First settings pass starts Simple UI from a clean slate (keeping only its
# bookkeeping flags); later runs merge, keeping what the plugins added.
$firstPass = -not (Test-Path $Marker)
Step $(if ($firstPass) { 'Settings (first time)' } else { 'Settings (update)' })

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "kindle_ui_$stamp"
New-Item -ItemType Directory -Force $tmp | Out-Null

# Screen profile: the 1072x1448 profile with this Kindle's scale.
$profile = Join-Path $tmp 'profile.lua'
$scaleText = $Scale.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)
# .NET I/O, not Get/Set-Content: Windows PowerShell 5.1 reads BOM-less files
# as ANSI and writes UTF8 with a BOM, which Lua can't parse.
$utf8 = New-Object System.Text.UTF8Encoding $false
$src = [System.IO.File]::ReadAllText("$Root\recipes\profile_1072x1448.lua", $utf8)
[System.IO.File]::WriteAllText($profile, ($src -replace 'local S = [0-9.]+', "local S = $scaleText"), $utf8)

$R = "$Root\recipes"
$env:KUI_UI_FONT = if ($UseFsMe) { 'fsme' } else { 'inclusivesans' }
Apply-Recipe "$KO\settings.reader.lua" "$R\koreader.lua" -Merge
Apply-Recipe "$KO\settings.reader.lua" "$R\reader_plugins.lua" -Merge
Apply-Recipe $SUI "$R\simpleui.lua" -Merge:(-not $firstPass)
Apply-Recipe $SUI $profile -Merge

Apply-Recipe "$KO\settings\opds.lua" "$R\opds.lua" -Merge
Apply-Recipe "$KO\settings\kosync.lua" "$R\kosync.lua" -Merge

New-Item -ItemType Directory -Force "$KO\settings\bookshelf" | Out-Null
Apply-Recipe "$KO\settings\bookshelf\settings.lua" "$R\bookshelf.lua" -Merge
Apply-Recipe "$KO\settings\bookends.lua" "$R\bookends.lua" -Merge

Remove-Item env:KUI_UI_FONT -ErrorAction SilentlyContinue
foreach ($v in $LoginVars) { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
Remove-Item $tmp -Recurse -Force

if (-not $DryRun) {
    "kindle_ui installed $stamp on $Model (${Width}x${Height} @ $Dpi dpi, scale $scaleText)" | Set-Content $Marker
}

Send-ToKindle

# ── Done ────────────────────────────────────────────────────────────────────

Step 'Done'
if ($script:Warnings.Count -gt 0) {
    Write-Host "   Warnings:" -ForegroundColor Yellow
    $script:Warnings | ForEach-Object { Write-Host "    - $_" -ForegroundColor Yellow }
}
if ($DryRun) {
    Write-Host "   Dry run finished; nothing was written." -ForegroundColor Magenta
} else {
    Write-Host @"
   Eject the Kindle and start KOReader.
   Nav bar: Shelfmark asks for books, Suwayomi for manga; both land in
   Grimmory. Catalog (Grimmory) downloads them to read.
   Settings backup: $Backup
"@ -ForegroundColor Green
}
