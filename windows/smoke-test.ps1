# Starts Lagoon with sample projects, points at the island, and checks that it opens and closes.
# Saves screenshots to windows/screenshots.
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$out = Join-Path $PSScriptRoot "screenshots"
New-Item -ItemType Directory -Force $out | Out-Null
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$middle = [int]($screen.Width / 2)

function Point-At($x, $y) {
    [System.Windows.Forms.Cursor]::Position = New-Object System.Drawing.Point $x, $y
    Start-Sleep -Milliseconds 1500
}

# Saves the top of the screen and returns how many of the sampled pixels are island black
function Save-Shot($name) {
    $image = New-Object System.Drawing.Bitmap 600, 360
    $g = [System.Drawing.Graphics]::FromImage($image)
    $g.CopyFromScreen($middle - 300, 0, 0, 0, $image.Size)
    $image.Save((Join-Path $out "$name.png"))
    $dark = 0
    for ($x = 80; $x -lt 520; $x += 8) {
        for ($y = 4; $y -lt 200; $y += 8) {
            $p = $image.GetPixel($x, $y)
            if ($p.R -lt 45 -and $p.G -lt 45 -and $p.B -lt 45) { $dark++ }
        }
    }
    $g.Dispose(); $image.Dispose()
    return $dark
}

# A light backdrop, so the black island stands out from whatever is on the desktop
$backdrop = New-Object System.Windows.Forms.Form -Property @{
    FormBorderStyle = "None"; StartPosition = "Manual"; ShowInTaskbar = $false
    BackColor = [System.Drawing.Color]::SteelBlue
    Bounds = New-Object System.Drawing.Rectangle ($middle - 320), 0, 640, 400
}
$backdrop.Show()
[System.Windows.Forms.Application]::DoEvents()

Point-At 10 ($screen.Height - 10)
$app = Start-Process (Join-Path $PSScriptRoot "dist\Lagoon.exe") "--demo" -PassThru
try {
    Start-Sleep 6
    $closed = Save-Shot "closed"
    Point-At $middle 10
    $open = Save-Shot "open"
    Point-At $middle 150
    $row = Save-Shot "row"
    Point-At 10 ($screen.Height - 10)
    $after = Save-Shot "closed-again"

    $result = "dark samples: closed $closed, open $open, second row $row, closed again $after"
    if ($app.HasExited) { throw "Lagoon quit with code $($app.ExitCode)" }
    if ($closed -lt 10) { throw "The closed island is not visible ($result)" }
    if ($open -lt $closed * 5) { throw "The island did not open ($result)" }
    if ($after -gt $closed * 2) { throw "The island did not close ($result)" }
    Write-Output "::notice::Smoke test passed, $result"
}
catch {
    Write-Output "::error::$_"
    $crash = Get-WinEvent -FilterHashtable @{ LogName = "Application"; ProviderName = ".NET Runtime" } -MaxEvents 1 -ErrorAction SilentlyContinue
    if ($crash) { Write-Output "::error::$($crash.Message -replace '\r?\n', ' | ')" }
    exit 1
}
finally {
    if (-not $app.HasExited) { $app.Kill() }
    $backdrop.Close()
}
