@description('Azure region shared by the AKS cluster and its supporting network resources.')
param location string

@description('Solution VNet name.')
param name string

@description('Canonical RFC1918 IPv4 CIDR, /8 through /22, validated by the root template.')
param vnetAddressPrefix string

@minValue(1)
@maxValue(2147483647)
@description('Positive validation sentinel: the root passes 1 for a canonical, aligned RFC1918 IPv4 CIDR (/8 through /22), or 0 to reject it.')
param addressPrefixValidation int

@minValue(1)
@maxValue(2147483647)
@description('Positive validation sentinel: the root passes 1 for AzureCloud or AzureUSGovernment, or 0 to reject other clouds.')
param supportedCloudValidation int

@description('Cloud name used to select the explicitly supported private DNS mapping.')
param cloudName string

@description('Name of the identity AKS uses to manage a custom VNet.')
param clusterIdentityName string

@description('Resource tags.')
param tags object = {}

var cloudZones = {
  AzureCloud: [
    'privatelink.blob.${environment().suffixes.storage}'
    'privatelink.azurecr.io'
    'privatelink.postgres.database.azure.com'
    'privatelink.vaultcore.azure.net'
  ]
  AzureUSGovernment: [
    'privatelink.blob.${environment().suffixes.storage}'
    'privatelink.azurecr.us'
    'privatelink.postgres.database.usgovcloudapi.net'
    'privatelink.vaultcore.usgovcloudapi.net'
  ]
}

resource clusterIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2024-11-30' = {
  name: clusterIdentityName
  location: location
  tags: tags
}

resource network 'Microsoft.Network/virtualNetworks@2025-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [vnetAddressPrefix]
    }
    subnets: [
      {
        name: 'aks-api-server'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressPrefix, 28, 0)
          delegations: [
            {
              name: 'aks-api-server'
              properties: {
                serviceName: 'Microsoft.ContainerService/managedClusters'
              }
            }
          ]
        }
      }
      {
        name: 'aks-system-nodes'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressPrefix, 24, 1)
        }
      }
      {
        name: 'aks-user-nodes'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressPrefix, 24, 2)
        }
      }
      {
        name: 'private-endpoints'
        properties: {
          addressPrefix: cidrSubnet(vnetAddressPrefix, 24, 3)
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
    ]
  }
}

var networkContributorRoleDefinitionId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4d97b98b-1d4f-4787-a291-c67834d212e7')

resource networkContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(network.id, clusterIdentity.id, networkContributorRoleDefinitionId)
  scope: network
  properties: {
    roleDefinitionId: networkContributorRoleDefinitionId
    principalId: clusterIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for zoneName in cloudZones[cloudName]: {
  name: zoneName
  location: 'global'
  tags: tags
}]

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (zoneName, i) in cloudZones[cloudName]: {
  parent: zones[i]
  name: name
  location: 'global'
  tags: tags
  properties: {
    registrationEnabled: false
    virtualNetwork: {
      id: network.id
    }
  }
}]

output vnetId string = network.id
output apiServerSubnetId string = resourceId('Microsoft.Network/virtualNetworks/subnets', network.name, 'aks-api-server')
output systemNodeSubnetId string = resourceId('Microsoft.Network/virtualNetworks/subnets', network.name, 'aks-system-nodes')
output userNodeSubnetId string = resourceId('Microsoft.Network/virtualNetworks/subnets', network.name, 'aks-user-nodes')
output privateEndpointSubnetId string = resourceId('Microsoft.Network/virtualNetworks/subnets', network.name, 'private-endpoints')
output clusterIdentityId string = clusterIdentity.id
output clusterIdentityPrincipalId string = clusterIdentity.properties.principalId
output dnsZoneIds object = {
  blob: zones[0].id
  registry: zones[1].id
  postgresql: zones[2].id
  vault: zones[3].id
}
output configurationValidated bool = addressPrefixValidation > 0 && supportedCloudValidation > 0
