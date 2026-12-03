# Ensure TLS 1.2 is enabled for Windows PowerShell 5.1 REST calls
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Get-HttpErrorDetails {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)

    $statusCode = $null
    $body = $ErrorRecord.ErrorDetails.Message

    $resp = $ErrorRecord.Exception.Response
    if ($resp) {
        try {
            $statusCode = [int]$resp.StatusCode
        }
        catch {
            $statusCode = $null
        }

        if (-not $body) {
            try {
                $stream = $resp.GetResponseStream()
                if ($stream) {
                    $reader = New-Object System.IO.StreamReader($stream)
                    $body = $reader.ReadToEnd()
                    $reader.Dispose()
                }
            }
            catch {
                $body = $null
            }
        }
    }

    if (-not $statusCode -and $ErrorRecord.Exception.PSObject.Properties["ResponseStatusCode"]) {
        $statusCode = [int]$ErrorRecord.Exception.ResponseStatusCode
    }

    [pscustomobject]@{
        StatusCode = $statusCode
        Body       = $body
    }
}

function Get-GraphDeviceCodeAccessToken {
    param(
        [string]$ClientId = "14d82eec-204b-4c2f-b7e8-296a70dab67e",
        [string]$Scope = "https://graph.microsoft.com/User.Read.All openid offline_access"
    )

    $deviceCodeResponse = Invoke-RestMethod -Method Post -Uri "https://login.microsoftonline.com/common/oauth2/v2.0/devicecode" -Body @{
        client_id = $ClientId
        scope     = $Scope
    } -ErrorAction Stop

    Write-Host $deviceCodeResponse.message -ForegroundColor Cyan

    $interval = if ($deviceCodeResponse.interval) { [int]$deviceCodeResponse.interval } else { 5 }
    $deadline = [DateTime]::UtcNow.AddSeconds([int]$deviceCodeResponse.expires_in)

    while ([DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Seconds $interval
        try {
            $tokenResponse = Invoke-RestMethod -Method Post -Uri "https://login.microsoftonline.com/common/oauth2/v2.0/token" -Body @{
                grant_type  = "urn:ietf:params:oauth:grant-type:device_code"
                client_id   = $ClientId
                device_code = $deviceCodeResponse.device_code
            } -ErrorAction Stop

            return $tokenResponse.access_token
        }
        catch {
            $details = Get-HttpErrorDetails -ErrorRecord $_
            if ($details.Body) {
                $errJson = $null
                try { $errJson = $details.Body | ConvertFrom-Json } catch {}
                if ($errJson) {
                    if ($errJson.error -eq "authorization_pending") {
                        continue
                    }
                    elseif ($errJson.error -eq "slow_down") {
                        $interval += 5
                        continue
                    }
                    else {
                        throw "Device code authentication failed ($($errJson.error)): $($errJson.error_description)"
                    }
                }
            }
            throw
        }
    }

    throw "Device code authentication timed out before sign-in was completed."
}

function Resolve-CsvUsersAndColumn {
    param([string]$CsvPath)

    $rows = @(Import-Csv -LiteralPath $CsvPath)
    if ($rows.Count -eq 0) {
        return [pscustomobject]@{
            Rows       = @()
            ColumnName = $null
        }
    }

    $columns = @($rows[0].PSObject.Properties.Name)

    # Handle headerless single-column CSV where the first line is itself an email/UPN
    if ($columns.Count -eq 1 -and $columns[0] -match '@') {
        $rows = @(Import-Csv -LiteralPath $CsvPath -Header "UserPrincipalName")
        return [pscustomobject]@{
            Rows       = $rows
            ColumnName = "UserPrincipalName"
        }
    }

    $preferredNames = @(
        "userprincipalname", "upn", "email", "emailaddress",
        "mail", "primarysmtpaddress", "username", "user", "userid", "login"
    )

    foreach ($preferred in $preferredNames) {
        foreach ($col in $columns) {
            $normalized = ($col -replace '[\s_\-\.]', '').ToLowerInvariant()
            if ($normalized -eq $preferred) {
                return [pscustomobject]@{
                    Rows       = $rows
                    ColumnName = $col
                }
            }
        }
    }

    # Fallback: pick the first column whose first non-empty value looks like a UPN/email
    foreach ($col in $columns) {
        $sample = $rows | ForEach-Object { $_.$col } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1
        if ($sample -and $sample -match '@') {
            return [pscustomobject]@{
                Rows       = $rows
                ColumnName = $col
            }
        }
    }

    $colList = ($columns | ForEach-Object { "'$_'" }) -join ", "
    throw "Could not find a UPN/Email column in '$CsvPath'. Found columns: $colList"
}

function Test-IsNotFoundError {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)

    $details = Get-HttpErrorDetails -ErrorRecord $ErrorRecord
    $combined = "$($ErrorRecord.Exception.Message) $($details.Body)"
    return ($details.StatusCode -eq 404) -or
        ($combined -match "Request_ResourceNotFound|does not exist|NotFound|Resource '.*' does not exist")
}

function Find-GraphUser {
    param(
        [string]$Identifier,
        [bool]$UseDirectRest,
        [hashtable]$RestHeaders
    )

    $selectProps = @("DisplayName", "UserPrincipalName", "Mail", "AccountEnabled")

    try {
        if ($UseDirectRest) {
            $encoded = [Uri]::EscapeDataString($Identifier)
            $uri = "https://graph.microsoft.com/v1.0/users/${encoded}?`$select=displayName,userPrincipalName,mail,accountEnabled"
            $u = Invoke-RestMethod -Method Get -Uri $uri -Headers $RestHeaders -ErrorAction Stop
            return [pscustomobject]@{
                UserPrincipalName = $u.userPrincipalName
                DisplayName       = $u.displayName
                Mail              = $u.mail
                AccountEnabled    = [bool]$u.accountEnabled
            }
        }
        else {
            $u = Get-MgUser -UserId $Identifier -Property $selectProps -ErrorAction Stop
            return [pscustomobject]@{
                UserPrincipalName = $u.UserPrincipalName
                DisplayName       = $u.DisplayName
                Mail              = $u.Mail
                AccountEnabled    = [bool]$u.AccountEnabled
            }
        }
    }
    catch {
        if (-not (Test-IsNotFoundError -ErrorRecord $_)) {
            throw
        }
    }

    # Fallback: search by primary mail attribute in case CSV contains email rather than exact UPN
    $escaped = $Identifier -replace "'", "''"
    if ($UseDirectRest) {
        $filter = [Uri]::EscapeDataString("mail eq '$escaped'")
        $uri = "https://graph.microsoft.com/v1.0/users?`$filter=$filter&`$select=displayName,userPrincipalName,mail,accountEnabled&`$top=2"
        $resp = Invoke-RestMethod -Method Get -Uri $uri -Headers $RestHeaders -ErrorAction Stop
        $matches = @($resp.value)
        if ($matches.Count -gt 0) {
            $u = $matches[0]
            return [pscustomobject]@{
                UserPrincipalName = $u.userPrincipalName
                DisplayName       = $u.displayName
                Mail              = $u.mail
                AccountEnabled    = [bool]$u.accountEnabled
            }
        }
    }
    else {
        $matches = @(Get-MgUser -Filter "mail eq '$escaped'" -Property $selectProps -Top 2 -ErrorAction Stop)
        if ($matches.Count -gt 0) {
            $u = $matches[0]
            return [pscustomobject]@{
                UserPrincipalName = $u.UserPrincipalName
                DisplayName       = $u.DisplayName
                Mail              = $u.Mail
                AccountEnabled    = [bool]$u.AccountEnabled
            }
        }
    }

    return $null
}

# Install required Microsoft Graph modules only if not already installed
foreach ($moduleName in @("Microsoft.Graph.Authentication", "Microsoft.Graph.Users")) {
    if (-not (Get-Module -ListAvailable -Name $moduleName)) {
        Install-Module $moduleName -Scope CurrentUser -Force -ErrorAction Stop
    }
}

Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
Import-Module Microsoft.Graph.Users -ErrorAction Stop

$useDirectRest = $false
$directAccessToken = $null

# Connect to Microsoft Graph (avoid re-prompting if already connected with User.Read.All)
$context = Get-MgContext
if (-not $context -or ($context.Scopes -notcontains "User.Read.All")) {
    try {
        Connect-MgGraph -Scopes "User.Read.All" -NoWelcome -ErrorAction Stop
    }
    catch {
        $errText = "$($_.Exception.Message) $($_.ToString())"
        if ($errText -match "window handle|WAM|InteractiveBrowserCredential|writing to a listener|EventSourceException") {
            Write-Warning "Interactive WAM sign-in is unavailable in this PowerShell host. Falling back to device code authentication..."
            $directAccessToken = Get-GraphDeviceCodeAccessToken
            $secureToken = ConvertTo-SecureString $directAccessToken -AsPlainText -Force
            try {
                Connect-MgGraph -AccessToken $secureToken -NoWelcome -ErrorAction Stop
            }
            catch {
                $tokenErr = "$($_.Exception.Message) $($_.ToString())"
                if ($tokenErr -match "writing to a listener|EventSourceException") {
                    Write-Warning "Graph SDK listener error encountered; continuing via direct Microsoft Graph REST API."
                    $useDirectRest = $true
                }
                else {
                    throw
                }
            }
        }
        else {
            throw
        }
    }

    if (-not $useDirectRest) {
        $context = Get-MgContext
        if (-not $context) {
            throw "Microsoft Graph authentication failed. Aborting script."
        }
    }
}

$inputCsv = "C:\Temp\users.csv"
$outputCsv = "C:\Temp\disabled_check_result.csv"

if (-not (Test-Path -LiteralPath $inputCsv)) {
    throw "Input file not found: $inputCsv"
}

$csvData = Resolve-CsvUsersAndColumn -CsvPath $inputCsv
$users = $csvData.Rows
if ($users.Count -eq 0) {
    Write-Warning "No rows found in $inputCsv."
    return
}

$upnColumn = $csvData.ColumnName
Write-Host "Reading '$upnColumn' from $inputCsv ($($users.Count) rows)..." -ForegroundColor Cyan

$restHeaders = if ($useDirectRest) { @{ Authorization = "Bearer $directAccessToken" } } else { $null }

$result = foreach ($u in $users) {
    $rawVal = $u.$upnColumn
    $upn = if ($null -ne $rawVal) { $rawVal.ToString().Trim() } else { "" }

    if ([string]::IsNullOrWhiteSpace($upn)) {
        [pscustomobject]@{
            InputUPN       = ""
            UPN            = ""
            DisplayName    = ""
            AccountEnabled = ""
            Status         = "Skipped (empty UPN)"
        }
        continue
    }

    try {
        $r = Find-GraphUser -Identifier $upn -UseDirectRest $useDirectRest -RestHeaders $restHeaders
        if ($null -ne $r) {
            [pscustomobject]@{
                InputUPN       = $upn
                UPN            = $r.UserPrincipalName
                DisplayName    = $r.DisplayName
                AccountEnabled = $r.AccountEnabled
                Status         = if ($r.AccountEnabled) { "STILL ENABLED" } else { "Disabled" }
            }
        }
        else {
            [pscustomobject]@{
                InputUPN       = $upn
                UPN            = $upn
                DisplayName    = ""
                AccountEnabled = ""
                Status         = "Not found (deleted / wrong UPN)"
            }
        }
    }
    catch {
        [pscustomobject]@{
            InputUPN       = $upn
            UPN            = $upn
            DisplayName    = ""
            AccountEnabled = ""
            Status         = "Error: $($_.Exception.Message)"
        }
    }
}

$outputDir = Split-Path -Parent $outputCsv
if ($outputDir -and -not (Test-Path -LiteralPath $outputDir)) {
    New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
}

$result | Export-Csv -LiteralPath $outputCsv -NoTypeInformation -Encoding UTF8
$result | Group-Object Status | Select-Object Name, Count
