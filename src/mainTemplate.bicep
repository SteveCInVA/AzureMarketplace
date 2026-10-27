// mainTemplate.bicep
// Solution template for Azure Marketplace: storage, registry, PostgreSQL, Key Vault, and AKS.
// Build to ARM JSON before packaging:  az bicep build --file .\mainTemplate.bicep --outdir .\

metadata description = 'Deploys StorageV2, Azure Container Registry, PostgreSQL Flexible Server, Key Vault, and AKS Automatic for an Azure Marketplace private plan.'

@description('Location for all resources. arm-ttk expects this default.')
param location string = resourceGroup().location

@description('Lowercase letters and numbers only. A unique suffix is appended to form a globally unique name.')
@minLength(3)
@maxLength(11)
param storageAccountPrefix string = 'stmkt'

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
@minLength(3)
@maxLength(10)
param solutionPrefix string = 'mkt'

@description('Container Registry pricing tier.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param containerRegistrySku string = 'Basic'

@description('PostgreSQL administrator login. Do not use a reserved name such as postgres or admin.')
@minLength(1)
@maxLength(63)
param postgresqlAdministratorLogin string = 'mktadmin'

@secure()
@description('PostgreSQL administrator password. Supply securely at deployment time; never store it in a parameter file.')
@minLength(8)
@maxLength(128)
param postgresqlAdministratorPassword string

@description('Tags applied to all resources.')
param tags object = {}

var storageAccountName = take(toLower('${storageAccountPrefix}${uniqueString(resourceGroup().id)}'), 24)

module storageAccount './modules/storageAccount.bicep' = {
  name: 'storageAccount'
  params: {
    name: storageAccountName
    location: location
    tags: tags
    sku: storageSku
    accessTier: accessTier
    allowSharedKeyAccess: allowSharedKeyAccess
  }
}

module containerRegistry './modules/containerRegistry.bicep' = {
  name: 'containerRegistry'
  params: {
    location: location
    name: '${solutionPrefix}acr${uniqueString(resourceGroup().id)}'
    sku: containerRegistrySku
    tags: tags
  }
}

module postgresql './modules/postgresql.bicep' = {
  name: 'postgresql'
  params: {
    location: location
    name: '${solutionPrefix}-pg-${uniqueString(resourceGroup().id)}'
    administratorLogin: postgresqlAdministratorLogin
    administratorPassword: postgresqlAdministratorPassword
    tags: tags
  }
}

module keyVault './modules/keyVault.bicep' = {
  name: 'keyVault'
  params: {
    location: location
    name: '${solutionPrefix}-${uniqueString(resourceGroup().id)}'
    tags: tags
  }
}

module aks './modules/aks.bicep' = {
  name: 'aks'
  params: {
    location: location
    name: '${solutionPrefix}-aks-${uniqueString(resourceGroup().id)}'
    containerRegistryName: containerRegistry.outputs.name
    tags: tags
  }
}

output aksClusterId string = aks.outputs.id
output aksClusterName string = aks.outputs.name
output aksClusterFqdn string = aks.outputs.fqdn
output storageAccountName string = storageAccount.outputs.name
output storageAccountId string = storageAccount.outputs.id
output blobEndpoint string = storageAccount.outputs.blobEndpoint
output containerRegistryId string = containerRegistry.outputs.id
output containerRegistryLoginServer string = containerRegistry.outputs.loginServer
output postgresqlServerId string = postgresql.outputs.id
output postgresqlServerFqdn string = postgresql.outputs.fullyQualifiedDomainName
output keyVaultId string = keyVault.outputs.id
output keyVaultUri string = keyVault.outputs.vaultUri
