# Wdrażanie Mikroserwisów w Azure Container Apps

## Kompletny Tutorial

Ten dokument stanowi kompleksowy przewodnik po wdrażaniu aplikacji mikroserwisowej w Azure Container Apps przy użyciu Infrastructure as Code (Bicep) oraz automatyzacji za pomocą skryptów PowerShell/Bash.

---

## Spis treści

1. [Wprowadzenie](#1-wprowadzenie)
2. [Architektura rozwiązania](#2-architektura-rozwiązania)
3. [Struktura projektu](#3-struktura-projektu)
4. [Infrastruktura Bicep - przegląd](#4-infrastruktura-bicep---przegląd)
5. [Moduły podstawowe (core)](#5-moduły-podstawowe-core)
6. [Moduły aplikacyjne (app)](#6-moduły-aplikacyjne-app)
7. [Główny plik orkiestracji (main.bicep)](#7-główny-plik-orkiestracji-mainbicep)
8. [Konteneryzacja - Dockerfiles](#8-konteneryzacja---dockerfiles)
9. [Skrypt wdrożeniowy (deploy.ps1)](#9-skrypt-wdrożeniowy-deployps1)
10. [Proces wdrożenia krok po kroku](#10-proces-wdrożenia-krok-po-kroku)
11. [Rozwiązywanie problemów](#11-rozwiązywanie-problemów)
12. [Najlepsze praktyki](#12-najlepsze-praktyki)

---

## 1. Wprowadzenie

### Czym jest Azure Container Apps?

Azure Container Apps (ACA) to w pełni zarządzana usługa serverless do uruchamiania kontenerów. Łączy zalety:
- **Kubernetes** - orkiestracja kontenerów
- **Serverless** - automatyczne skalowanie, brak zarządzania infrastrukturą
- **PaaS** - prostota wdrożenia

### Kluczowe cechy ACA:
- Automatyczne skalowanie (w tym do zera)
- Wbudowany load balancing i HTTPS
- Wewnętrzna komunikacja między serwisami
- Integracja z Dapr (opcjonalnie)
- Model płatności pay-per-use

### Kiedy używać Azure Container Apps?

| Scenariusz | ACA | AKS | App Service |
|------------|-----|-----|-------------|
| Mikroserwisy | ✅ Idealne | ✅ Pełna kontrola | ⚠️ Ograniczone |
| Skalowanie do 0 | ✅ | ❌ | ❌ |
| Prostota wdrożenia | ✅ | ❌ | ✅ |
| Niski koszt dla małego ruchu | ✅ | ❌ | ⚠️ |

---

## 2. Architektura rozwiązania

### Diagram architektury

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        Azure Subscription                                │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │                    Resource Group (rg-samplestore)                 │  │
│  │                                                                    │  │
│  │  ┌─────────────────────────────────────────────────────────────┐  │  │
│  │  │           Container Apps Environment (cae-samplestore)       │  │  │
│  │  │                                                              │  │  │
│  │  │  ┌──────────────┐  ┌──────────────┐  ┌──────────────────┐   │  │  │
│  │  │  │   Frontend   │  │ Inventory API│  │   Products API   │   │  │  │
│  │  │  │   (React)    │  │   (.NET 10)  │  │    (.NET 10)     │   │  │  │
│  │  │  │   :80        │  │   :8080      │  │    :8080         │   │  │  │
│  │  │  │  [EXTERNAL]  │  │  [EXTERNAL]  │  │   [INTERNAL]     │   │  │  │
│  │  │  └──────────────┘  └──────┬───────┘  └────────▲─────────┘   │  │  │
│  │  │                           │    HTTP           │              │  │  │
│  │  │                           └───────────────────┘              │  │  │
│  │  └─────────────────────────────────────────────────────────────┘  │  │
│  │                                                                    │  │
│  │  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐    │  │
│  │  │ Container       │  │ User-Assigned   │  │ Log Analytics   │    │  │
│  │  │ Registry (ACR)  │  │ Identity        │  │ Workspace       │    │  │
│  │  │ [crxxxxxxx]     │  │ [id-samplestore]│  │ [log-samplestore│    │  │
│  │  └─────────────────┘  └─────────────────┘  └─────────────────┘    │  │
│  └───────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────┘

     Internet
        │
        ▼
┌───────────────┐     HTTPS      ┌───────────────┐
│    Użytkownik │ ──────────────▶│   Frontend    │
│   (Przeglądarka)              │   (React SPA) │
└───────────────┘                └───────┬───────┘
                                         │ HTTPS (CORS)
                                         ▼
                                 ┌───────────────┐
                                 │ Inventory API │
                                 │   (External)  │
                                 └───────┬───────┘
                                         │ HTTP (Internal)
                                         ▼
                                 ┌───────────────┐
                                 │ Products API  │
                                 │  (Internal)   │
                                 └───────────────┘
```

### Przepływ danych

1. **Użytkownik** otwiera aplikację w przeglądarce
2. **Frontend (React)** jest serwowany z Container App
3. Frontend wysyła żądania AJAX do **Inventory API** (CORS enabled)
4. Inventory API pobiera dane produktów z **Products API** (komunikacja wewnętrzna)
5. Dane wracają do użytkownika

### Typy dostępu (Ingress)

| Serwis | Ingress | Opis |
|--------|---------|------|
| Frontend | **External** | Dostępny z internetu, HTTPS |
| Inventory API | **External** | Dostępny z internetu (CORS dla frontend) |
| Products API | **Internal** | Tylko wewnętrzna komunikacja |

---

## 3. Struktura projektu

```
SampleStore/
├── infra/                          # Infrastructure as Code (Bicep)
│   ├── main.bicep                  # Główny plik orkiestracji
│   ├── core/                       # Moduły podstawowe (reużywalne)
│   │   ├── host/
│   │   │   ├── container-app.bicep           # Generyczny moduł Container App
│   │   │   ├── container-apps-environment.bicep
│   │   │   └── container-registry.bicep
│   │   ├── monitor/
│   │   │   └── log-analytics.bicep
│   │   └── security/
│   │       ├── user-assigned-identity.bicep
│   │       └── registry-access.bicep
│   └── app/                        # Moduły specyficzne dla aplikacji
│       ├── products-api.bicep
│       ├── inventory-api.bicep
│       └── store-frontend.bicep
├── ProductsApi/                    # Backend API (.NET 10)
│   ├── Dockerfile
│   └── ...
├── InventoryApi/                   # Backend API (.NET 10)
│   ├── Dockerfile
│   └── ...
├── StoreFrontend/                  # Frontend (React 19 + Vite)
│   ├── Dockerfile
│   └── ...
├── deploy.ps1                      # Skrypt wdrożeniowy (PowerShell)
└── deploy.sh                       # Skrypt wdrożeniowy (Bash)
```

---

## 4. Infrastruktura Bicep - przegląd

### Czym jest Bicep?

Bicep to deklaratywny język Domain-Specific Language (DSL) do definiowania infrastruktury Azure. Jest kompilowany do ARM JSON, ale oferuje:
- Czytelniejszą składnię
- Wsparcie dla modułów
- Automatyczne zarządzanie zależnościami
- Intellisense w VS Code

### Hierarchia modułów w projekcie

```
main.bicep (Subscription scope)
    │
    ├── core/monitor/log-analytics.bicep
    │       └── Microsoft.OperationalInsights/workspaces
    │
    ├── core/security/user-assigned-identity.bicep
    │       └── Microsoft.ManagedIdentity/userAssignedIdentities
    │
    ├── core/host/container-registry.bicep
    │       └── Microsoft.ContainerRegistry/registries
    │
    ├── core/security/registry-access.bicep
    │       └── Microsoft.Authorization/roleAssignments (AcrPull)
    │
    ├── core/host/container-apps-environment.bicep
    │       └── Microsoft.App/managedEnvironments
    │
    └── app/*.bicep
            └── core/host/container-app.bicep
                    └── Microsoft.App/containerApps
```

---

## 5. Moduły podstawowe (core)

### 5.1 Log Analytics Workspace

**Plik:** `infra/core/monitor/log-analytics.bicep`

**Cel:** Centralne miejsce do zbierania logów i metryk z Container Apps.

```bicep
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2022-10-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'    // Model płatności per GB
    }
    retentionInDays: 30    // Przechowywanie logów przez 30 dni
  }
}
```

**Kluczowe właściwości:**

| Właściwość | Wartość | Opis |
|------------|---------|------|
| `sku.name` | `PerGB2018` | Płatność za ilość danych |
| `retentionInDays` | `30` | Okres przechowywania logów |

**Outputy:**
- `customerId` - identyfikator workspace (potrzebny dla ACA Environment)
- `sharedKey` - klucz do wysyłania logów (sekret)

---

### 5.2 User-Assigned Managed Identity

**Plik:** `infra/core/security/user-assigned-identity.bicep`

**Cel:** Tożsamość zarządzana używana przez Container Apps do uwierzytelniania w ACR.

```bicep
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: name
  location: location
  tags: tags
}
```

**Dlaczego User-Assigned (a nie System-Assigned)?**

| Cecha | User-Assigned | System-Assigned |
|-------|---------------|-----------------|
| Cykl życia | Niezależny od zasobu | Związany z zasobem |
| Współdzielenie | Wiele zasobów może używać | 1:1 z zasobem |
| Przed-autoryzacja | Możliwa | Niemożliwa |

W naszym przypadku User-Assigned pozwala:
1. Utworzyć tożsamość przed Container Apps
2. Nadać jej uprawnienia do ACR
3. Przypisać tę samą tożsamość do wszystkich Container Apps

**Outputy:**
- `id` - pełny Resource ID
- `principalId` - identyfikator do przypisywania ról
- `clientId` - identyfikator klienta

---

### 5.3 Container Registry (ACR)

**Plik:** `infra/core/host/container-registry.bicep`

**Cel:** Prywatny rejestr Docker do przechowywania obrazów kontenerów.

```bicep
resource containerRegistry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: 'Basic'          // Najtańszy tier
  }
  properties: {
    adminUserEnabled: false // Wyłączony admin - używamy Managed Identity
  }
}
```

**Warstwy ACR:**

| Tier | Storage | Przepustowość | Cena |
|------|---------|--------------|------|
| **Basic** | 10 GB | 10 MBps | ~$5/mies |
| Standard | 100 GB | 60 MBps | ~$20/mies |
| Premium | 500 GB | 100 MBps | ~$50/mies |

**Ważne:** `adminUserEnabled: false` oznacza, że nie używamy loginu/hasła. Zamiast tego Container Apps uwierzytelniają się przez Managed Identity.

**Outputy:**
- `loginServer` - adres rejestru (np. `crxxxxx.azurecr.io`)
- `name` - nazwa rejestru

---

### 5.4 Registry Access (Role Assignment)

**Plik:** `infra/core/security/registry-access.bicep`

**Cel:** Nadanie roli AcrPull tożsamości zarządzanej.

```bicep
// GUID roli AcrPull (stały w Azure)
var acrPullRoleDefinitionId = subscriptionResourceId(
  'Microsoft.Authorization/roleDefinitions',
  '7f951dda-4ed3-4680-a7ca-43fe172d538d'
)

resource acrPullRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(subscription().id, resourceGroup().id, principalId, 'acrPullRole')
  scope: containerRegistry
  properties: {
    principalId: principalId
    roleDefinitionId: acrPullRoleDefinitionId
    principalType: 'ServicePrincipal'
  }
}
```

**Kluczowe elementy:**

| Element | Opis |
|---------|------|
| `7f951dda-...` | Wbudowany GUID roli AcrPull |
| `guid(...)` | Generuje unikalną nazwę przypisania |
| `scope: containerRegistry` | Rola dotyczy tylko tego ACR |
| `principalType: 'ServicePrincipal'` | Typ podmiotu (Managed Identity) |

**Role ACR:**

| Rola | Uprawnienia |
|------|-------------|
| **AcrPull** | Tylko pobieranie obrazów |
| AcrPush | Pobieranie i wysyłanie |
| AcrDelete | Usuwanie obrazów |
| Owner | Pełna kontrola |

---

### 5.5 Container Apps Environment

**Plik:** `infra/core/host/container-apps-environment.bicep`

**Cel:** Środowisko współdzielone przez wszystkie Container Apps. Zapewnia izolację sieciową i konfigurację logowania.

```bicep
resource containerAppsEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalyticsCustomerId
        sharedKey: logAnalyticsSharedKey
      }
    }
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
  }
}
```

**Kluczowe właściwości:**

| Właściwość | Opis |
|------------|------|
| `appLogsConfiguration` | Konfiguracja wysyłania logów do Log Analytics |
| `workloadProfiles` | Profile obciążenia (Consumption = serverless) |

**Workload Profiles:**

| Profil | Model | Skalowanie |
|--------|-------|------------|
| **Consumption** | Serverless, pay-per-use | 0-300 replik |
| Dedicated (D4/D8/D16/D32) | Dedykowane VM | 1-n replik |

**Outputy:**
- `defaultDomain` - domena dla URL-i aplikacji
- `staticIp` - statyczny IP środowiska

---

### 5.6 Container App (generyczny moduł)

**Plik:** `infra/core/host/container-app.bicep`

**Cel:** Reużywalny moduł do tworzenia Container App z pełną konfiguracją.

```bicep
// Obsługa obrazu zastępczego dla pierwszego wdrożenia
var placeholderImage = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'
var actualImage = '${containerRegistry.properties.loginServer}/${imageName}'
var containerImage = usePlaceholderImage ? placeholderImage : actualImage

resource containerApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: name
  location: location
  tags: tags

  // Przypisanie Managed Identity
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${userAssignedIdentityId}': {}
    }
  }

  properties: {
    managedEnvironmentId: containerAppsEnvironment.id

    configuration: {
      activeRevisionsMode: 'Single'  // Tylko jedna aktywna wersja

      ingress: {
        external: externalIngress    // true = dostęp z internetu
        targetPort: targetPort       // Port kontenera
        transport: 'http'
        allowInsecure: false         // Wymuszaj HTTPS
      }

      // Konfiguracja dostępu do ACR przez Managed Identity
      registries: [
        {
          server: containerRegistry.properties.loginServer
          identity: userAssignedIdentityId
        }
      ]
    }

    template: {
      containers: [
        {
          name: name
          image: containerImage
          resources: {
            cpu: json(cpu)      // np. 0.25 vCPU
            memory: memory      // np. 0.5Gi
          }
          env: env

          // Health checks
          probes: [
            {
              type: 'Liveness'
              httpGet: { path: healthProbePath, port: targetPort }
              initialDelaySeconds: 10
              periodSeconds: 30
            }
            {
              type: 'Readiness'
              httpGet: { path: healthProbePath, port: targetPort }
              initialDelaySeconds: 5
              periodSeconds: 10
            }
          ]
        }
      ]

      // Konfiguracja skalowania
      scale: {
        minReplicas: minReplicas  // 0 = skalowanie do zera
        maxReplicas: maxReplicas
        rules: [
          {
            name: 'http-scaling'
            http: {
              metadata: {
                concurrentRequests: '100'  // Nowa replika co 100 żądań
              }
            }
          }
        ]
      }
    }
  }
}
```

**Parametry modułu:**

| Parametr | Typ | Domyślnie | Opis |
|----------|-----|-----------|------|
| `name` | string | - | Nazwa Container App |
| `imageName` | string | - | Nazwa obrazu z tagiem (np. `api:v1`) |
| `targetPort` | int | 80 | Port nasłuchiwania kontenera |
| `externalIngress` | bool | false | Czy dostępny z internetu |
| `env` | array | [] | Zmienne środowiskowe |
| `minReplicas` | int | 0 | Min. liczba replik |
| `maxReplicas` | int | 10 | Max. liczba replik |
| `cpu` | string | '0.25' | Przydzielone CPU |
| `memory` | string | '0.5Gi' | Przydzielona pamięć |
| `healthProbePath` | string | '/health' | Ścieżka health check |
| `usePlaceholderImage` | bool | false | Użyj obrazu zastępczego |

**Health Probes:**

| Typ | Cel | Efekt niepowodzenia |
|-----|-----|---------------------|
| **Liveness** | Czy kontener działa? | Restart kontenera |
| **Readiness** | Czy gotowy na ruch? | Usunięcie z load balancera |

**Skalowanie HTTP:**

```
Repliki = ceil(concurrent_requests / 100)

Przykład:
- 50 żądań → 1 replika
- 150 żądań → 2 repliki
- 350 żądań → 4 repliki
```

---

## 6. Moduły aplikacyjne (app)

### 6.1 Products API

**Plik:** `infra/app/products-api.bicep`

**Cel:** Wewnętrzny serwis API do zarządzania produktami.

```bicep
module productsApi '../core/host/container-app.bicep' = {
  name: 'products-api-app'
  params: {
    name: name
    imageName: 'products-api:${imageTag}'
    targetPort: 8080
    externalIngress: false        // WAŻNE: tylko dostęp wewnętrzny
    usePlaceholderImage: usePlaceholderImage
    env: [
      {
        name: 'ASPNETCORE_ENVIRONMENT'
        value: 'Production'
      }
    ]
    minReplicas: 1               // Zawsze min. 1 replika
    maxReplicas: 5
  }
}
```

**Kluczowe decyzje:**

| Decyzja | Wartość | Uzasadnienie |
|---------|---------|--------------|
| `externalIngress` | `false` | API nie powinno być dostępne z internetu |
| `minReplicas` | `1` | Unikamy cold start (Inventory API od niego zależy) |
| `targetPort` | `8080` | Standardowy port dla .NET w kontenerach |

**Output `internalUrl`:**

```
http://ca-products-xxxxx
```

Ta wewnętrzna nazwa DNS jest automatycznie rozwiązywana w Container Apps Environment.

---

### 6.2 Inventory API

**Plik:** `infra/app/inventory-api.bicep`

**Cel:** Zewnętrzny serwis API do zarządzania inwentarzem, wywołuje Products API.

```bicep
module inventoryApi '../core/host/container-app.bicep' = {
  name: 'inventory-api-app'
  params: {
    name: name
    imageName: 'inventory-api:${imageTag}'
    targetPort: 8080
    externalIngress: true         // Dostępny z internetu (CORS)
    usePlaceholderImage: usePlaceholderImage
    env: [
      {
        name: 'ASPNETCORE_ENVIRONMENT'
        value: 'Production'
      }
      {
        name: 'ProductsApi__BaseUrl'    // Konfiguracja połączenia
        value: productsApiUrl           // np. http://ca-products-xxxxx
      }
    ]
    minReplicas: 1
    maxReplicas: 5
  }
}
```

**Kluczowe decyzje:**

| Decyzja | Wartość | Uzasadnienie |
|---------|---------|--------------|
| `externalIngress` | `true` | Frontend musi mieć dostęp przez HTTPS |
| `ProductsApi__BaseUrl` | URL wewnętrzny | .NET Configuration binding |

**Komunikacja wewnętrzna:**

```
Inventory API  ──HTTP──▶  Products API
    │                         │
    └── http://ca-products-xxxxx:80
```

Container Apps Environment zapewnia wewnętrzny DNS i routing.

---

### 6.3 Store Frontend

**Plik:** `infra/app/store-frontend.bicep`

**Cel:** Frontend React serwowany przez nginx.

```bicep
module storeFrontend '../core/host/container-app.bicep' = {
  name: 'store-frontend-app'
  params: {
    name: name
    imageName: 'store-frontend:${imageTag}'
    targetPort: 80               // nginx nasłuchuje na 80
    externalIngress: true        // Dostępny dla użytkowników
    usePlaceholderImage: usePlaceholderImage
    env: []                      // Brak zmiennych runtime
    minReplicas: 1
    maxReplicas: 5
    healthProbePath: '/'         // nginx serwuje index.html
  }
}
```

**Ważna uwaga o VITE_API_URL:**

```bicep
// Note: VITE_API_URL is a build-time variable and must be passed via docker build --build-arg
// It cannot be configured here as an environment variable at runtime
```

React/Vite wymaga zmiennych środowiskowych w czasie **budowania** obrazu, nie w runtime. Dlatego:
1. `VITE_API_URL` nie jest w `env[]`
2. Jest przekazywany jako `--build-arg` podczas `docker build`

---

## 7. Główny plik orkiestracji (main.bicep)

**Plik:** `infra/main.bicep`

**Cel:** Koordynacja wdrożenia wszystkich zasobów na poziomie subskrypcji.

### 7.1 Target Scope

```bicep
targetScope = 'subscription'
```

Domyślnie Bicep działa na poziomie Resource Group. Ustawienie `subscription` pozwala:
- Tworzyć Resource Groups
- Wdrażać zasoby do różnych grup
- Zarządzać politykami na poziomie subskrypcji

### 7.2 Parametry

```bicep
@description('Name of the environment (used for resource naming)')
param environmentName string

@description('Primary location for all resources')
param location string

@description('Image tag for container images')
param imageTag string = 'latest'

@description('Use placeholder image for initial deployment')
param usePlaceholderImage bool = false
```

| Parametr | Wymagany | Opis |
|----------|----------|------|
| `environmentName` | Tak | Prefiks nazw zasobów |
| `location` | Tak | Region Azure (np. `polandcentral`) |
| `imageTag` | Nie | Tag obrazów Docker |
| `usePlaceholderImage` | Nie | Tryb pierwszego wdrożenia |

### 7.3 Generowanie nazw zasobów

```bicep
// Unikalny sufiks dla zasobów globalnie unikalnych
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

// Nazwy zasobów zgodne z konwencją Azure
var resourceGroupName = 'rg-${environmentName}'
var logAnalyticsName = 'log-${environmentName}'
var userIdentityName = 'id-${environmentName}'
var containerRegistryName = 'cr${resourceToken}'      // Globalnie unikalny
var containerAppsEnvironmentName = 'cae-${environmentName}'
var productsApiName = 'ca-products-${resourceToken}'  // Globalnie unikalny
var inventoryApiName = 'ca-inventory-${resourceToken}'
var storeFrontendName = 'ca-frontend-${resourceToken}'
```

**Konwencje nazewnictwa Azure:**

| Prefiks | Zasób |
|---------|-------|
| `rg-` | Resource Group |
| `log-` | Log Analytics |
| `id-` | Managed Identity |
| `cr` | Container Registry (bez myślnika - wymaganie Azure) |
| `cae-` | Container Apps Environment |
| `ca-` | Container App |

**Funkcja `uniqueString()`:**

```bicep
uniqueString(subscription().id, environmentName, location)
// Generuje deterministyczny hash, np. "heyrinfiekoka"
```

- Zawsze zwraca ten sam wynik dla tych samych argumentów
- 13 znaków alfanumerycznych
- Zapewnia globalną unikalność (wymagane dla ACR i domen)

### 7.4 Tworzenie Resource Group

```bicep
resource rg 'Microsoft.Resources/resourceGroups@2022-09-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}
```

Resource Group jest tworzona automatycznie przed innymi zasobami.

### 7.5 Wdrażanie modułów

```bicep
// Moduły podstawowe - bez zależności między sobą
module logAnalytics 'core/monitor/log-analytics.bicep' = {
  name: 'log-analytics'
  scope: rg                    // Wdrażaj do naszej Resource Group
  params: {
    name: logAnalyticsName
    location: location
    tags: tags
  }
}

// Registry Access zależy od ACR i Identity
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

// Products API zależy od Registry Access
module productsApi 'app/products-api.bicep' = {
  name: 'products-api'
  scope: rg
  params: {
    // ...
  }
  dependsOn: [
    registryAccess    // Upewnij się, że rola AcrPull jest przypisana
  ]
}

// Inventory API zależy od Products API (potrzebuje jego URL)
module inventoryApi 'app/inventory-api.bicep' = {
  params: {
    productsApiUrl: productsApi.outputs.internalUrl  // Użyj output z Products API
  }
  dependsOn: [
    registryAccess
  ]
}
```

**Graf zależności:**

```
Log Analytics ─────────────────────────────┐
                                           │
User Identity ──┬── Registry Access ───────┼── Products API ──┐
                │                          │                  │
Container Registry ─┘                      │                  ├── Inventory API
                                           │                  │
Container Apps Environment ────────────────┘                  └── Store Frontend
```

### 7.6 Outputy

```bicep
output AZURE_CONTAINER_REGISTRY_ENDPOINT string = containerRegistry.outputs.loginServer
output AZURE_CONTAINER_REGISTRY_NAME string = containerRegistry.outputs.name
output STORE_FRONTEND_URL string = storeFrontend.outputs.externalUrl
output INVENTORY_API_URL string = inventoryApi.outputs.externalUrl
output PRODUCTS_API_INTERNAL_URL string = productsApi.outputs.internalUrl
output AZURE_RESOURCE_GROUP string = rg.name
```

Outputy są dostępne po wdrożeniu i używane przez skrypt deploy.ps1.

---

## 8. Konteneryzacja - Dockerfiles

### 8.1 .NET API (Multi-stage build)

**Plik:** `ProductsApi/Dockerfile` i `InventoryApi/Dockerfile`

```dockerfile
# Etap 1: Bazowy obraz runtime
FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS base
WORKDIR /app
EXPOSE 8080
ENV ASPNETCORE_URLS=http://+:8080

# Etap 2: Budowanie aplikacji
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
ARG BUILD_CONFIGURATION=Release
WORKDIR /src
COPY ["ProductsApi/ProductsApi.csproj", "ProductsApi/"]
RUN dotnet restore "ProductsApi/ProductsApi.csproj"
COPY . .
WORKDIR "/src/ProductsApi"
RUN dotnet build "./ProductsApi.csproj" -c $BUILD_CONFIGURATION -o /app/build

# Etap 3: Publikowanie
FROM build AS publish
ARG BUILD_CONFIGURATION=Release
RUN dotnet publish "./ProductsApi.csproj" -c $BUILD_CONFIGURATION -o /app/publish /p:UseAppHost=false

# Etap 4: Finalny obraz
FROM base AS final
WORKDIR /app
COPY --from=publish /app/publish .

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD curl --fail http://localhost:8080/health || exit 1

ENTRYPOINT ["dotnet", "ProductsApi.dll"]
```

**Wyjaśnienie etapów:**

| Etap | Obraz bazowy | Cel | Rozmiar |
|------|--------------|-----|---------|
| `base` | aspnet:10.0 | Runtime .NET | ~220 MB |
| `build` | sdk:10.0 | Kompilacja | ~800 MB |
| `publish` | sdk:10.0 | Publikacja | ~800 MB |
| `final` | aspnet:10.0 | Produkcja | ~220 MB + app |

Multi-stage build:
- Obraz finalny nie zawiera SDK
- Mniejszy rozmiar (~220 MB vs ~800 MB)
- Bezpieczniejszy (mniej narzędzi = mniejsza powierzchnia ataku)

**Kluczowe zmienne:**

| Zmienna | Wartość | Opis |
|---------|---------|------|
| `ASPNETCORE_URLS` | `http://+:8080` | Nasłuchuj na wszystkich interfejsach |
| `EXPOSE 8080` | - | Dokumentacja portu |

### 8.2 React Frontend

**Plik:** `StoreFrontend/Dockerfile`

```dockerfile
# Etap 1: Budowanie aplikacji React
FROM node:20-alpine AS build
WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . ./
ARG VITE_API_URL=http://localhost:8080
ENV VITE_API_URL=$VITE_API_URL
RUN npm run build

# Etap 2: Serwowanie przez nginx
FROM nginx:alpine AS final
COPY --from=build /app/dist /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://localhost:80/ || exit 1

CMD ["nginx", "-g", "daemon off;"]
```

**Kluczowy element - Build Argument:**

```dockerfile
ARG VITE_API_URL=http://localhost:8080
ENV VITE_API_URL=$VITE_API_URL
RUN npm run build
```

1. `ARG` definiuje argument buildowania
2. `ENV` ustawia zmienną środowiskową
3. Vite wbudowuje `VITE_API_URL` w JavaScript podczas `npm run build`

**Użycie podczas budowania:**

```bash
docker build --build-arg VITE_API_URL=https://api.example.com -t frontend .
```

---

## 9. Skrypt wdrożeniowy (deploy.ps1)

### 9.1 Przegląd

**Plik:** `deploy.ps1`

Skrypt automatyzuje cały proces wdrożenia:
1. Weryfikacja logowania do Azure
2. Wdrożenie infrastruktury Bicep (z obrazami zastępczymi)
3. Pobranie outputów z wdrożenia
4. Logowanie do ACR
5. Budowanie i push obrazów Docker
6. Aktualizacja Container Apps z prawdziwymi obrazami

### 9.2 Parametry skryptu

```powershell
param(
    [string]$EnvironmentName = "samplestore",
    [string]$Location = "polandcentral",
    [string]$ImageTag = "latest",
    [switch]$SkipInfrastructure,
    [switch]$SkipBuild
)
```

| Parametr | Typ | Domyślnie | Opis |
|----------|-----|-----------|------|
| `EnvironmentName` | string | samplestore | Nazwa środowiska |
| `Location` | string | polandcentral | Region Azure |
| `ImageTag` | string | latest | Tag obrazów Docker |
| `SkipInfrastructure` | switch | false | Pomiń wdrożenie Bicep |
| `SkipBuild` | switch | false | Pomiń budowanie obrazów |

**Przykłady użycia:**

```powershell
# Pełne wdrożenie
.\deploy.ps1

# Z niestandardowymi parametrami
.\deploy.ps1 -EnvironmentName "myapp" -Location "westeurope" -ImageTag "v1.0.0"

# Tylko aktualizacja obrazów (infrastruktura już istnieje)
.\deploy.ps1 -SkipInfrastructure

# Tylko infrastruktura (bez budowania obrazów)
.\deploy.ps1 -SkipBuild
```

### 9.3 Krok 1: Weryfikacja logowania

```powershell
$ErrorActionPreference = "Stop"

Write-Host "Step 1: Verifying Azure CLI login..." -ForegroundColor Yellow
$account = az account show 2>$null | ConvertFrom-Json
if (-not $account) {
    Write-Host "Not logged in. Running 'az login'..." -ForegroundColor Yellow
    az login
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Azure login failed"
        exit 1
    }
    $account = az account show | ConvertFrom-Json
}
Write-Host "Logged in as: $($account.user.name)" -ForegroundColor Green
```

**Wyjaśnienie:**

| Element | Opis |
|---------|------|
| `$ErrorActionPreference = "Stop"` | Zatrzymaj skrypt przy błędach |
| `az account show` | Sprawdź aktualny login |
| `2>$null` | Ukryj błędy jeśli nie zalogowany |
| `ConvertFrom-Json` | Parsuj JSON do obiektu PowerShell |
| `$LASTEXITCODE` | Kod wyjścia ostatniej komendy |

### 9.4 Krok 2: Wdrożenie infrastruktury

```powershell
$DeploymentName = "$EnvironmentName-deployment-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

if (-not $SkipInfrastructure) {
    Write-Host "Step 2: Deploying infrastructure with Bicep (using placeholder images)..." -ForegroundColor Yellow
    az deployment sub create `
        --location $Location `
        --template-file infra/main.bicep `
        --parameters environmentName=$EnvironmentName location=$Location imageTag=$ImageTag usePlaceholderImage=true `
        --name $DeploymentName

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Infrastructure deployment failed"
        exit 1
    }
}
```

**Kluczowe elementy:**

| Element | Opis |
|---------|------|
| `az deployment sub create` | Wdrożenie na poziomie subskrypcji |
| `--location` | Region dla metadanych wdrożenia |
| `--template-file` | Ścieżka do main.bicep |
| `--parameters` | Parametry przekazywane do Bicep |
| `usePlaceholderImage=true` | Użyj obrazu helloworld (obrazy jeszcze nie istnieją) |
| `--name` | Unikalna nazwa wdrożenia (z timestampem) |

**Dlaczego `usePlaceholderImage=true`?**

Problem "jajko i kura":
1. Container Apps wymagają obrazów do uruchomienia
2. Obrazy muszą być w ACR
3. ACR jest tworzony przez Bicep
4. Więc obrazy nie mogą istnieć przed wdrożeniem Bicep

Rozwiązanie:
1. Pierwsze wdrożenie używa publicznego obrazu Microsoft
2. Po utworzeniu ACR, budujemy i pushujemy nasze obrazy
3. Drugie wdrożenie aktualizuje Container Apps

### 9.5 Krok 3: Pobranie outputów

```powershell
Write-Host "Step 3: Retrieving deployment outputs..." -ForegroundColor Yellow
$outputs = az deployment sub show --name $DeploymentName --query "properties.outputs" -o json | ConvertFrom-Json

$ACR_NAME = $outputs.AZURE_CONTAINER_REGISTRY_NAME.value
$ACR_ENDPOINT = $outputs.AZURE_CONTAINER_REGISTRY_ENDPOINT.value
$RESOURCE_GROUP = $outputs.AZURE_RESOURCE_GROUP.value
$INVENTORY_API_URL = $outputs.INVENTORY_API_URL.value
$STORE_FRONTEND_URL = $outputs.STORE_FRONTEND_URL.value
```

**Wyjaśnienie:**

| Zmienna | Przykładowa wartość | Użycie |
|---------|---------------------|--------|
| `$ACR_NAME` | `crheyrinfiekoka` | Login do ACR |
| `$ACR_ENDPOINT` | `crheyrinfiekoka.azurecr.io` | Tag obrazów |
| `$INVENTORY_API_URL` | `https://ca-inventory-xxx.polishregion.azurecontainerapps.io` | Build arg dla frontend |

### 9.6 Krok 4: Login do ACR

```powershell
Write-Host "Step 4: Logging into Azure Container Registry..." -ForegroundColor Yellow
az acr login --name $ACR_NAME
if ($LASTEXITCODE -ne 0) {
    Write-Error "ACR login failed"
    exit 1
}
```

`az acr login` konfiguruje Docker do używania tokenu Azure AD zamiast loginu/hasła.

### 9.7 Krok 5: Budowanie i push obrazów

```powershell
# ProductsApi
Write-Host "Building ProductsApi..." -ForegroundColor Cyan
docker build -f ProductsApi/Dockerfile -t "${ACR_ENDPOINT}/products-api:${ImageTag}" .
docker push "${ACR_ENDPOINT}/products-api:${ImageTag}"

# InventoryApi
Write-Host "Building InventoryApi..." -ForegroundColor Cyan
docker build -f InventoryApi/Dockerfile -t "${ACR_ENDPOINT}/inventory-api:${ImageTag}" .
docker push "${ACR_ENDPOINT}/inventory-api:${ImageTag}"

# StoreFrontend (z VITE_API_URL)
Write-Host "Building StoreFrontend with VITE_API_URL=$INVENTORY_API_URL..." -ForegroundColor Cyan
docker build -f StoreFrontend/Dockerfile `
    --build-arg VITE_API_URL=$INVENTORY_API_URL `
    -t "${ACR_ENDPOINT}/store-frontend:${ImageTag}" `
    StoreFrontend/
docker push "${ACR_ENDPOINT}/store-frontend:${ImageTag}"
```

**Kluczowe elementy:**

| Element | Opis |
|---------|------|
| `-f ProductsApi/Dockerfile` | Ścieżka do Dockerfile |
| `-t "${ACR_ENDPOINT}/..."` | Tag z adresem ACR |
| `.` lub `StoreFrontend/` | Kontekst budowania |
| `--build-arg VITE_API_URL=...` | Zmienna build-time dla Vite |

**Kontekst budowania:**

| Serwis | Dockerfile | Kontekst | Powód |
|--------|------------|----------|-------|
| ProductsApi | ProductsApi/Dockerfile | `.` (root) | Potrzebuje dostępu do całego solution |
| InventoryApi | InventoryApi/Dockerfile | `.` (root) | j.w. |
| StoreFrontend | StoreFrontend/Dockerfile | `StoreFrontend/` | Samodzielny projekt |

### 9.8 Krok 6: Aktualizacja Container Apps

```powershell
Write-Host "Step 6: Updating Container Apps with real images..." -ForegroundColor Yellow

$UpdateDeploymentName = "$EnvironmentName-update-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
az deployment sub create `
    --location $Location `
    --template-file infra/main.bicep `
    --parameters environmentName=$EnvironmentName location=$Location imageTag=$ImageTag usePlaceholderImage=false `
    --name $UpdateDeploymentName

if ($LASTEXITCODE -ne 0) {
    Write-Error "Container Apps update failed"
    exit 1
}
```

**Różnica od Kroku 2:**

| Parametr | Krok 2 | Krok 6 |
|----------|--------|--------|
| `usePlaceholderImage` | `true` | `false` |
| Efekt | Obraz helloworld | Nasze obrazy z ACR |

Bicep jest idempotentny - drugie wdrożenie tylko aktualizuje Container Apps z nowymi obrazami.

### 9.9 Krok 7: Weryfikacja

```powershell
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Deployment Complete!" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Application URLs:" -ForegroundColor Green
Write-Host "  Store Frontend: $STORE_FRONTEND_URL" -ForegroundColor White
Write-Host "  Inventory API:  $INVENTORY_API_URL" -ForegroundColor White
Write-Host ""
Write-Host "Health Check Commands:" -ForegroundColor Green
Write-Host "  curl $INVENTORY_API_URL/health" -ForegroundColor White
```

---

## 10. Proces wdrożenia krok po kroku

### 10.1 Wymagania wstępne

```powershell
# 1. Azure CLI
az --version

# 2. Docker Desktop
docker --version

# 3. Zaloguj się do Azure
az login

# 4. Ustaw subskrypcję (opcjonalnie)
az account set --subscription "Nazwa-Subskrypcji"
```

### 10.2 Pierwsze wdrożenie

```powershell
# Przejdź do katalogu projektu
cd SampleStore

# Uruchom pełne wdrożenie
.\deploy.ps1 -EnvironmentName "samplestore" -Location "polandcentral"
```

**Oczekiwany output:**

```
========================================
SampleStore Azure Deployment
========================================
Environment: samplestore
Location: polandcentral
Image Tag: latest

Step 1: Verifying Azure CLI login...
Logged in as: user@example.com
Subscription: My Subscription

Step 2: Deploying infrastructure with Bicep (using placeholder images)...
Infrastructure deployed successfully

Step 3: Retrieving deployment outputs...
ACR Name: crheyrinfiekoka
ACR Endpoint: crheyrinfiekoka.azurecr.io
Resource Group: rg-samplestore

Step 4: Logging into Azure Container Registry...
ACR login successful

Step 5: Building and pushing Docker images...
Building ProductsApi...
Pushing ProductsApi...
ProductsApi deployed
Building InventoryApi...
...

Step 6: Updating Container Apps with real images...
Container Apps updated with real images

========================================
Deployment Complete!
========================================

Application URLs:
  Store Frontend: https://ca-frontend-heyrinfiekoka.polishregion.azurecontainerapps.io
  Inventory API:  https://ca-inventory-heyrinfiekoka.polishregion.azurecontainerapps.io
```

### 10.3 Aktualizacja aplikacji

Po zmianach w kodzie:

```powershell
# Pomiń infrastrukturę, tylko nowe obrazy
.\deploy.ps1 -SkipInfrastructure
```

### 10.4 Wdrożenie z nowym tagiem

```powershell
# Wdrożenie wersji v1.0.0
.\deploy.ps1 -ImageTag "v1.0.0"
```

---

## 11. Rozwiązywanie problemów

### 11.1 Błąd "DeploymentActive"

**Symptom:**
```
DeploymentActive: The deployment cannot be saved because it would overwrite an existing deployment
```

**Przyczyna:** Poprzednie wdrożenie nadal działa.

**Rozwiązanie:**
```powershell
az deployment group cancel --name products-api-app -g rg-samplestore
az deployment group cancel --name inventory-api-app -g rg-samplestore
az deployment group cancel --name store-frontend-app -g rg-samplestore
```

### 11.2 Błąd "MANIFEST_UNKNOWN"

**Symptom:**
```
MANIFEST_UNKNOWN: manifest tagged by "latest" is not found
```

**Przyczyna:** Obrazy nie istnieją w ACR.

**Rozwiązanie:** Upewnij się, że `usePlaceholderImage=true` dla pierwszego wdrożenia.

### 11.3 Sprawdzenie logów Container App

```powershell
# Logi systemowe
az containerapp logs show --name ca-products-xxx --resource-group rg-samplestore --type system

# Logi aplikacji
az containerapp logs show --name ca-products-xxx --resource-group rg-samplestore --type console
```

### 11.4 Restart Container App

```powershell
az containerapp revision restart --name ca-products-xxx --resource-group rg-samplestore
```

### 11.5 Usunięcie i ponowne wdrożenie

```powershell
# Usuń całą resource group
az group delete --name rg-samplestore --yes --no-wait

# Poczekaj na usunięcie, potem wdróż ponownie
.\deploy.ps1
```

---

## 12. Najlepsze praktyki

### 12.1 Infrastruktura

- **Używaj modułów** - separacja odpowiedzialności, reużywalność
- **Parametryzuj** - środowisko, region, tagi
- **Unikaj hardkodowania** - używaj `uniqueString()` dla unikalnych nazw
- **Stosuj konwencje nazewnictwa** - prefiksy Azure (rg-, log-, ca-)

### 12.2 Bezpieczeństwo

- **Managed Identity zamiast haseł** - ACR bez admina
- **Internal ingress** - ukryj backend API
- **HTTPS only** - `allowInsecure: false`
- **Najmniejsze uprawnienia** - AcrPull zamiast Owner

### 12.3 Konteneryzacja

- **Multi-stage builds** - mniejsze obrazy
- **Nie uruchamiaj jako root** - bezpieczeństwo
- **Health checks** - liveness i readiness probes
- **Build args dla zmiennych build-time** - Vite/webpack

### 12.4 Skalowanie

- **minReplicas: 1** dla serwisów krytycznych - unikaj cold start
- **minReplicas: 0** dla rzadko używanych - oszczędność
- **Reguły HTTP** - skalowanie na podstawie obciążenia

### 12.5 CI/CD

Rozważ integrację z:
- **GitHub Actions** - `.github/workflows/deploy.yml`
- **Azure DevOps** - `azure-pipelines.yml`
- **Azure Developer CLI (azd)** - `azure.yaml`

---

## Podsumowanie

Ten tutorial przedstawił kompletny proces wdrażania mikroserwisów w Azure Container Apps:

1. **Architektura** - 3 serwisy z różnymi typami ingress
2. **Bicep** - modularna infrastruktura jako kod
3. **Docker** - multi-stage builds dla .NET i React
4. **Automatyzacja** - skrypt deploy.ps1 z dwufazowym wdrożeniem

Azure Container Apps oferuje prostotę PaaS z elastycznością kontenerów, idealne dla mikroserwisów bez złożoności Kubernetes.

---

*Dokument wygenerowano: 2026*
