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

@description('Use placeholder image for initial deployment')
param usePlaceholderImage bool = false

@description('The image tag for Store Frontend')
param storeFrontendImageTag string = 'latest'

@description('Liczba rownoleglych zapytan na replice - HTTP scaling target')
param httpScaleConcurrentRequests int = 100

@description('Minimalna liczba replik')
param minReplicas int = 1

@description('Maksymalna liczba replik')
param maxReplicas int = 5

@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'

param revisionSuffix string = ''
param traffic array = []

@description('Czy wlaczyc CPU-based scaling dla InventoryApi')
param cpuScaleEnabled bool = false

@description('Prog CPU (%) triggujacy skalowanie InventoryApi')
param cpuScaleThreshold int = 70

@description('Czy wlaczyc Memory-based scaling dla InventoryApi')
param memoryScaleEnabled bool = false

@description('Prog pamieci (%) triggujacy skalowanie InventoryApi')
param memoryScaleThreshold int = 70

// Note: VITE_API_URL is a build-time variable and must be passed via docker build --build-arg
// It cannot be configured here as an environment variable at runtime

module storeFrontend '../core/host/container-app.bicep' = {
  name: 'store-frontend-app'
  params: {
    name: name
    location: location
    imageName: 'store-frontend:${storeFrontendImageTag}'
    activeRevisionsMode: activeRevisionsMode
    revisionSuffix: revisionSuffix
    traffic: traffic
    ingressEnabled: true
    ingressTargetPort: 80
    ingressExternal: true
    ingressTransport: 'http'
    allowInsecure: false
    cpuScaleEnabled: cpuScaleEnabled
    cpuScaleThreshold: cpuScaleThreshold
    memoryScaleEnabled: memoryScaleEnabled
    memoryScaleThreshold: memoryScaleThreshold
    tags: tags
    containerAppsEnvironmentName: containerAppsEnvironmentName
    containerRegistryName: containerRegistryName
    userAssignedIdentityId: userAssignedIdentityId
    targetPort: 80
    usePlaceholderImage: usePlaceholderImage
    env: []
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    httpScaleConcurrentRequests: httpScaleConcurrentRequests
    healthProbePath: '/'
  }
}

@description('The resource ID of the Store Frontend container app')
output id string = storeFrontend.outputs.id

@description('The name of the Store Frontend container app')
output name string = storeFrontend.outputs.name

@description('The external URL of the Store Frontend')
output externalUrl string = storeFrontend.outputs.externalUrl

@description('The FQDN of the Store Frontend')
output fqdn string = storeFrontend.outputs.fqdn
