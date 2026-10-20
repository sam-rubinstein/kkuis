# Home screen scale for install.ps1 when -Scale isn't given (install.sh works
# it out the same way). The screen's size in inches is compared to the
# original design screen (1264x1680 @ 300 dpi): smaller screens shrink to fit,
# but the scale is never above 0.85, which suits both a 6" 1072x1448 and a
# 7" 1272x1696 Kindle. Rounded to 0.05, never below 0.5.

function Get-HomeScale([int]$Width, [int]$Height, [int]$Dpi) {
    $max = 0.85
    $ratio = [Math]::Min(($Height / $Dpi) / (1680 / 300), ($Width / $Dpi) / (1264 / 300))
    return [Math]::Round([Math]::Min($max, [Math]::Max(0.5, $ratio)) * 20) / 20
}
