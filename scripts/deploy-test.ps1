<#
.SYNOPSIS
  Test-deploys the solution to a sandbox resource group.
  For Azure Government, run:  az cloud set --name AzureUSGovernment  and use a region such as usgovvirginia.
.DESCRIPTION
  Supports standard PowerShell -WhatIf and -Confirm behavior.
  With -WhatIf, runs an Azure deployment preview only; the target resource group must already exist.
.EXAMPLE
  ./scripts/deploy-test.ps1 -ResourceGroup rg-deeplynx -Location westus
.EXAMPLE
  ./scripts/deploy-test.ps1 -ResourceGroup rg-deeplynx -Location westus -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ResourceGroup = "rg-deeplynx",
    [string]$Location = "centralus",
    [string]$ParametersPath = (Join-Path $PSScriptRoot '..\tests\mainTemplate.parameters.json')
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
. (Join-Path $PSScriptRoot 'validate-networking.ps1')
$ParametersPath = (Resolve-Path $ParametersPath).Path
$deploymentParameters = (Get-Content $ParametersPath -Raw | ConvertFrom-Json).parameters
$privateEnabled = $deploymentParameters.enablePrivateNetworking.value
if ($null -ne $privateEnabled -and $privateEnabled -isnot [bool]) {
    throw 'enablePrivateNetworking must be a JSON boolean.'
}
$cidr = if ($null -ne $deploymentParameters.vnetAddressPrefix) { $deploymentParameters.vnetAddressPrefix.value } else { '10.0.0.0/15' }
Assert-NetworkingParameters -EnablePrivateNetworking ($privateEnabled -eq $true) -VnetAddressPrefix $cidr

if ($PSCmdlet.ShouldProcess($ResourceGroup, "Create or update resource group and deploy solution")) {
    az group create --name $ResourceGroup --location $Location | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Resource group creation failed."
    }
  az deployment group create --resource-group $ResourceGroup --template-file ./src/mainTemplate.bicep --parameters $ParametersPath --query properties.outputs
  if ($LASTEXITCODE -ne 0) { throw 'Solution deployment failed.' }

} elseif ($WhatIfPreference) {
    $rgexists = az group exists --name $ResourceGroup --output tsv
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to check if resource group exists."
    }

    if ($rgexists -ne "true") {
      Write-Warning ("Resource group $ResourceGroup does not exist. -WhatIf will not create it.")
      return
    }

    az deployment group what-if --resource-group $ResourceGroup --template-file ./src/mainTemplate.bicep --parameters $ParametersPath
    if ($LASTEXITCODE -ne 0) { throw 'Solution deployment preview failed.' }
}

Write-Host "Clean up when done:  az group delete --name $ResourceGroup --yes --no-wait" -ForegroundColor Yellow