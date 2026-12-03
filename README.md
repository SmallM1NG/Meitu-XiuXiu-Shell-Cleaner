# Meitu XiuXiu Shell Cleaner

清理美图秀秀在 Windows 资源管理器中添加的右键菜单和“打开方式”，移除美图看看，保留美图秀秀主程序。适用于 **64 位 Windows 和美图秀秀 7.9.1.5**。

在该版本上实测，启动秀秀会调用 `XiuXiuMaintenance.exe`，它再启动 `MTXXPhotoViewer.exe` 注册图片关联。清理工具通过改名禁用维护程序，阻止普通启动时恢复这些入口。

## 1. 查看当前状态

从本仓库的 **Code → Download ZIP** 下载并解压，在包含 `Meitu XiuXiu Shell Cleaner.ps1` 的文件夹打开 64 位 PowerShell。先运行只读检查，确认输出的 `InstallRoot` 是要清理的安装目录。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\Meitu XiuXiu Shell Cleaner.ps1' -Mode Inspect
```

## 2. 执行清理

先保存正在编辑的图片，再用**同一账户以管理员身份**打开 64 位 PowerShell。在管理员终端中切换到解压后的脚本目录，再执行以下命令。机器级右键菜单位于 HKLM，需要管理员权限。命令中的执行策略仅对该次 PowerShell 进程生效。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\Meitu XiuXiu Shell Cleaner.ps1' -Mode Clean
```

脚本依次执行以下操作：

1. 正常关闭秀秀和看看的窗口，再结束残留的美图后台服务进程。窗口等待保存时，脚本停止。
2. 将版本目录里的 `XiuXiuMaintenance.exe` 改名为 `XiuXiuMaintenance.exe.disabled`，删除同目录的 `MTXXPhotoViewer.exe`。
3. 清理美图专属文件类型、打开方式候选项与使用历史、注册应用和传统右键菜单。保留其他软件的候选项及用户的默认程序选择。
4. 移除当前账户的编辑、助手、看图、打印四个美图右键扩展包，然后重新扫描系统入口。

如需同时删除旧版 **7.9.0.1** 程序目录，使用下面这条命令。只需在两条清理命令中选一条。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\Meitu XiuXiu Shell Cleaner.ps1' -Mode Clean -RemoveOld7901
```

检查输出的 `InstallRoot` 为实际安装根目录。找不到安装记录或找到多份时，在 Inspect 和 Clean 命令末尾加上 `-InstallRoot '实际的 XiuXiu 根目录'`。应选择包含启动器 `XiuXiu.exe` 和 `7.9.1.5` 子目录的文件夹。脚本针对 7.9.1.5，检测到更高版本目录时会停止清理。本流程保留自动更新配置，后续升级可能带回新版维护程序。

## 3. 启动验证，再退出

回到**普通权限**的 PowerShell，从日常使用的启动器打开秀秀。等待 30 秒后检查窗口和系统入口。

```powershell
$root = (Get-Item -LiteralPath (Read-Host '粘贴 Inspect 输出的 InstallRoot')).FullName
Start-Process "$root\XiuXiu.exe" -WorkingDirectory $root
Start-Sleep -Seconds 30
$editor = Get-Process XiuXiu | Where-Object Path -eq "$root\7.9.1.5\XiuXiu.exe"
$editor | Select-Object MainWindowTitle, Responding, Path
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\Meitu XiuXiu Shell Cleaner.ps1' -Mode Inspect
```

预期主窗口标题为“美图秀秀”，`Responding` 为 `True`。检查结果应为：

| 字段 | 预期值 |
|---|---|
| RemainingEntries | 0 |
| EditorPresent、DisabledCopyPresent | True |
| MaintenancePresent、ViewerPresent | False |
| Old7901Present | 删除旧版后为 False |

验证完成后，在同一窗口执行：

```powershell
if ($editor -and !$editor.HasExited) {
    [void]$editor.CloseMainWindow()
    if (!$editor.WaitForExit(15000)) { throw '请先在秀秀窗口中保存并退出' }
}
Get-Process MTXXServiceProcess -ErrorAction SilentlyContinue |
    Where-Object Path -eq "$root\7.9.1.5\MTXXServiceProcess.exe" |
    Stop-Process
```

## 恢复维护程序

如需重新启用秀秀的菜单维护功能，退出秀秀后执行下列命令。恢复后程序可能重新注册系统入口。已删除的看看 EXE 需要从相同版本的安装包恢复。

```powershell
$root = (Get-Item -LiteralPath (Read-Host '粘贴 Inspect 输出的 InstallRoot')).FullName
Rename-Item -LiteralPath (Join-Path $root '7.9.1.5\XiuXiuMaintenance.exe.disabled') -NewName 'XiuXiuMaintenance.exe'
```
