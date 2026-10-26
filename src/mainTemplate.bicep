// mainTemplate.bicep
// Sample solution template for Azure Marketplace: deploys one secure general-purpose v2 storage account.
// Build to ARM JSON before packaging:  az bicep build --file .\mainTemplate.bicep --outdir .\

metadata description = 'Deploys a secure StorageV2 account. Sample solution template for an Azure Marketplace private plan.'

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

@description('Tags applied to the storage account.')
param tags object = {}

var storageAccountName = take(toLower('${storageAccountPrefix}${uniqueString(resourceGroup().id)}'), 24)

resource storageAccount 'Microsoft.Storage/storageAccounts@2025-01-01' = {
  name: storageAccountName
  location: location
  tags: tags
  sku: {
    name: storageSku
  }
  kind: 'StorageV2'
  properties: {
    accessTier: accessTier
    supportsHttpsTrafficOnly: true
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: allowSharedKeyAccess
    defaultToOAuthAuthentication: true
    publicNetworkAccess: 'Enabled'
    encryption: {
      keySource: 'Microsoft.Storage'
      requireInfrastructureEncryption: true
      services: {
        blob: {
          enabled: true
          keyType: 'Account'
        }
        file: {
          enabled: true
          keyType: 'Account'
        }
      }
    }
  }
}

output storageAccountName string = storageAccount.name
output storageAccountId string = storageAccount.id
output blobEndpoint string = storageAccount.properties.primaryEndpoints.blob
