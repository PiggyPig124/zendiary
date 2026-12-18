$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath 'D:\zendiary\build\windows\x64\runner\Release').Path
$destination = (Resolve-Path -LiteralPath 'D:\zendiary\installed\ZenDiary').Path
$backupRoot = (Resolve-Path -LiteralPath 'D:\zendiary\backups').Path
if (-not $source.StartsWith('D:\zendiary\build\windows\x64\runner\Release', [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected build path' }
if (-not $destination.StartsWith('D:\zendiary\installed\ZenDiary', [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected install path' }
$backup = Join-Path $backupRoot ('before-today-reminder-ui-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $backup | Out-Null

$processes = Get-Process -Name zendiary -ErrorAction SilentlyContinue
try {
  foreach ($process in $processes) { Stop-Process -Id $process.Id }
  if ($processes) { Wait-Process -Id $processes.Id -Timeout 15 -ErrorAction SilentlyContinue }

  foreach ($item in Get-ChildItem -LiteralPath $destination -Force) {
    Copy-Item -LiteralPath $item.FullName -Destination $backup -Recurse -Force
  }
  foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
    Copy-Item -LiteralPath $item.FullName -Destination $destination -Recurse -Force
  }
  $sourceHash = (Get-FileHash -LiteralPath (Join-Path $source 'data\app.so') -Algorithm SHA256).Hash
  $destinationHash = (Get-FileHash -LiteralPath (Join-Path $destination 'data\app.so') -Algorithm SHA256).Hash
  if ($sourceHash -ne $destinationHash) { throw 'App hash mismatch' }
  Write-Output "App hash verified: $destinationHash"
} finally {
  if (-not (Get-Process -Name zendiary -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath (Join-Path $destination 'zendiary.exe') -WorkingDirectory $destination -WindowStyle Hidden | Out-Null
  }
}
Start-Sleep -Seconds 2
$running = Get-Process -Name zendiary -ErrorAction SilentlyContinue
if (-not $running) { throw 'ZenDiary is not running after install' }
Write-Output "Running: $($running.Id -join ', ')"
Write-Output "Previous install backup: $backup"
