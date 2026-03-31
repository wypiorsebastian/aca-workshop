targetScope = 'subscription'

@description('Name of the environment (used for resource naming)')
param environmentName string

@description('Primary location for all resources')
param location string

@description('Use placeholder image for initial deployment (before real images are pushed to ACR)')
param usePlaceholderImage bool = false

@description('Image tag for Products API')
param productsApiImageTag string = 'latest'

@description('Image tag for Inventory API')
param inventoryApiImageTag string = 'latest'

@allowed([
  'Single'
  'Multiple'
])
@description('Revision mode for Inventory API')
param inventoryApiActiveRevisionsMode string = 'Single'

@description('Optional revision suffix for Inventory API')
param inventoryApiRevisionSuffix string = ''

@description('Optional traffic split rules for Inventory API ingress')
param inventoryApiTraffic array = []

@description('Image tag for Store Frontend')
param storeFrontendImageTag string = 'latest'

@allowed([
  'Single'
  'Multiple'
])
@description('Revision mode for Store Frontend')
param storeFrontendActiveRevisionsMode string = 'Single'

@description('Optional revision suffix for Store Frontend')
param storeFrontendRevisionSuffix string = ''

@description('Optional traffic split rules for Store Frontend ingress')
param storeFrontendTraffic array = []

@description('HTTP scaling: concurrent requests target dla InventoryApi')
param inventoryApiConcurrentRequests int = 100

@description('HTTP scaling: concurrent requests target dla ProductsApi')
param productsApiConcurrentRequests int = 100

@description('HTTP scaling: concurrent requests target dla StoreFrontend')
param storeFrontendConcurrentRequests int = 200

@description('Minimalna liczba replik dla ProductsApi (1 = unikaj cold start)')
param productsApiMinReplicas int = 1

@description('Minimalna liczba replik dla InventoryApi')
param inventoryApiMinReplicas int = 1

@description('Minimalna liczba replik dla StoreFrontend (0 = scale-to-zero)')
param storeFrontendMinReplicas int = 1

@description('Maksymalna liczba replik dla ProductsApi')
param productsApiMaxReplicas int = 5

@description('Maksymalna liczba replik dla InventoryApi')
param inventoryApiMaxReplicas int = 10

@description('Maksymalna liczba replik dla StoreFrontend')
param storeFrontendMaxReplicas int = 5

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
var keyVaultName = 'kv-${resourceToken}'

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
}

module keyVault 'core/security/key-vault.bicep' = {
  name: 'key-vault'
  scope: rg
  params: {
    name: keyVaultName
    location: location
    tags: tags
    managedIdentityPrincipalId: userIdentity.outputs.principalId
  }
}

// Stworz sekrety w Key Vault
module keyVaultSecrets 'core/security/key-vault-secrets.bicep' = {
  name: 'key-vault-secrets'
  scope: rg
  params: {
    keyVaultName: keyVault.outputs.name
  }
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
    imageTag: productsApiImageTag
    usePlaceholderImage: usePlaceholderImage
    minReplicas: productsApiMinReplicas
    maxReplicas: productsApiMaxReplicas
    httpScaleConcurrentRequests: productsApiConcurrentRequests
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
    inventoryApiImageTag: inventoryApiImageTag
    productsApiUrl: productsApi.outputs.internalUrl
    initContainerProductsApiFqdn: productsApi.outputs.fqdn
    usePlaceholderImage: usePlaceholderImage
    activeRevisionsMode: inventoryApiActiveRevisionsMode
    revisionSuffix: inventoryApiRevisionSuffix
    traffic: inventoryApiTraffic
    dbConnectionStringSecretUri: keyVaultSecrets.outputs.dbConnectionStringSecretUri
    paymentApiKeySecretUri: keyVaultSecrets.outputs.paymentApiKeySecretUri
    mountSecretsAsVolume: true
    minReplicas: inventoryApiMinReplicas
    maxReplicas: inventoryApiMaxReplicas
    httpScaleConcurrentRequests: inventoryApiConcurrentRequests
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
    storeFrontendImageTag: storeFrontendImageTag
    activeRevisionsMode: storeFrontendActiveRevisionsMode
    revisionSuffix: storeFrontendRevisionSuffix
    traffic: storeFrontendTraffic
    usePlaceholderImage: usePlaceholderImage
    minReplicas: storeFrontendMinReplicas
    maxReplicas: storeFrontendMaxReplicas
    httpScaleConcurrentRequests: storeFrontendConcurrentRequests
  }
  dependsOn: [
    registryAccess
  ]
}

module acaRouteConfig 'core/host/aca-route-config.bicep' = {
  name: 'aca-route-config'
  scope: rg
  params: {
    containerAppsEnvironmentName: containerAppsEnvironment.outputs.name
    httpRouteConfigName: 'main-routing'
    location: location
    productsApiAppName: productsApiName
    inventoryApiAppName: inventoryApiName
    storeFrontendAppName: storeFrontendName
  }
  dependsOn: [
    productsApi
    inventoryApi
    storeFrontend
  ]
}


// Outputs for deployment scripts and azd
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = containerRegistry.outputs.loginServer
output AZURE_CONTAINER_REGISTRY_NAME string = containerRegistry.outputs.name
output STORE_FRONTEND_URL string = storeFrontend.outputs.externalUrl
output INVENTORY_API_URL string = inventoryApi.outputs.externalUrl
output PRODUCTS_API_INTERNAL_URL string = productsApi.outputs.internalUrl
output AZURE_RESOURCE_GROUP string = rg.name
