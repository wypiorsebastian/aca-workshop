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

// --- Parametry CPU/Memory scaling ---

@description('Czy wlaczyc CPU scaling dla InventoryApi (uwaga: uniemozliwia scale-to-zero)')
param inventoryApiCpuScaleEnabled bool = false

@description('Prog CPU triggujacy skalowanie InventoryApi (%)')
param inventoryApiCpuScaleThreshold int = 70

@description('Czy wlaczyc Memory scaling dla InventoryApi')
param inventoryApiMemoryScaleEnabled bool = false

@description('Prog pamieci triggujacy skalowanie InventoryApi (%)')
param inventoryApiMemoryScaleThreshold int = 70

@description('Czy wdrozyc ACA w custom VNet (VNet-injected)')
param vnetEnabled bool = false

@description('Czy srodowisko ACA ma byc wewnetrzne (ILB, brak publicznego IP). Wymaga vnetEnabled = true.')
param internalOnly bool = false

@description('Czy wdrozyc Azure Firewall z hub-and-spoke (wymaga vnetEnabled = true)')
param firewallEnabled bool = false

var vnetName = 'vnet-${environmentName}'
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
var hubVnetName = 'vnet-hub-${environmentName}'
var firewallName = 'fw-${environmentName}'
var routeTableName = 'rt-${environmentName}-aca'


module nsg 'core/network/nsg.bicep' = {
  name: 'nsg'
  scope: rg
  params: {
    name: 'nsg-${environmentName}-aca'
    location: location
    tags: tags
  }
}
// Tags applied to all resources
var tags = {
  'azd-env-name': environmentName
}

module vnet 'core/network/vnet.bicep' = if (vnetEnabled) {
  name: 'vnet'
  scope: rg
  params: {
    name: vnetName
    location: location
    tags: tags
    nsgId: nsg.outputs.nsgId
  }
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
    infrastructureSubnetId: vnetEnabled ? vnet.outputs.acaSubnetId : ''
    internalOnly: internalOnly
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
    cpuScaleEnabled: inventoryApiCpuScaleEnabled
    cpuScaleThreshold: inventoryApiCpuScaleThreshold
    memoryScaleEnabled: inventoryApiMemoryScaleEnabled
    memoryScaleThreshold: inventoryApiMemoryScaleThreshold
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

module hubVnet 'core/network/hub-vnet.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'hub-vnet'
  scope: rg
  params: {
    name: hubVnetName
    location: location
    tags: tags
  }
}

// Azure Firewall w hub VNet
module firewall 'core/network/firewall.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'firewall'
  scope: rg
  params: {
    name: firewallName
    location: location
    tags: tags
    firewallSubnetId: hubVnet.outputs.firewallSubnetId
    publicIpName: 'pip-fw-${environmentName}'
  }
}

// Route Table: 0.0.0.0/0 → Firewall private IP
module routeTable 'core/network/route-table.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'route-table'
  scope: rg
  params: {
    name: routeTableName
    location: location
    tags: tags
    firewallPrivateIp: firewall.outputs.firewallPrivateIp
  }
}

// VNet Peering: Spoke → Hub
module spokePeeringToHub 'core/network/vnet-peering.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'spoke-to-hub-peering'
  scope: rg
  params: {
    localVnetName: vnetName
    remoteVnetId: hubVnet.outputs.hubVnetId
    peeringName: 'spoke-to-hub'
    allowForwardedTraffic: true
    useRemoteGateways: false
  }
  dependsOn: [vnet]
}

// VNet Peering: Hub → Spoke
module hubPeeringToSpoke 'core/network/vnet-peering.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'hub-to-spoke-peering'
  scope: rg
  params: {
    localVnetName: hubVnetName
    remoteVnetId: vnet.outputs.vnetId
    peeringName: 'hub-to-spoke'
    allowForwardedTraffic: true
    useRemoteGateways: false
    allowGatewayTransit: false
  }
}


// Outputs for deployment scripts and azd
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = containerRegistry.outputs.loginServer
output AZURE_CONTAINER_REGISTRY_NAME string = containerRegistry.outputs.name
output STORE_FRONTEND_URL string = storeFrontend.outputs.externalUrl
output INVENTORY_API_URL string = inventoryApi.outputs.externalUrl
output PRODUCTS_API_INTERNAL_URL string = productsApi.outputs.internalUrl
output AZURE_RESOURCE_GROUP string = rg.name
output AZURE_VNET_NAME string = vnetEnabled ? vnet.outputs.vnetName : ''
output AZURE_FIREWALL_PUBLIC_IP string = (vnetEnabled && firewallEnabled) ? firewall.outputs.firewallPublicIp : ''
