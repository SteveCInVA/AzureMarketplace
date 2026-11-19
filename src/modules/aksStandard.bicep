@description('Azure region for the AKS Standard cluster.')
param location string

@description('AKS cluster name and DNS prefix.')
param name string

@description('Name of the solution registry from which AKS can pull images.')
param containerRegistryName string

@description('Create a private cluster and attach it to the supplied custom network.')
param enablePrivateNetworking bool = false

@description('API server subnet for a private AKS cluster.')
param apiServerSubnetId string = ''

@description('Node subnet for a private AKS cluster.')
param nodeSubnetId string = ''

@description('Resource ID of the user-assigned identity used with a custom VNet.')
param clusterIdentityId string = ''

@description('System node VM size.')
param systemNodeVmSize string = 'Standard_D4as_v5'

@description('User node VM size.')
param userNodeVmSize string = 'Standard_D4as_v5'

@description('Minimum and initial node count.')
@minValue(1)
@maxValue(10)
param minimumNodeCount int = 1

@description('Maximum node count.')
@minValue(1)
@maxValue(50)
param maximumNodeCount int = 3

@description('Log Analytics workspace resource ID for Container Insights.')
param logAnalyticsWorkspaceResourceId string = ''

@description('Enable managed Prometheus metrics collection.')
param enablePrometheus bool = false

@description('Default Azure Monitor workspace data collection rule resource ID.')
param azureMonitorDataCollectionRuleId string = ''

@description('Resource tags.')
param tags object = {}

var useContainerInsights = !empty(logAnalyticsWorkspaceResourceId)
var clusterIdentity = enablePrivateNetworking ? {
  type: 'UserAssigned'
  userAssignedIdentities: {
    '${clusterIdentityId}': {}
  }
} : {
  type: 'SystemAssigned'
}
var nodeSubnet = enablePrivateNetworking ? nodeSubnetId : null

#disable-next-line BCP081
resource cluster 'Microsoft.ContainerService/managedClusters@2025-10-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: 'Base'
    tier: 'Standard'
  }
  identity: clusterIdentity
  properties: {
    dnsPrefix: name
    enableRBAC: true
    disableLocalAccounts: true
    aadProfile: {
      managed: true
      enableAzureRBAC: true
      tenantID: subscription().tenantId
    }
    apiServerAccessProfile: enablePrivateNetworking ? {
      enablePrivateCluster: true
      enablePrivateClusterPublicFQDN: false
      enableVnetIntegration: true
      subnetId: apiServerSubnetId
      privateDNSZone: 'system'
    } : {
      enablePrivateCluster: false
    }
    agentPoolProfiles: [
      {
        name: 'system'
        mode: 'System'
        type: 'VirtualMachineScaleSets'
        count: minimumNodeCount
        minCount: minimumNodeCount
        maxCount: maximumNodeCount
        enableAutoScaling: true
        vmSize: systemNodeVmSize
        osType: 'Linux'
        osSKU: 'AzureLinux'
        osDiskType: 'Ephemeral'
        vnetSubnetID: nodeSubnet
        nodeTaints: [
          'CriticalAddonsOnly=true:NoSchedule'
        ]
        upgradeSettings: {
          maxSurge: '33%'
        }
      }
      {
        name: 'user'
        mode: 'User'
        type: 'VirtualMachineScaleSets'
        count: minimumNodeCount
        minCount: minimumNodeCount
        maxCount: maximumNodeCount
        enableAutoScaling: true
        vmSize: userNodeVmSize
        osType: 'Linux'
        osSKU: 'AzureLinux'
        osDiskType: 'Ephemeral'
        vnetSubnetID: nodeSubnet
        upgradeSettings: {
          maxSurge: '33%'
        }
      }
    ]
    networkProfile: {
      networkPlugin: 'azure'
      networkPluginMode: 'overlay'
      networkDataplane: 'cilium'
      networkPolicy: 'cilium'
      loadBalancerSku: 'standard'
      outboundType: 'loadBalancer'
    }
    autoUpgradeProfile: {
      upgradeChannel: 'stable'
      nodeOSUpgradeChannel: 'SecurityPatch'
    }
    ingressProfile: {
      #disable-next-line BCP037
      gatewayAPI: {
        installation: 'Standard'
      }
      webAppRouting: {
        enabled: true
        #disable-next-line BCP037
        gatewayAPIImplementations: {
          appRoutingIstio: {
            mode: 'Enabled'
          }
        }
      }
    }
    oidcIssuerProfile: {
      enabled: true
    }
    securityProfile: {
      workloadIdentity: {
        enabled: true
      }
      imageCleaner: {
        enabled: true
        intervalHours: 24
      }
    }
    azureMonitorProfile: {
      metrics: {
        enabled: enablePrometheus
      }
    }
    addonProfiles: {
      omsagent: {
        enabled: useContainerInsights
        config: useContainerInsights ? {
          logAnalyticsWorkspaceResourceID: logAnalyticsWorkspaceResourceId
          useAADAuth: 'true'
        } : {}
      }
      azurepolicy: {
        enabled: true
      }
    }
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

#disable-next-line BCP174
resource prometheusAssociation 'Microsoft.ContainerService/managedClusters/providers/dataCollectionRuleAssociations@2025-05-11' = if (enablePrometheus) {
  name: '${cluster.name}/microsoft.insights/${name}-prometheus'
  location: location
  properties: {
    description: 'Association of the Azure Monitor workspace data collection rule with this AKS cluster.'
    dataCollectionRuleId: azureMonitorDataCollectionRuleId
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
