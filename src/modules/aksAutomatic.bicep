@description('Azure region for the AKS Automatic cluster.')
param location string

@description('AKS cluster name and DNS prefix.')
param name string

@description('Name of the solution registry from which AKS can pull images.')
param containerRegistryName string

@description('Create a private cluster and attach it to the supplied custom network.')
param enablePrivateNetworking bool = false

@description('Custom VNet CIDR. Used to select non-overlapping Kubernetes service and pod ranges.')
param vnetAddressPrefix string = ''

@description('API server subnet for a private AKS cluster.')
param apiServerSubnetId string = ''

@description('User node subnet for a private AKS Automatic cluster.')
param userNodeSubnetId string = ''

@description('System node subnet for a private AKS Automatic cluster.')
param systemNodeSubnetId string = ''

@description('Resource ID of the user-assigned identity used with a custom VNet.')
param clusterIdentityId string = ''

@description('Log Analytics workspace resource ID for Container Insights.')
param logAnalyticsWorkspaceResourceId string = ''

@description('Resource tags.')
param tags object = {}

var useContainerInsights = !empty(logAnalyticsWorkspaceResourceId)
var vnetUsesTenRange = startsWith(vnetAddressPrefix, '10.')
var serviceCidr = vnetUsesTenRange ? '172.16.0.0/16' : '192.168.0.0/16'
var dnsServiceIP = vnetUsesTenRange ? '172.16.0.10' : '192.168.0.10'
var podCidr = vnetUsesTenRange ? '172.17.0.0/16' : '10.244.0.0/16'
var clusterIdentity = enablePrivateNetworking ? {
  type: 'UserAssigned'
  userAssignedIdentities: {
    '${clusterIdentityId}': {}
  }
} : {
  type: 'SystemAssigned'
}

#disable-next-line BCP081
resource cluster 'Microsoft.ContainerService/managedClusters@2025-10-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: 'Automatic'
    tier: 'Standard'
  }
  identity: clusterIdentity
  properties: {
    dnsPrefix: name
    apiServerAccessProfile: enablePrivateNetworking ? {
      enablePrivateCluster: true
      enablePrivateClusterPublicFQDN: false
      enableVnetIntegration: true
      subnetId: apiServerSubnetId
    } : {
      enablePrivateCluster: false
    }
    networkProfile: enablePrivateNetworking ? {
      outboundType: 'loadBalancer'
      serviceCidr: serviceCidr
      dnsServiceIP: dnsServiceIP
      podCidr: podCidr
    } : null
    nodeProvisioningProfile: {
      mode: 'Automatic'
    }
    agentPoolProfiles: [
      {
        name: 'agentpool'
        count: 2
        osDiskSizeGB: 220
        osDiskType: 'Ephemeral'
        type: 'VirtualMachineScaleSets'
        availabilityZones: [
            '1'
            '2'
            '3'
        ]
        maxPods: 110
        vmSize: 'Standard_D4ds_v7'
        osType: 'Linux'
        mode: 'System'
        vnetSubnetID: enablePrivateNetworking ? systemNodeSubnetId : null
      }
      {
        name: 'userpool'
        count: 1
        osDiskSizeGB: 220
        osDiskType: 'Managed'
        type: 'VirtualMachineScaleSets'
        availabilityZones: [
            '1'
            '2'
            '3'
        ]
        maxPods: 110
        vmSize: 'Standard_D4ds_v7'
        osType: 'Linux'
        mode: 'User'
        vnetSubnetID: enablePrivateNetworking ? userNodeSubnetId : null
      }
    ]
  }


}

resource registry 'Microsoft.ContainerRegistry/registries@2025-11-01' existing = {
  name: containerRegistryName
}

var acrPullRoleDefinitionId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d')

resource acrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, cluster.id, acrPullRoleDefinitionId)
  scope: registry
  properties: {
    roleDefinitionId: acrPullRoleDefinitionId
    principalId: cluster.properties.identityProfile.kubeletidentity.objectId
    principalType: 'ServicePrincipal'
  }
}

resource diagnosticSettings 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (useContainerInsights) {
  name: 'aks-control-plane'
  scope: cluster
  properties: {
    workspaceId: logAnalyticsWorkspaceResourceId
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      {
        category: 'kube-apiserver'
        enabled: true
      }
      {
        category: 'kube-audit'
        enabled: true
      }
      {
        category: 'kube-audit-admin'
        enabled: true
      }
      {
        category: 'kube-controller-manager'
        enabled: true
      }
      {
        category: 'kube-scheduler'
        enabled: true
      }
      {
        category: 'cluster-autoscaler'
        enabled: true
      }
      {
        category: 'guard'
        enabled: true
      }
    ]
  }
}

output id string = cluster.id
output name string = cluster.name
output fqdn string = enablePrivateNetworking ? cluster.properties.privateFQDN : cluster.properties.fqdn
output kubeletIdentityObjectId string = cluster.properties.identityProfile.kubeletidentity.objectId
