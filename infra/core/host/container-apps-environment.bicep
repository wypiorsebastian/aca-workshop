@description('The name of the Container Apps environment')
param name string

@description('The location for the Container Apps environment')
param location string = resourceGroup().location

@description('Tags to apply to the resource')
param tags object = {}

@description('The Log Analytics workspace customer ID')
param logAnalyticsCustomerId string

@description('The Log Analytics workspace shared key')
@secure()
param logAnalyticsSharedKey string

resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2025-07-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalyticsCustomerId
        sharedKey: logAnalyticsSharedKey
      }
    }
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
  }
}


@description('The resource ID of the Container Apps environment')
output id string = containerAppsEnvironment.id

@description('The name of the Container Apps environment')
output name string = containerAppsEnvironment.name

@description('The default domain of the Container Apps environment')
output defaultDomain string = containerAppsEnvironment.properties.defaultDomain

@description('The static IP of the Container Apps environment')
output staticIp string = containerAppsEnvironment.properties.staticIp
