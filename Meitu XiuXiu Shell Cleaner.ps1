[CmdletBinding()]
param(
    [ValidateSet('Inspect','Clean')][string]$Mode = 'Inspect',
    [string]$InstallRoot,
    [switch]$RemoveOld7901
)
$ErrorActionPreference = 'Stop'
$clean = $Mode -eq 'Clean'
function Find-InstallRoot {
    $locations = @(
        (Get-ItemProperty -LiteralPath 'HKCU:\Software\Meitu\XiuXiu\ShellIntegration' -ErrorAction SilentlyContinue).InstallRoot
        (Get-Process XiuXiu -ErrorAction SilentlyContinue | ForEach-Object { if ($_.Path) { Split-Path -Parent $_.Path } })
        foreach ($hive in 'HKCU:', 'HKLM:') {
            foreach ($view in 'Software', 'Software\WOW6432Node') {
                $key = "$hive\$view\Microsoft\Windows\CurrentVersion\Uninstall"
                foreach ($app in Get-ItemProperty "$key\*" -ErrorAction SilentlyContinue) {
                    $app.InstallLocation
                    if ($app.UninstallString -match '^\s*"?([^"]*\\XiuXiu\\[^"]*?\.exe)(?:"|\s|$)') {
                        Split-Path -Parent $Matches[1]
                    }
                }
            }
        }
    )
    foreach ($location in $locations) {
        if (!$location) { continue }
        $path = [Environment]::ExpandEnvironmentVariables($location.Trim('"'))
        if (![IO.Path]::IsPathRooted($path)) { continue }
        if ((Split-Path -Leaf $path) -match '^\d+(\.\d+){3}$') { $path = Split-Path -Parent $path }
        foreach ($candidate in $path,(Join-Path $path 'XiuXiu')) {
            if ((Test-Path -LiteralPath (Join-Path $candidate 'XiuXiu.exe') -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $candidate '7.9.1.5\XiuXiu.exe') -PathType Leaf)) {
                (Get-Item -LiteralPath $candidate).FullName
            }
        }
    }
}
if (!$InstallRoot) {
    $found = @(Find-InstallRoot | Sort-Object -Unique)
    if ($found.Count -ne 1) {
        throw "Expected one supported 7.9.1.5 installation. Found $($found.Count): $($found -join ', '). Specify -InstallRoot."
    }
    $InstallRoot = $found[0]
}
$root = (Get-Item -LiteralPath $InstallRoot).FullName
$versionDir = Join-Path $root '7.9.1.5'
$editor = Join-Path $versionDir 'XiuXiu.exe'
$maintenance = Join-Path $versionDir 'XiuXiuMaintenance.exe'
$viewer = Join-Path $versionDir 'MTXXPhotoViewer.exe'
$backup = "$maintenance.disabled"
$old = Join-Path $root '7.9.0.1'
$cu = [Microsoft.Win32.Registry]::CurrentUser
$lm = [Microsoft.Win32.Registry]::LocalMachine
$appPattern = '^(?:Applications\\)?(?:XiuXiu|MTXXPCL|MTXXPhotoViewer)\.exe$'
$typePattern = '^(?:XIUXIU|MTKK\.[a-z0-9]+)$'
$packages = 'Editor','Agent','Viewer','Print' | ForEach-Object { "Meitu.XiuXiu.Shell.$_" }

function Remove-RegTree($hive, $path) {
    $key = $hive.OpenSubKey($path)
    if (!$key) { return }
    $key.Close()
    Write-Output "Key  $($hive.Name)\$path"
    if ($clean) { $hive.DeleteSubKeyTree($path, $false) }
}

function Inspect-Associations($hive, $basePath, $explorerHistory) {
    $base = $hive.OpenSubKey($basePath)
    if (!$base) { return }
    foreach ($ext in $base.GetSubKeyNames() -like '.*') {
        foreach ($suffix in '', '\OpenWithProgids', '\OpenWithList') {
            $path = "$basePath\$ext$suffix"
            $key = $hive.OpenSubKey($path)
            if (!$key) { continue }
            foreach ($name in $key.GetValueNames()) {
                $value = $key.GetValue($name)
                $history = $explorerHistory -and $suffix -eq '\OpenWithList' -and $name -cmatch '^[a-z]$' -and $value -match $appPattern
                $default = !$explorerHistory -and !$suffix -and !$name -and $value -match $typePattern
                $progId = $suffix -eq '\OpenWithProgids' -and ($name -match $typePattern -or $name -match $appPattern)
                if (!($history -or $default -or $progId)) { continue }
                Write-Output "Value  $($hive.Name)\$path [$name]"
                if ($clean) {
                    $w = $hive.OpenSubKey($path,$true)
                    if ($history -and $w.GetValue('MRUList')) {
                        $w.SetValue('MRUList', $w.GetValue('MRUList').Replace($name,''))
                    }
                    $w.DeleteValue($name,$false)
                    $w.Close()
                }
            }
            if ($suffix -eq '\OpenWithList') {
                foreach ($app in $key.GetSubKeyNames() -match $appPattern) { Remove-RegTree $hive "$path\$app" }
            }
            $key.Close()
        }
    }
    $base.Close()
}

function Get-MeituEntries {
    foreach ($h in $cu,$lm) {
        $classes = 'Software\Classes'
        $k = $h.OpenSubKey($classes)
        $types = $k.GetSubKeyNames() -match $typePattern
        $k.Close()
        foreach ($type in $types) {
            $k = $h.OpenSubKey("$classes\$type")
            $protocol = $k.GetValueNames() -contains 'URL Protocol'
            $k.Close()
            if (!$protocol) { Remove-RegTree $h "$classes\$type" }
        }
        foreach ($exe in 'MTXXPhotoViewer.exe','XiuXiu.exe','MTXXPCL.exe') {
            Remove-RegTree $h "$classes\Applications\$exe"
        }
        foreach ($verb in 'Meitu.PhotoViewer.Open','Meitu.PhotoViewer.Print','meituxiuxiu','meituxiuxiupcl') {
            Remove-RegTree $h "$classes\*\shell\$verb"
        }
        $reg = $h.OpenSubKey('Software\RegisteredApplications')
        if ($reg -and $reg.GetValue('MTKK') -eq 'Software\Meitu\MTKK\Capabilities') {
            Write-Output "Registered application  $($h.Name)\MTKK"
            if ($clean) {
                $w = $h.OpenSubKey('Software\RegisteredApplications',$true)
                $w.DeleteValue('MTKK',$false)
                $w.Close()
            }
        }
        if ($reg) { $reg.Close() }
        Inspect-Associations $h $classes $false
    }
    Inspect-Associations $cu 'Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts' $true
    foreach ($name in $packages) {
        foreach ($pkg in Get-AppxPackage -Name $name) {
            Write-Output "Package  $($pkg.PackageFullName)"
            if ($clean) { Remove-AppxPackage -Package $pkg.PackageFullName }
        }
    }
}

function Stop-Meitu {
    $running = @(Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase) })
    foreach ($p in $running | Where-Object MainWindowHandle -ne 0) {
        if (!$p.HasExited) {
            [void]$p.CloseMainWindow()
            if (!$p.WaitForExit(15000)) { throw "Close the window and save any edits: $($p.ProcessName)" }
        }
    }
    foreach ($p in $running) {
        if (!$p.HasExited -and $p.ProcessName -eq 'MTXXServiceProcess') { $p.Kill(); $p.WaitForExit() }
    }
    $remaining = Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase) }
    if ($remaining) { throw "Close remaining Meitu processes: $($remaining.ProcessName -join ', ')" }
}

if (![Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
if (!(Test-Path -LiteralPath $editor -PathType Leaf)) { throw "Missing tested editor: $editor" }
if ($clean) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run as administrator under the same Windows account.' }
    $versions = Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match '^\d+(\.\d+){3}$' -and [version]$_.Name -gt [version]'7.9.1.5' }
    if ($versions) { throw "Newer version found: $($versions.Name). Review its integration first." }
    foreach ($path in $root,$versionDir,$editor,$maintenance,$backup,$viewer) {
        if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unexpected link: $path" }
    }
    if ((Test-Path -LiteralPath $maintenance) -and (Test-Path -LiteralPath $backup)) { throw "Both maintenance files exist. Inspect $versionDir" }
    Stop-Meitu
    if (Test-Path -LiteralPath $maintenance) { Rename-Item -LiteralPath $maintenance -NewName 'XiuXiuMaintenance.exe.disabled' }
    if (Test-Path -LiteralPath $viewer) { Remove-Item -LiteralPath $viewer -Force }
    Get-MeituEntries
    if ($RemoveOld7901 -and (Test-Path -LiteralPath $old)) {
        if ((Resolve-Path -LiteralPath $old).ProviderPath -ne "$root\7.9.0.1") { throw "Unexpected old directory: $old" }
        if (((Get-Item -LiteralPath $old -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-ChildItem -LiteralPath $old -Recurse -Force -Attributes ReparsePoint)) { throw "Unexpected link in $old" }
        Remove-Item -LiteralPath $old -Recurse -Force
    }
}
$clean = $false
$entries = @(Get-MeituEntries)
$entries
[pscustomobject]@{
    InstallRoot = $root
    RemainingEntries = $entries.Count
    EditorPresent = Test-Path -LiteralPath $editor -PathType Leaf
    MaintenancePresent = Test-Path -LiteralPath $maintenance
    DisabledCopyPresent = Test-Path -LiteralPath $backup
    ViewerPresent = Test-Path -LiteralPath $viewer
    Old7901Present = Test-Path -LiteralPath $old
}
if ($Mode -eq 'Clean' -and ($entries.Count -or (Test-Path -LiteralPath $maintenance) -or (Test-Path -LiteralPath $viewer))) { throw 'Cleanup verification failed.' }
