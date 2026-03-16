# Lab 01.1 - Enterprise Initial Deployment SampleStore na Azure Container Apps

## Scenariusz

Dołaczasz do projektu jako senior cloud engineer. Twoj poprzednik przygotowal juz kod trzech mikroserwisow tworzacych SampleStore:

- **ProductsApi** (.NET 10) - wewnetrzny serwis katalogu produktow (5000+ produktow, generowanych przez Bogus)
- **InventoryApi** (.NET 10) - zewnetrzny serwis zarzadzania stanem magazynu, wywoluje ProductsApi
- **StoreFrontend** (React 19 + Vite) - SPA serwowane przez nginx, komunikuje sie z InventoryApi

Masz takze gotowa infrastrukture Bicep i skrypty wdrozeniowe. Twoim zadaniem jest:

1. Przeprowadzenie pierwszego wdrozenia produkcyjnego w Azure Container Apps
2. Weryfikacja dzialania systemu end-to-end
3. Zapoznanie sie ze wszystkimi elementami infrastruktury - tak, abys mogl samodzielnie wprowadzac zmiany i troubleshootowac problemy

Po zakonczeniu tego labu bedziesz rozumiec kazdy zasob Azure tworzony przez Bicep, kazda decyzje architektoniczna i bedzie to Twoja baza do wszystkich kolejnych labow.

---

## Cel labu

Wdrozyc trzy serwisy SampleStore do Azure Container Apps przy uzyciu Infrastructure as Code (Bicep) i zweryfikowac dzialanie systemu end-to-end.

---

## Co bede umial po tym labie

- Wdrozyc kompletna infrastrukture ACA z Bicep za pomoca skryptu `deploy.sh`
- Opisac role i zaleznosci kazdego zasobu Azure (ACR, CAE, Container Apps, Log Analytics, Managed Identity)
- Zrozumiec dwufazowy deployment (placeholder → real images) i wiedziec dlaczego jest konieczny
- Zweryfikowac dzialanie systemu przez endpointy health i business
- Przejrzec logi w Log Analytics i zinterpretowac podstawowe KQL queries
- Rozroznic typy ingress (external vs internal) i wyjasnic dlaczego ProductsApi nie ma publicznego URL
- Wykonac podstawowy troubleshooting problemow z deploymentem

---

## Krotki opis

Lab sklada sie z czterech etapow:

1. **Analiza** - przeglad kodu i infrastruktury Bicep przed wdrozeniem
2. **Deploy** - wykonanie `deploy.sh` i obserwacja kazdego kroku
3. **Weryfikacja** - sprawdzenie ze system dziala end-to-end, przeglad zasobow w portalu
4. **Analiza post-deploy** - pierwsze zapytania KQL w Log Analytics, zrozumienie logow

Calkowity czas: ~45-60 minut (wlacznie z czasem oczekiwania na budowanie obrazow Docker i wdrozenie Bicep).

---

## Wymagania wstepne

- Azure CLI >= 2.60: `az --version`
- Rozszerzenie containerapp: `az extension add --name containerapp --upgrade`
- Docker Engine uruchomiony: `docker info`
- Zalogowany do Azure: `az login && az account show`
- Uprawnienia: Contributor lub Owner na poziomie subskrypcji (Bicep tworzy Resource Group)
- Rejestracja providerow (jednorazowo):
  ```bash
  az provider register --namespace Microsoft.App
  az provider register --namespace Microsoft.OperationalInsights
  ```

---

## Szczegolowe kroki

### ETAP 1: Analiza architektury i infrastruktury Bicep

#### Krok 1.1 - Zapoznanie z architektura systemu

Przed wdrozeniem musisz rozumiec co budujesz. Przejrzyj diagram:

```
Internet
    │
    ├─── HTTPS ──► StoreFrontend (React/nginx)  [external ingress]
    │                      │
    │                      │ HTTPS (CORS)
    │                      ▼
    ├─── HTTPS ──► InventoryApi (.NET 10)       [external ingress]
                           │
                           │ HTTP (internal DNS)
                           ▼
                     ProductsApi (.NET 10)      [internal only - brak publicznego URL]
```

Kluczowe decyzje architektoniczne:
- **ProductsApi** ma `externalIngress: false` - dostepny tylko wewnatrz Container Apps Environment przez wewnetrzny DNS (`http://ca-products-xxx`)
- **InventoryApi** ma `externalIngress: true` - dostepny z internetu (CORS dla frontendu)
- **StoreFrontend** ma `externalIngress: true` - dostepny dla uzytkownikow koncowych

#### Krok 1.2 - Analiza hierarchii modulow Bicep

Przejrzyj strukture plikow infrastruktury:

```bash
ls -la infra/
ls -la infra/core/host/
ls -la infra/core/monitor/
ls -la infra/core/security/
ls -la infra/app/
```

Powinienes zobaczyc:
```
infra/
├── main.bicep                          ← Orkiestrator na poziomie subscription scope
├── main.parameters.json                ← Parametry (azd format)
├── abbreviations.json                  ← Konwencje nazewnictwa Azure
├── app/
│   ├── inventory-api.bicep             ← Konfiguracja specyficzna dla InventoryApi
│   ├── products-api.bicep              ← Konfiguracja specyficzna dla ProductsApi
│   └── store-frontend.bicep            ← Konfiguracja specyficzna dla StoreFrontend
└── core/
    ├── host/
    │   ├── container-app.bicep         ← Generyczny, reużywalny modul Container App
    │   ├── container-apps-environment.bicep
    │   └── container-registry.bicep
    ├── monitor/
    │   └── log-analytics.bicep
    └── security/
        ├── registry-access.bicep
        └── user-assigned-identity.bicep
```

#### Krok 1.3 - Analiza main.bicep: target scope i parametry

Otworz `infra/main.bicep` i zwroc uwage na:

```bicep
targetScope = 'subscription'   // ← Wdrozenie na poziomie subskrypcji (nie RG!)
```

Dlaczego `subscription` zamiast `resourceGroup`? Bicep na poziomie subskrypcji moze **sam stworzyc Resource Group**. Wdrozenie na poziomie RG wymagaloby uprzednio istniejacego RG.

Parametry:
- `environmentName` - bedzie uzyte jako prefiks wszystkich nazw zasobow (`rg-samplestore`, `cae-samplestore`, etc.)
- `location` - region Azure
- `imageTag` - tag obrazow Docker (`latest`, `v1.0.0`, etc.)
- `usePlaceholderImage` - kluczowy parametr dla dwufazowego deploymentu (wiecej w Kroku 2.2)

#### Krok 1.4 - Analiza generowania unikalnych nazw

W `main.bicep` znajdz:

```bicep
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))
```

Funkcja `uniqueString()` generuje **deterministyczny** hash z podanych wejsc. Zawsze zwraca ten sam 13-znakowy string dla tych samych argumentow. Jest uzywana do globalnie unikalnych nazw:

- `containerRegistryName = 'cr${resourceToken}'` - ACR musi byc globalnie unikalne (DNS namespace)
- `productsApiName = 'ca-products-${resourceToken}'` - Container App URL musi byc unikalne

Sprawdz jak ta wartosc wplywa na URL aplikacji po wdrozeniu.

#### Krok 1.5 - Analiza container-app.bicep: placeholder image pattern

Otworz `infra/core/host/container-app.bicep`. Znajdz:

```bicep
var placeholderImage = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'
var actualImage = '${containerRegistry.properties.loginServer}/${imageName}'
var containerImage = usePlaceholderImage ? placeholderImage : actualImage
```

Jest to rozwiazanie problemu "jajko i kura":
1. Container App wymaga obrazu do uruchomienia
2. Obraz musi byc w ACR
3. ACR jest tworzony przez Bicep
4. Wiec nie mozna wdrozyc obrazu przed uruchomieniem Bicep

**Rozwiazanie:** pierwsze wdrozenie uzywa publicznego obrazu Microsoft `containerapps-helloworld`, drugi deployment podmienia go na prawdziwy obraz.

#### Krok 1.6 - Analiza Dockerfile produktow API

Przejrzyj `ProductsApi/Dockerfile`:

```bash
cat ProductsApi/Dockerfile
```

Zwroc uwage na:
- Multi-stage build (4 etapy): `base`, `build`, `publish`, `final`
- Obraz `aspnet:10.0` (runtime ~220MB) vs `sdk:10.0` (build ~800MB) - finalny obraz nie zawiera SDK
- Port 8080 i `ASPNETCORE_URLS=http://+:8080` - .NET nasluchuje na wszystkich interfejsach
- `HEALTHCHECK` - Docker healthcheck na `/health` (uzywany przez ACA liveness probe)

Sprawdz tez `StoreFrontend/Dockerfile`:

```bash
cat StoreFrontend/Dockerfile
```

Kluczowy element - `ARG VITE_API_URL` i `ENV VITE_API_URL=$VITE_API_URL`: Vite **wbudowuje** URL API do JavaScript podczas budowania. Dlatego URL musi byc znany w momencie `docker build`, nie w runtime.

#### Krok 1.7 - Analiza deploy.sh

```bash
cat deploy.sh
```

Skrypt ma 6 krokow:
1. Weryfikacja logowania do Azure CLI
2. Wdrozenie infrastruktury Bicep z `usePlaceholderImage=true`
3. Pobranie outputow (nazwy ACR, URL-e aplikacji)
4. Logowanie do ACR
5. Build i push obrazow Docker
6. Ponowne wdrozenie Bicep z `usePlaceholderImage=false` (podmiana obrazow)

---

### ETAP 2: Deploy

#### Krok 2.1 - Upewnienie sie, ze jestes w katalogu projektu

```bash
cd /home/seba/Repos/aca-workshop
pwd
```

Oczekiwany output: `/home/seba/Repos/aca-workshop`

#### Krok 2.2 - Weryfikacja warunkow wstepnych

```bash
# Sprawdz wersje narzedzi
az --version
az extension list --query "[?name=='containerapp'].{name:name, version:version}"
docker info --format '{{.ServerVersion}}'

# Sprawdz logowanie do Azure
az account show --query "{name:name, id:id, user:user.name}" -o table
```

Jesli nie jestes zalogowany:
```bash
az login
# Po zalogowaniu wybierz subskrypcje jesli masz wiecej niz jedna
az account list --output table
az account set --subscription "<NAZWA-LUB-ID>"
```

#### Krok 2.3 - Uruchomienie pelnego deployu

Uruchom deploy z wybranymi parametrami:

```bash
chmod +x deploy.sh
./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab01"
```

> **Uwaga:** Parametr `--image-tag "lab01"` (zamiast `latest`) pozwoli Ci pozniej zidentyfikowac obrazy w ACR i latwiej zarzadzac wersjami.

> **Czas wykonania:** Caly deploy zajmuje okolo 10-15 minut:
> - Bicep (1. faza z placeholder): ~4-5 minut
> - Docker build + push: ~3-5 minut (zalezne od szybkosci sieci)
> - Bicep (2. faza z obrazami): ~2-3 minuty

Obserwuj output krok po kroku. Zwroc uwage na:
- Nazwy tworzonych zasobow (zawieraja `resourceToken`)
- Czas poszczegolnych krokow
- URL-e aplikacji na koncu

#### Krok 2.4 - Zapisanie URL-i aplikacji

Po zakonczeniu deployu skrypt wyswietli URL-e. Zapisz je:

```bash
# Zapisz URL-e do zmiennych dla dalszych krokow
RESOURCE_GROUP="rg-samplestore"
INVENTORY_API_URL=$(az deployment sub show \
  --name "samplestore-*" \
  --query "properties.outputs.INVENTORY_API_URL.value" \
  -o tsv 2>/dev/null | tail -1)

FRONTEND_URL=$(az deployment sub show \
  --name "samplestore-*" \
  --query "properties.outputs.STORE_FRONTEND_URL.value" \
  -o tsv 2>/dev/null | tail -1)

# Alternatywnie - pobierz bezposrednio z Container App
INVENTORY_API_URL=$(az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'inventory')].name" -o tsv) \
  --query "properties.configuration.ingress.fqdn" -o tsv)

FRONTEND_URL=$(az containerapp show \
  --resource-group $RESOURCE_GROUP \
  --name $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'frontend')].name" -o tsv) \
  --query "properties.configuration.ingress.fqdn" -o tsv)

echo "Inventory API: https://$INVENTORY_API_URL"
echo "Frontend: https://$FRONTEND_URL"
```

---

### ETAP 3: Weryfikacja systemu

#### Krok 3.1 - Weryfikacja health endpoints

Sprawdz health kazdego serwisu. ProductsApi nie ma publicznego URL, ale mozesz sprawdzic jego health przez InventoryApi (posrednio) lub przez Log Analytics.

```bash
# InventoryApi - health check
curl -s "https://$INVENTORY_API_URL/health" | python3 -m json.tool
```

Oczekiwany output:
```json
{
  "status": "Healthy",
  "totalDuration": "00:00:00.001234",
  "entries": {}
}
```

```bash
# StoreFrontend - sprawdz ze nginx odpowiada
curl -s -o /dev/null -w "HTTP Status: %{http_code}\n" "https://$FRONTEND_URL"
```

Oczekiwany output: `HTTP Status: 200`

#### Krok 3.2 - Weryfikacja business endpointow

```bash
# Lista produktow przez ProductsApi (przez InventoryApi jako proxy nie - bezposrednio nie dotyczy)
# ProductsApi jest internal, wiec sprawdzamy przez InventoryApi

# Lista inwentarza
curl -s "https://$INVENTORY_API_URL/inventory" | python3 -m json.tool | head -50

# Pierwsza synchronizacja inwentarza z ProductsApi
curl -s -X POST "https://$INVENTORY_API_URL/inventory/sync" \
  -H "Content-Type: application/json" | python3 -m json.tool

# Ponowna lista inwentarza po sync (powinny pojawic sie produkty)
curl -s "https://$INVENTORY_API_URL/inventory" | python3 -m json.tool | head -50
```

Jesli `POST /inventory/sync` zwroci dane - oznacza to, ze InventoryApi pomyslnie komunikuje sie z ProductsApi przez wewnetrzny DNS.

#### Krok 3.3 - Weryfikacja frontendu w przegladarce

Otworz URL frontendu w przegladarce:

```bash
echo "Otworz w przegladarce: https://$FRONTEND_URL"
```

Powinienes zobaczyc liste inwentarza (jesli wczesniej wywolales `/inventory/sync`). Sprawdz:
- Strona laduje sie bez bledow
- Network tab w DevTools: requesty do `https://$INVENTORY_API_URL/inventory` koncza sie sukcesem (200)
- Brak CORS bledow w konsoli przegladarki

#### Krok 3.4 - Przeglad zasobow w Azure Portal

Przejdz do portalu Azure i zbadaj utworzone zasoby:

```bash
# Otworz Resource Group w portalu (skopiuj URL)
echo "Portal URL: https://portal.azure.com/#@/resource/subscriptions/$(az account show --query id -o tsv)/resourceGroups/$RESOURCE_GROUP"
```

W Resource Group `rg-samplestore` powinienes zobaczyc:

| Zasob | Typ | Opis |
|-------|-----|------|
| `log-samplestore` | Log Analytics Workspace | Centralne logi wszystkich Container Apps |
| `id-samplestore` | Managed Identity (User Assigned) | Tożsamosc uzywana przez Container Apps do ACR |
| `cr<token>` | Container Registry | Prywatny rejestr Docker z obrazami |
| `cae-samplestore` | Container Apps Environment | Wspolne srodowisko dla wszystkich trzech apps |
| `ca-products-<token>` | Container App | ProductsApi (internal ingress) |
| `ca-inventory-<token>` | Container App | InventoryApi (external ingress) |
| `ca-frontend-<token>` | Container App | StoreFrontend (external ingress) |

#### Krok 3.5 - Analiza Container Apps Environment w portalu

Przejdz do `cae-samplestore` → "Overview":
- **Type**: Workload profiles (nie "Consumption only legacy")
- **Static IP**: Statyczny IP srodowiska
- **Default domain**: domena dla wszystkich URL-i (`<region>.azurecontainerapps.io`)
- **Log Analytics Workspace**: link do `log-samplestore`

Przejdz do zakladki "Apps" - powinienes widziec wszystkie trzy Container Apps.

Przejdz do zakladki "Workload profiles" - jeden profil `Consumption`.

#### Krok 3.6 - Analiza Container App (ProductsApi) w portalu

Przejdz do `ca-products-<token>`:

- **Overview**: brak "Application Url" - ProductsApi nie ma zewnetrznego ingress
- **Revisions**: jedna rewizja, stan "Running"
- **Scale and replicas**: min 1, max 5
- **Ingress**: Internal (only within environment)

Kliknij na rewizje → "Replicas" → wybierz replike → "Console" - to jest interaktywny dostep do kontenera (bedziemy uzywac w pozniejszych labach).

#### Krok 3.7 - Sprawdzenie obrazow w ACR

```bash
ACR_NAME=$(az acr list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
echo "ACR Name: $ACR_NAME"

# Lista repozytoriow
az acr repository list --name $ACR_NAME -o table

# Lista tagow dla kazdego obrazu
az acr repository show-tags --name $ACR_NAME --repository products-api -o table
az acr repository show-tags --name $ACR_NAME --repository inventory-api -o table
az acr repository show-tags --name $ACR_NAME --repository store-frontend -o table
```

Powinienes zobaczyc trzy repozytoria z tagiem `lab01`.

#### Krok 3.8 - Weryfikacja Managed Identity i role assignments

```bash
IDENTITY_NAME="id-samplestore"
IDENTITY_PRINCIPAL_ID=$(az identity show -g $RESOURCE_GROUP -n $IDENTITY_NAME --query principalId -o tsv)

# Sprawdz przypisane role
az role assignment list --assignee $IDENTITY_PRINCIPAL_ID --all -o table
```

Powinienes zobaczyc przypisanie roli `AcrPull` na zakresie ACR dla Managed Identity.

---

### ETAP 4: Analiza logow i KQL

#### Krok 4.1 - Dostep do Log Analytics

```bash
LOG_ANALYTICS_WORKSPACE=$(az monitor log-analytics workspace list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
LOG_ANALYTICS_ID=$(az monitor log-analytics workspace show -g $RESOURCE_GROUP -n $LOG_ANALYTICS_WORKSPACE --query customerId -o tsv)

echo "Workspace: $LOG_ANALYTICS_WORKSPACE"
echo "ID: $LOG_ANALYTICS_ID"
```

> **Uwaga:** Logi pojawiaja sie w Log Analytics z opoznieniem 1-3 minut od momentu ich wygenerowania. Jesli query nie zwraca wynikow, odczekaj chwile i sprobuj ponownie.

#### Krok 4.2 - Pierwsze zapytania KQL: logi konsoli aplikacji

W portalu Azure przejdz do `log-samplestore` → "Logs" lub uzyj CLI:

```bash
# Query 1: Ostatnie 50 logow ze wszystkich Container Apps
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppConsoleLogs_CL
    | where TimeGenerated > ago(30m)
    | project TimeGenerated, ContainerAppName_s, Log_s
    | order by TimeGenerated desc
    | take 50
  " \
  --output table
```

```bash
# Query 2: Tylko logi InventoryApi
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppConsoleLogs_CL
    | where TimeGenerated > ago(30m)
    | where ContainerAppName_s contains 'inventory'
    | project TimeGenerated, Log_s
    | order by TimeGenerated desc
  " \
  --output table
```

#### Krok 4.3 - KQL: logi systemowe (zdarzenia platformy ACA)

```bash
# Zdarzenia systemowe ACA: skalowanie, health check failures, restarts
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where TimeGenerated > ago(1h)
    | project TimeGenerated, ContainerAppName_s, Type_s, Log_s
    | order by TimeGenerated desc
  " \
  --output table
```

Zwroc uwage na zdarzenia typu:
- `ScaleChanged` - zmiana liczby replik
- `RevisionCreated` - nowa rewizja
- `ContainerStarted` - start kontenera

#### Krok 4.4 - KQL: analiza requestow HTTP

```bash
# Requesty HTTP z kodami odpowiedzi (jesli aplikacja loguje structured logs)
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppConsoleLogs_CL
    | where TimeGenerated > ago(30m)
    | where Log_s contains 'HTTP'
    | parse Log_s with * 'HTTP/' version ' ' statusCode ' ' *
    | summarize count() by tostring(statusCode)
    | order by count_ desc
  " \
  --output table
```

#### Krok 4.5 - Generowanie ruchu testowego i obserwacja logow

Wygeneruj kilka requestow testowych, a potem sprawdz logi:

```bash
# Wygeneruj kilka requestow
for i in {1..10}; do
  curl -s -o /dev/null "https://$INVENTORY_API_URL/inventory"
  curl -s -o /dev/null -X POST "https://$INVENTORY_API_URL/inventory/sync"
  echo "Request $i zakończony"
  sleep 2
done

echo "Odczekaj 2-3 minuty na indeksowanie logow..."
sleep 120

# Sprawdz logi po ruchu testowym
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppConsoleLogs_CL
    | where TimeGenerated > ago(10m)
    | where ContainerAppName_s contains 'inventory'
    | project TimeGenerated, Log_s
    | order by TimeGenerated desc
    | take 30
  " \
  --output table
```

#### Krok 4.6 - Sprawdzenie konfiguracji przez AZ CLI (bez portalu)

To sa polecenia ktore bedziesz uzywac w codziennej pracy:

```bash
# Lista wszystkich Container Apps w RG
az containerapp list -g $RESOURCE_GROUP -o table

# Szczegoly konkretnej Container App
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'inventory')].name" -o tsv)
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP

# Rewizje
az containerapp revision list -g $RESOURCE_GROUP -n $INVENTORY_APP -o table

# Repliki aktywnej rewizji
REVISION=$(az containerapp revision list -g $RESOURCE_GROUP -n $INVENTORY_APP --query "[?properties.active==\`true\`].name" -o tsv)
az containerapp replica list -g $RESOURCE_GROUP -n $INVENTORY_APP --revision $REVISION -o table

# Konfiguracja ingress
az containerapp ingress show -g $RESOURCE_GROUP -n $INVENTORY_APP

# Sekrety (tylko nazwy - wartosci sa ukryte)
az containerapp secret list -g $RESOURCE_GROUP -n $INVENTORY_APP -o table

# Zmienne srodowiskowe
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.template.containers[0].env" -o table
```

---

### ETAP 5: Troubleshooting typowych problemow

Ponizej lista najczestszych problemow i sposobow ich diagnostyki. Nawet jesli Twoj deploy przeszedl pomyslnie, przejdz przez te kroki - bedziesz ich potrzebowac w przyszlosci.

#### Problem 5.1 - Container App w stanie "Failed" lub "Degraded"

```bash
# Sprawdz stan rewizji
az containerapp revision list -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "[].{name:name, state:properties.runningState, replicas:properties.replicas, active:properties.active}" \
  -o table

# Jesli stan to Failed - sprawdz logi systemowe
az containerapp logs show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --type system \
  --tail 50
```

Najczestsze przyczyny:
- Bledny obraz Docker (manifest nie znaleziony)
- Brak uprawnienia ACR Pull dla Managed Identity
- Health probe fail (kontener nie odpowiada na `/health`)

#### Problem 5.2 - Obraz nie znaleziony w ACR (MANIFEST_UNKNOWN)

```bash
# Sprawdz czy obraz istnieje w ACR
az acr repository show \
  --name $ACR_NAME \
  --repository inventory-api \
  --query "tags" -o table

# Sprawdz nazwe obrazu uzyta przez Container App
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.template.containers[0].image" -o tsv
```

Jesli tag nie zgadza sie (np. Container App szuka `latest` ale w ACR jest `lab01`), wdróz ponownie ze zgodnym tagiem.

#### Problem 5.3 - Health probe failure loop

```bash
# Logi konsoli - czy aplikacja startuje poprawnie?
az containerapp logs show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --type console \
  --tail 100
```

Szukaj w logach:
- `Application started` - ASP.NET Core uruchomiony
- Bledy bazy danych, polaczen zewnetrznych
- Wyjatek podczas startu aplikacji

```bash
# Sprawdz konfiguracje health probe
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.template.containers[0].probes" -o json
```

#### Problem 5.4 - InventoryApi nie moze sie polaczyc z ProductsApi

```bash
# Sprawdz zmienna srodowiskowa ProductsApi__BaseUrl
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.template.containers[0].env[?name=='ProductsApi__BaseUrl']" -o json
```

URL powinien miec postac `http://ca-products-<token>` (wewnetrzny DNS ACA).

```bash
# Jesli potrzebujesz sprawdzic komunikacje wewnatrz - wejdz do kontenera
az containerapp exec \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --command "/bin/sh"

# Wewnatrz kontenera:
# curl http://ca-products-<token>/health
# exit
```

#### Problem 5.5 - CORS blad w przegladarce

Jesli frontend zwraca blad CORS w przegladarce (Network tab: `Access-Control-Allow-Origin` brakuje):

```bash
# Sprawdz konfiguracje CORS w InventoryApi
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.configuration.ingress.corsPolicy" -o json
```

Sprawdz rowniez w kodzie `InventoryApi/Program.cs` - konfiguracja CORS jest w kodzie aplikacji (`AllowAnyOrigin`). Wersja Bicep nie konfiguruje CORS na poziomie ACA ingress (jest to mozliwe - bedziemy to cwiczyd w Lab 03.2).

#### Problem 5.6 - DeploymentActive conflict

Jesli przy ponownym uruchomieniu `deploy.sh` pojawia sie blad:
```
DeploymentActive: The deployment cannot be saved because it would overwrite an existing deployment
```

```bash
# Sprawdz aktywne wdrozenia
az deployment sub list \
  --query "[?properties.provisioningState=='Running'].{name:name, state:properties.provisioningState}" \
  -o table

# Jesli znaleziono aktywne wdrozenie - anuluj je
az deployment sub cancel --name "<NAZWA-WDROZENIA>"
```

---

### ETAP 6: Porzadkowanie wiedzy - co stworzylismy

#### Krok 6.1 - Weryfikacja grafu zaleznosci zasobow

```bash
# Wszystkie zasoby w RG z ich typami
az resource list -g $RESOURCE_GROUP \
  --query "[].{name:name, type:type, location:location}" \
  -o table
```

Powinienes miec 7 zasobow:
1. Log Analytics Workspace
2. User Assigned Managed Identity
3. Container Registry
4. Container Apps Environment
5. Container App (ProductsApi)
6. Container App (InventoryApi)
7. Container App (StoreFrontend)

#### Krok 6.2 - Mapa zaleznosci (do notatek)

Zapisz w swoich notatkach nastepujacy graf zaleznosci (kolejnosc tworzenia przez Bicep):

```
1. Log Analytics Workspace  ─────────────────────────────┐
2. User Assigned Identity  ──┬─ 3. Registry Access ───────┤
3. Container Registry  ──────┘    (AcrPull role)           │
                                                           ▼
                              4. Container Apps Environment (potrzebuje Log Analytics)
                                           │
                              5. Products API  ──────────────┐
                              (potrzebuje: CAE, ACR,         │  internal URL
                               Identity, Registry Access)     ▼
                              6. Inventory API  ────────── productsApiUrl
                              7. Store Frontend
```

---

## Cleanup

> Po zakonczeniu labu usun wszystkie zasoby aby uniknac zbednych kosztow. Przy nastepnym labie stworzysz zasoby od nowa.

```bash
# Opcja 1: Usun cala Resource Group (szybkie, usrednie wszystko)
az group delete --name rg-samplestore --yes --no-wait

# Sprawdz postep usuwania
az group show --name rg-samplestore --query "properties.provisioningState" -o tsv
# Zwroci "Deleting" podczas usuwania lub blad gdy RG juz nie istnieje

# Opcja 2: Jesli chcesz zostawic RG ale usunac zasoby selektywnie
# az containerapp delete -g rg-samplestore -n <nazwa> --yes
# az containerapp env delete -g rg-samplestore -n cae-samplestore --yes
# ... itp.
```

> **Uwaga:** Usuwanie Container Apps Environment moze zajac 5-10 minut. Uzyj `--no-wait` jesli chcesz kontynuowac inne prace.

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Wdrozyłes kompletna infrastrukture mikroserwisow na Azure Container Apps
- Rozumiesz dwufazowy deployment (placeholder → real images) i wiedziec kiedy jest konieczny
- Potrafisz odroznic external od internal ingress i wiesz dlaczego ProductsApi jest internal
- Rozumiesz jak Container Apps Environment zapewnia wewnetrzny DNS (http://ca-products-xxx)
- Potrafisz uzywac az CLI do sprawdzania stanu zasobow
- Napisales pierwsze zapytania KQL w Log Analytics
- Znasz najczestsze problemy przy deploymencie i wiesz jak je diagnozowac

---

## Materialy do dalszej nauki

- [ACA Quickstart - Bicep](https://learn.microsoft.com/en-us/azure/container-apps/get-started-bicep)
- [ACA Environment Overview](https://learn.microsoft.com/en-us/azure/container-apps/environment)
- [Container Apps Ingress Overview](https://learn.microsoft.com/en-us/azure/container-apps/ingress-overview)
- [Log Analytics for ACA](https://learn.microsoft.com/en-us/azure/container-apps/log-monitoring)
- [ACA Troubleshooting Guide](https://learn.microsoft.com/en-us/azure/container-apps/troubleshooting)

---

## Nastepny lab

→ [Lab 02.1 - Workload Profiles: Consumption vs Dedicated](./lab02-1-workload-profiles.md)

---

*Czas wykonania: ~45-60 minut | Koszt: ~$0.50-1.50 USD (zalezne od czasu wdrozenia) | Cleanup: obowiazkowy*
