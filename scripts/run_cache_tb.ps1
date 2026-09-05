[CmdletBinding()]
param(
  [string]$Top = 'ex01_read_hit_tb',
  [string]$Testbench = 'tb\exercises\ex01_read_hit\ex01_read_hit_tb.sv',
  [switch]$LintOnly,
  [switch]$OpenWave
)

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$srcRoot = Join-Path $repoRoot 'src'
$tbRoot = Join-Path $repoRoot 'tb'
$commonDir = Join-Path $tbRoot 'common'
$configDir = Join-Path $srcRoot 'config'
$tbPath = (Resolve-Path (Join-Path $repoRoot $Testbench)).Path
$exerciseDir = Split-Path -Parent $tbPath
$buildDir = Join-Path $repoRoot (Join-Path 'build\verilator' $Top)
$verilatorBin = 'C:\msys64\ucrt64\bin\verilator_bin.exe'
$verilatorRoot = 'C:\msys64\ucrt64\share\verilator'

if (-not (Test-Path -LiteralPath $verilatorBin)) {
  throw "Verilator binary not found: $verilatorBin"
}
if (-not (Test-Path -LiteralPath $tbPath)) {
  throw "Testbench not found: $tbPath"
}

New-Item -ItemType Directory -Force -Path $buildDir | Out-Null

$env:VERILATOR_ROOT = $verilatorRoot
$env:Path = "C:\msys64\ucrt64\bin;C:\msys64\usr\bin;$env:Path"

$rtlFiles = @(
  (Join-Path $srcRoot 'cvw.sv'),
  (Join-Path $srcRoot 'generic\priorityonehot.sv'),
  (Join-Path $srcRoot 'generic\or_rows.sv'),
  (Join-Path $srcRoot 'generic\mux.sv'),
  (Join-Path $srcRoot 'generic\mem\ram1p1rwe.sv'),
  (Join-Path $srcRoot 'generic\mem\ram1p1rwbe.sv'),
  (Join-Path $srcRoot 'generic\flop\flopenrc.sv'),
  (Join-Path $srcRoot 'generic\flop\flop.sv'),
  (Join-Path $srcRoot 'generic\flop\flopenr.sv'),
  (Join-Path $srcRoot 'generic\flop\flopenl.sv'),
  (Join-Path $srcRoot 'generic\flop\flopen.sv'),
  (Join-Path $srcRoot 'generic\decoder.sv'),
  (Join-Path $srcRoot 'generic\binencoder.sv'),
  (Join-Path $srcRoot 'cache\subcachelineread.sv'),
  (Join-Path $srcRoot 'cache\cacheway.sv'),
  (Join-Path $srcRoot 'cache\cacheLRU.sv'),
  (Join-Path $srcRoot 'cache\cachefsm.sv'),
  (Join-Path $srcRoot 'cache\cache.sv'),
  (Join-Path $tbRoot 'common\cache_tb_pkg.sv')
)

$verilatorArgs = @()
if ($LintOnly) {
  $verilatorArgs += '--lint-only'
} else {
  $verilatorArgs += '--binary'
}
$verilatorArgs += @(
  '--timing',
  '--trace',
  '--Wno-TIMESCALEMOD',
  '--Wno-fatal',
  '--Mdir', $buildDir,
  '-CFLAGS', '-std=gnu++17',
  "-I$configDir",
  "-I$tbRoot",
  "-I$commonDir",
  '--top-module', $Top
)
$verilatorArgs += $rtlFiles
$exerciseFiles = @(
  Get-ChildItem -LiteralPath $exerciseDir -File -Filter '*.sv' -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $tbPath } |
    Select-Object -ExpandProperty FullName
)
$verilatorArgs += $exerciseFiles
$verilatorArgs += $tbPath

Push-Location $repoRoot
try {
  & $verilatorBin @verilatorArgs
  if ($LASTEXITCODE -ne 0) {
    throw "Verilator failed with exit code $LASTEXITCODE"
  }

  if (-not $LintOnly) {
    $exePath = Join-Path $buildDir "V$Top.exe"
    if (-not (Test-Path -LiteralPath $exePath)) {
      throw "Verilator did not produce executable: $exePath"
    }
    Push-Location $buildDir
    try {
      & $exePath
      $runExitCode = $LASTEXITCODE
    } finally {
      Pop-Location
    }
    if ($runExitCode -ne 0) {
      throw "Simulation failed with exit code $runExitCode"
    }
    $wavePath = Join-Path $buildDir "$Top.vcd"
    if (-not (Test-Path -LiteralPath $wavePath)) {
      $wavePath = Join-Path $buildDir 'cacheway.vcd'
    }
    if (-not (Test-Path -LiteralPath $wavePath)) {
      $wavePath = Join-Path $buildDir 'cache.vcd'
    }
    Write-Host "PASS: $Top"
    if (Test-Path -LiteralPath $wavePath) {
      Write-Host "Waveform: $wavePath"
      if ($OpenWave) {
        Start-Process -FilePath 'gtkwave.exe' -ArgumentList @($wavePath)
      }
    }
  } else {
    Write-Host "LINT PASS: $Top"
  }
} finally {
  Pop-Location
}
