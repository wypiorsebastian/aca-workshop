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

@description('Pelne FQDN ProductsApi dla init containera (musl/Alpine wymaga FQDN zamiast krotkiej nazwy)')
param initContainerProductsApiFqdn string = ''

@description('Use placeholder image for initial deployment')
param usePlaceholderImage bool = false

@description('Czy uruchomic init container sprawdzajacy dostepnosc ProductsApi')
param enableInitContainer bool = true

@description('Ilosc sekund timeout dla jednej proby w init containerze')
param initContainerTimeoutSeconds int = 5

@description('Maksymalna ilosc prob w init containerze (ilosc * 5s = max czekania)')
param initContainerMaxRetries int = 60

@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'
@description('Optional revision suffix for Inventory API')
param revisionSuffix string = ''
@description('Optional traffic for Inventory API')
param traffic array = []

@description('Czy uruchomic sidecar OpenTelemetry Collectora')
param enableOtelSidecar bool = true

@description('Wersja obrazu OTel Collectora')
param otelCollectorImageTag string = '0.115.0'

@description('URI sekretu connection string do bazy danych w Key Vault')
param dbConnectionStringSecretUri string = ''

@description('URI sekretu klucza API platnosci w Key Vault')
param paymentApiKeySecretUri string = ''

@description('Czy montowac sekrety jako pliki w /mnt/secrets/')
param mountSecretsAsVolume bool = false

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

// Minimalna konfiguracja OTel Collectora:
// - odbiera trace/metryki przez OTLP (gRPC :4317, HTTP :4318)
// - eksportuje przez 'debug' exporter (logi konsolowe) - widoczne przez 'az containerapp logs'
var otelCollectorConfig = '''
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318
processors:
  batch:
    timeout: 10s
exporters:
  debug:
    verbosity: normal
service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
    metrics:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
'''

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
    cpuScaleEnabled: cpuScaleEnabled
    cpuScaleThreshold: cpuScaleThreshold
    memoryScaleEnabled: memoryScaleEnabled
    memoryScaleThreshold: memoryScaleThreshold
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
      // Dodaj ponizsze env vars:
      ...(!empty(dbConnectionStringSecretUri) ? [{
        name: 'DB_CONNECTION_STRING'
        secretRef: 'inventory-db-connection-string'
      }] : [])
      ...(!empty(paymentApiKeySecretUri) ? [{
        name: 'PAYMENT_API_KEY'
        secretRef: 'payment-api-key'
      }] : [])
      {
        name: 'OTEL_EXPORTER_OTLP_ENDPOINT'
        value: enableOtelSidecar ? 'http://localhost:4317' : ''
      }
      {
        name: 'OTEL_SERVICE_NAME'
        value: 'inventory-api'
      }
    ]
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    httpScaleConcurrentRequests: httpScaleConcurrentRequests
    terminationGracePeriodSeconds: 60
    initContainers: enableInitContainer
      ? [
          {
            name: 'check-products-api'
            image: 'docker.io/curlimages/curl:8.11.1'
            command: [
              'sh'
              '-c'
              'i=0; until curl -sf --max-time ${initContainerTimeoutSeconds} $PRODUCTS_API_URL/health/live; do i=$((i+1)); if [ $i -ge ${initContainerMaxRetries} ]; then echo "BLAD: ProductsApi niedostepny po ${initContainerMaxRetries} probach - przerywam start"; exit 1; fi; echo "Proba $i/${initContainerMaxRetries}: ProductsApi niedostepny - czekam 5s..."; sleep 5; done; echo "ProductsApi dostepny - uruchamiam InventoryApi"'
            ]
            resources: {
              cpu: json('0.25')
              memory: '0.5Gi'
            }
            env: [
              {
                name: 'PRODUCTS_API_URL'
                // Alpine/musl nie rozwiazuje krotkich nazw DNS - wymagane pelne FQDN
                value: empty(initContainerProductsApiFqdn) ? productsApiUrl : 'http://${initContainerProductsApiFqdn}'
              }
            ]
          }
        ]
      : []
      volumes: concat(
        enableOtelSidecar ? [
          {
            name: 'otel-data'
            storageType: 'EmptyDir'
          }
        ] : [],
        (mountSecretsAsVolume && (!empty(dbConnectionStringSecretUri) || !empty(paymentApiKeySecretUri))) ? [
          {
            name: 'app-secrets'
            storageType: 'Secret'
            secrets: concat(
              !empty(dbConnectionStringSecretUri) ? [
                {
                  secretRef: 'inventory-db-connection-string'
                  path: 'inventory-db-connection-string'
                }
              ] : [],
              !empty(paymentApiKeySecretUri) ? [
                {
                  secretRef: 'payment-api-key'
                  path: 'payment-api-key'
                }
              ] : []
            )
          }
        ] : []
      )
      containerVolumeMounts: concat(
        enableOtelSidecar ? [
          {
            volumeName: 'otel-data'
            mountPath: '/tmp/otel-data'
          }
        ] : [],
        mountSecretsAsVolume ? [
          {
            volumeName: 'app-secrets'
            mountPath: '/mnt/secrets'
          }
        ] : []
      )
    additionalContainers: enableOtelSidecar ? [
      {
        name: 'otel-collector'
        image: 'docker.io/otel/opentelemetry-collector:${otelCollectorImageTag}'
        args: [
          '--config'
          'env:OTEL_CONFIG_YAML'
        ]
        resources: {
          cpu: json('0.25')
          memory: '0.5Gi'
        }
        env: [
          {
            name: 'OTEL_CONFIG_YAML'
            value: otelCollectorConfig
          }
        ]
        volumeMounts: [
          {
            volumeName: 'otel-data'
            mountPath: '/tmp/otel-data'
          }
        ]
      }
    ] : []
    secrets: [
      ...(!empty(dbConnectionStringSecretUri) ? [{
        name: 'inventory-db-connection-string'
        keyVaultUrl: dbConnectionStringSecretUri
        identity: userAssignedIdentityId
      }] : [])
      ...(!empty(paymentApiKeySecretUri) ? [{
        name: 'payment-api-key'
        keyVaultUrl: paymentApiKeySecretUri
        identity: userAssignedIdentityId
      }] : [])
    ]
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
