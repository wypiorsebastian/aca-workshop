# Lab 05.4 - CPU/Memory Scaling i skalowalność mieszana

## Scenariusz

InventoryApi obsługuje endpoint `/inventory/sync`, który wykonuje computationally-intensive operację: pobiera wszystkie produkty z ProductsApi i synchronizuje ich stan w pamięci. Przy 10 000 produktów ta operacja może nasycić CPU na replice w ciągu kilku sekund.

W systemie produkcyjnym wiesz, że:
- Normalne żądania GET `/inventory` są lekkie — HTTP scaling (Lab 05.1) dobrze je obsługuje
- Żądania POST `/inventory/sync` są ciężkie — replikę mogą spowolnić bez wysyłania dużej liczby równoległych requestów

Twoim zadaniem jest dodanie **CPU-based scaling** jako uzupełnienia HTTP scaling, zrozumienie ograniczenia **scale-to-zero przy CPU/memory scalerach**, skombinowanie wielu reguł skalowania i zbadanie kiedy CPU vs HTTP scaling ma sens.

---

## Cel labu

Skonfigurować CPU i memory scaling rules w Bicep jako uzupełnienie istniejącego HTTP scaling, zrozumieć logikę OR wielu reguł, empirycznie przetestować skalowanie na podstawie obciążenia CPU i wyciągnąć wnioski architektoniczne.

---

## Co bede umial po tym labie

- Skonfigurować CPU scale rule (`cpuUtilizationPercentage: 70`) w Bicep jako `custom` KEDA scaler
- Skonfigurować memory scale rule (`memoryUtilizationPercentage: 70`) analogicznie
- Wyjaśnić dlaczego CPU/memory scaling **uniemożliwia scale-to-zero** (ograniczenie platformy KEDA)
- Zrozumieć logikę **OR** przy łączeniu wielu reguł skalowania (HTTP + CPU)
- Przetestować skalowanie CPU pod obciążeniem endpointu `/inventory/sync`
- Dokonać wyboru architektonicznego: kiedy CPU/memory scaling zamiast lub obok HTTP scaling

---

## Krótki opis

Lab składa się z czterech etapów:

1. **Teoria** - jak działają CPU/memory scalers w ACA (KEDA, ograniczenia, logika OR)
2. **Bicep** - dodanie parametrów CPU/memory scaling do `container-app.bicep` i propagacja
3. **Deploy i testy** - wdrożenie, test `/inventory/sync` pod obciążeniem, obserwacja skalowania
4. **Analiza** - kiedy CPU vs HTTP scaling, wnioski architektoniczne

Całkowity czas: ~60-75 minut.

---

## Wymagania wstępne

- Ukończony Lab 05.1 — parametry HTTP scaling już skonfigurowane w Bicep
- `k6` zainstalowane (Lab 05.1, Krok 3.1)
- `az` CLI z rozszerzeniem containerapp
- Docker uruchomiony
- Zasoby z Lab 05.1 lub świeże wdrożenie z aktualnego `params.json`

---

## Szczegółowe kroki

### ETAP 1: Teoria - CPU i Memory Scaling w ACA

#### Krok 1.1 - CPU i Memory scalery jako custom KEDA rules

ACA wspiera CPU i memory scaling przez ten sam mechanizm KEDA co event-driven scalers, ale typ `cpu` i `memory` są wbudowane (built-in KEDA scalers, nie wymagają zewnętrznych zasobów).

W Bicep/ARM wygląda to tak:

```bicep
// CPU scaler
{
  name: 'cpu-scaling'
  custom: {
    type: 'cpu'
    metadata: {
      type: 'Utilization'      // 'Utilization' = procenty, alternatywa: 'AverageValue'
      value: '70'              // trigger: gdy avg CPU > 70%
    }
  }
}

// Memory scaler
{
  name: 'memory-scaling'
  custom: {
    type: 'memory'
    metadata: {
      type: 'Utilization'
      value: '70'
    }
  }
}
```

**Kluczowe różnice vs HTTP scaler:**

| Cecha | HTTP scaler | CPU/Memory scaler |
|-------|-------------|-------------------|
| Typ w Bicep | `http: { metadata: {...} }` | `custom: { type: 'cpu', metadata: {...} }` |
| Scale-to-zero | ✅ Tak (`minReplicas: 0`) | ❌ **Nie** (min 1 replika) |
| pollingInterval | Stały (15s) | Konfigurowalne w `metadata` |
| Trigger | Concurrent requests | % CPU lub % RAM |
| Czas reakcji | ~15-30s | ~30-60s |

#### Krok 1.2 - KRYTYCZNE: CPU/Memory scaler uniemożliwia scale-to-zero

> **Ograniczenie platformy:** Gdy Container App ma **jakikolwiek** CPU lub memory scale rule, wartość `minReplicas` jest automatycznie wymuszana jako **minimum 1**, nawet jeśli w konfiguracji podasz `0`.
>
> Wynika to z mechanizmu KEDA: scaler CPU/memory musi mieć co najmniej jedną działającą replikę do pomiaru CPU/RAM. Nie ma jak zmierzyć obciążenia nieistniejącej repliki.

Praktyczna konsekwencja:

```
❌ Nieprawidłowe oczekiwanie:
   CPU rule + minReplicas: 0 → scale-to-zero

✅ Rzeczywiste zachowanie:
   CPU rule + minReplicas: 0 → ACA zignoruje 0, enforces min 1 replika
   (lub deployment może się nie powieść z błędem walidacji)
```

**Decyzja architektoniczna:** Nie stosuj CPU/memory scaling na serwisach, gdzie kluczowy jest scale-to-zero (oszczędność kosztów w idle). Dla SampleStore:

| Serwis | Regułą skalowania | minReplicas |
|--------|-------------------|-------------|
| InventoryApi | HTTP + CPU | **1** (CPU wymusza) |
| ProductsApi | HTTP | 1 (i tak było) |
| StoreFrontend | HTTP | 1 (lub 0 jeśli bez CPU rule) |

#### Krok 1.3 - Logika OR wielu reguł skalowania

Gdy Container App ma wiele reguł skalowania, platforma stosuje logikę **OR** — każda reguła może niezależnie wyzwolić skalowanie w górę:

```
desiredReplicas = MAX(
  ceil(currentHTTP / concurrentRequests),   // HTTP scaler
  ceil(currentCPU / cpuThreshold),          // CPU scaler
  minReplicas
)
```

Przykład z InventoryApi (concurrentRequests=100, cpuThreshold=70%):
- 150 req, CPU 30% → HTTP: ceil(150/100)=2 repliki, CPU: nie triggeruje → **2 repliki**
- 10 req, CPU 85% → HTTP: ceil(10/100)=1 replika, CPU: triggeruje → **2+ repliki** (KEDA skaluje)
- 200 req, CPU 90% → HTTP: 2 repliki, CPU: triggeruje → **więcej replik** (max z obu)

> **Uwaga:** Logika OR oznacza, że wystarczy jedna reguła żeby skalować w górę. Scale-down następuje dopiero gdy **wszystkie** reguły zgadzają się że można zredukować.

#### Krok 1.4 - Kiedy CPU scaling zamiast / obok HTTP scaling?

| Sytuacja | Zalecenie |
|----------|-----------|
| Endpoint wykonuje ciężkie obliczenia (sync, export, transform) | CPU scaling ✅ |
| Endpoint jest I/O-bound (DB query, API call) | HTTP scaling ✅ |
| Mikroserwis bez HTTP ingress (worker, background job) | CPU/Memory scaling lub ACA Jobs |
| Chcesz scale-to-zero w idle | HTTP tylko (bez CPU rule) |
| Batchowy przetwarzanie z nierównym obciążeniem CPU | CPU scaling ✅ |

---

### ETAP 2: Bicep - dodanie CPU i Memory scaling

#### Krok 2.1 - Rozszerzenie `container-app.bicep`

Otwórz `infra/core/host/container-app.bicep`. Znajdź parametr `httpScaleConcurrentRequests` (dodany w Lab 05.1) i dodaj po nim nowe parametry:

```bicep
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
```

Następnie znajdź sekcję `scale` w zasobie `containerApp` (na końcu pliku) i zastąp ją dynamiczną wersją z opcjonalnymi regułami:

```bicep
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
```

> **Wyjaśnienie `concat`:** Bicep nie pozwala na warunkowe elementy w array literalach (`[if(...)]` nie istnieje). Zamiast tego używamy `concat()` żeby złożyć tablicę reguł z opcjonalnych kawałków. To standardowy wzorzec w Bicep dla opcjonalnych elementów tablic.

#### Krok 2.2 - Propagacja przez `inventory-api.bicep`

InventoryApi to kandydat na CPU scaling (endpoint `/inventory/sync`). Otwórz `infra/app/inventory-api.bicep` i dodaj parametry po `httpScaleConcurrentRequests`:

```bicep
@description('Czy wlaczyc CPU-based scaling dla InventoryApi')
param cpuScaleEnabled bool = false

@description('Prog CPU (%) triggujacy skalowanie InventoryApi')
param cpuScaleThreshold int = 70

@description('Czy wlaczyc Memory-based scaling dla InventoryApi')
param memoryScaleEnabled bool = false

@description('Prog pamieci (%) triggujacy skalowanie InventoryApi')
param memoryScaleThreshold int = 70
```

Następnie w bloku `module inventoryApi '../core/host/container-app.bicep' = {` dodaj przekazanie parametrów:

```bicep
cpuScaleEnabled: cpuScaleEnabled
cpuScaleThreshold: cpuScaleThreshold
memoryScaleEnabled: memoryScaleEnabled
memoryScaleThreshold: memoryScaleThreshold
```

#### Krok 2.3 - Propagacja przez `products-api.bicep` i `store-frontend.bicep`

Dodaj te same cztery parametry do `infra/app/products-api.bicep` i `infra/app/store-frontend.bicep` analogicznie. Domyślne wartości (`cpuScaleEnabled: false`) oznaczają, że dla ProductsApi i StoreFrontend CPU scaling nie będzie aktywny — dopóki nie ustawimy go w `params.json`.

#### Krok 2.4 - Ekspozycja w `main.bicep`

Otwórz `infra/main.bicep`. Po bloku parametrów skalowania (z Lab 05.1) dodaj:

```bicep
// --- Parametry CPU/Memory scaling ---

@description('Czy wlaczyc CPU scaling dla InventoryApi (uwaga: uniemozliwia scale-to-zero)')
param inventoryApiCpuScaleEnabled bool = false

@description('Prog CPU triggujacy skalowanie InventoryApi (%)')
param inventoryApiCpuScaleThreshold int = 70

@description('Czy wlaczyc Memory scaling dla InventoryApi')
param inventoryApiMemoryScaleEnabled bool = false

@description('Prog pamieci triggujacy skalowanie InventoryApi (%)')
param inventoryApiMemoryScaleThreshold int = 70
```

Następnie znajdź moduł `inventoryApi` i dodaj parametry:

```bicep
cpuScaleEnabled: inventoryApiCpuScaleEnabled
cpuScaleThreshold: inventoryApiCpuScaleThreshold
memoryScaleEnabled: inventoryApiMemoryScaleEnabled
memoryScaleThreshold: inventoryApiMemoryScaleThreshold
```

#### Krok 2.5 - Weryfikacja Bicep

```bash
cd /home/seba/Repos/aca-workshop
az bicep build --file infra/main.bicep
```

Oczekiwany wynik: brak błędów, plik `infra/main.json` odświeżony.

> **Jeśli błąd:** Najczęstszy problem to zapomniany parametr w module lub literówka w nazwie. Sprawdź komunikat — Bicep wskazuje dokładną linię.

---

### ETAP 3: Deploy i testy

#### Krok 3.1 - Aktualizacja `params.json` z CPU scaling

Otwórz `params.json` i dodaj parametry CPU scaling dla InventoryApi z niskim progiem CPU żeby łatwo wyzwolić skalowanie w teście:

```json
{
  "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
  "contentVersion": "1.0.0.0",
  "parameters": {
    "environmentName":                    { "value": "samplestore" },
    "location":                           { "value": "polandcentral" },
    "usePlaceholderImage":                { "value": false },
    "productsApiImageTag":                { "value": "lab04-02" },
    "inventoryApiImageTag":               { "value": "lab04-02" },
    "storeFrontendImageTag":              { "value": "lab03-5-green" },
    "inventoryApiConcurrentRequests":     { "value": 100 },
    "productsApiConcurrentRequests":      { "value": 50 },
    "storeFrontendConcurrentRequests":    { "value": 200 },
    "inventoryApiMinReplicas":            { "value": 1 },
    "inventoryApiMaxReplicas":            { "value": 10 },
    "productsApiMinReplicas":             { "value": 1 },
    "productsApiMaxReplicas":             { "value": 5 },
    "storeFrontendMinReplicas":           { "value": 1 },
    "storeFrontendMaxReplicas":           { "value": 5 },
    "inventoryApiCpuScaleEnabled":        { "value": true },
    "inventoryApiCpuScaleThreshold":      { "value": 50 },
    "inventoryApiMemoryScaleEnabled":     { "value": false },
    "inventoryApiMemoryScaleThreshold":   { "value": 70 }
  }
}
```

> **Uwaga:** `inventoryApiCpuScaleThreshold: 50` to niski próg — celowo, żeby test łatwiej wyzwolił skalowanie. W produkcji używaj 70–80%.
>
> `inventoryApiMinReplicas: 1` jest wymagane (nie może być 0) gdy `cpuScaleEnabled: true`.

#### Krok 3.2 - Deploy

```bash
cd /home/seba/Repos/aca-workshop

az deployment sub create \
  --name "lab05-4-cpu-scaling-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```

Deploy trwa ~3-5 minut.

#### Krok 3.3 - Weryfikacja konfiguracji scale rules

Po deployu sprawdź że CPU rule jest widoczna:

```bash
RESOURCE_GROUP="rg-samplestore"
INVENTORY_APP=$(az containerapp list \
  --resource-group $RESOURCE_GROUP \
  --query "[?contains(name,'inventory')].name" -o tsv)

az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "properties.template.scale" \
  --output json
```

Oczekiwany wynik — powinieneś zobaczyć **dwie reguły**:
```json
{
  "maxReplicas": 10,
  "minReplicas": 1,
  "rules": [
    {
      "name": "http-scaling",
      "http": { "metadata": { "concurrentRequests": "100" } }
    },
    {
      "name": "cpu-scaling",
      "custom": {
        "type": "cpu",
        "metadata": { "type": "Utilization", "value": "50" }
      }
    }
  ]
}
```

#### Krok 3.4 - Pobierz URL InventoryApi

```bash
INVENTORY_URL=$(az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

echo "InventoryApi URL: https://$INVENTORY_URL"

# Test bazowy
curl -s "https://$INVENTORY_URL/health"
# → Healthy
```

#### Krok 3.5 - Test 1: Baseline CPU przed obciążeniem

```bash
# Sprawdź metryki CPU w Azure Monitor (ostatnie 5 minut)
az monitor metrics list \
  --resource $(az containerapp show \
    --resource-group $RESOURCE_GROUP \
    --name $INVENTORY_APP \
    --query id -o tsv) \
  --metric "CpuUsageNanoCores" \
  --aggregation Average \
  --interval PT1M \
  --output table
```

> **Jeśli brak metryk:** Metryki pojawiają się w Azure Monitor z opóźnieniem ~2-3 minut. Możesz pominąć ten krok i wrócić do niego po teście.

Sprawdź aktualną liczbę replik:

```bash
az containerapp replica list \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "length(@)" -o tsv
# Oczekiwane: 1
```

#### Krok 3.6 - Test 2: Obciążenie CPU przez `/inventory/sync`

Endpoint `/inventory/sync` synchronizuje inwentarz z danymi z ProductsApi. Jest cięższy obliczeniowo niż zwykły GET.

Utwórz skrypt `k6-cpu-test.js`:

```javascript
import http from 'k6/http';
import { check, sleep } from 'k6';

// Test skupiony na CPU-intensive endpoincie /inventory/sync
export const options = {
  stages: [
    { duration: '10s', target: 20 },   // ramp-up do 20 VU
    { duration: '90s', target: 20 },   // utrzymaj 20 VU przez 90s (daj czas na scale-up)
    { duration: '10s', target: 0  },   // ramp-down
  ],
  thresholds: {
    http_req_failed: ['rate<0.05'],    // < 5% błędów (sync może zwracać różne kody)
  },
};

export default function () {
  // Mieszaj sync z inventory - bardziej realistyczny scenariusz
  const isSyncRequest = Math.random() < 0.3;  // 30% to heavy sync requests

  if (isSyncRequest) {
    const res = http.post(`https://${__ENV.INVENTORY_URL}/inventory/sync`, null, {
      headers: { 'Content-Type': 'application/json' },
    });
    check(res, { 'sync ok': (r) => r.status === 200 || r.status === 204 });
  } else {
    const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
    check(res, { 'get ok': (r) => r.status === 200 });
  }

  sleep(0.5);
}
```

Uruchom test z obserwacją replik:

```bash
# Terminal 1: test obciążeniowy
k6 run -e INVENTORY_URL=$INVENTORY_URL k6-cpu-test.js

# Terminal 2: obserwacja replik (uruchom równolegle)
watch -n 15 "az containerapp replica list \
  --resource-group rg-samplestore \
  --name $INVENTORY_APP \
  --query 'length(@)' \
  --output tsv"
```

Oczekiwane zachowanie:
- ~30-60s po starcie testu: CPU przekracza 50% na replice
- KEDA CPU scaler wykrywa przekroczenie progu
- ACA skaluje do 2–4 replik
- Po zakończeniu testu: repliki wracają do 1 po ~300s cooldown

> **Jeśli nie ma skalowania:** CPU dla lekkiej aplikacji SampleStore może nie przekroczyć 50% przy 20 VU. Zmniejsz próg do 20% (`inventoryApiCpuScaleThreshold: 20`) i wdróż ponownie.

#### Krok 3.7 - Test 3: Kombinacja HTTP + CPU (obciążenie mieszane)

Teraz przetestuj logikę OR — ustaw niski `concurrentRequests` (10) żeby HTTP rule wyzwoliła się szybciej, a CPU rule działała jako backup:

Utwórz `k6-mixed-test.js`:

```javascript
import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  stages: [
    { duration: '15s', target: 100 },  // agresywny ramp-up - wyzwoli HTTP rule
    { duration: '60s', target: 20  },  // zmniejsz VU - sprawdź czy CPU rule utrzyma repliki
    { duration: '10s', target: 0   },
  ],
};

export default function () {
  const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
  check(res, { 'status 200': (r) => r.status === 200 });
  sleep(0.1);
}
```

Uruchom:

```bash
k6 run -e INVENTORY_URL=$INVENTORY_URL k6-mixed-test.js
```

**Obserwacja do zanotowania:**
- W fazie `target: 100` → HTTP rule skaluje do wielu replik
- W fazie `target: 20` → HTTP rule chce zredukować, ale CPU rule może utrzymać repliki jeśli CPU > 50%
- To demonstracja logiki OR: scale-down następuje dopiero gdy **obie** reguły zgadzają się

#### Krok 3.8 - Log Analytics: zdarzenia skalowania CPU

```bash
WORKSPACE_ID=$(az monitor log-analytics workspace list \
  --resource-group $RESOURCE_GROUP \
  --query "[0].customerId" -o tsv)

az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where TimeGenerated > ago(2h)
    | where Reason_s contains 'Scale' or Type_s == 'ScaleChanged'
    | project TimeGenerated, ContainerAppName_s, Reason_s, Log_s
    | order by TimeGenerated desc
    | take 30
  " \
  --output table
```

> **Jeśli zapytanie nie zwraca wyników:** Logowanie skalowania ma opóźnienie ~2-5 minut. Sprawdź też w Azure Portal: Container App → Metrics → Replica Count.

---

### ETAP 4: Memory Scaling i analiza końcowa

#### Krok 4.1 - Opcjonalny test Memory Scaling

Memory scaling jest trudniejszy do przetestowania bez dedykowanego narzędzia do alokacji pamięci. Możesz aktywować memory rule i zbadać konfigurację:

Zaktualizuj `params.json`:

```json
"inventoryApiMemoryScaleEnabled":   { "value": true },
"inventoryApiMemoryScaleThreshold": { "value": 70 }
```

Wdróż i sprawdź konfigurację:

```bash
az deployment sub create \
  --name "lab05-4-memory-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json

# Po deploy - sprawdź trzy reguły
az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "properties.template.scale.rules[*].name" \
  --output tsv
# Oczekiwane: http-scaling, cpu-scaling, memory-scaling
```

#### Krok 4.2 - Analiza: CPU/Memory vs HTTP scaling

| Kryterium | HTTP Scaling | CPU Scaling | Memory Scaling |
|-----------|-------------|-------------|----------------|
| **Trigger** | Concurrent requests | % CPU | % RAM |
| **Scale-to-zero** | ✅ Tak | ❌ Nie | ❌ Nie |
| **Czas reakcji** | 15-30s | 30-60s | 30-60s |
| **Cooldown** | ~300s (stały) | ~300s | ~300s |
| **Dobre dla** | I/O-bound API, web | CPU-intensive ops | Memory-intensive ops |
| **Złe dla** | CPU-intensive ops | Serwisy muszące skalować do 0 | Serwisy muszące skalować do 0 |
| **Typowe zastosowanie** | Frontend, GET API | Sync, export, transform | Streaming, cache |

**Rekomendacja dla SampleStore:**

| Serwis | Reguły | Uzasadnienie |
|--------|--------|-------------|
| ProductsApi | HTTP only | Prosty CRUD, I/O-bound, minReplicas: 1 i tak |
| InventoryApi | HTTP + CPU | Obsługuje sync endpoint, CPU może być bottleneck |
| StoreFrontend | HTTP only | Nginx statyczny, chcemy scale-to-zero możliwość |

#### Krok 4.3 - Przywróć konfigurację produkcyjną

Dla pozostałej części kursu ustaw rozsądne wartości produkcyjne w `params.json`:

```json
{
  "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
  "contentVersion": "1.0.0.0",
  "parameters": {
    "environmentName":                    { "value": "samplestore" },
    "location":                           { "value": "polandcentral" },
    "usePlaceholderImage":                { "value": false },
    "productsApiImageTag":                { "value": "lab04-02" },
    "inventoryApiImageTag":               { "value": "lab04-02" },
    "storeFrontendImageTag":              { "value": "lab03-5-green" },
    "inventoryApiConcurrentRequests":     { "value": 100 },
    "productsApiConcurrentRequests":      { "value": 50 },
    "storeFrontendConcurrentRequests":    { "value": 200 },
    "inventoryApiMinReplicas":            { "value": 1 },
    "inventoryApiMaxReplicas":            { "value": 10 },
    "productsApiMinReplicas":             { "value": 1 },
    "productsApiMaxReplicas":             { "value": 5 },
    "storeFrontendMinReplicas":           { "value": 1 },
    "storeFrontendMaxReplicas":           { "value": 5 },
    "inventoryApiCpuScaleEnabled":        { "value": true },
    "inventoryApiCpuScaleThreshold":      { "value": 70 },
    "inventoryApiMemoryScaleEnabled":     { "value": false },
    "inventoryApiMemoryScaleThreshold":   { "value": 70 }
  }
}
```

Wdróż finalną konfigurację:

```bash
az deployment sub create \
  --name "lab05-4-final-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```

---

## Podsumowanie - kluczowe wnioski

| Temat | Kluczowy wniosek |
|-------|------------------|
| CPU/Memory scaler typ | `custom: { type: 'cpu' }` — nie `http:` |
| Scale-to-zero | **Niemożliwe** przy CPU/memory rule — min 1 replika |
| Logika wielu reguł | **OR** dla scale-up, **AND** (wszystkie reguły OK) dla scale-down |
| Czas reakcji | Wolniejszy niż HTTP (30-60s vs 15-30s) |
| Kiedy CPU rule | Ciężkie obliczenia, batch processing, sync operacje |
| Kiedy tylko HTTP | I/O-bound, scale-to-zero wymagane, prosty web API |
| Bicep pattern | `concat([httprule], cpuEnabled ? [cpurule] : [])` — optionalne reguły |

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait
echo "Cleanup zlecony - zasoby będą usunięte w tle."
```
