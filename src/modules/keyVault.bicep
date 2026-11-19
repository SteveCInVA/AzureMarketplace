@description('Azure region for the vault.')
param location string

@description('Globally unique vault name.')
param name string

@description('Disable public network access when private endpoints are provisioned.')
param enablePrivateNetworking bool = false

@description('Resource tags.')
param tags object = {}

resource vault 'Microsoft.KeyVault/vaults@2025-05-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    tenantId: tenant().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: true
    softDeleteRetentionInDays: 90
    publicNetworkAccess: enablePrivateNetworking ? 'Disabled' : 'Enabled'
    accessPolicies: []
  }
}

output id string = vault.id
output vaultUri string = vault.properties.vaultUri
