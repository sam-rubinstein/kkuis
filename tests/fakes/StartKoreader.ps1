# What starting KOReader does with an installer update, for the Pester tests:
# the same steps as kindle/patches/1-kui-unpack.lua (delete what the list
# names, unpack the rest, remove the archive) on a zip archive, which the
# tar-based tests/fakes/koreader_env.lua can't read.

function Start-FakeKoreader([string]$Top) {
    $archive = Join-Path $Top 'koreader/kindle_ui_update.archive'
    if (-not (Test-Path -LiteralPath $archive)) { return }
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($archive)
    try {
        foreach ($entry in $zip.Entries) {
            $dest = Join-Path $Top $entry.FullName
            if ($entry.FullName -eq 'kindle_ui_delete.txt') {
                $reader = New-Object System.IO.StreamReader($entry.Open())
                try { $lines = $reader.ReadToEnd() -split "`n" } finally { $reader.Dispose() }
                foreach ($line in $lines) {
                    if ($line) { Remove-Item -LiteralPath (Join-Path $Top $line) -Recurse -Force -ErrorAction SilentlyContinue }
                }
            } elseif ($entry.FullName.EndsWith('/')) {
                New-Item -ItemType Directory -Force -Path $dest | Out-Null
            } else {
                New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
            }
        }
    } finally { $zip.Dispose() }
    Remove-Item -LiteralPath $archive -Force
}
