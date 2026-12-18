$ErrorActionPreference = 'Stop'

$workspace = (Resolve-Path -LiteralPath 'D:\zendiary').Path
$dataDirectory = 'C:\Users\Administrator\Documents'
$installedExe = 'D:\zendiary\installed\ZenDiary\zendiary.exe'
$dart = 'D:\zendiary\tmp\flutter\bin\dart.bat'
$migration = 'D:\zendiary\tool\replace_exam_reminders_with_persistent_todos.dart'
$exporter = 'D:\zendiary\tool\export_zendiary_backup.dart'

if (-not (Test-Path -LiteralPath $dataDirectory -PathType Container)) {
  throw "ZenDiary 数据目录不存在：$dataDirectory"
}
if (-not (Test-Path -LiteralPath $installedExe -PathType Leaf)) {
  throw "ZenDiary 程序不存在：$installedExe"
}
if (-not (Test-Path -LiteralPath $dart -PathType Leaf)) {
  throw "Dart 运行时不存在：$dart"
}

$dataFiles = @(
  'diary_box_v2.hive',
  'todo_box_v2.hive',
  'note_box_v2.hive',
  'settings_box.hive',
  'reminder_rule_box_v2.hive'
)
foreach ($name in $dataFiles) {
  $source = Join-Path $dataDirectory $name
  if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
    throw "缺少 ZenDiary 数据文件：$source"
  }
}

$processes = Get-Process -Name 'zendiary' -ErrorAction SilentlyContinue
foreach ($process in $processes) {
  Stop-Process -Id $process.Id
}
if ($processes) {
  Wait-Process -Id $processes.Id -Timeout 15 -ErrorAction SilentlyContinue
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDirectory = Join-Path $workspace "backups\before-exam-todo-change-$stamp"
New-Item -ItemType Directory -Path $backupDirectory | Out-Null
foreach ($name in $dataFiles) {
  Copy-Item -LiteralPath (Join-Path $dataDirectory $name) -Destination $backupDirectory
}

Push-Location $workspace
try {
  & $dart run $migration $dataDirectory
  if ($LASTEXITCODE -ne 0) {
    throw "考试复习待办迁移失败，退出码：$LASTEXITCODE"
  }
  & $dart run $exporter $dataDirectory (Join-Path $backupDirectory 'after-change.json')
  if ($LASTEXITCODE -ne 0) {
    throw "迁移后验证导出失败，退出码：$LASTEXITCODE"
  }
} finally {
  Pop-Location
}

$started = Start-Process -FilePath $installedExe -WorkingDirectory (Split-Path $installedExe) -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 2
$running = Get-Process -Id $started.Id -ErrorAction Stop

[pscustomobject]@{
  BackupDirectory = $backupDirectory
  ProcessId = $running.Id
  Responding = $running.Responding
}
