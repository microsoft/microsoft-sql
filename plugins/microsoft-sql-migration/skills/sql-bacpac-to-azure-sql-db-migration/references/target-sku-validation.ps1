# Copyright (c) Microsoft Corporation.
# Licensed under the MIT license.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ApprovedTargetSkuCatalog {
  param(
    [string] $Path = (Join-Path $PSScriptRoot `
      'azure-sql-db-vcore-sku-limits.json')
  )

  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "Approved target SKU catalog '$Path' was not found."
  }
  $document = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
  try {
    $sourceUpdatedAt = [DateTimeOffset]::Parse(
      [string] $document.SourceUpdatedAt,
      [Globalization.CultureInfo]::InvariantCulture,
      [Globalization.DateTimeStyles]::AssumeUniversal
    ).ToUniversalTime().ToString(
      'yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture
    )
  } catch {
    throw "Approved target SKU catalog '$Path' has an invalid SourceUpdatedAt timestamp."
  }
  if ($document.SchemaVersion -ne 1 -or
      $document.Source -cne 'https://learn.microsoft.com/en-us/azure/azure-sql/database/resource-limits-vcore-single-databases?view=azuresql' -or
      $document.SourceDate -cne '2026-03-09' -or
      $sourceUpdatedAt -cne '2026-04-10T17:39:00Z' -or
      @($document.Entries).Count -eq 0) {
    throw "Approved target SKU catalog '$Path' has an unsupported or incomplete schema."
  }

  $stableDefinitions = @{
    'GP_Gen5_{0}' = [pscustomobject]@{
      ServiceType = 'GeneralPurpose'; Objective = 'Provisioned - standard-series (Gen5)'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 80, 128)
      MaxSizes = @(1024, 1024, 1536, 2048, 2048, 3072, 3072, 3072, 3072, 3072, 4096, 4096, 4096, 4096, 4096)
    }
    'GP_S_Gen5_{0}' = [pscustomobject]@{
      ServiceType = 'GeneralPurpose'; Objective = 'Serverless - standard-series (Gen5)'
      VCores = @(1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 80)
      MaxSizes = @(512, 1024, 1024, 1024, 2048, 2048, 3072, 3072, 3072, 3072, 3072, 4096, 4096, 4096, 4096)
    }
    'GP_DC_{0}' = [pscustomobject]@{
      ServiceType = 'GeneralPurpose'; Objective = 'Provisioned - DC-series'
      VCores = @(2, 4, 6, 8)
      MaxSizes = @(1024, 1536, 3072, 3072)
    }
    'BC_Gen5_{0}' = [pscustomobject]@{
      ServiceType = 'BusinessCritical'; Objective = 'Provisioned - standard-series (Gen5)'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 80, 128)
      MaxSizes = @(1024, 1024, 1536, 2048, 2048, 3072, 3072, 3072, 3072, 3072, 4096, 4096, 4096, 4096, 4096)
    }
    'BC_DC_{0}' = [pscustomobject]@{
      ServiceType = 'BusinessCritical'; Objective = 'Provisioned - DC-series'
      VCores = @(2, 4, 6, 8)
      MaxSizes = @(768, 768, 768, 768)
    }
    'HS_Gen5_{0}' = [pscustomobject]@{
      ServiceType = 'Hyperscale'; Objective = 'Provisioned - standard-series (Gen5)'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 80)
      MaxSizes = @(131072) * 14
    }
    'HS_S_Gen5_{0}' = [pscustomobject]@{
      ServiceType = 'Hyperscale'; Objective = 'Serverless - standard-series (Gen5)'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 80)
      MaxSizes = @(131072) * 14
    }
    'HS_DC_{0}' = [pscustomobject]@{
      ServiceType = 'Hyperscale'; Objective = 'Provisioned - DC-series'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 32, 40)
      MaxSizes = @(131072) * 12
    }
    'HS_PRMS_{0}' = [pscustomobject]@{
      ServiceType = 'Hyperscale'; Objective = 'Provisioned - premium-series'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 64, 80, 128)
      MaxSizes = @(131072) * 16
    }
    'HS_MOPRMS_{0}' = [pscustomobject]@{
      ServiceType = 'Hyperscale'; Objective = 'Provisioned - premium-series memory optimized'
      VCores = @(2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32, 40, 64, 80)
      MaxSizes = @(131072) * 15
    }
  }
  if (@($document.Entries).Count -ne $stableDefinitions.Count) {
    throw "Approved target SKU catalog must contain exactly $($stableDefinitions.Count) stable entries."
  }

  foreach ($entry in @($document.Entries)) {
    foreach ($propertyName in @(
      'ServiceType', 'ServiceObjective', 'DatabaseServiceObjectiveTemplate',
      'AllowedVCores', 'DocumentedMaxDataSizeGBByVCore'
    )) {
      if (-not $entry.PSObject.Properties[$propertyName]) {
        throw "Approved target SKU catalog entry is missing '$propertyName'."
      }
    }
    $template = [string]$entry.DatabaseServiceObjectiveTemplate
    $definition = $stableDefinitions[$template]
    if (-not $definition) {
      throw "Approved target SKU catalog contains unsupported, preview, or unavailable family '$template'."
    }
    if (@($document.Entries | Where-Object {
          $_.DatabaseServiceObjectiveTemplate -ceq $template
        }).Count -ne 1) {
      throw "Approved target SKU catalog family '$template' is not unique."
    }
    if ($entry.ServiceType -cne $definition.ServiceType -or
        $entry.ServiceObjective -cne $definition.Objective -or
        (@($entry.AllowedVCores) -join ',') -cne
          (@($definition.VCores) -join ',')) {
      throw "Approved target SKU catalog family '$template' does not match the published stable definition."
    }
    $limits = $entry.DocumentedMaxDataSizeGBByVCore
    foreach ($vCore in @($entry.AllowedVCores)) {
      $limitProperty = $limits.PSObject.Properties[[string][int]$vCore]
      if (-not $limitProperty -or [int]$limitProperty.Value -le 0) {
        throw "Approved target SKU '$($entry.ServiceObjective)' has no positive documented maximum data size for vCore '$vCore'."
      }
    }
    $actualMaxSizes = @($entry.AllowedVCores | ForEach-Object {
      [int]$limits.PSObject.Properties[[string][int]$_].Value
    })
    if (($actualMaxSizes -join ',') -cne
        (@($definition.MaxSizes) -join ',')) {
      throw "Approved target SKU catalog family '$template' does not match the published maximum data-size limits."
    }
    $limitKeys = @($limits.PSObject.Properties.Name | Sort-Object)
    $vCoreKeys = @($entry.AllowedVCores | ForEach-Object {
      [string][int]$_
    } | Sort-Object)
    if (($limitKeys -join ',') -cne ($vCoreKeys -join ',')) {
      throw "Approved target SKU '$($entry.ServiceObjective)' contains missing or unsupported vCore size limits."
    }
  }

  @($document.Entries)
}

function New-TargetConfigurationInputTracker {
  [pscustomobject]@{
    ServiceType = [pscustomobject]@{
      Status = 'Pending'
      Value = $null
      Options = @('GeneralPurpose', 'BusinessCritical', 'Hyperscale')
      DisplayOptions = @(
        [pscustomobject]@{ Label = 'General Purpose'; Value = 'GeneralPurpose' }
        [pscustomobject]@{ Label = 'Business Critical'; Value = 'BusinessCritical' }
        [pscustomobject]@{ Label = 'Hyperscale'; Value = 'Hyperscale' }
      )
    }
    ServiceObjective = [pscustomobject]@{
      Status = 'Blocked'
      Value = $null
      Options = @()
    }
    VCore = [pscustomobject]@{
      Status = 'Blocked'
      Value = $null
      Options = @()
      InputType = 'Integer'
    }
    MaximumSizeGB = [pscustomobject]@{
      Status = 'Blocked'
      Value = $null
      Options = @()
      InputType = 'Integer'
    }
  }
}

function Set-TargetConfigurationServiceType {
  param(
    [Parameter(Mandatory)] [object] $Tracker,
    [Parameter(Mandatory)] [object[]] $ApprovedCatalog,
    [Parameter(Mandatory)]
    [ValidateSet('GeneralPurpose', 'BusinessCritical', 'Hyperscale')]
    [string] $ServiceType
  )

  $objectives = @($ApprovedCatalog | Where-Object {
    $_.ServiceType -ceq $ServiceType
  } | ForEach-Object { [string] $_.ServiceObjective } | Sort-Object -Unique)
  if ($objectives.Count -eq 0) {
    throw "The approved catalog has no service objectives for '$ServiceType'."
  }

  $Tracker.ServiceType.Status = 'Complete'
  $Tracker.ServiceType.Value = $ServiceType
  $Tracker.ServiceObjective.Status = 'Pending'
  $Tracker.ServiceObjective.Value = $null
  $Tracker.ServiceObjective.Options = $objectives
  $Tracker.VCore.Status = 'Blocked'
  $Tracker.VCore.Value = $null
  $Tracker.VCore.Options = @()
  $Tracker.MaximumSizeGB.Status = 'Blocked'
  $Tracker.MaximumSizeGB.Value = $null
  $Tracker.MaximumSizeGB.Options = @()
  $Tracker
}

function Set-TargetConfigurationServiceObjective {
  param(
    [Parameter(Mandatory)] [object] $Tracker,
    [Parameter(Mandatory)] [object[]] $ApprovedCatalog,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()]
    [string] $ServiceObjective
  )

  if ($Tracker.ServiceType.Status -cne 'Complete') {
    throw 'Select the service type before selecting a service objective.'
  }
  if ($ServiceObjective -cnotin @($Tracker.ServiceObjective.Options)) {
    throw "Service objective '$ServiceObjective' is not an approved option for '$($Tracker.ServiceType.Value)'."
  }
  $matches = @($ApprovedCatalog | Where-Object {
    $_.ServiceType -ceq $Tracker.ServiceType.Value -and
    $_.ServiceObjective -ceq $ServiceObjective
  })
  if ($matches.Count -ne 1) {
    throw "Service objective '$ServiceObjective' is not a unique approved catalog entry."
  }
  $allowedVCoresProperty = $matches[0].PSObject.Properties['AllowedVCores']
  if (-not $allowedVCoresProperty) {
    throw "Approved service objective '$ServiceObjective' has no AllowedVCores list."
  }
  $allowedVCores = @($allowedVCoresProperty.Value | ForEach-Object { [int] $_ })
  if ($allowedVCores.Count -eq 0) {
    throw "Approved service objective '$ServiceObjective' has no selectable vCore values."
  }

  $Tracker.ServiceObjective.Status = 'Complete'
  $Tracker.ServiceObjective.Value = $ServiceObjective
  $Tracker.VCore.Status = 'Pending'
  $Tracker.VCore.Value = $null
  $Tracker.VCore.Options = $allowedVCores
  $Tracker.MaximumSizeGB.Status = 'Blocked'
  $Tracker.MaximumSizeGB.Value = $null
  $Tracker.MaximumSizeGB.Options = @()
  $Tracker
}

function Set-TargetConfigurationVCore {
  param(
    [Parameter(Mandatory)] [object] $Tracker,
    [Parameter(Mandatory)] [object[]] $ApprovedCatalog,
    [Parameter(Mandatory)] [ValidateRange(1, 128)]
    [int] $VCore
  )

  if ($Tracker.ServiceObjective.Status -cne 'Complete') {
    throw 'Select the service objective before entering vCore.'
  }
  if ($VCore -notin @($Tracker.VCore.Options)) {
    throw "vCore '$VCore' is not approved for '$($Tracker.ServiceObjective.Value)'. Allowed values: $($Tracker.VCore.Options -join ', ')."
  }
  $entry = @($ApprovedCatalog | Where-Object {
    $_.ServiceType -ceq $Tracker.ServiceType.Value -and
    $_.ServiceObjective -ceq $Tracker.ServiceObjective.Value
  })[0]
  $maximumSizesProperty =
    $entry.PSObject.Properties['DocumentedMaxDataSizeGBByVCore']
  if (-not $maximumSizesProperty) {
    throw "Approved service objective '$($Tracker.ServiceObjective.Value)' has no DocumentedMaxDataSizeGBByVCore map."
  }
  $maximumSizesByVCore = $maximumSizesProperty.Value
  $vCoreProperty = $maximumSizesByVCore.PSObject.Properties[[string]$VCore]
  $maximumSizes = @(if ($vCoreProperty) {
    @([int]$vCoreProperty.Value)
  } else { @() })
  if ($maximumSizes.Count -eq 0) {
    throw "Approved service objective '$($Tracker.ServiceObjective.Value)' has no documented maximum size for vCore '$VCore'."
  }

  $Tracker.VCore.Status = 'Complete'
  $Tracker.VCore.Value = $VCore
  # Apply the one published resource-limit ceiling for this SKU/vCore directly.
  $Tracker.MaximumSizeGB.Status = 'Complete'
  $Tracker.MaximumSizeGB.Value = $maximumSizes[0]
  $Tracker.MaximumSizeGB.Options = $maximumSizes
  $Tracker
}

function Resolve-ApprovedTargetSkuSelection {
  param(
    [Parameter(Mandatory)] [object[]] $ApprovedCatalog,
    [Parameter(Mandatory)]
    [ValidateSet('GeneralPurpose', 'BusinessCritical', 'Hyperscale')]
    [string] $ServiceType,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()]
    [string] $ServiceObjective,
    [Parameter(Mandatory)] [ValidateRange(1, 128)]
    [int] $VCore,
    [Parameter(Mandatory)] [ValidateRange(1, 2147483647)]
    [int] $MaximumSizeGB
  )

  if ($ApprovedCatalog.Count -eq 0) {
    throw 'The approved target SKU catalog is empty.'
  }
  $catalogMatches = @($ApprovedCatalog | Where-Object {
    $_.ServiceType -ceq $ServiceType -and
    $_.ServiceObjective -ceq $ServiceObjective
  })
  if ($catalogMatches.Count -ne 1) {
    throw "Service objective '$ServiceObjective' is not a unique approved catalog entry for '$ServiceType'."
  }
  $entry = $catalogMatches[0]
  $allowedVCoresProperty = $entry.PSObject.Properties['AllowedVCores']
  if (-not $allowedVCoresProperty -or
      $VCore -notin @($allowedVCoresProperty.Value | ForEach-Object { [int] $_ })) {
    throw "vCore '$VCore' is not approved for '$ServiceObjective'."
  }
  $maximumSizesProperty =
    $entry.PSObject.Properties['DocumentedMaxDataSizeGBByVCore']
  if (-not $maximumSizesProperty) {
    throw "Approved catalog entry '$ServiceObjective' has no DocumentedMaxDataSizeGBByVCore map."
  }
  $maximumSizesByVCore = $maximumSizesProperty.Value
  $vCoreProperty = $maximumSizesByVCore.PSObject.Properties[[string]$VCore]
  $allowedMaximumSizesGB = if ($vCoreProperty) {
    @([int]$vCoreProperty.Value)
  } else { @() }
  if ($MaximumSizeGB -notin $allowedMaximumSizesGB) {
    throw "Maximum size '$MaximumSizeGB GB' is not approved for '$ServiceObjective'. Allowed values: $($allowedMaximumSizesGB -join ', ') GB."
  }
  $templateProperty =
    $entry.PSObject.Properties['DatabaseServiceObjectiveTemplate']
  if (-not $templateProperty -or
      [string]::IsNullOrWhiteSpace([string]$templateProperty.Value) -or
      [string]$templateProperty.Value -cnotmatch '\{0\}') {
    throw "Approved catalog entry '$ServiceObjective' has no valid DatabaseServiceObjectiveTemplate."
  }
  $databaseServiceObjective =
    [string]::Format([string]$templateProperty.Value, $VCore)
  $expectedPrefix = switch ($ServiceType) {
    'GeneralPurpose' { 'GP_' }
    'BusinessCritical' { 'BC_' }
    'Hyperscale' { 'HS_' }
  }
  if (-not $databaseServiceObjective.StartsWith(
      $expectedPrefix,
      [StringComparison]::OrdinalIgnoreCase
    )) {
    throw "Resolved database service objective '$databaseServiceObjective' does not belong to service type '$ServiceType'."
  }

  [pscustomobject]@{
    ServiceType = $ServiceType
    ServiceObjective = $ServiceObjective
    VCore = $VCore
    MaximumSizeGB = $MaximumSizeGB
    DatabaseEdition = $ServiceType
    DatabaseServiceObjective = $databaseServiceObjective
  }
}

function Complete-TargetConfiguration {
  param(
    [Parameter(Mandatory)] [object] $Tracker,
    [Parameter(Mandatory)] [object[]] $ApprovedCatalog
  )

  $incompleteInputs = @(
    'ServiceType', 'ServiceObjective', 'VCore', 'MaximumSizeGB' |
      Where-Object { $Tracker.$_.Status -cne 'Complete' }
  )
  if ($incompleteInputs.Count -gt 0) {
    throw "Target configuration is incomplete. Complete: $($incompleteInputs -join ', ')."
  }

  Resolve-ApprovedTargetSkuSelection `
    -ApprovedCatalog $ApprovedCatalog `
    -ServiceType $Tracker.ServiceType.Value `
    -ServiceObjective $Tracker.ServiceObjective.Value `
    -VCore $Tracker.VCore.Value `
    -MaximumSizeGB $Tracker.MaximumSizeGB.Value
}

# SIG # Begin signature block
# MIInKgYJKoZIhvcNAQcCoIInGzCCJxcCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCCk9jaHqr/G4iru
# DDIQqLFko6/GHcCOeHoZJN+s8xN1KqCCDLowggX1MIID3aADAgECAhMzAAACHU0Z
# yE7XD1dIAAAAAAIdMA0GCSqGSIb3DQEBCwUAMFcxCzAJBgNVBAYTAlVTMR4wHAYD
# VQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xKDAmBgNVBAMTH01pY3Jvc29mdCBD
# b2RlIFNpZ25pbmcgUENBIDIwMjQwHhcNMjYwNDE2MTg1OTQzWhcNMjcwNDE1MTg1
# OTQzWjB0MQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGluZ3RvbjEQMA4GA1UE
# BxMHUmVkbW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMR4wHAYD
# VQQDExVNaWNyb3NvZnQgQ29ycG9yYXRpb24wggEiMA0GCSqGSIb3DQEBAQUAA4IB
# DwAwggEKAoIBAQDQvewXxx9gZZFC6Ys1WBay8BJ8kGA4JQnH5CMafqOASlTpK9H8
# o5ZXTXt0caVQTNMUPt445wXYD+dFtaKWTwDn1I52oUSrC9vJin1Gsqt+zyKJL5Dg
# 3eQXbQNR61DmMy20GLTIO3SFed9Rfi/ophgCLGFLDR3r0KvHjwMb/jYWS0celV/4
# Lz27LfAekm8v9E5IXaeiXbAUYZKK090n4CVl3JBtbN+9DtI9SNu/yjvozW52/u7R
# X/Ttpa/KDlpuokZ+Zcbvmtd9ur9gFLvZzh41o9MsE/clQtdaFWGvuo6Jua/ntpgk
# ey3E5/vBFe+MJPG6phdnuo6r57ZudCudiI1bAgMBAAGjggGbMIIBlzAOBgNVHQ8B
# Af8EBAMCB4AwHwYDVR0lBBgwFgYKKwYBBAGCN0wIAQYIKwYBBQUHAwMwHQYDVR0O
# BBYEFH6QuMwqcPG0hQlQ6c5jCtTTLrVeMEUGA1UdEQQ+MDykOjA4MR4wHAYDVQQL
# ExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xFjAUBgNVBAUTDTIzMDAxMis1MDc1NTkw
# HwYDVR0jBBgwFoAUf1k/VCHarU/vBeXmo9ctBpQSCDEwYAYDVR0fBFkwVzBVoFOg
# UYZPaHR0cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0
# JTIwQ29kZSUyMFNpZ25pbmclMjBQQ0ElMjAyMDI0LmNybDBtBggrBgEFBQcBAQRh
# MF8wXQYIKwYBBQUHMAKGUWh0dHA6Ly93d3cubWljcm9zb2Z0LmNvbS9wa2lvcHMv
# Y2VydHMvTWljcm9zb2Z0JTIwQ29kZSUyMFNpZ25pbmclMjBQQ0ElMjAyMDI0LmNy
# dDAMBgNVHRMBAf8EAjAAMA0GCSqGSIb3DQEBCwUAA4ICAQBKTbYOjzwTG/DXGaz9
# s6+fQeaTtDcFmMY+5UyVFCyj7Pv+5i37qfX8lSL/tBIfYQfWsMuBQlfZurJD6r4H
# VJ2CeH+1fgiq8dcHdVKoZ3Sa2qXoX3cq9iS8cVb06B7+5/XJ7I0OxHH9fDsvJ3T3
# w5V/ZtAIFmLrl+P0CtG+92uzRsn0nTbdFjOkLMLWPLAU3THohKRlSEMgFJpPkm5n
# 5UAZ35xX6FWCrDLsSKb555bTifwa8mJBwdlof0bmfYidH+dxZ1FdDxvLnNl9zeKs
# A4kejaaIqqIPguhwAti5Ql7BlTNoJNwxCvBmqW2MQLnCkYN/VVUsR3V2x/rcTNzo
# Bf/Z/SpROvdaA2ZOOd1uioXJt3tdLQ7vHpqpib0KfWr/FWXW10q38VxfCnRQBqzb
# SuztR7nEMuzX7Ck+B/XaPDXd1qh72+QYyB0Z2VzWmO9zsnb9Uq/dwu8LGeQqnyu6
# 7SDGACvnXii2fb9+US492VTnXSnFKyqwgzUyFMtZK1/sHYTv6bG4TtQUygQxTN+Z
# V+aJIlKO2MqZ7bKrAnOzS9m6NgoTdWOq11bTOZwKlIEV/EhV9SWkDmdpR/hPPT2v
# 6TEj4F8PT/zHjRezIU5c/DGlt/VhY/pK0XkJtEyMmmS1BMtjU/rqBZVMIm3dnxQs
# /TBByr+Cf8Z1r7aifQVQ+WSqzjCCBr0wggSloAMCAQICEzMAAAA5O7Y3Gb8GHWcA
# AAAAADkwDQYJKoZIhvcNAQEMBQAwgYgxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpX
# YXNoaW5ndG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYDVQQKExVNaWNyb3NvZnQg
# Q29ycG9yYXRpb24xMjAwBgNVBAMTKU1pY3Jvc29mdCBSb290IENlcnRpZmljYXRl
# IEF1dGhvcml0eSAyMDExMB4XDTI0MDgwODIwNTQxOFoXDTM2MDMyMjIyMTMwNFow
# VzELMAkGA1UEBhMCVVMxHjAcBgNVBAoTFU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjEo
# MCYGA1UEAxMfTWljcm9zb2Z0IENvZGUgU2lnbmluZyBQQ0EgMjAyNDCCAiIwDQYJ
# KoZIhvcNAQEBBQADggIPADCCAgoCggIBANgBnB7jOMeqlRYHNa265v4IY9fH8TKh
# emHfPINe1gpLaV3dhg324WwH06LcHbpnsBukCDNitryo0dtS/EW6I/yEL/bLSY8h
# KpbfQuWusBPr9qazYcDxCW/qnjb5JsI1s8bNOg3bVATvQVL4tcf03aTycsz8QeCd
# M0l/yHRObJ9QqazM1r6VPEOJ7LL+uEEb73w6QCuhs89a1uv1zerOYMnsneRRwCbp
# yW11IcggU0cRKDDq1pjVJzIbIF6+oiXXbReOsgeI8zu1FyQfK0fVkaya8SmVHQ/t
# Of23mZ4W9k0Ri22QW9p3UgSC5OUDktKxxcCmGL6tXLfOGSWHIIV4YrTJTT6PNty5
# REojHJuZHArkF9VnHTERWoTjAzfI3kP+5b4alUdhgAZ7ttOu1bVnXfHaqPYl2rPs
# 20ji03LOVWsh/radgE17es5hL+t6lV0eVHrVhsssROWJuz2MXMCt7iw7lFPG9LXK
# Gjsmonn2gotGdHIuEg5JnJMJVmixd5LRlkmgYRZKzhxSCwyoGIq0PhaA7Y+VPct5
# pCHkijcIIDm0nlkK+0KyepolcqGm0T/GYQRMhHJlGOOmVQop36wUVUYklUy++vDW
# eEgEo4s7hxN6mIbf2MSIQ/iIfMZgJxC69oukMUXCrOC3SkE/xIkgpfl22MM1itkZ
# 35nNXkMolU1lAgMBAAGjggFOMIIBSjAOBgNVHQ8BAf8EBAMCAYYwEAYJKwYBBAGC
# NxUBBAMCAQAwHQYDVR0OBBYEFH9ZP1Qh2q1P7wXl5qPXLQaUEggxMBkGCSsGAQQB
# gjcUAgQMHgoAUwB1AGIAQwBBMA8GA1UdEwEB/wQFMAMBAf8wHwYDVR0jBBgwFoAU
# ci06AjGQQ7kUBU7h6qfHMdEjiTQwWgYDVR0fBFMwUTBPoE2gS4ZJaHR0cDovL2Ny
# bC5taWNyb3NvZnQuY29tL3BraS9jcmwvcHJvZHVjdHMvTWljUm9vQ2VyQXV0MjAx
# MV8yMDExXzAzXzIyLmNybDBeBggrBgEFBQcBAQRSMFAwTgYIKwYBBQUHMAKGQmh0
# dHA6Ly93d3cubWljcm9zb2Z0LmNvbS9wa2kvY2VydHMvTWljUm9vQ2VyQXV0MjAx
# MV8yMDExXzAzXzIyLmNydDANBgkqhkiG9w0BAQwFAAOCAgEAFJQfOChP7onn6fLI
# MKrSlN1WYKwDFgAddymOUO3FrM8d7B/W/iQ6DxXsDn7D5W4wMwYeLystcEqfkjz4
# NURRgazyMu5yRzQh4LqjA4tStTcJh1opExo7nn5PuPBYnbu0+THSuVHTe0VTTPVh
# ily/piFrDo3axQ9P4C+Ol5yet+2gTfekICS5xS+cYfSIvgn0JksVBVMYVI5QFu/q
# hnLhsEFEUzG8fvv0hjgkO+lkpV9ty6GkN4vdnd7ya6Q6aR9y34aiM1qmxaxBi6OU
# nyNl6fkuun/diTFnYDLTppOkr/mg5WSfCiDVMNCxtj4wPKC5OmHm1DQIt/MNokbb
# H3UGsFP1QbzsLocuSqLCvH09Io3fDPTmscR9Y75G4qX7RTX8AdBPo0I6OEojf39z
# uFZt0qOHm65YWQE69cZM2ueE1MB05dNNgHK9gTE7zKvK/fg8B2qjW88MT/WF5V5u
# vZGtqa9FSL2RazArA+rDPuf6JGYz4HpgMZHB4S6szWSKYBv0VisCzfxgeU+dquXW
# 9bd0auYlOB58DPcOYKdc3Se94g+xL4pcEhbB54JOgAkwYTu/9dLeH2pDqeJZAABV
# DWRQCaXfO5LgyKwKCLYXpigrZYCjUSBcr+Ve8PFWMhVTQl0v4q8J/AUmQN5W4n10
# 1cY2L4A7GTQG1h32HHAvfQESWP0xghnGMIIZwgIBATBuMFcxCzAJBgNVBAYTAlVT
# MR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xKDAmBgNVBAMTH01pY3Jv
# c29mdCBDb2RlIFNpZ25pbmcgUENBIDIwMjQCEzMAAAIdTRnITtcPV0gAAAAAAh0w
# DQYJYIZIAWUDBAIBBQCggZAwGQYJKoZIhvcNAQkDMQwGCisGAQQBgjcCAQQwLwYJ
# KoZIhvcNAQkEMSIEICeJuSZZg3Nt7G2iTLkqr8VrXL8pL/otdjYmB2Sddc5vMEIG
# CisGAQQBgjcCAQwxNDAyoBSAEgBNAGkAYwByAG8AcwBvAGYAdKEagBhodHRwOi8v
# d3d3Lm1pY3Jvc29mdC5jb20wDQYJKoZIhvcNAQEBBQAEggEAIp3yBhiXFzlUPx+p
# UIICUZrkav4WQQWQOJ2FH1Zt6iN5MdjIKRVwc59XucWjDMMfYjYV9/IGmObW4g/0
# ZEOXQeSq8ehh/rMuYdMJS7BczrGAuD2qI0ELdccbPHEG0oJY7AgvdWFsb/60qpm0
# A02XHi2lrAtECgBVfozDy6PbBpWBjQBMziXm3/pNtSQlx8aDVad19aM5yAtzjFjy
# QYVMCmoV/CmfJZifr+yPmkvl+h3B9ouMf6RXGlDmJvzTqhqsN6b9N7MikAs/Abfq
# tfpRI4wy0pCTG9jkEyq+iIN3fJqrU+6dYTqLA0UkBZ5QkaPQ3yTPknzT2jJpKAJ0
# Q15p+6GCF5YwgheSBgorBgEEAYI3AwMBMYIXgjCCF34GCSqGSIb3DQEHAqCCF28w
# ghdrAgEDMQ8wDQYJYIZIAWUDBAIBBQAwggFRBgsqhkiG9w0BCRABBKCCAUAEggE8
# MIIBOAIBAQYKKwYBBAGEWQoDATAxMA0GCWCGSAFlAwQCAQUABCAfjKfh7u3o34pf
# 0/OTwU75hIfKst43FanbEG7poTKDCQIGaw6vp2EdGBIyMDI2MTIxNDIyMTkxMC42
# N1owBIACAfSggdGkgc4wgcsxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpXYXNoaW5n
# dG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9y
# YXRpb24xJTAjBgNVBAsTHE1pY3Jvc29mdCBBbWVyaWNhIE9wZXJhdGlvbnMxJzAl
# BgNVBAsTHm5TaGllbGQgVFNTIEVTTjozMzAzLTA1RTAtRDk0NzElMCMGA1UEAxMc
# TWljcm9zb2Z0IFRpbWUtU3RhbXAgU2VydmljZaCCEe0wggcgMIIFCKADAgECAhMz
# AAACITPANfvSDyGkAAEAAAIhMA0GCSqGSIb3DQEBCwUAMHwxCzAJBgNVBAYTAlVT
# MRMwEQYDVQQIEwpXYXNoaW5ndG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYDVQQK
# ExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xJjAkBgNVBAMTHU1pY3Jvc29mdCBUaW1l
# LVN0YW1wIFBDQSAyMDEwMB4XDTI2MDIxOTE5Mzk1NFoXDTI3MDUxNzE5Mzk1NFow
# gcsxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpXYXNoaW5ndG9uMRAwDgYDVQQHEwdS
# ZWRtb25kMR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xJTAjBgNVBAsT
# HE1pY3Jvc29mdCBBbWVyaWNhIE9wZXJhdGlvbnMxJzAlBgNVBAsTHm5TaGllbGQg
# VFNTIEVTTjozMzAzLTA1RTAtRDk0NzElMCMGA1UEAxMcTWljcm9zb2Z0IFRpbWUt
# U3RhbXAgU2VydmljZTCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBANtx
# MAKpTVi9GhzJYvY8v1/J//5QuzaortTVpmxGcNlKeUKvsruOADd4UIQkvkFnt1RM
# LQN5l6l/5kL7scRsHgh3OYl9ABQMUV6upjlVMeZC8/ZcDeVZIWPvjSJ1wZQeCU/k
# f89sIlTsYAdY/Yd1wKN3HWVgCjQD7MsjvHCdNB4zI5dfbXYSDhSYM88mDF1MzDpY
# VVawE9ZEGLmAOLHLaz7tHwAOTmVsEEUMHmHQKOs1Yg3u4IDMXmDu2usvydcgqnXS
# aP1HGFwZD62WG3pUi93KBFVNQZ3MUHb+cG8mpD2THEWW1BJPvR8R3HhPJoqjD9/n
# 4FKHjPj/1/s1chVVMuf/yRwkB9GoWZGusW3cgpvLtWvOZi6hBYPSWY0W0ZDnsGsm
# Q+s8UA96TUAu1xtvsUfedCm+LyeDP8wVf/5yeY0VYVTb1VUubMH1e8tnFti+R562
# 3SaHmV+1543asTBTKt2sq5/P2HZLqltq174LaHTYKtfBKRrTHp7OlOYaQgksW3bm
# 5v9Rhc0t0d2zEYPoR9yQ4igliybgxL0X+9Kos0crz0jS9MsGeBASnosgWQg1qdFP
# c+03Hek0pEolEAtzovqaFbiEvhocvvj2o99Dva3moAybnGIpgyAnZZqeJ1Es24jb
# nUkg3utpp4D/a9vRcWRlwhtNHWl9AaxyjhTSDm2PAgMBAAGjggFJMIIBRTAdBgNV
# HQ4EFgQU5iMizmprql+6q4/LIrUVOvlAMKcwHwYDVR0jBBgwFoAUn6cVXQBeYl2D
# 9OXSZacbUzUZ6XIwXwYDVR0fBFgwVjBUoFKgUIZOaHR0cDovL3d3dy5taWNyb3Nv
# ZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwVGltZS1TdGFtcCUyMFBDQSUy
# MDIwMTAoMSkuY3JsMGwGCCsGAQUFBwEBBGAwXjBcBggrBgEFBQcwAoZQaHR0cDov
# L3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9jZXJ0cy9NaWNyb3NvZnQlMjBUaW1l
# LVN0YW1wJTIwUENBJTIwMjAxMCgxKS5jcnQwDAYDVR0TAQH/BAIwADAWBgNVHSUB
# Af8EDDAKBggrBgEFBQcDCDAOBgNVHQ8BAf8EBAMCB4AwDQYJKoZIhvcNAQELBQAD
# ggIBADgj/duR2dPEPasW6bcwXzFUp0SSiEA5tt4+tD7R+vltGKaPP2xWQpP/uByP
# g4xwKVJgb4h1foyncRiwsdZ+O/B/MWh5kT7JNt0GP/VUdlBG4KbDpCp5UJNvDaed
# LucHGdZ32hlds9SmoRrAfkOpdBpYWBH0DgpZUr8i9dUMyPU+U8IRLU/cmic1t2GS
# STPj2sm4o6blvt78EfyWioCZc5dFzbbLFZVMxasSnimyWa/x5PtWhjxf+N0phM9U
# Rex+YttUVyrMy4Hy8UZ9TJaxZE5LzCCruVBh9ZxiqHs3KagBNf7BZgrfNYbtpFyI
# 8ZQDPOdd1/5oe0hadAs1rkcWZJeSJqTd9K6mtZhmIeG5iMTXqGugClwEemb7xL+Q
# 2qGb1aNBf7YHGdi/4l6PLqWpOLx8sEtLTr1ZdXD+m1/khX4W1iXfga9Wh6DfVShS
# ZVVl7VINQmSb10NdzyX+oENiIAhPYIKw9PK31cD0lW4fF0/refsKG9YA7/jtBG4I
# OxSUUmhbDIHCXuN5ilpFUy1C3SK4kwYaOARolfVD/aPyxdRG9Nx4scMP2Kla3T3Z
# kNYxByINGaEc0U5fV2eMG+T+TVQxyD33uPmhjOcCdKkm+WD/gE/dpUTSH9gfYqCw
# ptTg1dkcCMlePZKWqjULXXkIbqoFloWQzxbq89kKbmqdJ7M6MIIHcTCCBVmgAwIB
# AgITMwAAABXF52ueAptJmQAAAAAAFTANBgkqhkiG9w0BAQsFADCBiDELMAkGA1UE
# BhMCVVMxEzARBgNVBAgTCldhc2hpbmd0b24xEDAOBgNVBAcTB1JlZG1vbmQxHjAc
# BgNVBAoTFU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjEyMDAGA1UEAxMpTWljcm9zb2Z0
# IFJvb3QgQ2VydGlmaWNhdGUgQXV0aG9yaXR5IDIwMTAwHhcNMjEwOTMwMTgyMjI1
# WhcNMzAwOTMwMTgzMjI1WjB8MQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGlu
# Z3RvbjEQMA4GA1UEBxMHUmVkbW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBv
# cmF0aW9uMSYwJAYDVQQDEx1NaWNyb3NvZnQgVGltZS1TdGFtcCBQQ0EgMjAxMDCC
# AiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBAOThpkzntHIhC3miy9ckeb0O
# 1YLT/e6cBwfSqWxOdcjKNVf2AX9sSuDivbk+F2Az/1xPx2b3lVNxWuJ+Slr+uDZn
# hUYjDLWNE893MsAQGOhgfWpSg0S3po5GawcU88V29YZQ3MFEyHFcUTE3oAo4bo3t
# 1w/YJlN8OWECesSq/XJprx2rrPY2vjUmZNqYO7oaezOtgFt+jBAcnVL+tuhiJdxq
# D89d9P6OU8/W7IVWTe/dvI2k45GPsjksUZzpcGkNyjYtcI4xyDUoveO0hyTD4MmP
# frVUj9z6BVWYbWg7mka97aSueik3rMvrg0XnRm7KMtXAhjBcTyziYrLNueKNiOSW
# rAFKu75xqRdbZ2De+JKRHh09/SDPc31BmkZ1zcRfNN0Sidb9pSB9fvzZnkXftnIv
# 231fgLrbqn427DZM9ituqBJR6L8FA6PRc6ZNN3SUHDSCD/AQ8rdHGO2n6Jl8P0zb
# r17C89XYcz1DTsEzOUyOArxCaC4Q6oRRRuLRvWoYWmEBc8pnol7XKHYC4jMYcten
# IPDC+hIK12NvDMk2ZItboKaDIV1fMHSRlJTYuVD5C4lh8zYGNRiER9vcG9H9stQc
# xWv2XFJRXRLbJbqvUAV6bMURHXLvjflSxIUXk8A8FdsaN8cIFRg/eKtFtvUeh17a
# j54WcmnGrnu3tz5q4i6tAgMBAAGjggHdMIIB2TASBgkrBgEEAYI3FQEEBQIDAQAB
# MCMGCSsGAQQBgjcVAgQWBBQqp1L+ZMSavoKRPEY1Kc8Q/y8E7jAdBgNVHQ4EFgQU
# n6cVXQBeYl2D9OXSZacbUzUZ6XIwXAYDVR0gBFUwUzBRBgwrBgEEAYI3TIN9AQEw
# QTA/BggrBgEFBQcCARYzaHR0cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9E
# b2NzL1JlcG9zaXRvcnkuaHRtMBMGA1UdJQQMMAoGCCsGAQUFBwMIMBkGCSsGAQQB
# gjcUAgQMHgoAUwB1AGIAQwBBMAsGA1UdDwQEAwIBhjAPBgNVHRMBAf8EBTADAQH/
# MB8GA1UdIwQYMBaAFNX2VsuP6KJcYmjRPZSQW9fOmhjEMFYGA1UdHwRPME0wS6BJ
# oEeGRWh0dHA6Ly9jcmwubWljcm9zb2Z0LmNvbS9wa2kvY3JsL3Byb2R1Y3RzL01p
# Y1Jvb0NlckF1dF8yMDEwLTA2LTIzLmNybDBaBggrBgEFBQcBAQROMEwwSgYIKwYB
# BQUHMAKGPmh0dHA6Ly93d3cubWljcm9zb2Z0LmNvbS9wa2kvY2VydHMvTWljUm9v
# Q2VyQXV0XzIwMTAtMDYtMjMuY3J0MA0GCSqGSIb3DQEBCwUAA4ICAQCdVX38Kq3h
# LB9nATEkW+Geckv8qW/qXBS2Pk5HZHixBpOXPTEztTnXwnE2P9pkbHzQdTltuw8x
# 5MKP+2zRoZQYIu7pZmc6U03dmLq2HnjYNi6cqYJWAAOwBb6J6Gngugnue99qb74p
# y27YP0h1AdkY3m2CDPVtI1TkeFN1JFe53Z/zjj3G82jfZfakVqr3lbYoVSfQJL1A
# oL8ZthISEV09J+BAljis9/kpicO8F7BUhUKz/AyeixmJ5/ALaoHCgRlCGVJ1ijbC
# HcNhcy4sa3tuPywJeBTpkbKpW99Jo3QMvOyRgNI95ko+ZjtPu4b6MhrZlvSP9pEB
# 9s7GdP32THJvEKt1MMU0sHrYUP4KWN1APMdUbZ1jdEgssU5HLcEUBHG/ZPkkvnNt
# yo4JvbMBV0lUZNlz138eW0QBjloZkWsNn6Qo3GcZKCS6OEuabvshVGtqRRFHqfG3
# rsjoiV5PndLQTHa1V1QJsWkBRH58oWFsc/4Ku+xBZj1p/cvBQUl+fpO+y/g75LcV
# v7TOPqUxUYS8vwLBgqJ7Fx0ViY1w/ue10CgaiQuPNtq6TPmb/wrpNPgkNWcr4A24
# 5oyZ1uEi6vAnQj0llOZ0dFtq0Z4+7X6gMTN9vMvpe784cETRkPHIqzqKOghif9lw
# Y1NNje6CbaUFEMFxBmoQtB1VM1izoXBm8qGCA1AwggI4AgEBMIH5oYHRpIHOMIHL
# MQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGluZ3RvbjEQMA4GA1UEBxMHUmVk
# bW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSUwIwYDVQQLExxN
# aWNyb3NvZnQgQW1lcmljYSBPcGVyYXRpb25zMScwJQYDVQQLEx5uU2hpZWxkIFRT
# UyBFU046MzMwMy0wNUUwLUQ5NDcxJTAjBgNVBAMTHE1pY3Jvc29mdCBUaW1lLVN0
# YW1wIFNlcnZpY2WiIwoBATAHBgUrDgMCGgMVAAtsSBlmfJgdcnUMZvl8aOmVem25
# oIGDMIGApH4wfDELMAkGA1UEBhMCVVMxEzARBgNVBAgTCldhc2hpbmd0b24xEDAO
# BgNVBAcTB1JlZG1vbmQxHjAcBgNVBAoTFU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjEm
# MCQGA1UEAxMdTWljcm9zb2Z0IFRpbWUtU3RhbXAgUENBIDIwMTAwDQYJKoZIhvcN
# AQELBQACBQDuyk+fMCIYDzIwMjYxMjE0MTEyMTAzWhgPMjAyNjEyMTUxMTIxMDNa
# MHcwPQYKKwYBBAGEWQoEATEvMC0wCgIFAO7KT58CAQAwCgIBAAICI6ACAf8wBwIB
# AAICEkAwCgIFAO7LoR8CAQAwNgYKKwYBBAGEWQoEAjEoMCYwDAYKKwYBBAGEWQoD
# AqAKMAgCAQACAwehIKEKMAgCAQACAwGGoDANBgkqhkiG9w0BAQsFAAOCAQEAW2RY
# vICS4qoivMUfW+iXWZy4+JFICki4pTOZera5wVDeC+sV4IFB7kBCmP/iJQVXplQP
# L/cYUWQ/51Y11ak4gym9fJEBOJqzVVtBuv8AmSoi5ZQNfJKJE0LCkJ410a5YG84J
# DjdITnXqaFJoQ6d+DnDeajq9+detEd/9UJWf3Oq8X/9djtNY++a3uKFMeW1LBTuR
# c/IYIwt5vZ7WpQWngVsGgSGAGENBffyHn4LNH70rWLiAdITuZNqz/FVmDfDE73VA
# jzolfmySCNXSCc/o0TW8ItSmXvOdkOP6ETi9ZHAS2pIcmS4ozgwrBXHppBavx1iB
# 2+Ly2t11hr74bb4k0DGCBA0wggQJAgEBMIGTMHwxCzAJBgNVBAYTAlVTMRMwEQYD
# VQQIEwpXYXNoaW5ndG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYDVQQKExVNaWNy
# b3NvZnQgQ29ycG9yYXRpb24xJjAkBgNVBAMTHU1pY3Jvc29mdCBUaW1lLVN0YW1w
# IFBDQSAyMDEwAhMzAAACITPANfvSDyGkAAEAAAIhMA0GCWCGSAFlAwQCAQUAoIIB
# SjAaBgkqhkiG9w0BCQMxDQYLKoZIhvcNAQkQAQQwLwYJKoZIhvcNAQkEMSIEIIoF
# w+Y22kyp3gYO5yz9DLpyeeWjR/5z9I0TtWTIArP6MIH6BgsqhkiG9w0BCRACLzGB
# 6jCB5zCB5DCBvQQgAO8hB58VVRrgEnLwhnLAwC+YZIp1RWoSbL0D748KPUQwgZgw
# gYCkfjB8MQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGluZ3RvbjEQMA4GA1UE
# BxMHUmVkbW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSYwJAYD
# VQQDEx1NaWNyb3NvZnQgVGltZS1TdGFtcCBQQ0EgMjAxMAITMwAAAiEzwDX70g8h
# pAABAAACITAiBCDgxZULHg3i79b56DK5A/aVikE77G6V6D/flVKxk3XMMDANBgkq
# hkiG9w0BAQsFAASCAgA2MNr0XX8sbBjgdQzy4bkMHUXUsjcuZMrGpoUi6heXAfaN
# kCh4Wibf0zPfN2Pap3B2dcPB1J1TIpqyZBbEC2DsCUhUBZpRxAE2sa4g07BpAG5y
# oyGvwAHK+kJFjzC0nzkwvgRUEdHrDtHgynrbklKQI3zNoGAMihDIKdMhx11shnF0
# zQ/kULFxq0CFa5m3w+FJmMuR+gislrlq1h3N9NDho2QN/qI3bC/Pg0Uuh2YTUOxv
# hZ4hyhxnTplPplIdRpx8ls1mouQzl8Wo+jxsYk7yfa1VkizxUnAA2s7uiSi+UmoW
# 6TOZkAIi+8vQyQbXgcAVB8wOXZmnqfZQ+lHyyhkf2znJyvpGKNpmuczSdVlByaFv
# EHW9odicYe2QNokb96bw5Nnt06nlj9Mt1Y1qKU0F1+T5DSzjTMlIaoH/Q4h/m/Pk
# eF4VYRzQMOCn93G7yK0j/GU5Unigv+CZKSS1W4sjnBtMWBzLhItWpAZcVO2lpGV2
# asC5UjhvVu5sBx0hP3W/jG64NE4H2q27enYVn/oOE9MCqaKbrLwcs7x+VWqNTHxO
# dPOiCjB2Ron6nA99fis4ZhOshPmvb0Q3C5a2MtuKbSMRsO27nl9VheYy0Ovbj0Ts
# KZ/RKk6Wutxlg0eV+8rKGpgREWz0PQmqJZ4z/8UgN9PNi6rq9ctycba1WTc4MQ==
# SIG # End signature block
