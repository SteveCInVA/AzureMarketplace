<#
.SYNOPSIS
  Test-deploys the solution to a sandbox resource group.
  For Azure Government, run:  az cloud set --name AzureUSGovernment  and use a region such as usgovvirginia.
#>
param(
    [string]$ResourceGroup = "rg-deeplynx",
    [string]$Location = "centralus"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

az group create --name $ResourceGroup --location $Location | Out-Null
az deployment group what-if --resource-group $ResourceGroup --template-file ./src/mainTemplate.bicep --parameters ./tests/mainTemplate.parameters.json
az deployment group create --resource-group $ResourceGroup --template-file ./src/mainTemplate.bicep --parameters ./tests/mainTemplate.parameters.json --query properties.outputs
Write-Host "Clean up when done:  az group delete --name $ResourceGroup --yes --no-wait" -ForegroundColor Yellow
