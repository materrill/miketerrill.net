<#
.SYNOPSIS
  DeployR client step 3 of 3 (Run PowerShell script).

.DESCRIPTION
  Installs the certificate the server-side step returned in CertIssuedB64 and
  pairs it with the private key step 1 created.

.NOTES
    Author: Mike Terrill/Dan Pfennig/2Pint Software
    Date: December 17, 2026
    Version: 26.12.17
        
    Version history:
    26.12.17: Initial release
#>

$ErrorActionPreference = 'Stop'

$status = ${TSEnv:CertStatus}
$b64    = ${TSEnv:CertIssuedB64}
$id     = ${TSEnv:CertRequestId}

if ($status -ne 'Issued' -or -not $b64) {
    if ($status -eq 'Pending') {
        throw "Request $id is still pending on the CA. Issue it (certsrv.msc > Pending Requests) or set the CA to auto-issue, then rerun."
    }
    throw "The server-side step did not return a certificate. CertStatus: '$status'"
}

$work = Join-Path $env:ProgramData 'DeployRCert'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$cer = Join-Path $work 'issued.cer'
[IO.File]::WriteAllBytes($cer, [Convert]::FromBase64String($b64))

& certreq.exe -accept -q -machine $cer
if ($LASTEXITCODE -ne 0) { throw "certreq -accept failed ($LASTEXITCODE)" }

$thumb = (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $cer).Thumbprint
${TSEnv:CertThumbprint} = $thumb
Write-Host "Installed certificate $thumb (request $id) in LocalMachine\My"

# Clear the large hand-off values and the working folder.
${TSEnv:CertRequestB64} = ''
${TSEnv:CertIssuedB64}  = ''
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
 
