type endpointTarget = {
  name: string
  resourceId: string
  groupId: string
  dnsZoneId: string
}

@description('Azure region for the private endpoints.')
param location string

@description('Non-delegated private endpoint subnet ID.')
param subnetId string

@description('Private Link targets for solution services.')
param targets endpointTarget[]

@description('Resource tags.')
param tags object = {}

resource endpoints 'Microsoft.Network/privateEndpoints@2025-01-01' = [for target in targets: {
  name: target.name
  location: location
  tags: tags
  properties: {
    subnet: {
      id: subnetId
    }
    privateLinkServiceConnections: [
      {
        name: target.name
        properties: {
          privateLinkServiceId: target.resourceId
          groupIds: [target.groupId]
        }
      }
    ]
  }
}]

resource zoneGroups 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2025-01-01' = [for (target, i) in targets: {
  parent: endpoints[i]
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [
      {
        name: 'service'
        properties: {
          privateDnsZoneId: target.dnsZoneId
        }
      }
    ]
  }
}]

output endpointIds array = [for (target, i) in targets: endpoints[i].id]
