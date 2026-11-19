@description('Azure region for the registry.')
param location string

@description('Globally unique registry name.')
param name string

@description('Container Registry pricing tier.')
@allowed([
  'Basic'
  'Standard'
  'Premium'
])
param sku string = 'Basic'

@description('Use Premium and disable public network access for Private Link.')
param enablePrivateNetworking bool = false

@description('Resource tags.')
param tags object = {}

resource registry 'Microsoft.ContainerRegistry/registries@2025-11-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: enablePrivateNetworking ? 'Premium' : sku
  }
  properties: {
    adminUserEnabled: false
    publicNetworkAccess: enablePrivateNetworking ? 'Disabled' : 'Enabled'
    networkRuleBypassOptions: enablePrivateNetworking ? 'None' : 'AzureServices'
  }
}

output id string = registry.id
output name string = registry.name
output loginServer string = registry.properties.loginServer
