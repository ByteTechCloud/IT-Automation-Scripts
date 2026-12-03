# ============================================================
# 1️ Ensure Administrator
# ============================================================
$IsAdmin = ([Security.Principal.WindowsPrincipal] `
    [Security.Principal.WindowsIdentity]::GetCurrent()
).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $IsAdmin) {
    Write-Output "NON-COMPLIANT: Script must be run as Administrator"
    exit 1
}

# ============================================================
# 2️ Secure Boot supported & enabled
# ============================================================
try {
    if (-not (Confirm-SecureBootUEFI)) {
        Write-Output "NON-COMPLIANT: Secure Boot disabled"
        exit 1
    }
}
catch {
    Write-Output "NON-COMPLIANT: Secure Boot not supported (Legacy BIOS)"
    exit 1
}

# ============================================================
# 3️ Variables
# ============================================================
$SecureBootKey = "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot"
$ServicingKey  = "HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing"

$ValueName    = "AvailableUpdates"
$TriggerValue = 0x5944
$RebootValue  = 0x4100

$TaskName = "Secure-Boot-Update"
$TaskPath = "\Microsoft\Windows\PI\"

$SBCA2023           = "NOTPresent"
$UEFIStatus         = "UNKNOWN"
$Event1808          = "NotPresent"
$UEFICapableMeaning = "Unknown"
$UEFIError          = "NotPresent"
$UEFIErrorEvent     = "NotPresent"

$TriggeredUpdate  = $false
$InProgress       = $false
$AvailableUpdates = $null

# ============================================================
# 4️ Stage Secure Boot update (if required)
# ============================================================
if (Test-Path $SecureBootKey) {

    $AvailableUpdates = (Get-ItemProperty -Path $SecureBootKey -Name $ValueName -ErrorAction SilentlyContinue).$ValueName

    switch ($AvailableUpdates) {

        { $_ -eq $null -or $_ -eq 0 } {
            Set-ItemProperty -Path $SecureBootKey -Name $ValueName -Type DWord -Value $TriggerValue -Force
            $TriggeredUpdate = $true
        }

        $RebootValue {
            $InProgress = $true
        }

        default {
            $InProgress = $true
        }
    }
}

# ============================================================
# 5️ Trigger Microsoft Secure Boot update task
# ============================================================
if ($TriggeredUpdate -or $InProgress) {
    try {
        $task = Get-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -ErrorAction Stop
        Start-ScheduledTask -InputObject $task
    }
    catch {
        # Safe to ignore
    }
}

# ============================================================
# 6️ Collect Information
# ============================================================

# --- Secure Boot CA 2023 presence ---
try {
    $db = Get-SecureBootUEFI -Name db -ErrorAction Stop
    $dbText = [System.Text.Encoding]::ASCII.GetString($db.Bytes)
    if ($dbText -match "Windows UEFI CA 2023") {
        $SBCA2023 = "Present"
    }
}
catch {}

# --- Servicing registry ---
if (Test-Path $ServicingKey) {
    $props = Get-ItemProperty -Path $ServicingKey -ErrorAction SilentlyContinue

    $UEFIStatus     = $props.UEFICA2023Status
    $UEFIError      = $props.UEFICA2023Error
    $UEFIErrorEvent = $props.UEFICA2023ErrorEvent

    if ($null -ne $props.WindowsUEFICA2023Capable) {
        switch ([int]$props.WindowsUEFICA2023Capable) {
            0 { $UEFICapableMeaning = "CA2023NOTInDB" }
            1 { $UEFICapableMeaning = "CA2023InDB" }
            2 { $UEFICapableMeaning = "CA2023InDB&SystemBootedWith2023SignedBootManager" }
            default { $UEFICapableMeaning = "UnknownValue" }
        }
    }
}

# --- Event ID 1808 ---
try {
    $evt = Get-WinEvent -FilterHashtable @{LogName='System'; ID=1808} -MaxEvents 1 -ErrorAction SilentlyContinue
    if ($evt) {
        $Event1808 = "Present"
    }
}
catch {}

# ============================================================
# 7️ FINAL COMPLIANCE 
# ============================================================
if (
    $SBCA2023 -eq "Present" -and
    $UEFIStatus -eq "Updated" -and
    $Event1808 -eq "Present"
) {
    Write-Output "COMPLIANT: SBCA2023=Present;UEFICA2023Status=UPDATED;EI1808:Present;WindowsUEFICA2023Capable=$($UEFICapableMeaning);UEFICA2023Error=$($UEFIError);UEFICA2023ErrorEvent=$($UEFIErrorEvent)"
    exit 0
}
else {
    Write-Output "NON-COMPLIANT: SBCA2023=$($SBCA2023);UEFICA2023Status=$($UEFIStatus);EI1808=$($Event1808);WindowsUEFICA2023Capable=$($UEFICapableMeaning);UEFICA2023Error=$($UEFIError);UEFICA2023ErrorEvent=$($UEFIErrorEvent)"
    exit 1
}
