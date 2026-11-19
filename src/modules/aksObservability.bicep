@description('Azure region for AKS monitoring resources.')
param location string

@description('Name prefix for AKS monitoring resources.')
param namePrefix string

@description('Observability tier: None, Logs, or Full.')
@allowed([
  'None'
  'Logs'
  'Full'
])
param tier string = 'Logs'

@description('Resource tags.')
param tags object = {}

var enableLogs = tier != 'None'
var enablePrometheus = tier == 'Full'
var grafanaNameSuffix = uniqueString(resourceGroup().id, namePrefix)

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2025-02-01' = if (enableLogs) {
  name: '${namePrefix}-law'
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
    features: {
      disableLocalAuth: true
      enableLogAccessUsingOnlyResourcePermissions: true
    }
  }
}

resource monitorWorkspace 'Microsoft.Monitor/accounts@2023-04-03' = if (enablePrometheus) {
  name: '${namePrefix}-amw'
  location: location
  tags: tags
  properties: {
    publicNetworkAccess: 'Enabled'
  }
}

resource grafana 'Microsoft.Dashboard/grafana@2025-08-01' = if (enablePrometheus) {
  name: take('${take(namePrefix, 14)}-${grafanaNameSuffix}', 29)
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    publicNetworkAccess: 'Enabled'
    zoneRedundancy: 'Disabled'
    grafanaIntegrations: {
      azureMonitorWorkspaceIntegrations: [
        {
          azureMonitorWorkspaceResourceId: monitorWorkspace!.id
        }
      ]
    }
  }
}

var monitoringDataReaderRoleDefinitionId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'b0d8363b-8ddd-447d-831f-62ca05bff136')

resource grafanaMonitoringDataReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (enablePrometheus) {
  name: guid(monitorWorkspace!.id, grafana!.id, monitoringDataReaderRoleDefinitionId)
  scope: monitorWorkspace!
  properties: {
    roleDefinitionId: monitoringDataReaderRoleDefinitionId
    principalId: grafana!.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

output logAnalyticsWorkspaceId string = enableLogs ? logAnalytics!.id : ''
output azureMonitorWorkspaceId string = enablePrometheus ? monitorWorkspace!.id : ''
output azureMonitorDataCollectionRuleId string = enablePrometheus ? monitorWorkspace!.properties.defaultIngestionSettings.dataCollectionRuleResourceId : ''
output grafanaId string = enablePrometheus ? grafana!.id : ''
output grafanaEndpoint string = enablePrometheus ? grafana!.properties.endpoint : ''
