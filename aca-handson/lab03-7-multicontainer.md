# Lab 03.7 - Zasoby, zmienne środowiskowe, init containers i sidecar

## Scenariusz

Twój team postanawia dodać **observability** do InventoryApi na poziomie infrastruktury — bez zmieniania kodu aplikacji. Plan zakłada uruchomienie **OpenTelemetry Collectora** jako sidecar kontenera w tej samej replice co InventoryApi. Collector odbiera metryki i trace'y przez OTLP i przesyła je do backendu.

Dodatkowo, po incydencie z niedostępnym ProductsApi przy starcie InventoryApi, architekt żąda **init containera** który weryfikuje dostępność ProductsApi zanim główna aplikacja w ogóle się uruchomi — zamiast polegać na retry logic w kodzie aplikacji.

Twoim zadaniem jest:

1. Rozszerzyć `container-app.bicep` o obsługę `initContainers`, dodatkowych kontenerów (sidecarów) i woluminów
2. Dodać init container do InventoryApi — sprawdza `/health/live` ProductsApi w pętli co 5s
3. Dodać sidecar OpenTelemetry Collector z minimalną konfiguracją przez zmienną środowiskową
4. Skonfigurować wspólny wolumin EmptyDir `/tmp/otel-data` między sidecar a głównym kontenerem
5. Zrozumieć różnicę między `env.value` a `env.secretRef` przy zmiennych środowiskowych
6. Skonfigurować `terminationGracePeriodSeconds` dla graceful shutdown

---

## Cel labu

Wdrożyć wielokontenerowy pod w ACA (init container + główna aplikacja + sidecar) przez rozszerzenie istniejących modułów Bicep, bez przepisywania ich od zera.

---

## Co będę umiał po tym labie

- Wyjaśnić różnicę między init container a sidecar — kiedy każdy z nich jest używany
- Rozszerzyć generyczny `container-app.bicep` o parametry `initContainers`, `additionalContainers`, `volumes`
- Skonfigurować init container który czeka na dostępność zależności przed startem głównej aplikacji
- Uruchomić sidecar (OTel Collector) jako drugi kontener w tej samej replice ACA
- Zamontować wolumin EmptyDir i współdzielić ścieżkę `/tmp/otel-data` między kontenerami
- Rozróżnić `env.value` (plain text) od `env.secretRef` (referencja do sekretu ACA) — kiedy i co używać
- Skonfigurować `terminationGracePeriodSeconds` i opisać co się dzieje podczas shutdown sequence
- Obliczyć sumaryczne zasoby (CPU + memory) repliki przy kilku kontenerach

---

## Krótki opis

Lab składa się z pięciu etapów:

1. **Analiza** — zrozumienie co w Bicep wymaga rozszerzenia (nie przepisania)
2. **Rozszerzenie Bicep** — nowe parametry w `container-app.bicep`
3. **Konfiguracja init container** — czeka na ProductsApi, używa publicznego obrazu `curlimages/curl`
4. **Konfiguracja sidecar** — OTel Collector jako drugi kontener z minimalną konfiguracją
5. **Deploy i weryfikacja** — wdrożenie, obserwacja logów init containera i sidecara

Całkowity czas: ~50-70 minut.

---

## Wymagania wstępne

- Ukończony lub rozumiany Lab 03.6 (health probes) — wymagana znajomość `container-app.bicep` i `deploy.sh`
- Azure CLI >= 2.60 z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowany do Azure: `az account show`
- Środowisko z poprzedniego labu usunięte: `az group delete --name rg-samplestore --yes`

---

## Teoria: Multi-container w ACA

### Typy kontenerów w jednej Container App

W ACA (podobnie jak w Kubernetes) jeden **pod** = jedna replika może zawierać kilka kontenerów. Każdy z nich dzieli:
- tę samą przestrzeń sieciową (`localhost` jest wspólne)
- dostęp do tych samych zamontowanych woluminów

```
Replika InventoryApi
┌─────────────────────────────────────────────────────────┐
│  Init Container (uruchamiany PRZED główną aplikacją)    │
│  ┌──────────────────────────────────────────────────┐   │
│  │  curlimages/curl — sprawdza ProductsApi health   │   │
│  └──────────────────────────────────────────────────┘   │
│                         ↓ (sukces = uruchom główne)     │
│  Główny kontener         Sidecar                        │
│  ┌────────────────┐     ┌───────────────────────────┐   │
│  │  inventory-api │────►│  otel-collector           │   │
│  │  :8080         │     │  :4317 (gRPC OTLP)        │   │
│  │                │     │  :4318 (HTTP OTLP)        │   │
│  │  volumeMount:  │     │  volumeMount:             │   │
│  │  /tmp/otel-data│     │  /tmp/otel-data           │   │
│  └────────────────┘     └───────────────────────────┘   │
│              Wspólny wolumin: otel-data (EmptyDir)       │
└─────────────────────────────────────────────────────────┘
```

### Init containers — kluczowe cechy

| Cecha | Init Container | Sidecar |
|-------|---------------|---------|
| Kiedy uruchamia się | **Przed** głównym kontenerem | Równolegle z głównym |
| Czy musi się zakończyć | **TAK** (exit 0) | Nigdy — działa ciągle |
| Dostęp do sieci | Tak (localhost) | Tak (localhost) |
| Dostęp do woluminów | Tak | Tak |
| Typowe zastosowania | czekanie na zależności, migracje DB, kopiowanie plików konfiguracyjnych | zbieranie logów, metryki, service mesh proxy |

### Alokacja zasobów w multi-container

W Consumption tier ACA obowiązują **dozwolone kombinacje** CPU + Memory dla każdego kontenera z osobna:

| CPU | Memory |
|-----|--------|
| 0.25 | 0.5Gi |
| 0.5 | 1.0Gi |
| 0.75 | 1.5Gi |
| 1.0 | 2.0Gi |

> **Ważne:** Każdy kontener (init, główny, sidecar) musi indywidualnie mieć dozwoloną kombinację. Suma zasobów wszystkich **jednocześnie działających** kontenerów nie może przekraczać limitu profilu workload (Consumption: max 4 vCPU / 8Gi na replikę).

W tym labie:
- Init container: 0.25 CPU / 0.5Gi (uruchamiany przed pozostałymi)
- Główny kontener (inventory-api): 0.25 CPU / 0.5Gi
- Sidecar (otel-collector): 0.25 CPU / 0.5Gi
- **Suma runtime**: 0.5 CPU / 1.0Gi ✓

### EmptyDir — wolumin efemeryczny

`EmptyDir` to wolumin tworzony razem z repliką i usuwany gdy replika jest kasowana/restartowana. Idealny do wymiany danych między kontenerami wewnątrz jednej repliki. W ACA nie wymaga żadnego zewnętrznego storage.

```
Replika (czas życia: start → stop)
  EmptyDir "otel-data" = pusta katalog, widoczny z obu kontenerów
  - inventory-api zapisuje tam "traces.json" (przykład)
  - otel-collector czyta i przesyła
  - po restarcie repliki: katalog znowu pusty
```

### value vs secretRef

W `env` kontenera mamy dwie opcje:

```bicep
// Wartość plain text - widoczna w konfiguracji
{ name: 'ASPNETCORE_ENVIRONMENT', value: 'Production' }

// Referencja do sekretu ACA - wartość zaszyfrowana w konfiguracji
{ name: 'DB_PASSWORD', secretRef: 'db-password-secret' }
```

> **Zasada:** Używaj `secretRef` dla haseł, connection stringów, API keys. Używaj `value` dla konfiguracji niepoufnej (URL, flagi, nazwy środowisk). Lab 04.x omówi sekrety ACA szczegółowo.

---

## Szczegółowe kroki

### ETAP 1: Analiza stanu obecnego

#### Krok 1.1 - Zrozumienie obecnej struktury container-app.bicep

Przejrzyj obecny plik modułu:

```bash
cat infra/core/host/container-app.bicep
```

Zauważ ograniczenia obecnej implementacji w sekcji `template`:
- `containers: [...]` zawiera **jeden hardcoded kontener** — główna aplikacja
- Brak sekcji `initContainers`
- Brak sekcji `volumes`
- Brak `terminationGracePeriodSeconds`

W tym labie rozszerzysz te sekcje przez dodanie nowych parametrów opcjonalnych — bez łamania istniejących wywołań modułu (wartości domyślne = puste tablice).

#### Krok 1.2 - Weryfikacja obecnej konfiguracji InventoryApi

```bash
cat infra/app/inventory-api.bicep
```

Zanotuj że `inventory-api.bicep` wywołuje `container-app.bicep` z konkretnym zestawem parametrów. Po rozszerzeniu generycznego modułu, dodasz nowe parametry specyficzne dla InventoryApi.

---

### ETAP 2: Rozszerzenie container-app.bicep

#### Krok 2.1 - Dodaj nowe parametry do container-app.bicep

Dodaj cztery nowe parametry na końcu sekcji parametrów (przed `var` declarations):

```bash
# Edytuj plik: infra/core/host/container-app.bicep
```

Dodaj po parametrze `traffic array = []`:

```bicep
@description('Init containers - uruchamiane sekwencyjnie przed glownymi kontenerami')
param initContainers array = []

@description('Dodatkowe kontenery (sidecar) uruchamiane rownolegle z glownym')
param additionalContainers array = []

@description('Woluminy dostepne dla kontenerow w tej replice')
param volumes array = []

@description('Czas w sekundach na graceful shutdown po wyslaniu SIGTERM')
param terminationGracePeriodSeconds int = 30
```

#### Krok 2.2 - Zmodyfikuj sekcję template w container-app.bicep

Znajdź blok `template: {` i rozszerz go o nowe sekcje. Obecny blok:

```bicep
template: {
  revisionSuffix: revisionSuffix != '' ? revisionSuffix : null
  containers: [
    {
      name: name
      image: containerImage
      resources: {
        cpu: json(cpu)
        memory: memory
      }
      env: env
      probes: [
        // ...
      ]
    }
  ]
  scale: {
    // ...
  }
}
```

Zastąp go rozszerzoną wersją:

```bicep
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
    rules: [
      {
        name: 'http-scaling'
        http: {
          metadata: {
            concurrentRequests: '100'
          }
        }
      }
    ]
  }
}
```

> **Wyjaśnienie logiki:**
> - Gdy `additionalContainers` jest puste → `containers` to zwykła tablica z jednym kontenerem (obecne zachowanie)
> - Gdy `additionalContainers` nie jest puste → `containers` = `concat([główny], sidecary)`
> - Funkcja `concat` w Bicep łączy tablice — pierwszy argument to tablica `[główny kontener]`, drugi to `additionalContainers`

#### Krok 2.3 - Weryfikacja zmian Bicep — kompilacja

Zweryfikuj że moduł kompiluje się poprawnie:

```bash
az bicep build --file infra/core/host/container-app.bicep
```

Oczekiwany output: `infra/core/host/container-app.bicep` → `container-app.json` (lub brak błędów). Usuń wygenerowany plik JSON:

```bash
rm -f infra/core/host/container-app.json
```

---

### ETAP 3: Init container w inventory-api.bicep

#### Krok 3.1 - Dodaj parametry init container do inventory-api.bicep

Edytuj `infra/app/inventory-api.bicep`. Dodaj nowe parametry po istniejących:

```bicep
@description('Czy uruchomic init container sprawdzajacy dostepnosc ProductsApi')
param enableInitContainer bool = true

@description('Ilosc sekund timeout dla jednej proby w init containerze')
param initContainerTimeoutSeconds int = 5

@description('Maksymalna ilosc prob w init containerze (ilosc * 5s = max czekania)')
param initContainerMaxRetries int = 60
```

#### Krok 3.2 - Dodaj logikę init container w wywołaniu modułu

W wywołaniu modułu `../core/host/container-app.bicep` dodaj parametry `initContainers` i `terminationGracePeriodSeconds`:

```bicep
terminationGracePeriodSeconds: 60
initContainers: enableInitContainer ? [
  {
    name: 'check-products-api'
    image: 'docker.io/curlimages/curl:8.11.1'
    command: [
      'sh'
      '-c'
      'i=0; until curl -sf --max-time ${initContainerTimeoutSeconds} ${PRODUCTS_API_URL}/health/live; do i=$((i+1)); if [ $i -ge ${initContainerMaxRetries} ]; then echo "BLAD: ProductsApi niedostepny po ${initContainerMaxRetries} probach - przerywam start"; exit 1; fi; echo "Proba $i/${initContainerMaxRetries}: ProductsApi niedostepny - czekam 5s..."; sleep 5; done; echo "ProductsApi dostepny - uruchamiam InventoryApi"'
    ]
    resources: {
      cpu: json('0.25')
      memory: '0.5Gi'
    }
    env: [
      {
        name: 'PRODUCTS_API_URL'
        value: productsApiUrl
      }
    ]
  }
] : []
```

> **Uwaga:** `curlimages/curl:8.11.1` to publiczny obraz z Docker Hub — nie jest pobierany z ACR, więc nie wymaga uwierzytelnienia przez Managed Identity. ACA może pobierać obrazy z publicznych rejestrów bez dodatkowej konfiguracji.

> **ZASADA #3:** Ta zmiana jest wprowadzana przez Bicep — będzie trwała i nie zostanie nadpisana przez kolejne deploy.

---

### ETAP 4: Sidecar OTel Collector + wspólny wolumin

#### Krok 4.1 - Dodaj parametry sidecar do inventory-api.bicep

Dodaj w `infra/app/inventory-api.bicep`:

```bicep
@description('Czy uruchomic sidecar OpenTelemetry Collectora')
param enableOtelSidecar bool = true

@description('Wersja obrazu OTel Collectora')
param otelCollectorImageTag string = '0.115.0'
```

#### Krok 4.2 - Zdefiniuj konfigurację OTel Collector jako zmienną

Przed blokiem `module inventoryApi` dodaj zmienną z minimalną konfiguracją YAML:

```bicep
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
```

#### Krok 4.3 - Dodaj additionalContainers i volumes do wywołania modułu

W wywołaniu modułu `../core/host/container-app.bicep` dodaj:

```bicep
volumes: enableOtelSidecar ? [
  {
    name: 'otel-data'
    storageType: 'EmptyDir'
  }
] : []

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
```

#### Krok 4.4 - Dodaj volumeMount do głównego kontenera

Aby główny kontener (inventory-api) też miał dostęp do woluminu, musisz rozszerzyć jego tablicę `env` o mount. Problem: obecna architektura modułu obsługuje `env` ale nie `volumeMounts` dla głównego kontenera.

Dodaj nowy parametr do `container-app.bicep`:

```bicep
@description('Volume mounts dla glownego kontenera')
param containerVolumeMounts array = []
```

I dodaj `volumeMounts` w definicji głównego kontenera w obu gałęziach ternary (tam gdzie `name: name`):

```bicep
{
  name: name
  image: containerImage
  resources: { cpu: json(cpu), memory: memory }
  env: env
  volumeMounts: empty(containerVolumeMounts) ? null : containerVolumeMounts
  probes: [
    // ... bez zmian
  ]
}
```

Następnie w `inventory-api.bicep` dodaj parametr i przekaż go:

```bicep
containerVolumeMounts: enableOtelSidecar ? [
  {
    volumeName: 'otel-data'
    mountPath: '/tmp/otel-data'
  }
] : []
```

I dodaj zmienną środowiskową do głównego kontenera wskazującą na endpoint sidecara (przez `localhost` bo ten sam pod):

```bicep
env: [
  {
    name: 'ASPNETCORE_ENVIRONMENT'
    value: 'Production'
  }
  {
    name: 'ProductsApi__BaseUrl'
    value: productsApiUrl
  }
  // Endpoint OTel Collectora - sidecar dostepny przez localhost
  {
    name: 'OTEL_EXPORTER_OTLP_ENDPOINT'
    value: enableOtelSidecar ? 'http://localhost:4317' : ''
  }
  {
    name: 'OTEL_SERVICE_NAME'
    value: 'inventory-api'
  }
]
```

---

### ETAP 5: Zmienne środowiskowe — value vs secretRef (teoria + ćwiczenie)

#### Krok 5.1 - Zrozumienie secretRef (bez wdrażania — Lab 04.x)

W tym miejscu warto zobaczyć jak wyglądałoby podanie sekretu przez `secretRef`. Poniżej **przykład tylko do analizy** (nie wdrażamy sekretu w tym labie):

```bicep
// W sekcji configuration.secrets kontenera:
secrets: [
  {
    name: 'inventory-api-key'
    value: 'super-tajne-haslo-12345'  // w praktyce: param z Key Vault ref
  }
]

// W env kontenera - referencja do sekretu:
env: [
  {
    name: 'API_KEY'
    secretRef: 'inventory-api-key'  // zamiast: value: 'super-tajne-haslo-12345'
  }
]
```

> **Dlaczego secretRef jest bezpieczniejszy:**
> - Wartość sekretu jest **szyfrowana** w konfiguracji ACA
> - Nie pojawia się w `az containerapp show` w plain text
> - Można aktualizować wartość sekretu bez tworzenia nowej rewizji
> - Lab 04.1 omówi sekrety ACA + integrację z Key Vault

#### Krok 5.2 - Sprawdzenie zmiennych w obecnej konfiguracji

Po deploy (Etap 7) zweryfikuj listę zmiennych środowiskowych głównego kontenera:

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.containers[0].env" \
  --output table
```

Powinieneś zobaczyć nowe zmienne `OTEL_EXPORTER_OTLP_ENDPOINT` i `OTEL_SERVICE_NAME` z `value` (plain text — w porządku, to nie są sekrety).

---

### ETAP 6: Graceful shutdown — terminationGracePeriodSeconds

#### Krok 6.1 - Teoria: co się dzieje po skalowaniu w dół / restarcie

Gdy ACA usuwa replikę (scale-down, deploy nowej rewizji, health probe failure):

```
1. SIGTERM → wysłany do WSZYSTKICH kontenerów w replice jednocześnie
      ↓
2. Kontenery mają terminationGracePeriodSeconds na clean shutdown
   (domyślnie 30s w ACA, w tym labie: 60s dla InventoryApi)
      ↓
3. Po upływie czasu → SIGKILL (proces zabity)
```

Dlaczego 60s dla InventoryApi?
- Sidecar OTel Collector może mieć zakolejkowane dane do wyeksportowania
- `batch` processor w konfiguracji ma `timeout: 10s`
- 60s daje mu czas na flush przed SIGKILL

#### Krok 6.2 - Weryfikacja konfiguracji po deploy

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.terminationGracePeriodSeconds"
```

Oczekiwany output: `60`

---

### ETAP 7: Deploy i weryfikacja

#### Krok 7.1 - Wstępna walidacja Bicep

Przed deployem skompiluj główny plik Bicep:

```bash
az bicep build --file infra/main.bicep
rm -f infra/main.json
```

Jeśli kompilacja się powiedzie bez błędów — przejdź do deploy.

#### Krok 7.2 - Deployment

```bash
chmod +x deploy.sh
./deploy.sh
```

Śledź logi — szczególnie zwróć uwagę na czas inicjalizacji InventoryApi (init container musi się zakończyć sukcesem zanim ruszy główna aplikacja).

#### Krok 7.3 - Pobierz token środowiska

```bash
TOKEN=$(az containerapp list \
  --resource-group rg-samplestore \
  --query "[0].name" -o tsv | sed 's/ca-inventory-//')
echo "Token: $TOKEN"
```

#### Krok 7.4 - Sprawdź listę kontenerów w replice

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.containers[].name" \
  --output table
```

Oczekiwany output:
```
Result
--------------
ca-inventory-...    ← główny kontener
otel-collector      ← sidecar
```

#### Krok 7.5 - Sprawdź init container

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.initContainers[].name" \
  --output table
```

Oczekiwany output:
```
Result
------------------
check-products-api
```

#### Krok 7.6 - Obserwuj logi init containera

Init container loguje do system logs. Sprawdź przez Log Analytics:

```bash
az monitor log-analytics query \
  --workspace $(az containerapp env show \
    --name cae-samplestore-$TOKEN \
    --resource-group rg-samplestore \
    --query "properties.appLogsConfiguration.logAnalyticsConfiguration.customerId" -o tsv) \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where ContainerAppName_s contains 'inventory'
    | where Log_s contains 'ProductsApi' or Log_s contains 'check-products'
    | order by TimeGenerated desc
    | take 20
    | project TimeGenerated, ContainerName_s, Log_s
  " \
  --output table
```

Spodziewane logi z init containera (przed jego pomyślnym zakończeniem):
```
Proba 1/60: ProductsApi niedostepny - czekam 5s...   ← jeśli ProductsApi wolno startuje
ProductsApi dostepny - uruchamiam InventoryApi        ← sukces
```

#### Krok 7.7 - Sprawdź logi sidecar OTel Collectora

```bash
REPLICA=$(az containerapp replica list \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "[0].name" -o tsv)
echo "Replika: $REPLICA"

az containerapp logs show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --replica $REPLICA \
  --container otel-collector \
  --tail 50
```

Oczekiwany output — OTel Collector startuje, czeka na dane:
```
2024/... otelcol/collector.go:... Starting otelcol...
2024/... builder/exporters_builder.go:... Exporter started  {"kind": "exporter", "name": "debug"}
2024/... builder/receivers_builder.go:... Receiver started  {"kind": "receiver", "name": "otlp"}
2024/... service/service.go:... Everything is ready. Begin running and processing data.
```

> **Uwaga:** InventoryApi nie jest skonfigurowane do wysyłania OTLP (nie ma SDK w kodzie). OTel Collector uruchomi się ale nie otrzyma żadnych danych — to zamierzone. Lab demonstruje **infrastrukturę** dla observability; instrumentacja .NET SDK to osobny temat (Lab 11.3).

#### Krok 7.8 - Sprawdź wspólny wolumin

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.volumes" \
  --output json
```

Oczekiwany output:
```json
[
  {
    "name": "otel-data",
    "storageType": "EmptyDir"
  }
]
```

#### Krok 7.9 - Weryfikacja end-to-end działania aplikacji

Upewnij się że dodanie init containera i sidecara nie zepsuło działania aplikacji:

```bash
INVENTORY_URL=$(az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.configuration.ingress.fqdn" -o tsv)

curl -sf "https://$INVENTORY_URL/health/live" && echo "LIVE OK"
curl -sf "https://$INVENTORY_URL/health/ready" && echo "READY OK"
curl -sf "https://$INVENTORY_URL/inventory" | head -c 200
```

#### Krok 7.10 - Sprawdź sumaryczne zasoby repliki

```bash
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.containers[].{name:name, cpu:resources.cpu, memory:resources.memory}" \
  --output table
```

Powinieneś zobaczyć dwa wpisy: główny kontener (0.25 CPU, 0.5Gi) i sidecar (0.25 CPU, 0.5Gi).

---

### ETAP 8: Ćwiczenia dodatkowe (opcjonalne)

#### Ćwiczenie A — Symulacja niedostępnego ProductsApi

Sprawdź co się stanie gdy init container nie może osiągnąć ProductsApi. Tymczasowo zmień URL w init container na niepoprawny przez CLI:

> **ZASADA #3:** Zmiana przez CLI jest tymczasowa — zostanie nadpisana przy następnym `deploy.sh`.

```bash
# Obserwuj czy ACA restartuje replikę gdy init container kończy się exit 1
az containerapp logs show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --follow
```

#### Ćwiczenie B — Wyłącz sidecar bez usuwania kodu

W `inventory-api.bicep` ustaw `enableOtelSidecar: false` i zrób ponowny deploy. Zweryfikuj że:
1. Nowa rewizja ma tylko jeden kontener
2. Brak woluminu `otel-data`
3. Aplikacja działa normalnie

```bash
# Po zmianie parametru - zrób deploy
./deploy.sh

# Sprawdź kontenery nowej rewizji
az containerapp revision list \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --output table
```

#### Ćwiczenie C — Exec do kontenera

ACA pozwala na exec do działającego kontenera (jak `kubectl exec`):

```bash
# Exec do głównego kontenera
az containerapp exec \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --replica $REPLICA \
  --container ca-inventory-$TOKEN \
  --command /bin/sh

# Wewnątrz kontenera:
# ls /tmp/otel-data/          ← sprawdź wolumin
# curl localhost:4317          ← sprawdź sidecar przez localhost
# env | grep OTEL              ← sprawdź zmienne środowiskowe
```

```bash
# Exec do sidecara
az containerapp exec \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --replica $REPLICA \
  --container otel-collector \
  --command /bin/sh
```

---

## Podsumowanie zmian Bicep

| Plik | Typ zmiany | Co dodano |
|------|-----------|-----------|
| `infra/core/host/container-app.bicep` | Rozszerzenie parametrów | `initContainers`, `additionalContainers`, `volumes`, `terminationGracePeriodSeconds`, `containerVolumeMounts` |
| `infra/core/host/container-app.bicep` | Rozszerzenie template | `initContainers`, `volumes`, `terminationGracePeriodSeconds`, `volumeMounts` w kontenerze głównym, `concat` dla sidecarów |
| `infra/app/inventory-api.bicep` | Nowe parametry | `enableInitContainer`, `enableOtelSidecar`, `otelCollectorImageTag`, `initContainerTimeoutSeconds`, `initContainerMaxRetries` |
| `infra/app/inventory-api.bicep` | Nowe wartości | Init container def, sidecar def, volumes, `OTEL_EXPORTER_OTLP_ENDPOINT` env var |

Wszystkie zmiany są **addytywne i wstecznie kompatybilne** — domyślne wartości parametrów (`enableInitContainer: true`, `enableOtelSidecar: true`) aktywują nowe funkcje dla InventoryApi, ale inne Container Apps (ProductsApi, StoreFrontend) nie są dotknięte.

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait
echo "Cleanup uruchomiony w tle."
```

---

## Zagadnienia do sprawdzenia po labie

1. **Pytanie:** Co się stanie gdy init container zakończy się exit code 1? Czy ACA zrestartuje całą replikę czy tylko init container?

2. **Pytanie:** Ile replik może mieć sidecar? Czy sidecar skaluje się niezależnie od głównego kontenera?

3. **Pytanie:** Jeśli masz 3 repliki InventoryApi — ile instancji OTel Collectora będzie uruchomionych?

4. **Pytanie:** Dlaczego `terminationGracePeriodSeconds` ustawiamy na 60s a nie domyślne 30s? Co ryzykujemy ustawiając za niską wartość?

5. **Ćwiczenie myślowe:** Zaproponuj scenariusz gdzie init container kopiuje plik konfiguracyjny do shared volume, a główna aplikacja go odczytuje przy starcie.
