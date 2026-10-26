@description('Azure region for the PostgreSQL server.')
param location string

@description('Globally unique PostgreSQL server name.')
param name string

@description('PostgreSQL administrator login.')
param administratorLogin string

@secure()
@description('PostgreSQL administrator password.')
param administratorPassword string

@description('Resource tags.')
param tags object = {}

resource server 'Microsoft.DBforPostgreSQL/flexibleServers@2025-08-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: 'Standard_B1ms'
    tier: 'Burstable'
  }
  properties: {
    version: '16'
    administratorLogin: administratorLogin
    administratorLoginPassword: administratorPassword
    authConfig: {
      passwordAuth: 'Enabled'
      activeDirectoryAuth: 'Disabled'
    }
    storage: {
      storageSizeGB: 32
    }
    backup: {
      backupRetentionDays: 7
      geoRedundantBackup: 'Disabled'
    }
    network: {
      publicNetworkAccess: 'Enabled'
    }
    highAvailability: {
      mode: 'Disabled'
    }
  }
}

output id string = server.id
output fullyQualifiedDomainName string = server.properties.fullyQualifiedDomainName
