<#
.SYNOPSIS
    PowerShell script to read license keys from TS variables and write them to a .reg file or directly to the registry.
.DESCRIPTION
    This script reads license keys from TS variables and writes them either to a 2PintLicenseKeys.reg file
    or directly to the registry based on the selected parameter set.
    It verifies the write and handles common errors.
.NOTES
    Author: Mike Terrill/2Pint Software
    Date: December 10, 2026
    Version: 26.12.10
    Requires: Administrative privileges, 64-bit Windows

    Version history:
    26.07.30: Initial release
    26.08.26: Added support for 2PXE and iPXE Anywhere Web Service license keys.
    26.12.10: Added -File and -Registry output modes.
#>

[CmdletBinding()]
param(
    [Parameter(ParameterSetName = 'File')]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = 'C:\',

    [Parameter(Mandatory = $true, ParameterSetName = 'File')]
    [switch]$File,

    [Parameter(Mandatory = $true, ParameterSetName = 'Registry')]
    [switch]$Registry
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-IsAdministrator {
    $currentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentIdentity)

    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Resolve-RegFilePath {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $trimmedPath = $Path.Trim()
    $looksLikeFile = [System.IO.Path]::GetExtension($trimmedPath) -ieq '.reg'

    if ($looksLikeFile) {
        $directoryPath = Split-Path -Path $trimmedPath -Parent
        if ([string]::IsNullOrWhiteSpace($directoryPath)) {
            $directoryPath = (Get-Location).Path
        }

        return [pscustomobject]@{
            DirectoryPath = $directoryPath
            FilePath      = $trimmedPath
        }
    }

    return [pscustomobject]@{
        DirectoryPath = $trimmedPath
        FilePath      = Join-Path -Path $trimmedPath -ChildPath '2PintLicenseKeys.reg'
    }
}

function Write-LicenseKeysToRegistry {
    param(
        [Parameter(Mandatory)]
        [string]$StifleRKey,

        [Parameter(Mandatory)]
        [string]$DeployRKey,

        [Parameter(Mandatory)]
        [string]$TwoPXEKey,

        [Parameter(Mandatory)]
        [string]$iPXEWSKey
    )

    if (-not [Environment]::Is64BitOperatingSystem) {
        throw 'This script requires a 64-bit version of Windows.'
    }

    if (-not [Environment]::Is64BitProcess) {
        throw 'Run this script in a 64-bit PowerShell session.'
    }

    if (-not (Test-IsAdministrator)) {
        throw 'Administrative privileges are required to write to the registry.'
    }

    $stifleRPath = 'HKLM:\SOFTWARE\2Pint Software\StifleR\Server\GeneralSettings'
    $twoPXEPath = 'HKLM:\SOFTWARE\2Pint Software\2PXE\GeneralSettings'
    $ipxeWsPath = 'HKLM:\SOFTWARE\2Pint Software\iPXE Anywhere Web Service\GeneralSettings'

    New-Item -Path $stifleRPath -Force | Out-Null
    New-Item -Path $twoPXEPath -Force | Out-Null
    New-Item -Path $ipxeWsPath -Force | Out-Null

    $licenseKeysValue = '["' + $StifleRKey + '","' + $DeployRKey + '","' + $TwoPXEKey + '","' + $iPXEWSKey + '"]'

    Set-ItemProperty -Path $stifleRPath -Name 'LicenseKeys' -Value $licenseKeysValue -Type String
    Set-ItemProperty -Path $twoPXEPath -Name 'LicenseKey' -Value $TwoPXEKey -Type String
    Set-ItemProperty -Path $ipxeWsPath -Name 'LicenseKey' -Value $iPXEWSKey -Type String

    $writtenLicenseKeys = (Get-ItemProperty -Path $stifleRPath -Name 'LicenseKeys' -ErrorAction Stop).LicenseKeys
    $writtenTwoPXEKey = (Get-ItemProperty -Path $twoPXEPath -Name 'LicenseKey' -ErrorAction Stop).LicenseKey
    $writtenIPXEWSKey = (Get-ItemProperty -Path $ipxeWsPath -Name 'LicenseKey' -ErrorAction Stop).LicenseKey

    if ($writtenLicenseKeys -ne $licenseKeysValue) {
        throw "Registry verification failed for StifleR LicenseKeys at $stifleRPath"
    }

    if ($writtenTwoPXEKey -ne $TwoPXEKey) {
        throw "Registry verification failed for 2PXE LicenseKey at $twoPXEPath"
    }

    if ($writtenIPXEWSKey -ne $iPXEWSKey) {
        throw "Registry verification failed for iPXE Anywhere Web Service LicenseKey at $ipxeWsPath"
    }
}

try {
    $stifleRKey = [string]${tsenv:StifleRKey}
    $deployRKey = [string]${tsenv:DeployRKey}
    $twoPXEKey = [string]${tsenv:2PXEKey}
    $iPXEWSKey = [string]${tsenv:iPXEWSKey}

    if ([string]::IsNullOrWhiteSpace($stifleRKey)) {
        throw "Task sequence variable 'StifleRKey' is missing or empty."
    }

    if ([string]::IsNullOrWhiteSpace($deployRKey)) {
        throw "Task sequence variable 'DeployRKey' is missing or empty."
    }

    if ([string]::IsNullOrWhiteSpace($twoPXEKey)) {
        throw "Task sequence variable '2PXEKey' is missing or empty."
    }

    if ([string]::IsNullOrWhiteSpace($iPXEWSKey)) {
        throw "Task sequence variable 'iPXEWSKey' is missing or empty."
    }

    $stifleRKey = $stifleRKey.Trim()
    $deployRKey = $deployRKey.Trim()
    $twoPXEKey = $twoPXEKey.Trim()
    $iPXEWSKey = $iPXEWSKey.Trim()

    if ($PSCmdlet.ParameterSetName -eq 'Registry') {
        Write-LicenseKeysToRegistry -StifleRKey $stifleRKey -DeployRKey $deployRKey -TwoPXEKey $twoPXEKey -iPXEWSKey $iPXEWSKey
        Write-Host 'Successfully wrote license keys directly to the registry.' -ForegroundColor Green
        exit 0
    }

    $resolvedPaths = Resolve-RegFilePath -Path $OutputPath
    if (-not (Test-Path -Path $resolvedPaths.DirectoryPath -PathType Container)) {
        New-Item -Path $resolvedPaths.DirectoryPath -ItemType Directory -Force | Out-Null
    }

    $licenseKeysValue = '"[' + (($stifleRKey, $deployRKey, $twoPXEKey, $iPXEWSKey | ForEach-Object { '\"' + $_ + '\"' }) -join ',') + ']"'
    $fileContent = @(
        'Windows Registry Editor Version 5.00'
        ''
        '[HKEY_LOCAL_MACHINE\SOFTWARE\2Pint Software\StifleR\Server\GeneralSettings]'
        '"LicenseKeys"=' + $licenseKeysValue
        ''
        '[HKEY_LOCAL_MACHINE\SOFTWARE\2Pint Software\2PXE\GeneralSettings]'
        '"LicenseKey"="' + $twoPXEKey + '"'
        ''
        '[HKEY_LOCAL_MACHINE\SOFTWARE\2Pint Software\iPXE Anywhere Web Service\GeneralSettings]'
        '"LicenseKey"="' + $iPXEWSKey + '"'
    )

    Set-Content -Path $resolvedPaths.FilePath -Value $fileContent -Encoding ASCII -Force

    if (-not (Test-Path -Path $resolvedPaths.FilePath -PathType Leaf)) {
        throw "The registry file was not created: $($resolvedPaths.FilePath)"
    }

    $writtenContent = Get-Content -Path $resolvedPaths.FilePath -Encoding ASCII
    if (($writtenContent -join "`r`n") -ne ($fileContent -join "`r`n")) {
        throw "The registry file content verification failed: $($resolvedPaths.FilePath)"
    }

    Write-Host "Successfully wrote license keys to $($resolvedPaths.FilePath)" -ForegroundColor Green
    exit 0
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}

