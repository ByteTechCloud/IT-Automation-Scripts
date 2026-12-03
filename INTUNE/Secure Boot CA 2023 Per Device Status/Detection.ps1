"<#
# Secure Boot CA 2023 – Intune Detection Script (Updated v1.1)
# Fixed: PS version check, explicit cmdlet error handling
# Version:          1.1 | Update: Feb 2026
#>

# PowerShell version check
if ($PSVersionTable.PSVersion.Major -lt 4) {
    Write-Output ""NON-COMPLIANT: PowerShell version too old (requires 4.0+)""
    exit 1
}

$SBCA2023 = ""NOTPresent""; $UEFIStatus = ""UNKNOWN""; $Event1808 = ""NotPresent""
$UEFICapableMeaning = ""Unknown""; $UEFIError = ""NotPresent""; $UEFIErrorEvent = ""NotPresent""

# STEP 1: Secure Boot enabled
try {
    if (-not (Confirm-SecureBootUEFI)) {
        Write-Output ""NON-COMPLIANT: Secure Boot disabled""
        exit 1
    }
}
catch {
    Write-Output ""NON-COMPLIANT: Secure Boot cmdlets unavailable (Legacy BIOS/PS issue)""
    exit 1
}

# STEP 2: CA 2023 in DB
try {
    $db = Get-SecureBootUEFI -Name db -ErrorAction Stop
    if ([System.Text.Encoding]::ASCII.GetString($db.Bytes) -match ""Windows UEFI CA 2023"") {
        $SBCA2023 = ""Present""
    }
}
catch {
    Write-Output ""INFO: Get-SecureBootUEFI unavailable - SBCA2023=NOTPresent (Legacy system)""
    $SBCA2023 = ""NOTPresent""
}

# STEP 3: Servicing registry
$regPath = ""HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing""
if (Test-Path $regPath) {
    try {
        $props = Get-ItemProperty $regPath -ErrorAction Stop
        $UEFIStatus = $props.UEFICA2023Status
        
        if ($null -ne $props.WindowsUEFICA2023Capable) {
            switch ([int]$props.WindowsUEFICA2023Capable) {
                0 { $UEFICapableMeaning = ""CA2023NOTInDB"" }
                1 { $UEFICapableMeaning = ""CA2023InDB"" }
                2 { $UEFICapableMeaning = ""CA2023InDB&SystemBootedWith2023SignedBootManager"" }
                default { $UEFICapableMeaning = ""UnknownValue"" }
            }
        } else {
            $UEFICapableMeaning = ""ValueMissing""
        }
        
        if ($null -ne $props.UEFICA2023Error) { $UEFIError = $props.UEFICA2023Error }
        if ($null -ne $props.UEFICA2023ErrorEvent) { $UEFIErrorEvent = $props.UEFICA2023ErrorEvent }
    }
    catch {
        $UEFIStatus = ""UNKNOWN""; $UEFICapableMeaning = ""UnableToReadRegistry""
        $UEFIError = ""UnableToRead""; $UEFIErrorEvent = ""UnableToRead""
    }
} else {
    $UEFICapableMeaning = ""RegistryPathNotPresent""
}

# STEP 4: Event 1808
$events = Get-WinEvent -FilterHashtable @{LogName='System'; ID=1808} -MaxEvents 20 -ErrorAction SilentlyContinue
$latest1808 = $events | Where-Object {$_.Id -eq 1808} | Sort-Object TimeCreated -Descending | Select-Object -First 1
if ($latest1808) { $Event1808 = ""Present"" }

# STEP 5: Compliance
if ($SBCA2023 -eq ""Present"" -and $UEFIStatus -eq ""Updated"" -and $Event1808 -eq ""Present"") {
    Write-Output ""COMPLIANT: SBCA2023=Present;UEFICA2023Status=UPDATED;EI1808:Present;WindowsUEFICA2023Capable=$UEFICapableMeaning;UEFICA2023Error=$UEFIError;UEFICA2023ErrorEvent=$UEFIErrorEvent""
    exit 0
} else {
    Write-Output ""NON-COMPLIANT: SBCA2023=$SBCA2023;UEFICA2023Status=$UEFIStatus;EI1808=$Event1808;WindowsUEFICA2023Capable=$UEFICapableMeaning;UEFICA2023Error=$UEFIError;UEFICA2023ErrorEvent=$UEFIErrorEvent""
    exit 1
}
"
