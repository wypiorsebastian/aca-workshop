@description('The name of the user-assigned managed identity')
param name string

@description('The location for the managed identity')
param location string = resourceGroup().location

@description('Tags to apply to the resource')
param tags object = {}

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: name
  location: location
  tags: tags
}

@description('The resource ID of the managed identity')
output id string = identity.id

@description('The name of the managed identity')
output name string = identity.name

@description('The principal ID of the managed identity')
output principalId string = identity.properties.principalId

@description('The client ID of the managed identity')
output clientId string = identity.properties.clientId
