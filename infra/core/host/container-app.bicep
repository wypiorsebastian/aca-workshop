@description('The name of the container app')
param name string

@description('The location for the container app')
param location string = resourceGroup().location

@description('Tags to apply to the resource')
param tags object = {}

@description('The name of the Container Apps environment')
param containerAppsEnvironmentName string

@description('The name of the container registry')
param containerRegistryName string

@description('The resource ID of the user-assigned managed identity')
param userAssignedIdentityId string

@description('The container image name (including tag)')
param imageName string

@description('The target port for the container')
param targetPort int = 80

@description('Environment variables for the container')
param env array = []

@description('Minimum number of replicas')
param minReplicas int = 0

@description('Maximum number of replicas')
param maxReplicas int = 10

@description('CPU cores allocated to the container')
param cpu string = '0.25'

@description('Memory allocated to the container')
param memory string = '0.5Gi'

@description('The path for health probes')
param healthProbePath string = '/health'
@description('The path for liveness probe')
param livenessProbePath string = '/health/live'

@description('The path for readiness probe')
param readinessProbePath string = '/health/ready'

@description('The path for startup probe')
param startupProbePath string = '/health/live'

// Startup probe konfiguracja
@description('Initial delay seconds for startup probe')
param startupInitialDelaySeconds int = 0

@description('Period seconds for startup probe')
param startupPeriodSeconds int = 10

@description('Failure threshold for startup probe - ilosc prob przed restartem')
param startupFailureThreshold int = 30

// Liveness probe konfiguracja
@description('Initial delay seconds for liveness probe')
param livenessInitialDelaySeconds int = 0

@description('Period seconds for liveness probe')
param livenessPeriodSeconds int = 30

@description('Failure threshold for liveness probe')
param livenessFailureThreshold int = 3

// Readiness probe konfiguracja
@description('Initial delay seconds for readiness probe')
param readinessInitialDelaySeconds int = 0

@description('Period seconds for readiness probe')
param readinessPeriodSeconds int = 15

@description('Failure threshold for readiness probe')
param readinessFailureThreshold int = 3

@description('Success threshold for readiness probe')
param readinessSuccessThreshold int = 1

@description('Use placeholder image for initial deployment (before real images are pushed)')
param usePlaceholderImage bool = false

@description('Whether ingress is enabled')
param ingressEnabled bool = true
@description('Whether ingress is external')
param ingressExternal bool = true
@description('The target port for the ingress')
param ingressTargetPort int = 8080
@description('The transport for the ingress')
param ingressTransport string = 'http'
@description('Whether insecure ingress is allowed')
param allowInsecure bool = false

@description('Allowed origins for CORS')
param corsAllowedOrigins array = []
@description('Allowed methods for CORS')
param corsAllowedMethods array = []
@description('Allowed headers for CORS')
param corsAllowedHeaders array = []
@description('Exposed headers for CORS')
param corsExposeHeaders array = []
@description('Allow credentials for CORS')
param corsAllowCredentials bool = false
param corsMaxAge int = 0

param ipSecurityRestrictions array = []

@allowed([
  'none'
  'sticky'
])
param stickySessionAffinity string = 'none'

@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'

param revisionSuffix string = ''
param traffic array = []

@description('Init containers - uruchamiane sekwencyjnie przed glownymi kontenerami')
param initContainers array = []

@description('Dodatkowe kontenery (sidecar) uruchamiane rownolegle z glownym')
param additionalContainers array = []

@description('Woluminy dostepne dla kontenerow w tej replice')
param volumes array = []

@description('Czas w sekundach na graceful shutdown po wyslaniu SIGTERM')
param terminationGracePeriodSeconds int = 30

@description('Liczba rownoleglych zapytan na replice przed dodaniem nowej (HTTP scaling)')
param httpScaleConcurrentRequests int = 100

@description('Volume mounts dla glownego kontenera')
param containerVolumeMounts array = []

@description('Secrets for the container app (inline values or Key Vault references)')
param secrets array = []

@description('Czy wlaczyc CPU-based scaling (uwaga: uniemozliwia scale-to-zero)')
param cpuScaleEnabled bool = false

@description('Prog CPU (%) triggujacy skalowanie. Uzyj tylko gdy cpuScaleEnabled = true')
@minValue(10)
@maxValue(95)
param cpuScaleThreshold int = 70

@description('Czy wlaczyc Memory-based scaling')
param memoryScaleEnabled bool = false

@description('Prog pamieci (%) triggujacy skalowanie. Uzyj tylko gdy memoryScaleEnabled = true')
@minValue(10)
@maxValue(95)
param memoryScaleThreshold int = 70

// Placeholder image from Microsoft for initial deployment
var placeholderImage = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'
var actualImage = '${containerRegistry.properties.loginServer}/${imageName}'
var containerImage = usePlaceholderImage ? placeholderImage : actualImage

resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' existing = {
  name: containerAppsEnvironmentName
}

resource containerRegistry 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: containerRegistryName
}

resource containerApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: name
  location: location
  tags: tags
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${userAssignedIdentityId}': {}
    }
  }
  properties: {
    managedEnvironmentId: containerAppsEnvironment.id
    configuration: {
      activeRevisionsMode: activeRevisionsMode
      secrets: empty(secrets) ? null : secrets
      ingress: ingressEnabled ? {
        external: ingressExternal
        targetPort: ingressTargetPort
        transport: ingressTransport
        allowInsecure: allowInsecure
        traffic: empty(traffic) ? null : traffic
        corsPolicy: empty(corsAllowedOrigins) ? null : {
          allowedOrigins: corsAllowedOrigins
          allowedMethods: corsAllowedMethods
          allowedHeaders: corsAllowedHeaders
          exposeHeaders: corsExposeHeaders
          allowCredentials: corsAllowCredentials
          maxAge: corsMaxAge
        }
        ipSecurityRestrictions: ipSecurityRestrictions
        stickySessions: stickySessionAffinity == 'sticky' ? {
        affinity: stickySessionAffinity
  } : null
      } : null
      registries: [
        {
          server: containerRegistry.properties.loginServer
          identity: userAssignedIdentityId
        }
      ]
    }
    template: {
      revisionSuffix: revisionSuffix != '' ? revisionSuffix : null
      terminationGracePeriodSeconds: terminationGracePeriodSeconds
      initContainers: empty(initContainers) ? null : initContainers
      containers: empty(additionalContainers) ? [
        {
          name: name
          image: containerImage
          resources: {
            cpu: json(cpu)
            memory: memory
          }
          env: env
          volumeMounts: empty(containerVolumeMounts) ? null : containerVolumeMounts
          probes: [
            {
              type: 'Startup'
              httpGet: {
                path: startupProbePath
                port: targetPort
              }
              initialDelaySeconds: startupInitialDelaySeconds
              periodSeconds: startupPeriodSeconds
              failureThreshold: startupFailureThreshold
              timeoutSeconds: 3
            }
            {
              type: 'Liveness'
              httpGet: {
                path: livenessProbePath
                port: targetPort
              }
              initialDelaySeconds: livenessInitialDelaySeconds
              periodSeconds: livenessPeriodSeconds
              failureThreshold: livenessFailureThreshold
              timeoutSeconds: 3
            }
            {
              type: 'Readiness'
              httpGet: {
                path: readinessProbePath
                port: targetPort
              }
              initialDelaySeconds: readinessInitialDelaySeconds
              periodSeconds: readinessPeriodSeconds
              failureThreshold: readinessFailureThreshold
              successThreshold: readinessSuccessThreshold
              timeoutSeconds: 3
            }
          ]
        }
      ] : concat([
        {
          name: name
          image: containerImage
          resources: {
            cpu: json(cpu)
            memory: memory
          }
          env: env
          volumeMounts: empty(containerVolumeMounts) ? null : containerVolumeMounts
          probes: [
            {
              type: 'Startup'
              httpGet: {
                path: startupProbePath
                port: targetPort
              }
              initialDelaySeconds: startupInitialDelaySeconds
              periodSeconds: startupPeriodSeconds
              failureThreshold: startupFailureThreshold
              timeoutSeconds: 3
            }
            {
              type: 'Liveness'
              httpGet: {
                path: livenessProbePath
                port: targetPort
              }
              initialDelaySeconds: livenessInitialDelaySeconds
              periodSeconds: livenessPeriodSeconds
              failureThreshold: livenessFailureThreshold
              timeoutSeconds: 3
            }
            {
              type: 'Readiness'
              httpGet: {
                path: readinessProbePath
                port: targetPort
              }
              initialDelaySeconds: readinessInitialDelaySeconds
              periodSeconds: readinessPeriodSeconds
              failureThreshold: readinessFailureThreshold
              successThreshold: readinessSuccessThreshold
              timeoutSeconds: 3
            }
          ]
        }
      ], additionalContainers)
      volumes: empty(volumes) ? null : volumes
      scale: {
        minReplicas: minReplicas
        maxReplicas: maxReplicas
        rules: concat(
          [
            {
              name: 'http-scaling'
              http: {
                metadata: {
                  concurrentRequests: string(httpScaleConcurrentRequests)
                }
              }
            }
          ],
          cpuScaleEnabled ? [
            {
              name: 'cpu-scaling'
              custom: {
                type: 'cpu'
                metadata: {
                  type: 'Utilization'
                  value: string(cpuScaleThreshold)
                }
              }
            }
          ] : [],
          memoryScaleEnabled ? [
            {
              name: 'memory-scaling'
              custom: {
                type: 'memory'
                metadata: {
                  type: 'Utilization'
                  value: string(memoryScaleThreshold)
                }
              }
            }
          ] : []
        )
      }
    }
  }
}

@description('The resource ID of the container app')
output id string = containerApp.id

@description('The name of the container app')
output name string = containerApp.name

@description('The FQDN of the container app')
output fqdn string = ingressEnabled ? containerApp.properties.configuration.ingress.fqdn : ''

@description('The internal URL of the container app')
output internalUrl string = 'http://${name}'

@description('The external URL of the container app')
output externalUrl string = ingressEnabled ? 'https://${containerApp.properties.configuration.ingress.fqdn}' : ''
