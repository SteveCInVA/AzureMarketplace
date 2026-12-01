param(
    [string]$BicepPath = (Join-Path $HOME '.azure\bin\bicep.exe')
)
$ErrorActionPreference = 'Stop'

function Assert-AksNetwork($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

$work = Join-Path ([IO.Path]::GetTempPath()) "marketplace-aks-networking-$([guid]::NewGuid())"
New-Item -ItemType Directory $work | Out-Null
try {
    $templatePath = Join-Path $work 'aksAutomatic.json'
    & $BicepPath build (Join-Path $PSScriptRoot '..\src\modules\aksAutomatic.bicep') --outfile $templatePath
    Assert-AksNetwork ($LASTEXITCODE -eq 0) 'AKS Automatic Bicep build failed.'
    $vnetId = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-networking-tests/providers/Microsoft.Network/virtualNetworks/custom-vnet'
    $identityId = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-networking-tests/providers/Microsoft.ManagedIdentity/userAssignedIdentities/aks-identity'
    foreach ($private in @($false, $true)) {
        $caseName = if ($private) { 'private' } else { 'public' }
        $parameterPath = Join-Path $work "$caseName.bicepparam"
        $networkParameters = if ($private) {
            @"
param enablePrivateNetworking = true
param vnetAddressPrefix = '10.0.0.0/15'
param apiServerSubnetId = '$vnetId/subnets/aks-api-server'
param systemNodeSubnetId = '$vnetId/subnets/aks-system-nodes'
param userNodeSubnetId = '$vnetId/subnets/aks-user-nodes'
param clusterIdentityId = '$identityId'
"@
        } else { '' }
        [IO.File]::WriteAllText($parameterPath, @"
using 'aksAutomatic.json'
param location = 'westus3'
param name = 'aks-networking-test'
param containerRegistryName = 'acrnetworkingtest'
$networkParameters
"@)
        $log = & $BicepPath snapshot $parameterPath --mode Overwrite --subscription-id 00000000-0000-0000-0000-000000000001 --tenant-id 00000000-0000-0000-0000-000000000002 --resource-group rg-networking-tests --location westus3 2>&1
        Assert-AksNetwork ($LASTEXITCODE -eq 0) "Offline AKS snapshot failed ($caseName): $log"
        Assert-AksNetwork (-not ($log -match 'NestedDeploymentShortCircuited')) "Incomplete AKS snapshot ($caseName): $log"
        $snapshot = Get-Content (Join-Path $work "$caseName.snapshot.json") -Raw | ConvertFrom-Json
        $clusters = @($snapshot.predictedResources | Where-Object type -eq 'Microsoft.ContainerService/managedClusters')
        Assert-AksNetwork ($clusters.Count -eq 1) "Expected one AKS cluster ($caseName)."
        $cluster = $clusters[0]
        Assert-AksNetwork ($cluster.sku.name -eq 'Automatic') "Incorrect AKS SKU ($caseName)."
        Assert-AksNetwork (-not $cluster.properties.hostedSystemProfile) 'Stable AKS API must not use the unsupported hostedSystemProfile.'
        $pools = @($cluster.properties.agentPoolProfiles)
        Assert-AksNetwork ($pools.Count -eq 2) "Expected existing system and user pools ($caseName)."
        $api = $cluster.properties.apiServerAccessProfile
        if ($private) {
            Assert-AksNetwork ($cluster.identity.type -eq 'UserAssigned' -and @($cluster.identity.userAssignedIdentities.PSObject.Properties.Name) -contains $identityId) 'Custom VNet must retain the supplied user-assigned identity.'
            Assert-AksNetwork ($api.enablePrivateCluster -and $api.enableVnetIntegration -and $api.enablePrivateClusterPublicFQDN -eq $false) 'Private API server must enable VNet integration and disable its public FQDN.'
            Assert-AksNetwork ($api.subnetId -eq "$vnetId/subnets/aks-api-server") 'API server did not use the supplied custom subnet.'
            Assert-AksNetwork ($cluster.properties.networkProfile.outboundType -eq 'loadBalancer') 'Custom VNet must use load-balancer egress.'
            Assert-AksNetwork ($cluster.properties.networkProfile.serviceCidr -eq '172.16.0.0/16') 'Kubernetes service CIDR overlaps the custom VNet.'
            Assert-AksNetwork ($cluster.properties.networkProfile.dnsServiceIP -eq '172.16.0.10') 'Kubernetes DNS service IP is outside the service CIDR.'
            Assert-AksNetwork ($cluster.properties.networkProfile.podCidr -eq '172.17.0.0/16') 'Kubernetes pod CIDR overlaps the custom VNet.'
            foreach ($pool in $pools) {
                $subnetName = if ($pool.mode -eq 'System') { 'aks-system-nodes' } else { 'aks-user-nodes' }
                Assert-AksNetwork ($pool.vnetSubnetID -eq "$vnetId/subnets/$subnetName") "Pool $($pool.name) would fall back to an AKS-managed VNet."
            }
        } else {
            Assert-AksNetwork ($cluster.identity.type -eq 'SystemAssigned' -and -not $cluster.identity.userAssignedIdentities) 'Public mode must retain its system-assigned identity.'
            Assert-AksNetwork (-not $api.enablePrivateCluster -and -not $api.enableVnetIntegration -and -not $api.subnetId) 'Public mode unexpectedly enabled private VNet integration.'
            Assert-AksNetwork (-not $cluster.properties.networkProfile) 'Public mode changed default networking.'
            foreach ($pool in $pools) {
                Assert-AksNetwork (-not $pool.vnetSubnetID) 'Public mode unexpectedly attached a custom node subnet.'
            }
        }
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
Write-Output 'PASS: AKS Automatic custom subnet attachments, private API integration, identity/network pairing, and preserved public defaults.'
