"﻿# Detection Script - Lenovo System Update


# Registry paths to check
$regPaths = @(
    ""HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"",
    ""HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall""
)

$installedApps = @()

foreach ($path in $regPaths) {
    if (Test-Path $path) {
        Get-ChildItem $path -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $app = Get-ItemProperty $_.PsPath -ErrorAction Stop
                if ($app.DisplayName -like ""*Lenovo System Update*"") {
                    $installedApps += $app
                }
            } catch {
                # Skip bad registry entries
            }
        }
    }
}

if ($installedApps.Count -gt 0) {
    Write-Host ""NonCompliant""
    exit 1
} else {
    Write-Host ""Compliant""
    exit 0
}
"
