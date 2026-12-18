$ErrorActionPreference = 'Stop'

$dataDirectory = 'C:\Users\Administrator\Documents'
$installedExe = 'D:\zendiary\installed\ZenDiary\zendiary.exe'
$dart = 'D:\zendiary\tmp\flutter\bin\dart.bat'
$backupDirectory = Join-Path 'D:\zendiary\backups' ('before-auction-reminder-fix-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))

foreach ($path in @($dataDirectory, $installedExe, $dart)) {
  if (-not (Test-Path -LiteralPath $path)) { throw "缺少文件或目录：$path" }
}
$dataFiles = @(
  'diary_box_v2.hive',
  'todo_box_v2.hive',
  'note_box_v2.hive',
  'settings_box.hive',
  'reminder_rule_box_v2.hive'
)
foreach ($name in $dataFiles) {
  if (-not (Test-Path -LiteralPath (Join-Path $dataDirectory $name) -PathType Leaf)) {
    throw "缺少数据文件：$name"
  }
}

$running = Get-Process -Name 'zendiary' -ErrorAction SilentlyContinue
try {
  foreach ($process in $running) { Stop-Process -Id $process.Id }
  if ($running) { Wait-Process -Id $running.Id -Timeout 15 -ErrorAction SilentlyContinue }

  New-Item -ItemType Directory -Path $backupDirectory | Out-Null
  foreach ($name in $dataFiles) {
    Copy-Item -LiteralPath (Join-Path $dataDirectory $name) -Destination $backupDirectory
  }
  Push-Location 'D:\zendiary'
  try {
    & $dart run 'tool\correct_auction_reminder_20260924.dart' $dataDirectory
    if ($LASTEXITCODE -ne 0) { throw "修改提醒失败：$LASTEXITCODE" }
  } finally { Pop-Location }
} finally {
  if (-not (Get-Process -Name 'zendiary' -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $installedExe -WorkingDirectory (Split-Path $installedExe) -WindowStyle Hidden | Out-Null
  }
}
Write-Output "备份：$backupDirectory"
