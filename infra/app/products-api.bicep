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

@description('The image tag')
param imageTag string = 'latest'

@description('Use placeholder image for initial deployment')
param usePlaceholderImage bool = false

@description('Liczba rownoleglych zapytan na replice - HTTP scaling target')
param httpScaleConcurrentRequests int = 100

@description('Minimalna liczba replik')
param minReplicas int = 1

@description('Maksymalna liczba replik')
param maxReplicas int = 5

@description('Czy wlaczyc CPU-based scaling dla InventoryApi')
param cpuScaleEnabled bool = false

@description('Prog CPU (%) triggujacy skalowanie InventoryApi')
param cpuScaleThreshold int = 70

@description('Czy wlaczyc Memory-based scaling dla InventoryApi')
param memoryScaleEnabled bool = false

@description('Prog pamieci (%) triggujacy skalowanie InventoryApi')
param memoryScaleThreshold int = 70

module productsApi '../core/host/container-app.bicep' = {
  name: 'products-api-app'
  params: {
    name: name
    location: location
    ingressEnabled: true
    allowInsecure: false
    ingressExternal: false
    ingressTargetPort: 8080
    ingressTransport: 'http'
    livenessProbePath: '/health/live'
    readinessProbePath: '/health/ready'
    startupProbePath: '/health/live'
    startupInitialDelaySeconds: 0
    startupPeriodSeconds: 5
    startupFailureThreshold: 12   // 60s max startup dla ProductsApi
    livenessInitialDelaySeconds: 0
    livenessPeriodSeconds: 30
    livenessFailureThreshold: 3
    readinessInitialDelaySeconds: 0
    readinessPeriodSeconds: 10
    readinessFailureThreshold: 3
    readinessSuccessThreshold: 1
    tags: tags
    cpuScaleEnabled: cpuScaleEnabled
    cpuScaleThreshold: cpuScaleThreshold
    memoryScaleEnabled: memoryScaleEnabled
    memoryScaleThreshold: memoryScaleThreshold
    containerAppsEnvironmentName: containerAppsEnvironmentName
    containerRegistryName: containerRegistryName
    userAssignedIdentityId: userAssignedIdentityId
    imageName: 'products-api:${imageTag}'
    targetPort: 8080
    usePlaceholderImage: usePlaceholderImage
    env: [
      {
        name: 'ASPNETCORE_ENVIRONMENT'
        value: 'Production'
      }
    ]
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    httpScaleConcurrentRequests: httpScaleConcurrentRequests
  }
}

@description('The resource ID of the Products API container app')
output id string = productsApi.outputs.id

@description('The name of the Products API container app')
output name string = productsApi.outputs.name

@description('The internal URL of the Products API')
output internalUrl string = productsApi.outputs.internalUrl

@description('The internal FQDN of the Products API (pelna nazwa do DNS resolution)')
output fqdn string = productsApi.outputs.fqdn
