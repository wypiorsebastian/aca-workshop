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

@description('ID subnetu dla VNet-injected ACA. Pozostaw puste dla srodowiska bez VNet.')
param infrastructureSubnetId string = ''

@description('Czy srodowisko ma byc dostepne tylko wewnetrznie (ILB). true = brak publicznego IP.')
param internalOnly bool = false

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
    vnetConfiguration: !empty(infrastructureSubnetId) ? {
      infrastructureSubnetId: infrastructureSubnetId
      internal: internalOnly
    } : null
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
