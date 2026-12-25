# Builds folio.ico (16, 24, 32, 48, 64, 128, 256) and folio.res from the SVG mark family.
param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot)
)
$ErrorActionPreference = 'Stop'
$iconsDir = Join-Path $Root 'assets\icons'
$glyphSvg = Join-Path $iconsDir 'folio-glyph.svg'
$markSvg  = Join-Path $iconsDir 'folio-mark.svg'
$outIco   = Join-Path $iconsDir 'folio.ico'
$outRc    = Join-Path $iconsDir 'folio.rc'
$outRes   = Join-Path $iconsDir 'folio.res'

$tmp = Join-Path $env:LOCALAPPDATA 'AgentWorkspace\temp\scratch\folio-ico'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

$sizes = @(16, 24, 32, 48, 64, 128, 256)
$pngs = @()
foreach ($sz in $sizes) {
  $src = if ($sz -le 24) { $glyphSvg } else { $markSvg }
  $png = Join-Path $tmp "folio-$sz.png"
  & inkscape $src "--export-filename=$png" "--export-width=$sz" "--export-height=$sz" | Out-Null
  $pngs += $png
}
& magick @pngs $outIco

$rcExe = Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\bin\*\x64\rc.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if ($rcExe) {
  & $rcExe /nologo /fo $outRes $outRc
} else {
  Write-Warning "Windows SDK rc.exe not found; skipped .res compilation."
}
Write-Host "Built $outIco and $outRes"
