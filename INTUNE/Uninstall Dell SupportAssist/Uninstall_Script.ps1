<#
.SYNOPSIS
    Targeted uninstall of multiple Dell SupportAssist versions.
.DESCRIPTION
    Uninstalls only specific versions listed in $targetVersions.
    Logs all actions to C:\ProgramData\SupportAssist_Uninstall.log
    Compatible with Intune, SCCM, or manual admin use.
#>

# ====== Configuration ======
$LogPath = "C:\ProgramData\SupportAssist_Uninstall.log"
$targetName = "Dell SupportAssist"
$targetVersions = @("3.9.0.234", "3.13.2.14", "4.0.3.61632")   # <<< Add versions here
$exitCode = 0

# ====== Logging Setup ======
if (!(Test-Path (Split-Path $LogPath))) {
    New-Item -ItemType Directory -Force -Path (Split-Path $LogPath) | Out-Null
}
New-Item -ItemType File -Force -Path $LogPath | Out-Null

function Write-Log($msg) {
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Add-Content -Path $LogPath -Value "$timestamp : $msg"
}

Write-Log "=== Dell SupportAssist Multi-Version Uninstall Started ==="

# ====== Detection and Uninstall ======
foreach ($ver in $targetVersions) {
    Write-Log "Looking for $targetName version $ver ..."
    try {
        $app = Get-WmiObject -Class Win32_Product | Where-Object {
            $_.Name -eq $targetName -and $_.Version -eq $ver
        }

        if ($app) {
            Write-Log "Found $($app.Name) version $($app.Version). Attempting uninstall..."
            $result = $app.Uninstall()
            if ($result.ReturnValue -eq 0) {
                Write-Log "✅ Successfully uninstalled $($app.Name) version $($app.Version)."
            } else {
                Write-Log "❌ Uninstall returned non-zero code: $($result.ReturnValue) for version $($app.Version)"
                $exitCode = 1
            }
        } else {
            Write-Log "⚠️ Target version ($ver) of $targetName not found."
        }
    }
    catch {
        Write-Log "❌ Exception during uninstall of version $ver : $($_.Exception.Message)"
        $exitCode = 1
    }
}

Write-Log "=== Dell SupportAssist Multi-Version Uninstall Completed ==="
exit $exitCode
