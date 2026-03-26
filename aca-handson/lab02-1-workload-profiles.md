# Lab 02.1 - Workload Profiles: Consumption vs Dedicated

## Scenariusz

Jesteś senior cloud engineerem w firmie, która właśnie wdrożyła SampleStore na Azure Container Apps (Lab 01.1). Po pierwszym miesiącu produkcji architekt rozwiązania zgłasza problem: **ProductsApi skaluje się do zera w godzinach nocnych**, przez co pierwsze poranne zapytania od InventoryApi mają opóźnienie 3-8 sekund (cold start). Propozycja: przenieść ProductsApi na **Dedicated workload profile D4** z gwarantowanymi zasobami.

Twoim zadaniem jest:
1. Rozszerzyć środowisko ACA o profil Dedicated D4
2. Przypisać ProductsApi do tego profilu (zawsze min. 1 replika, bez cold start)
3. Pozostawić InventoryApi i StoreFrontend na Consumption (scale-to-zero, niższy koszt)
4. Zmierzyć i udokumentować różnicę w czasie odpowiedzi
5. Podjąć i uzasadnić decyzję architektoniczną (czy Dedicated się opłaca)

---

## Cel labu

Rozszerzyć istniejące środowisko ACA o Dedicated workload profile D4 i przypisać do niego ProductsApi, zachowując Consumption dla pozostałych serwisów. Parametryzować wybór profilu w Bicep.

---

## Co będę umiał po tym labie

- Wytłumaczyć różnicę między Consumption, Dedicated i Flexible workload profiles oraz kiedy używać każdego
- Rozszerzyć `container-apps-environment.bicep` o dodatkowe profile Dedicated
- Przypisać konkretną Container App do wskazanego workload profile w Bicep
- Opisać model kosztowy każdego profilu (per-replica-second vs per-node-hour)
- Zmierzyć cold start latencję i porównać Consumption vs Dedicated
- Parametryzować środowisko tak, by profil był konfigurowalny per-wdrożenie

---

## Krótki opis

Lab modyfikuje istniejącą infrastrukturę Bicep w dwóch miejscach:
1. `container-apps-environment.bicep` – dodanie profilu `D4` obok `Consumption`
2. `container-app.bicep` + `products-api.bicep` – parametr `workloadProfileName` przypisujący app do profilu

Następnie wdrożenie, pomiary cold start, analiza kosztów i decyzja architektoniczna.

---

## Wymagania wstępne

- Ukończony Lab 01.1 (działające środowisko ACA + obrazy w ACR) **LUB** świeże wdrożenie przez `./deploy.sh`
- `az containerapp env workload-profile` – polecenie dostępne w AZ CLI (containerapp extension >= 1.0.0)
- Narzędzie do pomiaru latencji: `curl` z opcją `--write-out` lub `hey` (opcjonalnie)

> Uwaga kosztowa: Profil D4 (Dedicated) kosztuje ~$0.14/godz. niezależnie od obciążenia. **Usuń go zaraz po labie** (cleanup na końcu).

---

## Szczegółowe kroki

### ETAP 1: Zrozumienie modelu workload profiles

#### Krok 1.1 - Sprawdź aktualny stan środowiska

```bash
RESOURCE_GROUP="rg-samplestore"

# Pokaż aktualną konfigurację środowiska
az containerapp env show \
  --name cae-samplestore \
  --resource-group $RESOURCE_GROUP \
  --query "properties.workloadProfiles" \
  -o json
```

Oczekiwany output – jeden profil:
```json
[
  {
    "maximumCount": null,
    "minimumCount": null,
    "name": "Consumption",
    "workloadProfileType": "Consumption"
  }
]
```

#### Krok 1.2 - Poznaj typy profili i ich cechy

Tabela decyzyjna:

| Cecha | Consumption | Dedicated D4/D8/D16/D32 | Flexible (preview) |
|-------|-------------|--------------------------|-------------------|
| Billing | per vCPU-sec + per GiB-sec | per node-hour (fixed) | per replica (jak Consumption) |
| Scale-to-zero | TAK | NIE (min. 1 replica) | NIE |
| Cold start | TAK (~2-8s) | NIE | NIE |
| Max CPU per replica | 4 vCPU | zależy od rozmiaru węzła | 4 vCPU |
| Izolacja | współdzielona | dedykowane VM | single-tenant pool |
| UDR/NSG | TAK (Workload Profiles env) | TAK | TAK |
| Kiedy używać | dev/test, burst traffic, low sustained | stały ruch, brak tolerancji na cold start | balance między ceną a izolacją |

**Profil D4 szczegóły:**
- 4 vCPU, 16 GiB RAM per węzeł
- Wiele Container Apps może współdzielić jeden węzeł D4
- Cena: ~$0.14/godz. za cały węzeł (niezależnie od zużycia przez app)
- Minimalna liczba węzłów: 0 (`minimumCount: 0`) lub 1 (`minimumCount: 1`)

#### Krok 1.3 - Sprawdź aktualny profil ProductsApi

```bash
PRODUCTS_APP=$(az containerapp list \
  --resource-group $RESOURCE_GROUP \
  --query "[?contains(name, 'products')].name" -o tsv)

az containerapp show \
  --name $PRODUCTS_APP \
  --resource-group $RESOURCE_GROUP \
  --query "properties.template.containers[0].resources" \
  -o json
```

Sprawdź też bieżące `minReplicas` – powinno być `1` (z Lab 01.1), ale na profilu Consumption cold start nadal jest możliwy przy niskim ruchu.

---

### ETAP 2: Modyfikacja Bicep – dodanie profilu Dedicated

#### Krok 2.1 - Rozszerz `container-apps-environment.bicep`

Otwórz `infra/core/host/container-apps-environment.bicep`. Obecna wersja ma jeden hardkodowany profil Consumption. Rozszerzysz ją o parametr `additionalWorkloadProfiles`.

```bicep
@description('Additional workload profiles to add to the environment (beyond default Consumption)')
param additionalWorkloadProfiles array = []
```

Zmień sekcję `workloadProfiles` z:
```bicep
workloadProfiles: [
  {
    name: 'Consumption'
    workloadProfileType: 'Consumption'
  }
]
```

Na:
```bicep
workloadProfiles: concat(
  [
    {
      name: 'Consumption'
      workloadProfileType: 'Consumption'
    }
  ],
  additionalWorkloadProfiles
)
```

> `concat()` w Bicep łączy dwie tablice. Domyślna wartość `[]` oznacza brak zmian – backward compatible.

#### Krok 2.2 - Rozszerz `container-app.bicep` o parametr workloadProfileName

Otwórz `infra/core/host/container-app.bicep`. Dodaj parametr pod istniejącymi:

```bicep
@description('Workload profile name to run this container app on. Use Consumption for serverless or a dedicated profile name.')
param workloadProfileName string = 'Consumption'
```

W bloku `resource containerApp` w `properties` dodaj właściwość zaraz po `managedEnvironmentId`:

```bicep
properties: {
  managedEnvironmentId: containerAppsEnvironment.id
  workloadProfileName: workloadProfileName    // ← dodaj tę linię
  configuration: {
    ...
```

#### Krok 2.3 - Przepuść parametr przez `products-api.bicep`

Otwórz `infra/app/products-api.bicep`. Dodaj parametr:

```bicep
@description('Workload profile for Products API. Use Dedicated profile name for no cold-start guarantee.')
param workloadProfileName string = 'Consumption'
```

Dodaj go do wywołania modułu:

```bicep
module productsApi '../core/host/container-app.bicep' = {
  name: 'products-api-app'
  params: {
    // ... istniejące parametry ...
    workloadProfileName: workloadProfileName    // ← dodaj
  }
}
```

#### Krok 2.4 - Przepuść parametry przez `main.bicep`

Otwórz `infra/main.bicep`. Dodaj zmienną z konfiguracją profilu D4:

```bicep
// Dedicated workload profile for services requiring guaranteed resources (no cold start)
var dedicatedWorkloadProfile = {
  name: 'D4'
  workloadProfileType: 'D4'
  minimumCount: 1    // zawsze min. 1 węzeł (koszt ~$0.14/h)
  maximumCount: 3
}
```

Rozszerz wywołanie modułu `containerAppsEnvironment`:

```bicep
module containerAppsEnvironment 'core/host/container-apps-environment.bicep' = {
  name: 'container-apps-environment'
  scope: rg
  params: {
    name: containerAppsEnvironmentName
    location: location
    tags: tags
    logAnalyticsCustomerId: logAnalytics.outputs.customerId
    logAnalyticsSharedKey: logAnalytics.outputs.sharedKey
    additionalWorkloadProfiles: useDedicatedProfile ? [dedicatedWorkloadProfile] : []    // ← dodaj
  }
}
```

Dodaj parametr `useDedicatedProfile` na początku pliku:

```bicep
@description('Add Dedicated D4 workload profile to the environment (increases cost by ~$0.14/h)')
param useDedicatedProfile bool = false
```

Rozszerz wywołanie modułu `productsApi`:

```bicep
module productsApi 'app/products-api.bicep' = {
  name: 'products-api'
  scope: rg
  params: {
    // ... istniejące ...
    workloadProfileName: useDedicatedProfile ? 'D4' : 'Consumption'    // ← dodaj
  }
  ...
}
```

---

### ETAP 3: Wdrożenie z profilem Dedicated

#### Krok 3.1 - Baseline: zmierz cold start na Consumption

Najpierw zmierz aktualny czas odpowiedzi (baza porównawcza). Upewnij się, że ProductsApi ma `minReplicas: 1` – wówczas cold start jest mniejszy, ale możliwy po dłuższym braku ruchu.

```bash
INVENTORY_APP=$(az containerapp list \
  -g $RESOURCE_GROUP \
  --query "[?contains(name, 'inventory')].name" -o tsv)

INVENTORY_URL=$(az containerapp show \
  -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

# Zmierz czas 10 wywołań
echo "Pomiar baseline (Consumption):"
for i in {1..10}; do
  TIME=$(curl -s -o /dev/null -w "%{time_total}" \
    "https://$INVENTORY_URL/inventory/sync")
  echo "Wywołanie $i: ${TIME}s"
done
```

Zapisz wyniki – to Twój punkt odniesienia.

#### Krok 3.2 - Wdróż z profilem Dedicated D4

```bash
# Nazwa wdrożenia z timestampem
DEPLOYMENT_NAME="samplestore-dedicated-$(date +%Y%m%d-%H%M%S)"

az deployment sub create \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters \
    environmentName=samplestore \
    location=polandcentral \
    productsApiImageTag=lab01 \
    inventoryApiImageTag=lab01 \
    storeFrontendImageTag=lab01 \
    usePlaceholderImage=false \
    useDedicatedProfile=true \
  --name $DEPLOYMENT_NAME
```

> Wdrożenie zajmie ~5-8 minut. Tworzenie węzła D4 trwa dłużej niż zwykłe Container App.

#### Krok 3.3 - Zweryfikuj nowy profil w środowisku

```bash
# Sprawdź profile środowiska
az containerapp env show \
  --name cae-samplestore \
  --resource-group $RESOURCE_GROUP \
  --query "properties.workloadProfiles" \
  -o table

# Sprawdź na którym profilu działa ProductsApi
az containerapp show \
  -g $RESOURCE_GROUP -n $PRODUCTS_APP \
  --query "properties.workloadProfileName" \
  -o tsv
```

Oczekiwany output: `D4`

```bash
# Sprawdź InventoryApi – powinien nadal być na Consumption
INVENTORY_APP_NAME=$(az containerapp list \
  -g $RESOURCE_GROUP \
  --query "[?contains(name, 'inventory')].name" -o tsv)

az containerapp show \
  -g $RESOURCE_GROUP -n $INVENTORY_APP_NAME \
  --query "properties.workloadProfileName" -o tsv
```

Oczekiwany output: `Consumption`

#### Krok 3.4 - Porównaj zachowanie skalowania

```bash
# Obserwuj repliki ProductsApi w czasie rzeczywistym
REVISION=$(az containerapp revision list \
  -g $RESOURCE_GROUP -n $PRODUCTS_APP \
  --query "[?properties.active==\`true\`].name" -o tsv)

watch -n 5 "az containerapp replica list \
  -g $RESOURCE_GROUP \
  -n $PRODUCTS_APP \
  --revision $REVISION \
  -o table"
```

Na profilu D4 z `minReplicas: 1` – zawsze powinna być dokładnie 1 replika, nigdy 0.

#### Krok 3.5 - Zmierz latencję po przejściu na Dedicated

```bash
echo "Pomiar po przejściu na D4 (Dedicated):"
for i in {1..10}; do
  TIME=$(curl -s -o /dev/null -w "%{time_total}" \
    "https://$INVENTORY_URL/inventory/sync")
  echo "Wywołanie $i: ${TIME}s"
done
```

Porównaj wyniki z Kroku 3.1. Na Dedicated nie ma cold start – wszystkie wywołania powinny mieć podobny, niski czas odpowiedzi.

---

### ETAP 4: Analiza kosztów i decyzja architektoniczna

#### Krok 4.1 - Model kosztowy Consumption

```
Consumption billing (przykład dla ProductsApi):
- 1 replika × 0.25 vCPU × $0.000024/vCPU-sec × 3600 sec = ~$0.022/godz.
- 1 replika × 0.5 GiB × $0.000003/GiB-sec × 3600 sec = ~$0.005/godz.
- Łącznie: ~$0.027/godz. PRZY PRACY (0 gdy scale-to-zero)
```

#### Krok 4.2 - Model kosztowy Dedicated D4

```
Dedicated D4 billing:
- 1 węzeł D4 = stały koszt ~$0.14/godz. = ~$100/miesiąc
- Niezależnie od tego, ile Container Apps i replik jest na węźle
- PLUS opłata za management environment (~$20/mies. flat fee za Dedicated plan)
- Łącznie: ~$120/mies. za minimalne 1 węzeł D4
```

#### Krok 4.3 - Analiza break-even

```bash
# Sprawdź ile czasu ProductsApi jest "aktywne" w logach
az monitor log-analytics query \
  --workspace $(az monitor log-analytics workspace list \
    -g $RESOURCE_GROUP --query "[0].customerId" -o tsv) \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where TimeGenerated > ago(24h)
    | where ContainerAppName_s contains 'products'
    | where Type_s == 'ScaleChanged'
    | project TimeGenerated, Log_s
    | order by TimeGenerated desc
  " \
  --output table
```

**Reguła kciuka:**
- Jeśli ProductsApi jest aktywne > 70% czasu → Dedicated może być tańsze
- Jeśli < 30% czasu → Consumption jest tańsze
- Cold start > 2s i SLA wymaga < 500ms p99 → Dedicated konieczne

#### Krok 4.4 - Sprawdź węzły D4 w środowisku przez CLI

```bash
# Lista węzłów (node pool) dla profilu D4
az containerapp env workload-profile list \
  --name cae-samplestore \
  --resource-group $RESOURCE_GROUP \
  -o table
```

---

### ETAP 5: Parametryzacja i porządkowanie

#### Krok 5.1 - Dodaj parametr do `main.parameters.json`

Otwórz `infra/main.parameters.json` i dodaj:

```json
{
  "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
  "contentVersion": "1.0.0.0",
  "parameters": {
    "environmentName": { "value": "${AZURE_ENV_NAME}" },
    "location": { "value": "${AZURE_LOCATION}" },
    "useDedicatedProfile": { "value": false }
  }
}
```

#### Krok 5.2 - Weryfikacja: wdróż z powrotem do Consumption

Przetestuj że parametr `useDedicatedProfile=false` poprawnie usuwa profil D4 i przenosi ProductsApi z powrotem na Consumption:

```bash
az deployment sub create \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters \
    environmentName=samplestore \
    location=polandcentral \
    productsApiImageTag=lab01 \
    inventoryApiImageTag=lab01 \
    storeFrontendImageTag=lab01 \
    usePlaceholderImage=false \
    useDedicatedProfile=false \
  --name "samplestore-back-to-consumption-$(date +%Y%m%d-%H%M%S)"
```

Zweryfikuj:
```bash
az containerapp show \
  -g $RESOURCE_GROUP -n $PRODUCTS_APP \
  --query "properties.workloadProfileName" -o tsv
# Oczekiwany output: Consumption
```

---

## Cleanup

```bash
# Usuń całą resource group
az group delete --name rg-samplestore --yes --no-wait

# Sprawdź status usuwania (po ~2 minutach)
az group show --name rg-samplestore --query "properties.provisioningState" -o tsv
```

> Węzeł D4 jest rozliczany godzinowo. Jeśli lab trwał < 1h, koszt wynosi ~$0.14. Cleanup jest konieczny.

---

## Podsumowanie – kluczowe wnioski do notatek

| Temat | Kluczowa wiedza |
|-------|-----------------|
| Workload Profiles | Środowisko ACA to **zawsze** Workload Profiles (domyślny typ) – Consumption Only to legacy |
| Consumption | Serverless, scale-to-zero, billing per-second, cold start możliwy |
| Dedicated D4 | Dedykowany węzeł, billing per-node-hour, brak cold start, min 1 replika |
| Bicep pattern | `concat([defaultProfile], additionalProfiles)` – backward compatible rozszerzanie |
| `workloadProfileName` | Właściwość na poziomie Container App, nie Environment – można mieszać profile w jednym środowisku |
| Break-even | ~70% aktywności = Dedicated tańsze; < 30% = Consumption tańsze |

---

## Materiały do dalszej nauki

- [Workload profiles overview](https://learn.microsoft.com/en-us/azure/container-apps/workload-profiles-overview)
- [Manage workload profiles with CLI](https://learn.microsoft.com/en-us/azure/container-apps/workload-profiles-manage-cli)
- [Azure Container Apps pricing](https://azure.microsoft.com/en-us/pricing/details/container-apps/)
- [Plans in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/plans)

---

## Następny lab

→ [Lab 02.2 - Log Analytics i konfiguracja logowania środowiska](./lab02-2-log-analytics.md)

---

*Czas wykonania: ~40-50 minut | Koszt: ~$0.50-1.00 USD (głównie węzeł D4 za czas labu) | Cleanup: obowiązkowy*
