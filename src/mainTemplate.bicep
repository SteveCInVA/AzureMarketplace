// mainTemplate.bicep
// Solution template for Azure Marketplace: storage, registry, PostgreSQL, Key Vault, and AKS.
// Build to ARM JSON before packaging:  az bicep build --file .\mainTemplate.bicep --outdir .\

metadata description = 'Deploys StorageV2, Azure Container Registry, PostgreSQL Flexible Server, Key Vault, AKS, and optional monitoring for an Azure Marketplace private plan.'

@description('Location for all resources. arm-ttk expects this default.')
param location string = resourceGroup().location

@description('Lowercase letters and numbers only. A unique suffix is appended to form a globally unique name.')
@minLength(2)
@maxLength(11)
param storageAccountPrefix string = 'st'

@description('Storage account redundancy (SKU).')
@allowed([
  'Standard_LRS'
  'Standard_ZRS'
  'Standard_GRS'
  'Standard_RAGRS'
])
param storageSku string = 'Standard_LRS'

@description('Default access tier for blob data.')
@allowed([
  'Hot'
  'Cool'
])
param accessTier string = 'Hot'

@description('Allow Shared Key (account key) authorization. Keep false to require Microsoft Entra ID.')
param allowSharedKeyAccess bool = false

@description('Lowercase letters and numbers, starting with a letter. Used to name the registry, PostgreSQL server, vault, and AKS cluster.')
@minLength(2)
@maxLength(10)
param solutionPrefix string = 'dl'

@description('Container Registry pricing tier.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param containerRegistrySku string = 'Basic'

@description('Enable private-only service access for a fresh deployment. Requires private client connectivity and DNS; adds Premium ACR and private endpoint/DNS charges.')
param enablePrivateNetworking bool = false

@description('Private-mode VNet: canonical network-aligned RFC1918 IPv4 CIDR, /8 through /22. Must not overlap connected networks. Ignored in public mode.')
param vnetAddressPrefix string = '10.0.0.0/22'

@description('AKS Standard system node VM size. Used only in Azure Government; confirm regional availability before deployment.')
param aksSystemNodeVmSize string = 'Standard_D4as_v5'

@description('AKS Standard user node VM size. Used only in Azure Government; confirm regional availability before deployment.')
param aksUserNodeVmSize string = 'Standard_D4as_v5'

@description('Minimum and initial AKS Standard node count. Must not exceed the maximum. Used only in Azure Government.')
@minValue(1)
@maxValue(10)
param aksMinimumNodeCount int = 1

@description('Maximum AKS Standard node count. Used only in Azure Government.')
@minValue(1)
@maxValue(10)
param aksMaximumNodeCount int = 3

@description('AKS observability tier. Logs provisions Container Insights and control-plane logs; Full also provisions managed Prometheus and Managed Grafana.')
@allowed([
  'None'
  'Logs'
  'Full'
])
param aksObservabilityTier string = 'Logs'

@description('PostgreSQL administrator login. Do not use a reserved name such as postgres or admin.')
@minLength(1)
@maxLength(63)
param postgresqlAdministratorLogin string = 'dladmin'

@secure()
@description('PostgreSQL administrator password. Supply securely at deployment time; never store it in a parameter file.')
@minLength(8)
@maxLength(128)
param postgresqlAdministratorPassword string

@description('Tags applied to all resources.')
param tags object = {}

// resource naming
var storageAccountName = take(toLower('${solutionPrefix}${storageAccountPrefix}${uniqueString(resourceGroup().id)}'), 24)
var containerRegistryName = take('${solutionPrefix}acr${uniqueString(resourceGroup().id)}', 50)
var postgresqlName = take('${solutionPrefix}-pg-${uniqueString(resourceGroup().id)}', 63)
var keyVaultName = take('${solutionPrefix}-kv-${uniqueString(resourceGroup().id)}',24)
var aksClusterName = take('${solutionPrefix}-aks-${uniqueString(resourceGroup().id)}', 63)
var observabilityNamePrefix = take('${solutionPrefix}-aks-mon-${uniqueString(resourceGroup().id)}', 43)
var effectiveContainerRegistrySku = enablePrivateNetworking ? 'Premium' : containerRegistrySku
var privateCidr = enablePrivateNetworking ? parseCidr(vnetAddressPrefix) : { network: '', cidr: 0 }
var isPrivate172 = startsWith(privateCidr.network, '172.') ? privateCidr.cidr >= 12 && int(split(privateCidr.network, '.')[1]) >= 16 && int(split(privateCidr.network, '.')[1]) <= 31 : false
var isRfc1918 = startsWith(privateCidr.network, '10.') || isPrivate172 || (startsWith(privateCidr.network, '192.168.') && privateCidr.cidr >= 16)
var addressPrefixIsValid = enablePrivateNetworking ? vnetAddressPrefix == '${privateCidr.network}/${privateCidr.cidr}' && privateCidr.cidr >= 8 && privateCidr.cidr <= 22 && isRfc1918 : true
var usesAksAutomatic = environment().name == 'AzureCloud'

module configurationValidation './modules/configurationValidation.bicep' = {
  name: 'configurationValidation'
  params: {
    #disable-next-line BCP329
    nodeCountValidation: aksMaximumNodeCount >= aksMinimumNodeCount ? 1 : 0
    #disable-next-line BCP329
    supportedCloudValidation: contains(['AzureCloud', 'AzureUSGovernment'], environment().name) ? 1 : 0
  }
}

module privateNetworking './modules/privateNetworking.bicep' = if (enablePrivateNetworking) {
  name: 'privateNetworking'
  params: {
    name: '${solutionPrefix}-vnet-${uniqueString(resourceGroup().id)}'
    location: location
    vnetAddressPrefix: enablePrivateNetworking ? vnetAddressPrefix : '10.0.0.0/22'
    // Deliberately pass zero for invalid inputs so ARM parameter constraints reject them.
    #disable-next-line BCP329
    addressPrefixValidation: addressPrefixIsValid ? 1 : 0
    #disable-next-line BCP329
    supportedCloudValidation: contains(['AzureCloud', 'AzureUSGovernment'], environment().name) ? 1 : 0
    cloudName: environment().name
    clusterIdentityName: '${solutionPrefix}-aks-identity-${uniqueString(resourceGroup().id)}'
    tags: tags
  }
}


#disable-next-line no-deployments-resources
resource customerUsageAttribution 'Microsoft.Resources/deployments@2025-04-01' = {
  name: 'pid-42712e66-a7a9-4750-9722-beed5e9cc104-partnercenter'
  properties: {
    mode: 'Incremental'
    template: {
      '$schema': 'https://schema.management.azure.com/schemas/2019-04-01/deploymentTemplate.json#'
      contentVersion: '1.0.0.0'
      resources: []
    }
  }
}

module storageAccount './modules/storageAccount.bicep' = {
  name: 'storageAccount'
  params: {
    name: storageAccountName
    location: location
    tags: tags
    sku: storageSku
    accessTier: accessTier
    allowSharedKeyAccess: allowSharedKeyAccess
    enablePrivateNetworking: enablePrivateNetworking
  }
}

module containerRegistry './modules/containerRegistry.bicep' = {
  name: 'containerRegistry'
  params: {
    location: location
    name: containerRegistryName
    sku: effectiveContainerRegistrySku
    enablePrivateNetworking: enablePrivateNetworking
    tags: tags
  }
}

module postgresql './modules/postgresql.bicep' = {
  name: 'postgresql'
  params: {
    location: location
    name: postgresqlName
    administratorLogin: postgresqlAdministratorLogin
    administratorPassword: postgresqlAdministratorPassword
    enablePrivateNetworking: enablePrivateNetworking
    tags: tags
  }
}

module keyVault './modules/keyVault.bicep' = {
  name: 'keyVault'
  params: {
    location: location
    name: keyVaultName
    enablePrivateNetworking: enablePrivateNetworking
    tags: tags
  }
}

module aksObservability './modules/aksObservability.bicep' = {
  name: 'aksObservability'
  params: {
    location: location
    namePrefix: observabilityNamePrefix
    tier: aksObservabilityTier
    tags: tags
  }
}

module aksAutomatic './modules/aksAutomatic.bicep' = if (usesAksAutomatic) {
  name: 'aksAutomatic'
  params: {
    location: location
    name: aksClusterName
    containerRegistryName: containerRegistry.outputs.name
    enablePrivateNetworking: enablePrivateNetworking
    apiServerSubnetId: enablePrivateNetworking ? privateNetworking!.outputs.apiServerSubnetId : ''
    userNodeSubnetId: enablePrivateNetworking ? privateNetworking!.outputs.userNodeSubnetId : ''
    systemNodeSubnetId: enablePrivateNetworking ? privateNetworking!.outputs.systemNodeSubnetId : ''
    clusterIdentityId: enablePrivateNetworking ? privateNetworking!.outputs.clusterIdentityId : ''
    logAnalyticsWorkspaceResourceId: aksObservability.outputs.logAnalyticsWorkspaceId
    enablePrometheus: aksObservabilityTier == 'Full'
    azureMonitorDataCollectionRuleId: aksObservability.outputs.azureMonitorDataCollectionRuleId
    tags: tags
  }
}


module aksStandard './modules/aksStandard.bicep' = if (!usesAksAutomatic) {
  name: 'aksStandard'
  params: {
    location: location
    name: aksClusterName
    containerRegistryName: containerRegistry.outputs.name
    enablePrivateNetworking: enablePrivateNetworking
    apiServerSubnetId: enablePrivateNetworking ? privateNetworking!.outputs.apiServerSubnetId : ''
    nodeSubnetId: enablePrivateNetworking ? privateNetworking!.outputs.userNodeSubnetId : ''
    clusterIdentityId: enablePrivateNetworking ? privateNetworking!.outputs.clusterIdentityId : ''
    systemNodeVmSize: aksSystemNodeVmSize
    userNodeVmSize: aksUserNodeVmSize
    minimumNodeCount: aksMinimumNodeCount
    maximumNodeCount: aksMaximumNodeCount
    logAnalyticsWorkspaceResourceId: aksObservability.outputs.logAnalyticsWorkspaceId
    enablePrometheus: aksObservabilityTier == 'Full'
    azureMonitorDataCollectionRuleId: aksObservability.outputs.azureMonitorDataCollectionRuleId
    tags: tags
  }
}
/*
module privateEndpoints './modules/privateEndpoints.bicep' = if (enablePrivateNetworking) {
  name: 'privateEndpoints'
  params: {
    location: location
    subnetId: enablePrivateNetworking ? privateNetworking!.outputs.privateEndpointSubnetId : ''
    tags: tags
    targets: enablePrivateNetworking ? [
      {
        name: '${storageAccountName}-blob-pe'
        resourceId: storageAccount.outputs.id
        groupId: 'blob'
        dnsZoneId: privateNetworking!.outputs.dnsZoneIds.blob
      }
      {
        name: '${containerRegistryName}-pe'
        resourceId: containerRegistry.outputs.id
        groupId: 'registry'
        dnsZoneId: privateNetworking!.outputs.dnsZoneIds.registry
      }
      {
        name: '${postgresqlName}-pe'
        resourceId: postgresql.outputs.id
        groupId: 'postgresqlServer'
        dnsZoneId: privateNetworking!.outputs.dnsZoneIds.postgresql
      }
      {
        name: '${keyVaultName}-pe'
        resourceId: keyVault.outputs.id
        groupId: 'vault'
        dnsZoneId: privateNetworking!.outputs.dnsZoneIds.vault
      }
    ] : []
  }
}

output vnetId string = enablePrivateNetworking ? privateNetworking!.outputs.vnetId : ''
output apiServerSubnetId string = enablePrivateNetworking ? privateNetworking!.outputs.apiServerSubnetId : ''
output systemNodeSubnetId string = enablePrivateNetworking ? privateNetworking!.outputs.systemNodeSubnetId : ''
output userNodeSubnetId string = enablePrivateNetworking ? privateNetworking!.outputs.userNodeSubnetId : ''
output privateEndpointSubnetId string = enablePrivateNetworking ? privateNetworking!.outputs.privateEndpointSubnetId : ''
output privateDnsZoneIds object = enablePrivateNetworking ? privateNetworking!.outputs.dnsZoneIds : {}
output privateEndpointIds array = enablePrivateNetworking ? privateEndpoints!.outputs.endpointIds : []
output aksClusterId string = usesAksAutomatic ? aksAutomatic!.outputs.id : aksStandard!.outputs.id
output aksClusterName string = usesAksAutomatic ? aksAutomatic!.outputs.name : aksStandard!.outputs.name
output aksClusterFqdn string = usesAksAutomatic ? aksAutomatic!.outputs.fqdn : aksStandard!.outputs.fqdn
output aksKubeletIdentityObjectId string = usesAksAutomatic ? aksAutomatic!.outputs.kubeletIdentityObjectId : aksStandard!.outputs.kubeletIdentityObjectId
output aksClusterType string = usesAksAutomatic ? 'Automatic' : 'Standard'
output logAnalyticsWorkspaceId string = aksObservability.outputs.logAnalyticsWorkspaceId
output azureMonitorWorkspaceId string = aksObservability.outputs.azureMonitorWorkspaceId
output grafanaId string = aksObservability.outputs.grafanaId
output grafanaEndpoint string = aksObservability.outputs.grafanaEndpoint
output storageAccountName string = storageAccount.outputs.name
output storageAccountId string = storageAccount.outputs.id
output blobEndpoint string = storageAccount.outputs.blobEndpoint
output containerRegistryId string = containerRegistry.outputs.id
output containerRegistryLoginServer string = containerRegistry.outputs.loginServer
output postgresqlServerId string = postgresql.outputs.id
output postgresqlServerFqdn string = postgresql.outputs.fullyQualifiedDomainName
output keyVaultId string = keyVault.outputs.id
output keyVaultUri string = keyVault.outputs.vaultUri
*/