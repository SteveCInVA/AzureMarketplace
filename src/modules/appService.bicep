@description('Azure region for the Linux App Service plan and apps.')
param location string

@description('Production web app name. The plan and staging slot derive their names from it.')
param name string

@description('Name of the solution registry from which production and staging can pull images.')
param containerRegistryName string

@description('App Service plan size; all supported sizes provide slots and rule-based autoscaling.')
@allowed([
  'S1'
  'S2'
  'S3'
  'P0v4'
  'P1v4'
  'P2v4'
  'P3v4'
])
param sku string = 'P0v4'

@description('Enable CPU-based autoscaling of the shared App Service plan.')
param autoscaleEnabled bool = true

@description('Minimum and default plan instance count. Must not exceed maximumInstanceCount.')
@minValue(1)
@maxValue(30)
param minimumInstanceCount int = 1

@description('Maximum plan instance count. Standard supports up to 10; Premium v3 supports up to 30.')
@minValue(1)
@maxValue(30)
param maximumInstanceCount int = 3

@description('Resource tags.')
param tags object = {}

var planName = '${name}-plan'
var siteConfig = {
  alwaysOn: true
  acrUseManagedIdentityCreds: true
  minTlsVersion: '1.2'
  scmMinTlsVersion: '1.2'
  ftpsState: 'Disabled'
}

resource plan 'Microsoft.Web/serverfarms@2025-03-01' = {
  name: planName
  location: location
  tags: tags
  kind: 'linux'
  sku: {
    name: sku
    tier: startsWith(sku, 'P') ? 'PremiumV4' : 'Standard'
    capacity: minimumInstanceCount
  }
  properties: {
    reserved: true
  }
}

resource app 'Microsoft.Web/sites@2025-03-01' = {
  name: name
  location: location
  tags: tags
  kind: 'app,linux,container'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    publicNetworkAccess: 'Enabled'
    siteConfig: siteConfig
  }
}

resource staging 'Microsoft.Web/sites/slots@2025-03-01' = {
  parent: app
  name: 'staging'
  location: location
  tags: tags
  kind: 'app,linux,container'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    publicNetworkAccess: 'Enabled'
    siteConfig: siteConfig
  }
}

resource productionFtpPublishing 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2025-03-01' = {
  parent: app
  name: 'ftp'
  properties: {
    allow: false
  }
}

resource productionScmPublishing 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2025-03-01' = {
  parent: app
  name: 'scm'
  properties: {
    allow: false
  }
}

resource stagingFtpPublishing 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2025-03-01' = {
  parent: staging
  name: 'ftp'
  properties: {
    allow: false
  }
}

resource stagingScmPublishing 'Microsoft.Web/sites/slots/basicPublishingCredentialsPolicies@2025-03-01' = {
  parent: staging
  name: 'scm'
  properties: {
    allow: false
  }
}

resource registry 'Microsoft.ContainerRegistry/registries@2025-11-01' existing = {
  name: containerRegistryName
}

var acrPullRoleDefinitionId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d')

resource productionAcrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, app.id, acrPullRoleDefinitionId)
  scope: registry
  properties: {
    roleDefinitionId: acrPullRoleDefinitionId
    principalId: app.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

resource stagingAcrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(registry.id, staging.id, acrPullRoleDefinitionId)
  scope: registry
  properties: {
    roleDefinitionId: acrPullRoleDefinitionId
    principalId: staging.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

resource autoscale 'Microsoft.Insights/autoscalesettings@2022-10-01' = {
  name: '${name}-autoscale'
  location: location
  tags: tags
  properties: {
    enabled: autoscaleEnabled
    targetResourceUri: plan.id
    profiles: [
      {
        name: 'cpu'
        capacity: {
          minimum: string(minimumInstanceCount)
          default: string(minimumInstanceCount)
          maximum: string(maximumInstanceCount)
        }
        rules: [
          for rule in [
            { direction: 'Increase', operator: 'GreaterThan', threshold: 70, timeWindow: 'PT10M' }
            { direction: 'Decrease', operator: 'LessThan', threshold: 30, timeWindow: 'PT15M' }
          ]: {
            metricTrigger: {
              metricName: 'CpuPercentage'
              metricNamespace: 'Microsoft.Web/serverfarms'
              metricResourceUri: plan.id
              timeGrain: 'PT1M'
              statistic: 'Average'
              timeWindow: rule.timeWindow
              timeAggregation: 'Average'
              operator: rule.operator
              threshold: rule.threshold
              dividePerInstance: false
            }
            scaleAction: {
              direction: rule.direction
              type: 'ChangeCount'
              value: '1'
              cooldown: 'PT5M'
            }
          }
        ]
      }
    ]
  }
}

output planId string = plan.id
output planName string = plan.name
output id string = app.id
output name string = app.name
output url string = uri('https://${app.properties.defaultHostName}', '/')
output stagingId string = staging.id
output stagingName string = staging.name
output stagingUrl string = uri('https://${staging.properties.defaultHostName}', '/')
