"﻿# Uninstall-LenovoSystemUpdate-All-Fixed.ps1
# Removes ANY Lenovo System Update version — even if unins000.exe is missing or moved

$ErrorActionPreference = 'SilentlyContinue'
Write-Output ""=== Lenovo System Update - Universal Uninstall Script (Fixed) ===""

# Stop running processes
Get-Process -Name tvsu*,SystemUpdate* -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# Registry paths
$uninstallPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)

$found = $false

foreach ($path in $uninstallPaths) {
    $entries = Get-ChildItem $path -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ItemProperty $_.PSPath
    } | Where-Object {
        $_.DisplayName -match 'Lenovo System Update'
    }

    foreach ($entry in $entries) {
        if ($entry.DisplayName) {
            $found = $true
            Write-Output ""Found: $($entry.DisplayName)  Version: $($entry.DisplayVersion)""

            $uninstallCmd = $entry.UninstallString.Trim('""')
            $exePath = ($uninstallCmd -split ' ')[0].Trim('""')

            # If EXE path missing, try searching common Lenovo folders
            if (-not (Test-Path $exePath)) {
                Write-Output ""Uninstaller not found at registry path. Searching common folders...""
                $possibleExe = Get-ChildItem ""C:\Program Files (x86)\Lenovo"" -Filter ""unins000.exe"" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if (-not $possibleExe) {
                    $possibleExe = Get-ChildItem ""C:\ProgramData\Lenovo"" -Filter ""unins000.exe"" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                }

                if ($possibleExe) {
                    $exePath = $possibleExe.FullName
                    Write-Output ""Found uninstaller at: $exePath""
                } else {
                    Write-Output ""Could not find any unins000.exe file. Skipping this entry.""
                    continue
                }
            }

            # Run the uninstall silently
            Write-Output ""Running uninstaller silently...""
            Start-Process -FilePath $exePath -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait -NoNewWindow
        }
    }
}

# Verify removal
Start-Sleep -Seconds 5
$stillExists = $false
foreach ($path in $uninstallPaths) {
    $exists = Get-ChildItem $path -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ItemProperty $_.PSPath
    } | Where-Object {
        $_.DisplayName -match 'Lenovo.*System Update|ThinkVantage.*System Update'
    }
    if ($exists) { $stillExists = $true }
}

if ($stillExists) {
    Write-Output ""Some Lenovo System Update entries may still remain.""
    exit 1
} else {
    Write-Output ""Successfully uninstalled all Lenovo System Update versions.""
    exit 0
}
"
