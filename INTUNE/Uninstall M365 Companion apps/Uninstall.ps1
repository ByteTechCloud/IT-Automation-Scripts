"# ---- Silent mode: hide progress bar, warnings and prompts ----
$ProgressPreference     = 'SilentlyContinue'
$WarningPreference      = 'SilentlyContinue'
$ConfirmPreference      = 'None'
$InformationPreference  = 'SilentlyContinue'

$Packages = Get-AppxPackage -AllUsers -Name ""Microsoft.M365Companions*""

foreach ($Pkg in $Packages) {

    # 1. Close any running process that belongs to this package
    if ($Pkg.InstallLocation) {
        Get-Process -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and $_.Path -like ""$($Pkg.InstallLocation)\*"" } |
            ForEach-Object {
                Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
            }
    }

    # 2. Give processes a moment to exit
    Start-Sleep -Seconds 3

    # 3. Remove the package for all users (silent)
    try {
        Remove-AppxPackage -Package $Pkg.PackageFullName -AllUsers -ErrorAction Stop *> $null
    }
    catch {
        Write-Output ""Failed to remove $($Pkg.PackageFullName): $($_.Exception.Message)""
        exit 1
    }
}

exit 0"
