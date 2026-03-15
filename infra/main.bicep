targetScope = 'subscription'

@description('Name of the environment (used for resource naming)')
param environmentName string

@description('Primary location for all resources')
param location string

@description('Image tag for container images')
param imageTag string = 'latest'

@description('Use placeholder image for initial deployment (before real images are pushed to ACR)')
param usePlaceholderImage bool = false

// Generate a unique suffix for globally unique resource names
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

// Resource names following abbreviations.json conventions
var resourceGroupName = 'rg-${environmentName}'
var logAnalyticsName = 'log-${environmentName}'
var userIdentityName = 'id-${environmentName}'
var containerRegistryName = 'cr${resourceToken}'
var containerAppsEnvironmentName = 'cae-${environmentName}'
var productsApiName = 'ca-products-${resourceToken}'
var inventoryApiName = 'ca-inventory-${resourceToken}'
var storeFrontendName = 'ca-frontend-${resourceToken}'

// Tags applied to all resources
var tags = {
  'azd-env-name': environmentName
}

// Create resource group
resource rg 'Microsoft.Resources/resourceGroups@2022-09-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

// Deploy Log Analytics workspace
module logAnalytics 'core/monitor/log-analytics.bicep' = {
  name: 'log-analytics'
  scope: rg
  params: {
    name: logAnalyticsName
    location: location
    tags: tags
  }
}

// Deploy User-Assigned Managed Identity
module userIdentity 'core/security/user-assigned-identity.bicep' = {
  name: 'user-identity'
  scope: rg
  params: {
    name: userIdentityName
    location: location
    tags: tags
  }
}

// Deploy Container Registry
module containerRegistry 'core/host/container-registry.bicep' = {
  name: 'container-registry'
  scope: rg
  params: {
    name: containerRegistryName
    location: location
    tags: tags
  }
}

// Grant ACR Pull access to the managed identity
module registryAccess 'core/security/registry-access.bicep' = {
  name: 'registry-access'
  scope: rg
  params: {
    containerRegistryName: containerRegistry.outputs.name
    principalId: userIdentity.outputs.principalId
  }
  dependsOn: [
    containerRegistry
    userIdentity
  ]
}

// Deploy Container Apps Environment
module containerAppsEnvironment 'core/host/container-apps-environment.bicep' = {
  name: 'container-apps-environment'
  scope: rg
  params: {
    name: containerAppsEnvironmentName
    location: location
    tags: tags
    logAnalyticsCustomerId: logAnalytics.outputs.customerId
    logAnalyticsSharedKey: logAnalytics.outputs.sharedKey
  }
}

// Deploy Products API (internal service)
module productsApi 'app/products-api.bicep' = {
  name: 'products-api'
  scope: rg
  params: {
    name: productsApiName
    location: location
    tags: tags
    containerAppsEnvironmentName: containerAppsEnvironment.outputs.name
    containerRegistryName: containerRegistry.outputs.name
    userAssignedIdentityId: userIdentity.outputs.id
    imageTag: imageTag
    usePlaceholderImage: usePlaceholderImage
  }
  dependsOn: [
    registryAccess
  ]
}

// Deploy Inventory API (external service with CORS)
module inventoryApi 'app/inventory-api.bicep' = {
  name: 'inventory-api'
  scope: rg
  params: {
    name: inventoryApiName
    location: location
    tags: tags
    containerAppsEnvironmentName: containerAppsEnvironment.outputs.name
    containerRegistryName: containerRegistry.outputs.name
    userAssignedIdentityId: userIdentity.outputs.id
    imageTag: imageTag
    productsApiUrl: productsApi.outputs.internalUrl
    usePlaceholderImage: usePlaceholderImage
  }
  dependsOn: [
    registryAccess
  ]
}

// Deploy Store Frontend (external service)
module storeFrontend 'app/store-frontend.bicep' = {
  name: 'store-frontend'
  scope: rg
  params: {
    name: storeFrontendName
    location: location
    tags: tags
    containerAppsEnvironmentName: containerAppsEnvironment.outputs.name
    containerRegistryName: containerRegistry.outputs.name
    userAssignedIdentityId: userIdentity.outputs.id
    imageTag: imageTag
    usePlaceholderImage: usePlaceholderImage
  }
  dependsOn: [
    registryAccess
  ]
}

// Outputs for deployment scripts and azd
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = containerRegistry.outputs.loginServer
output AZURE_CONTAINER_REGISTRY_NAME string = containerRegistry.outputs.name
output STORE_FRONTEND_URL string = storeFrontend.outputs.externalUrl
output INVENTORY_API_URL string = inventoryApi.outputs.externalUrl
output PRODUCTS_API_INTERNAL_URL string = productsApi.outputs.internalUrl
output AZURE_RESOURCE_GROUP string = rg.name
