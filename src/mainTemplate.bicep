// mainTemplate.bicep
// Solution template for Azure Marketplace: storage, registry, PostgreSQL, Key Vault, and App Service.
// Build to ARM JSON before packaging:  az bicep build --file .\mainTemplate.bicep --outdir .\

metadata description = 'Deploys StorageV2, Azure Container Registry, PostgreSQL Flexible Server, Key Vault, and Linux App Service for an Azure Marketplace private plan.'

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

@description('Lowercase letters and numbers, starting with a letter. Used to name the registry, PostgreSQL server, vault, and web app.')
@minLength(3)
@maxLength(10)
param solutionPrefix string = 'pgsql'

@description('Container Registry pricing tier.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param containerRegistrySku string = 'Basic'

@description('Linux App Service plan size. Confirm regional availability before deployment.')
@allowed([
  'S1'
  'S2'
  'S3'
  'P0v4'
  'P1v4'
  'P2v4'
  'P3v4'
])
param appServiceSku string = 'P0v4'

@description('Enable CPU-based autoscaling of the App Service plan. When disabled, initial capacity is the minimum instance count.')
param appServiceAutoscaleEnabled bool = true

@description('Minimum and default plan instances; must not exceed the maximum. Standard supports up to 10 instances.')
@minValue(1)
@maxValue(30)
param appServiceMinimumInstanceCount int = 1

@description('Maximum plan instances; must be at least the minimum. Standard supports up to 10; Premium v3 up to 30.')
@minValue(1)
@maxValue(30)
param appServiceMaximumInstanceCount int = 3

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

// module appService './modules/appService.bicep' = {
//   name: 'appService'
//   params: {
//     location: location
//     name: '${solutionPrefix}-app-${uniqueString(resourceGroup().id)}'
//     containerRegistryName: containerRegistry.outputs.name
//     sku: appServiceSku
//     autoscaleEnabled: appServiceAutoscaleEnabled
//     minimumInstanceCount: appServiceMinimumInstanceCount
//     maximumInstanceCount: appServiceMaximumInstanceCount
//     tags: tags
//   }
// }

// output appServicePlanId string = appService.outputs.planId
// output appServicePlanName string = appService.outputs.planName
// output webAppId string = appService.outputs.id
// output webAppName string = appService.outputs.name
// output webAppUrl string = appService.outputs.url
// output stagingSlotId string = appService.outputs.stagingId
// output stagingSlotName string = appService.outputs.stagingName
// output stagingSlotUrl string = appService.outputs.stagingUrl
output storageAccountName string = storageAccount.outputs.name
output storageAccountId string = storageAccount.outputs.id
output blobEndpoint string = storageAccount.outputs.blobEndpoint
output containerRegistryId string = containerRegistry.outputs.id
output containerRegistryLoginServer string = containerRegistry.outputs.loginServer
output postgresqlServerId string = postgresql.outputs.id
output postgresqlServerFqdn string = postgresql.outputs.fullyQualifiedDomainName
output keyVaultId string = keyVault.outputs.id
output keyVaultUri string = keyVault.outputs.vaultUri
