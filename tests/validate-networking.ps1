param(
    [string]$PackagePath = (Join-Path $PSScriptRoot '..\package'),
    [string]$BicepPath = (Join-Path $HOME '.azure\bin\bicep.exe')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\validate-networking.ps1')

function Assert-Network($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$validPrefixes = @((8..15 | ForEach-Object { "10.0.0.0/$_" })) + @('10.24.0.0/15', '10.254.0.0/15', '172.16.0.0/12', '172.30.0.0/15')
$invalidPrefixes = @((16..22 | ForEach-Object { "10.0.0.0/$_" })) + @('10.0.0.0/7', '10.25.0.0/15', '10.0.0.1/15', '10.256.0.0/15', '8.8.0.0/15', '10.0.0.0/23', '10.0.0.0/24', '172.16.0.0/11', '172.31.0.0/15', '192.168.0.0/15', '192.168.0.0/16', '10.00.0.0/15', '10.0.0.0/015', '::/15', 'invalid', '')
foreach ($prefix in $validPrefixes) {
    Assert-NetworkingParameters -EnablePrivateNetworking $true -VnetAddressPrefix $prefix
}
foreach ($prefix in $invalidPrefixes) {
    $rejected = $false
    try { Assert-NetworkingParameters -EnablePrivateNetworking $true -VnetAddressPrefix $prefix } catch {
        Assert-Network ($_.Exception.Message -like 'vnetAddressPrefix must be*') "Unexpected validation error for '$prefix': $_"
        $rejected = $true
    }
    Assert-Network $rejected "Invalid CIDR accepted: '$prefix'."
    Assert-NetworkingParameters -EnablePrivateNetworking $false -VnetAddressPrefix $prefix
}

$templateText = Get-Content (Join-Path $PackagePath 'mainTemplate.json') -Raw
$privateTest = (Get-Content (Join-Path $PSScriptRoot 'privateNetworking.parameters.json') -Raw | ConvertFrom-Json).parameters
$work = Join-Path ([IO.Path]::GetTempPath()) "marketplace-networking-$([guid]::NewGuid())"
New-Item -ItemType Directory $work | Out-Null
$originalPassword = $env:MARKETPLACE_TEST_PASSWORD
try {
    $env:MARKETPLACE_TEST_PASSWORD = 'offline-test-placeholder'
    $invalidParametersPath = Join-Path $work 'invalid-deployment.parameters.json'
    [IO.File]::WriteAllText($invalidParametersPath, '{"parameters":{"enablePrivateNetworking":{"value":true},"vnetAddressPrefix":{"value":"10.0.0.0/16"}}}')
    $entryPointRejected = $false
    try {
        & {
            function az { throw 'Deployment entry point called Azure before rejecting an invalid CIDR.' }
            & (Join-Path $PSScriptRoot '..\scripts\deploy-test.ps1') -ParametersPath $invalidParametersPath -WhatIf
        }
    } catch {
        Assert-Network ($_.Exception.Message -like 'vnetAddressPrefix must be*') "Unexpected deployment entry-point error: $_"
        $entryPointRejected = $true
    }
    Assert-Network $entryPointRejected 'Deployment entry point accepted an invalid CIDR.'
    # Snapshot evaluation has no selected Azure cloud. Mock cloud metadata only.
    $templatePath = Join-Path $work 'template.json'
    $cases = @(
        @{ Name = 'public-default'; Private = $false; Prefix = 'unused-invalid'; Cloud = 'AzureCloud'; Registry = 'Basic' },
        @{ Name = 'public'; Private = $false; Prefix = 'unused-invalid'; Cloud = 'AzureCloud'; Registry = 'Standard' },
        @{ Name = 'private'; Private = $privateTest.enablePrivateNetworking.value; Prefix = $privateTest.vnetAddressPrefix.value; Cloud = 'AzureCloud'; Registry = $privateTest.containerRegistrySku.value },
        @{ Name = 'smallest'; Private = $true; Prefix = '10.24.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic' },
        @{ Name = 'largest'; Private = $true; Prefix = '10.0.0.0/8'; Cloud = 'AzureCloud'; Registry = 'Basic' },
        @{ Name = 'private-172'; Private = $true; Prefix = '172.30.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic' },
        @{ Name = 'government'; Private = $true; Prefix = '172.16.0.0/12'; Cloud = 'AzureUSGovernment'; Registry = 'Basic' },
        @{ Name = 'misaligned'; Private = $true; Prefix = '10.25.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'public-cidr'; Private = $true; Prefix = '8.8.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'too-small'; Private = $true; Prefix = '10.0.0.0/16'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'too-large'; Private = $true; Prefix = '10.0.0.0/7'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'private-172-overflow'; Private = $true; Prefix = '172.16.0.0/11'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'private-192-overflow'; Private = $true; Prefix = '192.168.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'invalid-ipv4'; Private = $true; Prefix = '10.256.0.0/15'; Cloud = 'AzureCloud'; Registry = 'Basic'; Rejected = $true },
        @{ Name = 'unsupported-cloud'; Private = $true; Prefix = '10.0.0.0/15'; Cloud = 'AzureChinaCloud'; Registry = 'Basic'; Rejected = $true }
    )
    foreach ($case in $cases) {
        $storageSuffix = if ($case.Cloud -eq 'AzureUSGovernment') { 'core.usgovcloudapi.net' } else { 'core.windows.net' }
        [IO.File]::WriteAllText($templatePath, $templateText.Replace('environment().name', "'$($case.Cloud)'").Replace('environment().suffixes.storage', "'$storageSuffix'"))
        $parameterPath = Join-Path $work "$($case.Name).bicepparam"
        $modeParameter = if ($case.Name -eq 'public-default') { '' } else { "param enablePrivateNetworking = $($case.Private.ToString().ToLowerInvariant())" }
        $parameterText = @"
using 'template.json'
param postgresqlAdministratorPassword = readEnvironmentVariable('MARKETPLACE_TEST_PASSWORD')
$modeParameter
param vnetAddressPrefix = '$($case.Prefix)'
param containerRegistrySku = '$($case.Registry)'
"@
        [IO.File]::WriteAllText($parameterPath, $parameterText)
        $log = & $BicepPath snapshot $parameterPath --mode Overwrite --subscription-id 00000000-0000-0000-0000-000000000001 --tenant-id 00000000-0000-0000-0000-000000000002 --resource-group rg-networking-tests --location westus3 2>&1
        if ($case.Rejected) {
            Assert-Network ($LASTEXITCODE -ne 0) "Invalid private configuration was not rejected ($($case.Name)): $log"
            continue
        }
        Assert-Network ($LASTEXITCODE -eq 0) "Offline snapshot failed ($($case.Name)): $log"
        Assert-Network (-not ($log -match 'NestedDeploymentShortCircuited')) "Incomplete offline snapshot ($($case.Name)): $log"
        $snapshot = Get-Content (Join-Path $work "$($case.Name).snapshot.json") -Raw | ConvertFrom-Json
        $resources = @($snapshot.predictedResources)
        $networks = @($resources | Where-Object type -eq 'Microsoft.Network/virtualNetworks')
        $zones = @($resources | Where-Object type -eq 'Microsoft.Network/privateDnsZones')
        $links = @($resources | Where-Object type -eq 'Microsoft.Network/privateDnsZones/virtualNetworkLinks')
        $endpoints = @($resources | Where-Object type -eq 'Microsoft.Network/privateEndpoints')
        $groups = @($resources | Where-Object type -eq 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups')
        $registry = @($resources | Where-Object type -eq 'Microsoft.ContainerRegistry/registries')[0]
        $clusters = @($resources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters')
        $services = @($resources | Where-Object { $_.type -in @('Microsoft.Storage/storageAccounts', 'Microsoft.ContainerRegistry/registries', 'Microsoft.KeyVault/vaults') })
        $server = @($resources | Where-Object type -eq 'Microsoft.DBforPostgreSQL/flexibleServers')[0]
        $expectedAccess = if ($case.Private) { 'Disabled' } else { 'Enabled' }
        foreach ($service in $services) {
            Assert-Network ($service.properties.publicNetworkAccess -eq $expectedAccess) "Incorrect access for $($service.type) ($($case.Name))."
        }
        Assert-Network ($server.properties.network.publicNetworkAccess -eq $expectedAccess) 'Incorrect PostgreSQL access.'
        Assert-Network (-not $server.properties.network.delegatedSubnetResourceId) 'PostgreSQL must use Private Link, not VNet injection.'
        Assert-Network ($clusters.Count -eq 1) 'Expected exactly one AKS cluster.'
        Assert-Network ($clusters[0].location -eq 'westus3') 'AKS ignored the selected location.'
        $expectedSku = if ($case.Cloud -eq 'AzureCloud') { 'Automatic' } else { 'Base' }
        Assert-Network ($clusters[0].sku.name -eq $expectedSku) 'Incorrect cloud-aware AKS cluster type.'
        if (-not $case.Private) {
            Assert-Network (($networks.Count + $zones.Count + $links.Count + $endpoints.Count + $groups.Count) -eq 0) 'Public mode deployed networking resources.'
            Assert-Network ($registry.sku.name -eq $case.Registry) 'Public mode changed the chosen registry tier.'
            Assert-Network (-not $clusters[0].properties.apiServerAccessProfile.enablePrivateCluster) 'Public mode enabled a private API server.'
            continue
        }
        Assert-Network ($networks.Count -eq 1 -and $zones.Count -eq 4 -and $links.Count -eq 4 -and $endpoints.Count -eq 4 -and $groups.Count -eq 4) 'Incorrect networking resource counts.'
        Assert-Network ($registry.sku.name -eq 'Premium' -and $registry.properties.networkRuleBypassOptions -eq 'None') 'Private ACR must be Premium with no trusted-services bypass.'
        $network = $networks[0]
        $subnets = @($network.properties.subnets)
        Assert-Network ($subnets.Count -eq 4) 'Expected exactly four subnets.'
        $expectedSubnets = switch ($case.Name) {
            'private' { '10.0.0.0/24'; '10.0.1.0/24'; '10.0.2.0/24'; '10.0.3.0/24' }
            'smallest' { '10.24.0.0/24'; '10.24.1.0/24'; '10.24.2.0/24'; '10.24.3.0/24' }
            'largest' { '10.0.0.0/24'; '10.0.1.0/24'; '10.0.2.0/24'; '10.0.3.0/24' }
            'private-172' { '172.30.0.0/24'; '172.30.1.0/24'; '172.30.2.0/24'; '172.30.3.0/24' }
            'government' { '172.16.0.0/24'; '172.16.1.0/24'; '172.16.2.0/24'; '172.16.3.0/24' }
        }
        Assert-Network (($subnets.properties.addressPrefix -join ',') -eq ($expectedSubnets -join ',')) 'Incorrect CIDR subnet derivation.'
        Assert-Network ($subnets[0].properties.delegations[0].properties.serviceName -eq 'Microsoft.ContainerService/managedClusters') 'Missing AKS API-server delegation.'
        Assert-Network ($subnets[3].properties.privateEndpointNetworkPolicies -eq 'Disabled' -and -not $subnets[3].properties.delegations) 'Incorrect endpoint subnet policies or delegation.'
        Assert-Network (-not $network.properties.dhcpOptions.dnsServers) 'Unexpected custom VNet DNS.'
        foreach ($link in $links) {
            Assert-Network ($link.properties.registrationEnabled -eq $false -and $link.properties.virtualNetwork.id -eq $network.id) 'Incorrect DNS VNet link.'
        }
        Assert-Network ($clusters[0].properties.apiServerAccessProfile.enablePrivateCluster) 'Private mode did not enable a private API server.'
        Assert-Network ($clusters[0].properties.apiServerAccessProfile.subnetId -eq "$($network.id)/subnets/aks-api-server") 'Incorrect AKS API-server subnet.'
        Assert-Network (($endpoints.properties.privateLinkServiceConnections.properties.groupIds | Sort-Object) -join ',' -eq 'blob,postgresqlServer,registry,vault') 'Incorrect Private Link group IDs.'
        foreach ($endpoint in $endpoints) {
            Assert-Network ($endpoint.properties.subnet.id -eq "$($network.id)/subnets/private-endpoints") 'Incorrect endpoint subnet.'
            $connection = $endpoint.properties.privateLinkServiceConnections[0].properties
            Assert-Network ($resources.id -contains $connection.privateLinkServiceId) 'Endpoint targets a missing service.'
            $group = @($groups | Where-Object { $_.id -eq "$($endpoint.id)/privateDnsZoneGroups/default" })
            Assert-Network ($group.Count -eq 1 -and $zones.id -contains $group[0].properties.privateDnsZoneConfigs[0].properties.privateDnsZoneId) 'Missing endpoint DNS zone association.'
            $zoneId = $group[0].properties.privateDnsZoneConfigs[0].properties.privateDnsZoneId
            $zoneName = @($zones | Where-Object id -eq $zoneId)[0].name
            $serviceZone = switch ($connection.groupIds[0]) {
                'blob' { "privatelink.blob.$storageSuffix" }
                'registry' { if ($case.Cloud -eq 'AzureUSGovernment') { 'privatelink.azurecr.us' } else { 'privatelink.azurecr.io' } }
                'postgresqlServer' { if ($case.Cloud -eq 'AzureUSGovernment') { 'privatelink.postgres.database.usgovcloudapi.net' } else { 'privatelink.postgres.database.azure.com' } }
                'vault' { if ($case.Cloud -eq 'AzureUSGovernment') { 'privatelink.vaultcore.usgovcloudapi.net' } else { 'privatelink.vaultcore.azure.net' } }
            }
            Assert-Network ($zoneName -eq $serviceZone) "Wrong DNS zone for $($connection.groupIds[0])."
        }
        $expectedZones = if ($case.Cloud -eq 'AzureUSGovernment') {
            'privatelink.azurecr.us,privatelink.blob.core.usgovcloudapi.net,privatelink.postgres.database.usgovcloudapi.net,privatelink.vaultcore.usgovcloudapi.net'
        } else {
            'privatelink.azurecr.io,privatelink.blob.core.windows.net,privatelink.postgres.database.azure.com,privatelink.vaultcore.azure.net'
        }
        Assert-Network (($zones.name | Sort-Object) -join ',' -eq $expectedZones) 'Incorrect cloud-specific DNS zones.'
    }
} finally {
    $env:MARKETPLACE_TEST_PASSWORD = $originalPassword
    Remove-Item -LiteralPath $work -Recurse -Force
}
Write-Output 'PASS: Offline default/public/private/Government AKS snapshots, CIDR semantics and rejection, subnet derivation, private access, DNS associations, cloud-aware cluster selection, and preserved public registry tier.'
