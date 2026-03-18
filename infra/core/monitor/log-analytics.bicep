@description('The name of the Log Analytics workspace')
param name string

@description('The location for the Log Analytics workspace')
param location string = resourceGroup().location

@description('Tags to apply to the resource')
param tags object = {}

@description('The retention period in days')
@minValue(30)
@maxValue(730)
param retentionInDays int = 30

@description('Daily ingestion cap in GB. -1 = no limit. Set to protect against cost overruns.')
param dailyQuotaGb int = -1

resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2022-10-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: retentionInDays
    workspaceCapping: {
      dailyQuotaGb: dailyQuotaGb
    }
  }
}

@description('The resource ID of the Log Analytics workspace')
output id string = logAnalytics.id

@description('The name of the Log Analytics workspace')
output name string = logAnalytics.name

@description('The customer ID (workspace ID) of the Log Analytics workspace')
output customerId string = logAnalytics.properties.customerId

@description('The primary shared key of the Log Analytics workspace')
@secure()
output sharedKey string = logAnalytics.listKeys().primarySharedKey
