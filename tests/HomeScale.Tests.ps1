# tools/HomeScale.ps1: the home screen scale install.ps1 uses when -Scale
# isn't given, worked out from the Kindle's screen.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\tools\HomeScale.ps1')
}

Describe 'Get-HomeScale' {
    It 'gives 0.85 on a 6" 1072x1448 screen' {
        Get-HomeScale -Width 1072 -Height 1448 -Dpi 300 | Should -Be 0.85
    }
    It 'gives 0.85 on a 7" 1272x1696 screen' {
        Get-HomeScale -Width 1272 -Height 1696 -Dpi 300 | Should -Be 0.85
    }
    It 'gives 0.85 on a large 1860x2480 screen' {
        Get-HomeScale -Width 1860 -Height 2480 -Dpi 300 | Should -Be 0.85
    }
    It 'shrinks a smaller screen, rounded to 0.05' {
        Get-HomeScale -Width 900 -Height 1200 -Dpi 300 | Should -Be 0.7
    }
    It 'never goes below 0.5' {
        Get-HomeScale -Width 300 -Height 400 -Dpi 300 | Should -Be 0.5
    }
}
