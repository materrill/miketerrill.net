<#
.SYNOPSIS
  DeployR step 2 of 3: Run server side script (DeployR Enterprise).
  Submits the client's request (CertRequestB64) to the standalone CA,
  approves/issues it with certutil -resubmit, and returns the issued
  certificate to the client in CertIssuedB64.

.DESCRIPTION
  Copy this file to the Scripts folder of the DeployR content location
  (default C:\ProgramData\2Pint Software\DeployR\Scripts).

  It runs on the DeployR server as the DeployR service account. That account
  needs:
    - "Request Certificates" on the CA
    - "Issue and Manage Certificates" on the CA (required for certutil -resubmit)
    - RPC access to the CA (TCP 135 + dynamic ports)

  Set the step's Timeout above $PendingWaitMinutes (for example 15).

  Variables returned to the client:
    CertIssuedB64   the issued certificate, base64 (empty on failure)
    CertRequestId   the CA's request ID
    CertStatus      Issued | Pending | Failed: <reason>

  DeployR sets any PSCustomObject @{ name; value } written to the pipeline as a
  client variable, so nothing else may be written to the pipeline here.

.NOTES
    Author: Mike Terrill/Dan Pfennig/2Pint Software
    Date: December 17, 2026
    Version: 26.12.17
        
    Version history:
    26.12.17: Initial release
#>
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

# ---- Settings: kept on the server so a client cannot choose the CA ----------
$CAConfig           = 'DeployR\2PintDemo-RootCA'
$PendingWaitMinutes = 10
# Only sign requests whose CN and DNS names end with this suffix. '' = no check.
$AllowedDnsSuffix   = '.2PintDemo.com'
# -----------------------------------------------------------------------------

$ErrorActionPreference = 'Stop'

function Out-ClientVariable([string]$Name, [string]$Value) {
    [PSCustomObject]@{ name = $Name; value = $Value }
}

function Write-Log([string]$Message) {
    Write-Information "Submit-CertRequest: $Message"
}

# Client variables arrive as "-Name value" pairs.
$vars = @{}
for ($i = 0; $i -lt $ExtraArgs.Count; $i += 2) {
    $vars[$ExtraArgs[$i].TrimStart('-')] = if ($i + 1 -lt $ExtraArgs.Count) { $ExtraArgs[$i + 1] } else { '' }
}

$work = Join-Path $env:TEMP ("DeployRCert_" + [guid]::NewGuid())
$requestId = ''

try {
    $b64 = $vars['CertRequestB64']
    if (-not $b64) { throw 'CertRequestB64 was not passed from the client.' }

    New-Item -ItemType Directory -Path $work | Out-Null
    $req = Join-Path $work 'request.req'
    $cer = Join-Path $work 'issued.cer'

    # Rebuild a PEM file certreq can read, and validate it is real base64.
    [void][Convert]::FromBase64String($b64)
    $pem = "-----BEGIN NEW CERTIFICATE REQUEST-----`r`n" +
           (($b64 -split '(.{64})' | Where-Object { $_ }) -join "`r`n") +
           "`r`n-----END NEW CERTIFICATE REQUEST-----`r`n"
    Set-Content -Path $req -Value $pem -Encoding ascii -NoNewline

    # Check the names in the request before sending it to the CA.
    if ($AllowedDnsSuffix) {
        $dump = & certutil.exe -dump $req 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "certutil could not read the request: $dump" }
        $names = @()
        $names += [regex]::Matches($dump, 'CN=([^\s,]+)')       | ForEach-Object { $_.Groups[1].Value }
        $names += [regex]::Matches($dump, 'DNS Name=([^\s,]+)') | ForEach-Object { $_.Groups[1].Value }
        Write-Log "Names in request: $($names -join ', ')"
        if (-not $names) { throw 'No CN or DNS name found in the request.' }
        $bad = $names | Where-Object {
            -not $_.EndsWith($AllowedDnsSuffix, [StringComparison]::OrdinalIgnoreCase) -and $_ -match '\.'
        }
        if ($bad) { throw "Request contains names outside ${AllowedDnsSuffix}: $($bad -join ', ')" }
        
    }

    # Submit the request (standalone CA will leave it pending).
    $out = & certreq.exe -submit -q -config $CAConfig $req $cer 2>&1 | Out-String
    Write-Log $out
    if ($out -match 'RequestId:\s*"?(\d+)') { $requestId = $Matches[1] }
    if (-not $requestId) { throw "No RequestId in certreq -submit output: $out" }

    # Approve/issue the pending request.
    Write-Log "Resubmitting request $requestId for issuance"
    $resubmitOut = & certutil.exe -resubmit -config $CAConfig $requestId 2>&1 | Out-String
    Write-Log $resubmitOut
    if ($LASTEXITCODE -ne 0) {
        throw "certutil -resubmit failed for request ${requestId}: $resubmitOut"
    }

    # Retrieve the issued certificate (retry briefly in case of timing).
    $deadline = (Get-Date).AddMinutes($PendingWaitMinutes)
    while (-not (Test-Path $cer) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
        $out = & certreq.exe -retrieve -f -q -config $CAConfig $requestId $cer 2>&1 | Out-String
        Write-Log $out
        if ($out -match 'denied') { throw "CA denied request ${requestId}: $out" }
    }

    if (-not (Test-Path $cer)) {
        Write-Log "Request $requestId not issued after $PendingWaitMinutes minutes"
        Out-ClientVariable 'CertIssuedB64' ''
        Out-ClientVariable 'CertRequestId' $requestId
        Out-ClientVariable 'CertStatus'    'Pending'
        return
    }

    $issued = (Get-Content $cer | Where-Object { $_ -notmatch '^-----' }) -join ''
    Write-Log "Request $requestId issued"
    Out-ClientVariable 'CertIssuedB64' $issued
    Out-ClientVariable 'CertRequestId' $requestId
    Out-ClientVariable 'CertStatus'    'Issued'
}
catch {
    Write-Error "Submit-CertRequest failed: $_" -ErrorAction Continue
    Out-ClientVariable 'CertIssuedB64' ''
    Out-ClientVariable 'CertRequestId' $requestId
    Out-ClientVariable 'CertStatus'    "Failed: $($_.Exception.Message)"
}
finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
