@description('The name suffix for resources')
param name string

@description('The location for resources')
param location string = resourceGroup().location

@description('Tags to apply to resources')
param tags object = {}

@description('The name of the Container Apps environment')
param containerAppsEnvironmentName string

@description('The name of the container registry')
param containerRegistryName string

@description('The resource ID of the user-assigned managed identity')
param userAssignedIdentityId string

@description('The image tag for Inventory API')
param inventoryApiImageTag string = 'latest'

@description('The internal URL of the Products API')
param productsApiUrl string

@description('Use placeholder image for initial deployment')
param usePlaceholderImage bool = false

@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'
@description('Optional revision suffix for Inventory API')
param revisionSuffix string = ''
@description('Optional traffic for Inventory API')
param traffic array = []

module inventoryApi '../core/host/container-app.bicep' = {
  name: 'inventory-api-app'
  params: {
    name: name
    location: location
    ingressEnabled: true
    ingressExternal: true
    ingressTransport: 'http'
    ingressTargetPort: 8080
    livenessProbePath: '/health/live'
    readinessProbePath: '/health/ready'
    startupProbePath: '/health/live'
    // Startup probe: do 300s (30 prob * 10s) na inicjalizacje
    startupInitialDelaySeconds: 0
    startupPeriodSeconds: 10
    startupFailureThreshold: 30
    // Liveness: sprawdzaj co 30s, 3 failure = restart
    livenessInitialDelaySeconds: 0
    livenessPeriodSeconds: 30
    livenessFailureThreshold: 3
    // Readiness: sprawdzaj co 15s, wyjdz z LB po 3 failure
    readinessInitialDelaySeconds: 0
    readinessPeriodSeconds: 15
    readinessFailureThreshold: 3
    readinessSuccessThreshold: 1
    // corsAllowedOrigins: [
    //   'https://store.contoso.com'
    // ]
    // corsAllowedMethods: [
    //   'GET'
    //   'POST'
    //   'OPTIONS'
    // ]
    // corsAllowedHeaders: [
    //   'content-type'
    //   'authorization'
    // ]
    // corsExposeHeaders: []
    // corsAllowCredentials: false
    // corsMaxAge: 3600
    ipSecurityRestrictions: [
      {
        name: 'allow-current-workstation'
        description: 'Tymczasowy dostep testowy z aktualnej stacji'
        ipAddressRange: '188.137.47.115'
        action: 'Allow'
      }
    ]
    stickySessionAffinity: 'none'
    allowInsecure: false
    tags: tags
    containerAppsEnvironmentName: containerAppsEnvironmentName
    containerRegistryName: containerRegistryName
    userAssignedIdentityId: userAssignedIdentityId
    imageName: 'inventory-api:${inventoryApiImageTag}'
    targetPort: 8080
    usePlaceholderImage: usePlaceholderImage
    activeRevisionsMode: activeRevisionsMode
    revisionSuffix: revisionSuffix
    traffic: traffic
    env: [
      {
        name: 'ASPNETCORE_ENVIRONMENT'
        value: 'Production'
      }
      {
        name: 'ProductsApi__BaseUrl'
        value: productsApiUrl
      }
    ]
    minReplicas: 1
    maxReplicas: 5
  }
}

@description('The resource ID of the Inventory API container app')
output id string = inventoryApi.outputs.id

@description('The name of the Inventory API container app')
output name string = inventoryApi.outputs.name

@description('The external URL of the Inventory API')
output externalUrl string = inventoryApi.outputs.externalUrl

@description('The FQDN of the Inventory API')
output fqdn string = inventoryApi.outputs.fqdn
