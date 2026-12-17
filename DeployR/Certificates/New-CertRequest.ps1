<#
.SYNOPSIS
  DeployR client step 1 of 3 (Run PowerShell script, from a content item).
  Creates the key pair and certificate request on this computer and hands the
  request to the server-side step in the CertRequestB64 variable.

.DESCRIPTION
  Creates a certificate request from a standalone CA. RootCA should be installed
  prior to generating the request and can be added to the DeployR root certificates
  content item that gets injected into the boot image.

  Optional task sequence variable:
    CertSubject   default: CN=<FQDN of this computer>

  Run in full Windows (after the OS is applied), not WinPE, so the private key
  lands in the installed OS's machine store.

.NOTES
    Author: Mike Terrill/Dan Pfennig/2Pint Software
    Date: December 17, 2026
    Version: 26.12.17
        
    Version history:
    26.12.17: Initial release
#>

$ErrorActionPreference = 'Stop'

$fqdn = [System.Net.Dns]::GetHostEntry('localhost').HostName
$subject = if (${TSEnv:CertSubject}) { ${TSEnv:CertSubject} } else { "CN=$fqdn" }

$work = Join-Path $env:ProgramData 'DeployRCert'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$inf = Join-Path $work 'request.inf'
$req = Join-Path $work 'request.req'
Remove-Item $req -ErrorAction SilentlyContinue

# A standalone CA has no templates: EKUs and SAN must be in the request.
@"
[Version]
Signature="`$Windows NT`$"

[NewRequest]
Subject = "$subject"
KeyLength = 2048
KeySpec = 1
KeyUsage = 0xA0
MachineKeySet = TRUE
Exportable = FALSE
ProviderName = "Microsoft RSA SChannel Cryptographic Provider"
RequestType = PKCS10
HashAlgorithm = SHA256

[EnhancedKeyUsageExtension]
OID = 1.3.6.1.5.5.7.3.2 ; Client Authentication
OID = 1.3.6.1.5.5.7.3.1 ; Server Authentication

[Extensions]
2.5.29.17 = "{text}"
_continue_ = "dns=$fqdn&"
_continue_ = "dns=$env:COMPUTERNAME"
"@ | Set-Content -Path $inf -Encoding ascii

& certreq.exe -new -q -machine $inf $req
if ($LASTEXITCODE -ne 0) { throw "certreq -new failed ($LASTEXITCODE)" }

# Pass the request as one line of base64 (no PEM header/footer, no line breaks).
$b64 = (Get-Content $req | Where-Object { $_ -notmatch '^-----' }) -join ''
${TSEnv:CertRequestB64} = $b64
Write-Host "Created request for $subject ($($b64.Length) base64 characters)"
