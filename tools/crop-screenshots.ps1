<#
Cuts Migaloo's windows out of the game screenshots taken by Settings > Debug > Take screenshots.

In game: Settings > Debug > Take screenshots, wait for "took N screenshots", then /reload
(that writes the window positions to SavedVariables). Then run:

  powershell -ExecutionPolicy Bypass -File tools\crop-screenshots.ps1

Writes docs\screenshots\<name>.png (ledger, characters, legend, settings, flipper, flip-finder), then moves
the raw game screenshots it used to Screenshots\Migaloo\migaloo-<name>-<time>.<ext>, so they don't mix
with your own. Running it again finds them there too.
Options: -Out <folder>, -Pad <pixels of background kept around each window> (default 10).
#>
param(
  [string]$Out = "",
  [int]$Pad = 10
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName PresentationCore, WindowsBase

$addon = Split-Path $PSScriptRoot -Parent
$game = (Resolve-Path (Join-Path $addon "..\..\..")).Path          # the _forever_ folder
if (-not $Out) { $Out = Join-Path $addon "docs\screenshots" }
New-Item -ItemType Directory -Force $Out | Out-Null

# Newest Migaloo.lua among the accounts
$sv = Get-ChildItem (Join-Path $game "WTF\Account\*\SavedVariables\Migaloo.lua") -ErrorAction SilentlyContinue |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $sv) { throw "No Migaloo.lua in WTF\Account\*\SavedVariables. Did you /reload after taking the screenshots?" }
$text = Get-Content $sv.FullName -Raw

# The ["screenshots"] = { {...}, {...} } block
$start = $text.IndexOf('["screenshots"] = {')
if ($start -lt 0) { throw "No screenshots recorded in $($sv.FullName). Take them in game, then /reload." }
$i = $text.IndexOf('{', $start); $depth = 0; $end = $i
for (; $end -lt $text.Length; $end++) {
  if ($text[$end] -eq '{') { $depth++ } elseif ($text[$end] -eq '}') { $depth--; if ($depth -eq 0) { break } }
}
$block = $text.Substring($i + 1, $end - $i - 1)
$shots = foreach ($m in [regex]::Matches($block, '\{([^{}]*)\}')) {
  $o = @{}
  foreach ($kv in [regex]::Matches($m.Groups[1].Value, '\["(\w+)"\]\s*=\s*("([^"]*)"|[-0-9.e]+)')) {
    $o[$kv.Groups[1].Value] = if ($kv.Groups[3].Success) { $kv.Groups[3].Value } else { [double]::Parse($kv.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture) }
  }
  [pscustomobject]$o
}
if (-not $shots) { throw "The screenshots list is empty." }

$shotDir = Join-Path $game "Screenshots"
$keepDir = Join-Path $shotDir "Migaloo"
New-Item -ItemType Directory -Force $keepDir | Out-Null
$files = Get-ChildItem $shotDir, $keepDir -File | Where-Object { $_.Extension -match '^\.(png|jpe?g|tga)$' }
$used = @{}
foreach ($s in $shots) {
  $when = [DateTimeOffset]::FromUnixTimeSeconds([long]$s.t).LocalDateTime
  $file = $files | Where-Object { -not $used[$_.FullName] } |
    Sort-Object { [math]::Abs(($_.LastWriteTime - $when).TotalSeconds) } | Select-Object -First 1
  if (-not $file -or [math]::Abs(($file.LastWriteTime - $when).TotalSeconds) -gt 20) {
    Write-Warning "$($s.name): no screenshot file from around $when"; continue
  }
  $used[$file.FullName] = $true

  $stream = [IO.File]::OpenRead($file.FullName)
  try {
    $frame = [Windows.Media.Imaging.BitmapDecoder]::Create($stream, "PreservePixelFormat", "OnLoad").Frames[0]
  } finally { $stream.Close() }
  $W, $H = $frame.PixelWidth, $frame.PixelHeight
  $x0 = [math]::Max(0, [math]::Floor($s.l * $W) - $Pad)
  $y0 = [math]::Max(0, [math]::Floor($s.t0 * $H) - $Pad)
  $x1 = [math]::Min($W, [math]::Ceiling($s.r * $W) + $Pad)
  $y1 = [math]::Min($H, [math]::Ceiling($s.b * $H) + $Pad)
  $rect = New-Object Windows.Int32Rect([int]$x0, [int]$y0, [int]($x1 - $x0), [int]($y1 - $y0))
  $crop = New-Object Windows.Media.Imaging.CroppedBitmap($frame, $rect)

  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($crop))
  $target = Join-Path $Out ($s.name + ".png")
  $fs = [IO.File]::Create($target)
  try { $enc.Save($fs) } finally { $fs.Close() }
  "{0,-12} {1} -> {2} ({3}x{4})" -f $s.name, $file.Name, $target, $rect.Width, $rect.Height

  # File the raw shot away under Screenshots\Migaloo with a readable name
  if ($file.DirectoryName -ne $keepDir) {
    $raw = "migaloo-{0}-{1}{2}" -f $s.name, $file.LastWriteTime.ToString("yyyyMMdd-HHmmss"), $file.Extension
    Move-Item $file.FullName (Join-Path $keepDir $raw) -Force
  }
}
