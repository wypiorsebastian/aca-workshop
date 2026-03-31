# Lab 05.1 - HTTP Scaling i tuning concurrent requests

## Scenariusz

Po uruchomieniu kampanii marketingowej ruch na StoreFrontend i InventoryApi wzrósł 20-krotnie. Twoja platforma e-commerce `SampleStore` musi skalować się automatycznie pod HTTP load bez ręcznej interwencji.

Twoim zadaniem jest:
1. Zrozumieć jak ACA realizuje HTTP scaling za pomocą KEDA
2. Uczynić progi skalowania (`concurrentRequests`, `minReplicas`, `maxReplicas`) konfigurowalnymi w Bicep
3. Zbadać zachowanie scale-to-zero dla StoreFrontend (low-traffic frontend) i ocenić cold start latencję
4. Przeprowadzić testy obciążeniowe narzędziem `hey` i obserwować skalowanie replik w czasie rzeczywistym
5. Zrozumieć stałe zachowanie scale-down (cooldown 300s) i jak minimalizować cold start

---

## Cel labu

Uczynić parametry HTTP skalowania konfigurowalnymi przez Bicep, wdrożyć zoptymalizowane reguły skalowania dla każdego serwisu SampleStore i empirycznie zbadać zachowanie autoskalowania pod obciążeniem.

---

## Co bede umial po tym labie

- Wyjaśnić jak ACA realizuje HTTP scaling (KEDA HTTP Add-on, Ingress proxy, repliki)
- Skonfigurować `concurrentRequests`, `minReplicas`, `maxReplicas` w Bicep (jedyne konfigurowalne parametry HTTP scaling)
- Zrozumieć trade-off: `minReplicas: 0` (scale-to-zero, cold start) vs `minReplicas: 1` (zawsze ciepłe)
- Przeprowadzić test obciążeniowy narzędziem `hey` i zinterpretować wyniki
- Użyć `az containerapp replica list` do obserwacji replik w czasie rzeczywistym
- Napisać KQL query w Log Analytics do śledzenia zdarzeń skalowania
- Dobrać optymalne wartości `concurrentRequests` dla różnych typów serwisów (.NET API vs nginx frontend)

---

## Krotki opis

Lab składa się z pięciu etapów:

1. **Teoria** - jak działa HTTP scaling w ACA (KEDA, licznik concurrent requests)
2. **Bicep** - parametryzacja `container-app.bicep` i propagacja przez moduły aplikacji do `main.bicep`
3. **Deploy** - wdrożenie z nowymi parametrami skalowania
4. **Testy** - `hey` load test, obserwacja replik, KQL
5. **Scale-to-zero** - eksperyment z `minReplicas: 0` na StoreFrontend

Całkowity czas: ~60-75 minut.

---

## Wymagania wstepne

- Ukończony Lab 04.2 (lub Lab 04.1) — infrastruktura z Key Vault i sekretami gotowa
- `az` CLI z rozszerzeniem containerapp: `az extension add --name containerapp --upgrade`
- Docker uruchomiony
- `hey` — narzędzie do testów HTTP (instalacja w Kroku 3.1)

---

## Szczegolowe kroki

### ETAP 1: Teoria - HTTP Scaling w ACA

#### Krok 1.1 - Jak działa HTTP scaling (KEDA HTTP Add-on)

ACA realizuje HTTP scaling przez wbudowany KEDA HTTP Add-on. Mechanizm działa następująco:

```
Ruch HTTP → ACA Ingress Proxy → [KEDA HTTP Scaler]
                                        │
                           Liczy concurrent requests
                           w danym momencie (aktywne połączenia)
                                        │
                              target: concurrentRequests
                                  (np. 100)
                                        │
                    ┌───────────────────┴───────────────────┐
                    │                                       │
              10 active req                         250 active req
              (100 target)                          (100 target)
              1 replika OK                          ceil(250/100) = 3 repliki
```

**Kluczowe pojęcia:**
- `concurrentRequests` — ile aktywnych (równoległych) zapytań obsługuje jedna replika zanim scaler dodaje kolejną (domyślnie: **10**)
- Pomiar HTTP: co **15 sekund** ACA oblicza `concurrentRequests = suma_requestów_z_15s / 15` — interwał jest stały i nierekonfigurowalny dla HTTP/TCP
- `pollingInterval` (30s) i `cooldownPeriod` (300s) to wartości KEDA dotyczące **custom scalerów** (np. Service Bus, Storage Queue) — **nie dotyczą HTTP/TCP** i nie są eksponowane w ARM/Bicep dla HTTP scaler

**Wzór na liczbę replik:**
```
desiredReplicas = ceil(currentConcurrentRequests / concurrentRequests)
```
Przykład: 250 req, target 100 → ceil(2.5) = **3 repliki**

#### Krok 1.2 - Scale-to-zero (minReplicas: 0)

Gdy `minReplicas: 0`, serwis nie ma żadnej repliki gdy brak ruchu:
- **Zaleta:** zero kosztów w idle (Consumption plan)
- **Wada:** pierwsza odpowiedź po „zimnym starcie" trwa 10-30s

**Decyzja architektoniczna dla SampleStore:**
| Serwis | minReplicas | Uzasadnienie |
|--------|-------------|--------------|
| ProductsApi | **1** | Wewnętrzny serwis — cold start opóźnia wszystkich upstream callerów |
| InventoryApi | **1** | Zewnętrzny API — cold start widoczny dla frontendu |
| StoreFrontend | **0** | Nginx serwujący statyczne pliki — cold start jednorazowy, po tym request do API idzie do ciepłego kontenera |

#### Krok 1.3 - Obecna konfiguracja w `container-app.bicep`

Otwórz `infra/core/host/container-app.bicep` i znajdź sekcję `scale`:

```bicep
scale: {
  minReplicas: minReplicas                         // parametr ✓
  maxReplicas: maxReplicas                         // parametr ✓
  rules: [
    {
      name: 'http-scaling'                         // arbitralna etykieta — widoczna w portalu
      http: {
        metadata: {
          concurrentRequests: '100'                // HARDKODOWANE ✗ (domyślne ACA = 10)
        }
      }
    }
  ]
}
```

`minReplicas` i `maxReplicas` są już parametrami, ale `concurrentRequests` jest hardkodowany. Naprawimy to w Etapie 2.

> **Uwaga:** `pollingInterval` i `cooldownPeriod` **nie są konfigurowalne** dla HTTP scaler w ARM/Bicep. ACA zarządza nimi wewnętrznie: pomiar co 15s, cooldown 300s. Te parametry dotyczą dopiero custom KEDA scalerów z Lab 05.2.

---

### ETAP 2: Bicep - parametryzacja reguł skalowania

#### Krok 2.1 - Dodanie parametrów do `container-app.bicep`

Otwórz `infra/core/host/container-app.bicep`. Po linii z `param terminationGracePeriodSeconds` dodaj jeden nowy parametr:

```bicep
@description('Liczba rownoleglych zapytan na replice przed dodaniem nowej (HTTP scaling)')
param httpScaleConcurrentRequests int = 100
```

Następnie zaktualizuj sekcję `scale` w zasobie `containerApp` — zastąp hardkodowane `'100'` parametrem:

```bicep
scale: {
  minReplicas: minReplicas
  maxReplicas: maxReplicas
  rules: [
    {
      name: 'http-scaling'
      http: {
        metadata: {
          concurrentRequests: string(httpScaleConcurrentRequests)
        }
      }
    }
  ]
}
```

> **Uwaga:** Obiekt `scale` w ARM API dla HTTP scaler przyjmuje tylko `minReplicas`, `maxReplicas` i `rules`. Właściwości `pollingInterval` i `cooldownPeriod` dotyczą wyłącznie custom/KEDA scalerów i nie są obsługiwane dla HTTP (ARM zwróci `400 BadRequest`). Zachowanie HTTP skalera jest stałe: pomiar co 15s, cooldown 300s.

#### Krok 2.2 - Propagacja przez `inventory-api.bicep`

Otwórz `infra/app/inventory-api.bicep`. Po parametrze `mountSecretsAsVolume` dodaj:

```bicep
@description('Liczba rownoleglych zapytan na replice - HTTP scaling target')
param httpScaleConcurrentRequests int = 100

@description('Minimalna liczba replik')
param minReplicas int = 1

@description('Maksymalna liczba replik')
param maxReplicas int = 5
```

Następnie w bloku `module inventoryApi '../core/host/container-app.bicep' = {` zastąp hardkodowane wartości:

```bicep
// Zmien:
    minReplicas: 1
    maxReplicas: 5
// Na:
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    httpScaleConcurrentRequests: httpScaleConcurrentRequests
```

#### Krok 2.3 - Propagacja przez `products-api.bicep`

Dodaj te same trzy parametry do `infra/app/products-api.bicep` i zastąp hardkodowane wartości w module:

```bicep
@description('Liczba rownoleglych zapytan na replice - HTTP scaling target')
param httpScaleConcurrentRequests int = 100

@description('Minimalna liczba replik')
param minReplicas int = 1

@description('Maksymalna liczba replik')
param maxReplicas int = 5
```

```bicep
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    httpScaleConcurrentRequests: httpScaleConcurrentRequests
```

#### Krok 2.4 - Propagacja przez `store-frontend.bicep`

Analogicznie — dodaj te same trzy parametry do `infra/app/store-frontend.bicep` i zastąp hardkodowane `minReplicas: 1` i `maxReplicas: 5`.

#### Krok 2.5 - Ekspozycja parametrów w `main.bicep`

Otwórz `infra/main.bicep`. Poniżej parametrów `storeFrontendTraffic` dodaj:

```bicep
// --- Parametry skalowania ---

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
```

Następnie znajdź moduły `productsApi`, `inventoryApi` i `storeFrontend` w `main.bicep` i dodaj do każdego odpowiednie parametry. Dla InventoryApi:

```bicep
module inventoryApi 'app/inventory-api.bicep' = {
  // ...istniejace params...
  params: {
    // ...
    minReplicas: inventoryApiMinReplicas
    maxReplicas: inventoryApiMaxReplicas
    httpScaleConcurrentRequests: inventoryApiConcurrentRequests
  }
}
```

Analogicznie dla ProductsApi i StoreFrontend.

#### Krok 2.6 - Weryfikacja Bicep

Sprawdź czy Bicep kompiluje się bez błędów:

```bash
az bicep build --file infra/main.bicep
```

Oczekiwany wynik: brak błędów, plik `infra/main.json` odświeżony.

---

### ETAP 3: Deploy - wdrożenie ze skonfigurowanym skalowaniem

#### Krok 3.1 - Instalacja `k6` (narzędzie do testów obciążeniowych)

```bash
# Oficjalne repo k6 dla Fedora/RHEL
sudo dnf install https://dl.k6.io/rpm/repo.rpm -y
sudo dnf install k6 -y

# Weryfikacja
k6 version
```

`k6` jest lepszy od prostszego `hey` — obsługuje JavaScript scenarios, ramp-up/ramp-down (`stages`), thresholds i szczegółowe metryki percentylowe.

#### Krok 3.2 - Zaktualizuj `params.json`

Dodaj parametry skalowania do `params.json`. Na potrzeby pierwszego testu ustaw niski `concurrentRequests` dla InventoryApi żeby łatwo wyzwolić skalowanie:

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
    "inventoryApiConcurrentRequests":     { "value": 10 },
    "productsApiConcurrentRequests":      { "value": 50 },
    "storeFrontendConcurrentRequests":    { "value": 200 },
    "inventoryApiMinReplicas":            { "value": 1 },
    "inventoryApiMaxReplicas":            { "value": 10 },
    "productsApiMinReplicas":             { "value": 1 },
    "productsApiMaxReplicas":             { "value": 5 },
    "storeFrontendMinReplicas":           { "value": 1 },
    "storeFrontendMaxReplicas":           { "value": 5 }
  }
}
```

> **Uwaga:** `inventoryApiConcurrentRequests: 10` to bardzo niski próg — celowo, żeby test z ~50 równoległymi requestami wyzwolił skalowanie do ~5 replik. W produkcji używaj wartości 50–200 w zależności od czasu odpowiedzi API.

#### Krok 3.3 - Deploy

```bash
cd /home/seba/Repos/aca-workshop

az deployment sub create \
  --name "lab05-1-scaling-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```

Deploy trwa ~3-5 minut. Obserwuj status:

```bash
# W osobnym terminalu - watch na Container Apps
RESOURCE_GROUP="rg-samplestore"
az containerapp list --resource-group $RESOURCE_GROUP \
  --query "[].{name:name, replicas:properties.template.scale.minReplicas, maxReplicas:properties.template.scale.maxReplicas}" \
  --output table
```

#### Krok 3.4 - Pobierz URL InventoryApi

```bash
RESOURCE_GROUP="rg-samplestore"
INVENTORY_URL=$(az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $(az containerapp list --resource-group $RESOURCE_GROUP --query "[?contains(name,'inventory')].name" -o tsv) \
  --query "properties.configuration.ingress.fqdn" \
  -o tsv)

echo "InventoryApi URL: https://$INVENTORY_URL"

# Test że działa (/health zwraca plain text "Healthy", nie JSON)
curl -s "https://$INVENTORY_URL/health"
# → Healthy

# Pełna odpowiedź JSON z danymi biznesowymi:
curl -s "https://$INVENTORY_URL/inventory" | python3 -m json.tool | head -20
```

---

### ETAP 4: Testy obciążeniowe i obserwacja skalowania

#### Krok 4.1 - Baseline: liczba replik przed testem

```bash
RESOURCE_GROUP="rg-samplestore"
INVENTORY_APP=$(az containerapp list \
  --resource-group $RESOURCE_GROUP \
  --query "[?contains(name,'inventory')].name" -o tsv)

# Aktualna liczba replik (przed testem)
az containerapp replica list \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "length(@)" \
  --output tsv
```

Oczekiwany wynik: `1` (minReplicas: 1).

#### Krok 4.2 - Test 1: Łagodne obciążenie (50 VU, ramp-up)

Utwórz plik skryptu `k6-test-light.js`:

```javascript
import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  stages: [
    { duration: '15s', target: 50 },  // ramp-up do 50 VU
    { duration: '60s', target: 50 },  // utrzymaj 50 VU przez 60s
    { duration: '10s', target: 0  },  // ramp-down
  ],
  thresholds: {
    http_req_failed:   ['rate<0.01'],   // < 1% błędów
    http_req_duration: ['p(95)<2000'],  // 95% requestów < 2s
  },
};

export default function () {
  const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
  check(res, { 'status 200': (r) => r.status === 200 });
  sleep(0.1);
}
```

Uruchom test:

```bash
k6 run -e INVENTORY_URL=$INVENTORY_URL k6-test-light.js
```

Metryki k6 do analizy:
- **http_req_duration** — `avg`, `p(90)`, `p(95)`, `p(99)`
- **http_reqs** — requests/sec (throughput)
- **http_req_failed** — % błędów (powinno być 0)
- **vus** — aktualna liczba virtual users

Podczas testu w osobnym terminalu obserwuj repliki:

```bash
watch -n 10 "az containerapp replica list \
  --resource-group rg-samplestore \
  --name $INVENTORY_APP \
  --query 'length(@)' \
  --output tsv"
```

Oczekiwane: przy `concurrentRequests: 10` i 50 VU → ceil(50/10) = **5 replik** po ~15-30s.

> **Uwaga:** HTTP scaler ACA sprawdza metryki co stałe **15 sekund** — skalowanie w górę nastąpi w ciągu ~15-30s od początku testu.

#### Krok 4.3 - Test 2: Duże obciążenie (200 VU) — test limitu maxReplicas

Utwórz `k6-test-heavy.js`:

```javascript
import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  stages: [
    { duration: '20s', target: 200 },  // agresywny ramp-up
    { duration: '60s', target: 200 },  // utrzymaj 200 VU
    { duration: '10s', target: 0   },  // ramp-down
  ],
};

export default function () {
  const res = http.get(`https://${__ENV.INVENTORY_URL}/inventory`);
  check(res, { 'status 200': (r) => r.status === 200 });
  sleep(0.1);
}
```

```bash
k6 run -e INVENTORY_URL=$INVENTORY_URL k6-test-heavy.js
```

Oczekiwane: skalowanie do **maxReplicas: 10** (ceil(200/10) = 20, ale ograniczone do max).

Sprawdź maxReplicas jako „sufit" skalowania:
```bash
az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --query "properties.template.scale" \
  --output json
```

#### Krok 4.4 - Obserwacja scale-down (cooldown)

Po zakończeniu testu (k6 zakończy się automatycznie) obserwuj ile czasu minie do powrotu do 1 repliki:

```bash
# Uruchom w terminalu i notuj czas
while true; do
  COUNT=$(az containerapp replica list \
    --resource-group $RESOURCE_GROUP \
    --name $INVENTORY_APP \
    --query "length(@)" -o tsv 2>/dev/null)
  echo "$(date +%T): repliki = $COUNT"
  [ "$COUNT" -le 1 ] && echo "Scale-down zakończony!" && break
  sleep 15
done
```

Oczekiwane: po ~300s (stały cooldown ACA dla HTTP scaling) repliki wrócą do 1. To ok. 5 minut — nie jest konfigurowalne dla HTTP scaler.

#### Krok 4.5 - Log Analytics KQL: zdarzenia skalowania

W Azure Portal → Log Analytics workspace → Logs:

```kql
// Zdarzenia zmiany liczby replik
ContainerAppSystemLogs_CL
| where TimeGenerated > ago(2h)
| where Type_s == "ScaleChanged" or Reason_s contains "Scale"
| project TimeGenerated, ContainerAppName_s, Reason_s, Log_s
| order by TimeGenerated desc
```

Alternatywne zapytanie przez CLI:

```bash
WORKSPACE_ID=$(az monitor log-analytics workspace list \
  --resource-group $RESOURCE_GROUP \
  --query "[0].customerId" -o tsv)

az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "ContainerAppSystemLogs_CL | where TimeGenerated > ago(2h) | where Type_s == 'ScaleChanged' | project TimeGenerated, ContainerAppName_s, Log_s | order by TimeGenerated desc | take 20" \
  --output table
```

> **Jeśli zapytanie zwraca 0 wyników:** Logowanie zdarzeń skalowania może mieć opóźnienie do 5 minut. Sprawdź też `ContainerAppConsoleLogs_CL` dla logów aplikacji.

---

### ETAP 5: Scale-to-zero - eksperyment z StoreFrontend

#### Krok 5.1 - Zmień StoreFrontend na minReplicas: 0

Zaktualizuj `params.json`:

```json
"storeFrontendMinReplicas": { "value": 0 }
```

Wdróż zmianę:

```bash
az deployment sub create \
  --name "lab05-1-scale-to-zero-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```

#### Krok 5.2 - Poczekaj na scale-to-zero

```bash
FRONTEND_APP=$(az containerapp list \
  --resource-group $RESOURCE_GROUP \
  --query "[?contains(name,'frontend')].name" -o tsv)

# Czekaj na 0 replik (nastąpi po ~cooldownPeriod od ostatniego ruchu)
watch -n 15 "az containerapp replica list \
  --resource-group rg-samplestore \
  --name $FRONTEND_APP \
  --query 'length(@)' \
  --output tsv"
```

> **Uwaga:** ACA nie skaluje do 0 od razu po zmianie konfiguracji — odczeka cooldown od ostatniego ruchu. HTTP scaler ma stały cooldown **~300 sekund** (ok. 5 minut bez ruchu).

#### Krok 5.3 - Zmierz cold start latencję

Gdy repliki = 0, wyślij pierwsze zapytanie i zmierz czas odpowiedzi:

```bash
FRONTEND_APP=$(az containerapp list \
  --resource-group $RESOURCE_GROUP \
  --query "[?contains(name,'frontend')].name" -o tsv)

FRONTEND_URL=$(az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

# Zmierz cold start
time curl -s -o /dev/null -w "HTTP %{http_code}, Time: %{time_total}s" "https://$FRONTEND_URL/"
```

Typowe wyniki:
- **Cold start (0 → 1 replika):** 5–30 sekund
- **Warm request:** < 0.5 sekundy

#### Krok 5.4 - Wnioski: kiedy scale-to-zero jest OK?

| Pytanie | Tak → minReplicas: 0 | Nie → minReplicas: 1+ |
|---------|----------------------|----------------------|
| Czy cold start < 30s jest akceptowalny? | ✓ | ✗ |
| Czy to serwis statyczny (nginx, SPA)? | ✓ | ✗ |
| Czy ten serwis jest wywoływany przez inny serwis synchronicznie? | ✗ | ✓ |
| Czy oczekujesz bardzo niskiego ruchu (dev/staging)? | ✓ | ✗ |

#### Krok 5.5 - Przywróć minReplicas: 1 dla stabilności

Dla pozostałej części kursu wróć do bezpieczniejszej konfiguracji:

```json
"storeFrontendMinReplicas": { "value": 1 },
"inventoryApiConcurrentRequests": { "value": 100 },
"scaleCooldownPeriod": { "value": 300 },
"scalePollingInterval": { "value": 30 }
```

Wdróż:

```bash
az deployment sub create \
  --name "lab05-1-final-$(date +%Y%m%d-%H%M)" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json
```

---

## Podsumowanie - kluczowe wnioski

| Parametr | Wartość domyślna | Typ serwisu | Rekomendacja |
|----------|-----------------|-------------|--------------|
| `concurrentRequests` | 100 | API (.NET) | 50–150 (zależnie od avg latency) |
| `concurrentRequests` | 100 | nginx static | 200–500 |
| `minReplicas` | 0 | prod API | **1** (unikaj cold start) |
| `minReplicas` | 0 | dev/staging, static frontend | **0** (oszczędność kosztów) |
| `maxReplicas` | 10 | wszystkie | Ustaw świadomie = limit kosztów |
| cooldown (HTTP) | **stałe 300s** | HTTP scaler | Niekonfigurowalne — stałe zachowanie ACA |
| cooldown (custom KEDA) | 300s | Service Bus, Queue | Konfigurowalne w `rules[].custom.metadata` — Lab 05.2 |
| pollingInterval (custom KEDA) | 30s | Service Bus, Queue | Konfigurowalne w `rules[].custom.metadata` — Lab 05.2 |

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait
echo "Cleanup zlecony - zasoby będą usunięte w tle."
```
