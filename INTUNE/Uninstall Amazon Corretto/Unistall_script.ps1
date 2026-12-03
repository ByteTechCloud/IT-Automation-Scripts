# ================= Configuration =================
$minVersion      = [Version]"25.0.0.36" ###Please update the version as per your requirements.
$specialVersions = @("21.0.1.12", "21.0.1.12.1") ###Please update the version as per your requirements.
$logPath         = "C:\Temp\CorrettoCleanup.log"
$global:ErrorFlag = $false

# Ensure log directory exists
if (!(Test-Path (Split-Path $logPath))) {
    New-Item -Path (Split-Path $logPath) -ItemType Directory -Force | Out-Null
}

function Write-Log {
    param([string]$message)
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $entry = "$timestamp  $message"
    Write-Host $message
    Add-Content -Path $logPath -Value $entry
}

function Take-Ownership {
    param([string]$path)
    try {
        & takeown.exe /F $path /A /R | Out-Null
        & icacls.exe $path /grant Administrators:F /T | Out-Null
        Write-Log "Took ownership and permissions set for $path"
    } catch {
        Write-Log "Failed to take ownership or grant permissions for: $path - $_"
        $global:ErrorFlag = $true
    }
}

# Kill Java processes before proceeding
Write-Log "Stopping any running Java-related processes..."
Get-Process java,javaw,jrun,javaws -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2

Write-Log "------------------------------------------------------------"
Write-Log "Amazon Corretto Cleanup Started"
Write-Log "Machine: $env:COMPUTERNAME   User: $env:USERNAME"
Write-Log "------------------------------------------------------------"

$regPaths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"
)

$removedVersions    = @()
$remainingVersions  = @()

# ================= Registry / Uninstall Section =================
foreach ($regBase in $regPaths) {
    $subkeys = Get-ChildItem -Path $regBase -ErrorAction SilentlyContinue
    foreach ($key in $subkeys) {
        try { $app = Get-ItemProperty -Path $key.PSPath -ErrorAction Stop } catch { continue }

        if ($app.DisplayName -like "Amazon Corretto*") {
            $rawVersion = $app.DisplayVersion -replace "_", "." -replace "[^\d\.]", ""
            $name = $app.DisplayName
            $uninstallCmd = $app.UninstallString

            try { $version = [Version]$rawVersion } catch { $version = $null }

            if (($version -and $version -lt $minVersion) -or ($rawVersion -in $specialVersions)) {
                Write-Log "Found outdated Corretto: ${name} ($rawVersion)"
                $uninstalled = $false

                if ($uninstallCmd) {
                    try {
                        if ($uninstallCmd -match "msiexec\.exe" -and $uninstallCmd -match "\{[0-9A-Fa-f\-]{36}\}") {
                            $productCode = $matches[0]
                            Start-Process "msiexec.exe" -ArgumentList "/x $productCode /qn /norestart" -Wait
                            $uninstalled = $true
                        } else {
                            Start-Process "cmd.exe" -ArgumentList "/c `"$uninstallCmd /quiet /norestart`"" -Wait
                            $uninstalled = $true
                        }
                    } catch {
                        Write-Log "Error uninstalling ${name}: $_"
                        $global:ErrorFlag = $true
                    }
                }

                if ($uninstalled) {
                    Write-Log "Successfully uninstalled ${name} ($rawVersion)"
                    $removedVersions += $rawVersion
                }
            } else {
                Write-Log "Skipping up-to-date Corretto: ${name} ($rawVersion)"
                $remainingVersions += $rawVersion
            }
        }
    }
}

# ================= Folder Cleanup Section =================
$correttoFolders = @(
    "C:\Program Files\Amazon Corretto",
    "C:\Program Files (x86)\Amazon Corretto"
)

foreach ($baseFolder in $correttoFolders) {
    if (Test-Path $baseFolder) {
        $subdirs = Get-ChildItem -Path $baseFolder -Directory -ErrorAction SilentlyContinue
        foreach ($sub in $subdirs) {
            $verText = ($sub.Name -replace ".*jdk|.*jre", "") -replace "_", "." -replace "[^\d\.]", ""
            try { $verObj = [Version]$verText } catch { $verObj = $null }

            if (($verObj -and $verObj -lt $minVersion) -or ($verText -in $specialVersions)) {
                Write-Log "Deleting old Corretto folder: $($sub.FullName)"
                Take-Ownership $sub.FullName
                Remove-Item -Path $sub.FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

# ================= JAVA_HOME + PATH Configuration =================
Write-Log "Updating JAVA_HOME and PATH environment variables..."

# Detect latest Corretto 25 folder automatically
$corretto25Path = Get-ChildItem "C:\Program Files\Amazon Corretto" -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match "jdk25" } | Select-Object -First 1

if ($corretto25Path) {
    $newJavaHome = $corretto25Path.FullName
    [Environment]::SetEnvironmentVariable("JAVA_HOME", $newJavaHome, "Machine")
    Write-Log "Set JAVA_HOME to $newJavaHome"

    # Update PATH
    $sysPath = [Environment]::GetEnvironmentVariable("Path", "Machine") -split ';'

   # Remove all old Corretto entries (anything not jdk25 or higher)
$cleanedPath = $sysPath | Where-Object { $_ -notmatch "Amazon Corretto\\jdk(1[0-9]|2[0-4])" }


    # Add new Corretto bin if missing
    if (-not ($cleanedPath -match [Regex]::Escape("$newJavaHome\bin"))) {
        $cleanedPath += "$newJavaHome\bin"
    }

    $finalPath = ($cleanedPath -join ';').Trim(';')
    [Environment]::SetEnvironmentVariable("Path", $finalPath, "Machine")
    Write-Log "Updated system PATH successfully."
} else {
    Write-Log "No Corretto 25 installation found — JAVA_HOME not updated."
    $global:ErrorFlag = $true
}

# ================= Summary =================
Write-Log "------------------------------------------------------------"
Write-Log "Removed versions: $($removedVersions -join ', ')"
Write-Log "Remaining versions: $($remainingVersions -join ', ')"
Write-Log "JAVA_HOME: $([Environment]::GetEnvironmentVariable('JAVA_HOME','Machine'))"
Write-Log "Log file saved at $logPath"
Write-Log "------------------------------------------------------------"

if ($global:ErrorFlag) {
    Write-Log "Script completed with ERRORS."
    exit 1
} else {
    Write-Log "Script completed SUCCESSFULLY."
    exit 0
}
