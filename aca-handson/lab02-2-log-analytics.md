# Lab 02.2 - Log Analytics i konfiguracja logowania srodowiska ACA

## Scenariusz

Twoj zespol SRE przejmuje odpowiedzialnosc za utrzymanie SampleStore w Azure Container Apps. Po pierwszym wdrozeniu okazalo sie, ze bez centralnego logowania trudno diagnozowac problemy:

1. Nie wiadomo, czy wszystkie aplikacje rzeczywiscie wysylaja logi do jednego miejsca
2. Nie ma zadnej kontroli kosztu ingestii danych do workspace
3. Zespol nie rozroznia logow aplikacyjnych od logow platformowych ACA
4. W razie awarii nikt nie ma gotowego zestawu KQL queries do pierwszej diagnozy

Masz przygotowac bazowa, produkcyjna konfiguracje Log Analytics dla ACA:
- ustawic sensowna retencje i dzienny cap przez Bicep
- zweryfikowac, ze Container Apps Environment jest poprawnie podlaczony do workspace
- potwierdzic jakie tabele logow rzeczywiscie pojawiaja sie w Twoim workspace
- przygotowac zestaw KQL queries, ktory bedzie Twoim "first response kit" przy incydencie

Po tym labie bedziesz wiedzial nie tylko jak wlaczyc logowanie, ale tez jak interpretowac brak logow systemowych i kiedy jest to zachowanie normalne.

---

## Cel labu

Skonfigurowac i zweryfikowac Log Analytics Workspace dla Azure Container Apps przy uzyciu Bicep oraz przygotowac praktyczny zestaw zapytan KQL do pracy operacyjnej.

---

## Co bede umial po tym labie

- Wyjasnic role `Log Analytics Workspace` w architekturze ACA
- Skonfigurowac retencje logow i `dailyQuotaGb` w `log-analytics.bicep`
- Przepuscic parametry workspace przez `infra/main.bicep`
- Zweryfikowac `appLogsConfiguration` w `managedEnvironment`
- Rozroznic logi aplikacyjne (`console`) od logow platformowych (`system`)
- Wyjasnic, dlaczego `ContainerAppSystemLogs` moze byc chwilowo puste lub nieobecne
- Uzywac KQL do filtrowania po aplikacji, czasie i tresci logu
- Przygotowac podstawowy alert operacyjny oparty o logi

---

## Krotki opis

Lab ma trzy glowne watki:

1. **IaC** - rozszerzasz konfiguracje Log Analytics o retencje i daily cap
2. **Weryfikacja** - sprawdzasz jak ACA zapisuje konfiguracje logowania i jakie tabele pojawiaja sie w workspace
3. **Operacje** - budujesz zestaw praktycznych zapytan KQL i prosty alert

W przeciwienstwie do "klikanych" tutoriali, tutaj celem nie jest samo wlaczenie logowania, ale zrozumienie:
- co jest konfigurowane po stronie workspace
- co jest konfigurowane po stronie Container Apps Environment
- kiedy brak danych w konkretnej tabeli jest problemem, a kiedy normalnym stanem

---

## Wymagania wstepne

- Dzialajace srodowisko SampleStore z Lab 01.1 albo swieze `./deploy.sh`
- Azure CLI z rozszerzeniem `containerapp`
- Uprawnienia do odczytu i wdrozenia zasobow w subskrypcji
- Docker nie jest wymagany do samej czesci obserwowalnosci, ale przyda sie jesli zaczynasz od pelnego redeployu

> Ten lab zaklada, ze istnieje `rg-samplestore` z `cae-samplestore` i `log-samplestore`. Jesli nie masz aktywnych zasobow, odtworz je najpierw przez `./deploy.sh`.

---

## Szczegolowe kroki

### ETAP 1: Zrozumienie obecnej konfiguracji

#### Krok 1.1 - Odczytaj aktualny modul `log-analytics.bicep`

Otworz plik `infra/core/monitor/log-analytics.bicep` i zwroc uwage na trzy elementy:

- `sku.name: 'PerGB2018'`
- `retentionInDays`
- `workspaceCapping.dailyQuotaGb`

W obecnej wersji modulu parametry workspace juz istnieja, ale musisz jeszcze sprawdzic, czy sa przekazywane z `infra/main.bicep`.

#### Krok 1.2 - Zweryfikuj biezace ustawienia workspace w Azure

```bash
RESOURCE_GROUP="rg-samplestore"
WORKSPACE_NAME="log-samplestore"

az monitor log-analytics workspace show \
  --resource-group $RESOURCE_GROUP \
  --workspace-name $WORKSPACE_NAME \
  --query "{name:name, retentionInDays:retentionInDays, dailyQuotaGb:workspaceCapping.dailyQuotaGb, sku:sku.name}" \
  -o json
```

Zanotuj:
- aktualna retencje
- aktualny `dailyQuotaGb`
- SKU workspace

#### Krok 1.3 - Sprawdz, czy ACA Environment wysyla logi do tego workspace

```bash
az containerapp env show \
  --name cae-samplestore \
  --resource-group $RESOURCE_GROUP \
  --query "properties.appLogsConfiguration" \
  -o json
```

Oczekuj sekcji podobnej do:

```json
{
  "destination": "log-analytics",
  "logAnalyticsConfiguration": {
    "customerId": "...",
    "sharedKey": null
  }
}
```

> `sharedKey` moze byc ukryty lub niewidoczny w odczycie. To normalne. Klucz jest uzywany przy deploymencie, ale nie jest potem wprost eksponowany przez odczyt zasobu.

---

### ETAP 2: Rozszerzenie Bicep o polityke retencji i kosztu

#### Krok 2.1 - Dodaj parametry do `infra/main.bicep`

Dodaj na poczatku `infra/main.bicep`:

```bicep
@description('Retention period for Log Analytics workspace in days')
@minValue(30)
@maxValue(730)
param logAnalyticsRetentionInDays int = 90

@description('Daily ingestion cap for Log Analytics workspace in GB. -1 disables the cap.')
param logAnalyticsDailyQuotaGb int = 1
```

#### Krok 2.2 - Przekaz parametry do modulu `log-analytics`

Zaktualizuj wywolanie modulu `core/monitor/log-analytics.bicep` w `infra/main.bicep`:

```bicep
module logAnalytics 'core/monitor/log-analytics.bicep' = {
  name: 'log-analytics'
  scope: rg
  params: {
    name: logAnalyticsName
    location: location
    tags: tags
    retentionInDays: logAnalyticsRetentionInDays
    dailyQuotaGb: logAnalyticsDailyQuotaGb
  }
}
```

#### Krok 2.3 - Dlaczego akurat takie wartosci

Przyjmij na potrzeby labu:
- `retentionInDays = 90` - sensowny punkt startowy dla dev/test i malych srodowisk produkcyjnych
- `dailyQuotaGb = 1` - tani bezpiecznik przed runaway loggingiem

Interpretacja:
- **retencja** decyduje jak dlugo dane pozostaja w workspace
- **daily cap** nie ogranicza liczby logow generowanych przez aplikacje, tylko ilosc danych przyjmowanych do workspace w ciagu doby

> Uwaga operacyjna: po przekroczeniu daily cap nowe dane moga przestac byc ingestowane do konca okresu rozliczeniowego dnia. To nie jest ustawienie "na zawsze dobre" - to bezpiecznik kosztowy.

#### Krok 2.4 - Wdroz zmiane przez Bicep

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
    logAnalyticsRetentionInDays=90 \
    logAnalyticsDailyQuotaGb=1 \
  --name "samplestore-loganalytics-$(date +%Y%m%d-%H%M%S)"
```

> Jesli Twoje aktualne obrazy sa pod innym tagiem niz `lab01`, podmien `imageTag` na rzeczywiscie uzywany. To wdrozenie ma zaktualizowac konfiguracje, a nie przypadkowo przestawic aplikacje na nieistniejacy tag.

#### Krok 2.5 - Zweryfikuj efekt po wdrozeniu

```bash
az monitor log-analytics workspace show \
  --resource-group $RESOURCE_GROUP \
  --workspace-name $WORKSPACE_NAME \
  --query "{retentionInDays:retentionInDays, dailyQuotaGb:workspaceCapping.dailyQuotaGb}" \
  -o json
```

Oczekiwany wynik:

```json
{
  "dailyQuotaGb": 1,
  "retentionInDays": 90
}
```

---

### ETAP 3: Jakie tabele logow naprawde masz w workspace

#### Krok 3.1 - Zidentyfikuj workspace ID

```bash
WORKSPACE_ID=$(az monitor log-analytics workspace show \
  --resource-group $RESOURCE_GROUP \
  --workspace-name $WORKSPACE_NAME \
  --query customerId \
  -o tsv)

echo $WORKSPACE_ID
```

#### Krok 3.2 - Sprawdz, jakie typy danych pojawily sie w ostatniej godzinie

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    search *
    | where TimeGenerated > ago(1h)
    | summarize count() by Type
    | where Type contains 'ContainerApp'
    | order by count_ desc
  " \
  --output table
```

Mozliwe obserwacje:
- widzisz tylko `ContainerAppConsoleLogs_CL`
- widzisz `ContainerAppConsoleLogs_CL` i `ContainerAppSystemLogs_CL`
- widzisz nowe warianty bez suffixu `_CL`, np. `ContainerAppConsoleLogs`

> **Wazne:** brak `ContainerAppSystemLogs_CL` w tym kroku nie oznacza bledu. Tabela logow systemowych pojawia sie dopiero gdy platforma ACA ma co zapisac, np. przy starcie kontenera, nowej rewizji, restarcie albo zmianie skali.

#### Krok 3.3 - Wygeneruj logi aplikacyjne

Najpierw pobierz URL Inventory API:

```bash
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'inventory')].name" \
  -o tsv)

INVENTORY_FQDN=$(az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.configuration.ingress.fqdn" \
  -o tsv)

echo "https://$INVENTORY_FQDN"
```

Nastepnie wygeneruj ruch:

```bash
for i in {1..10}; do
  curl -s -o /dev/null "https://$INVENTORY_FQDN/inventory"
  curl -s -o /dev/null -X POST "https://$INVENTORY_FQDN/inventory/sync"
  echo "Runda $i zakonczona"
  sleep 2
done
```

Odczekaj 2-3 minuty na indeksowanie.

#### Krok 3.4 - Wygeneruj logi systemowe ACA

Najprostszy sposob w tym labie: wymus nowa rewizje przez niewielka zmiane revision-scope.

```bash
az containerapp update \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --set-env-vars LOG_ANALYTICS_LAB_MARKER=$(date +%s)
```

To powinno wygenerowac zdarzenia platformowe typu:
- tworzenie rewizji
- start nowej repliki
- aktywacja rewizji

> Ta zmiana jest celowo wykonana przez CLI jako test operacyjny. Przy kolejnym wdrozeniu Bicep moze zostac nadpisana - i to jest oczekiwane.

#### Krok 3.5 - Sprawdz ponownie typy tabel

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    search *
    | where TimeGenerated > ago(1h)
    | summarize count() by Type
    | where Type contains 'ContainerApp'
    | order by count_ desc
  " \
  --output table
```

Jesli nadal nie widzisz tabeli systemowej, odczekaj jeszcze kilka minut i powtorz zapytanie.

---

### ETAP 4: Praktyczne KQL do pracy operacyjnej

#### Krok 4.1 - Logi aplikacyjne niezaleznie od wariantu tabeli

W niektorych workspace zobaczysz klasyczne tabele z `_CL`, w innych nowsze bez suffixu. Dlatego do pracy diagnostycznej uzyj elastycznego `union isfuzzy=true`.

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    union isfuzzy=true ContainerAppConsoleLogs_CL, ContainerAppConsoleLogs
    | where TimeGenerated > ago(30m)
    | project TimeGenerated, ContainerAppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName)), LogMessage=tostring(column_ifexists('Log_s', Log))
    | order by TimeGenerated desc
    | take 50
  " \
  --output table
```

#### Krok 4.2 - Tylko logi `InventoryApi`

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    union isfuzzy=true ContainerAppConsoleLogs_CL, ContainerAppConsoleLogs
    | where TimeGenerated > ago(30m)
    | extend AppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName))
    | extend Message=tostring(column_ifexists('Log_s', Log))
    | where AppName contains 'inventory'
    | project TimeGenerated, AppName, Message
    | order by TimeGenerated desc
    | take 30
  " \
  --output table
```

#### Krok 4.3 - Logi systemowe ACA

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    union isfuzzy=true ContainerAppSystemLogs_CL, ContainerAppSystemLogs
    | where TimeGenerated > ago(1h)
    | extend AppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName))
    | extend EventType=tostring(column_ifexists('Type_s', Type))
    | extend Message=tostring(column_ifexists('Log_s', Log))
    | project TimeGenerated, AppName, EventType, Message
    | order by TimeGenerated desc
    | take 50
  " \
  --output table
```

Szukaj zdarzen zwiazanych z:
- `Revision`
- `Scale`
- `Started`
- `Probe`

#### Krok 4.4 - Podzial logow po aplikacji

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    union isfuzzy=true ContainerAppConsoleLogs_CL, ContainerAppConsoleLogs
    | where TimeGenerated > ago(30m)
    | extend AppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName))
    | summarize LogCount=count() by AppName
    | order by LogCount desc
  " \
  --output table
```

#### Krok 4.5 - Wyszukaj bledy i wyjatki

```bash
az monitor log-analytics query \
  --workspace $WORKSPACE_ID \
  --analytics-query "
    union isfuzzy=true ContainerAppConsoleLogs_CL, ContainerAppConsoleLogs
    | where TimeGenerated > ago(30m)
    | extend AppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName))
    | extend Message=tostring(column_ifexists('Log_s', Log))
    | where Message contains 'fail' or Message contains 'error' or Message contains 'exception'
    | project TimeGenerated, AppName, Message
    | order by TimeGenerated desc
    | take 50
  " \
  --output table
```

#### Krok 4.6 - Jak sprawdzic czy problem dotyczy aplikacji czy platformy

Interpretacja:
- logi tylko w `console`, brak `system` -> zwykle aplikacja dziala stabilnie i platforma nie ma istotnych eventow do zapisania
- bledy w `system`, malo logow w `console` -> czesto problem platformowy: restart, health probe, pull image, revision failure
- brak jednych i drugich -> sprawdz `appLogsConfiguration`, czas ingestii i czy aplikacja w ogole generuje ruch

---

### ETAP 5: Alert operacyjny na podstawie logow

#### Krok 5.1 - Ustal prosty sygnal alarmowy

Na potrzeby labu przyjmij prosty wzorzec:
- jesli w logach `InventoryApi` pojawia sie 5 lub wiecej wpisow zawierajacych `error`, `failed` lub `exception` w 15 minut
- chcemy o tym wiedziec

To nie jest docelowa strategia produkcyjna, ale dobra baza do pierwszych alertow.

#### Krok 5.2 - Przygotuj query pod alert

```kusto
union isfuzzy=true ContainerAppConsoleLogs_CL, ContainerAppConsoleLogs
| where TimeGenerated > ago(15m)
| extend AppName=tostring(column_ifexists('ContainerAppName_s', ContainerAppName))
| extend Message=tostring(column_ifexists('Log_s', Log))
| where AppName contains "inventory"
| where Message contains "error" or Message contains "failed" or Message contains "exception"
| summarize ErrorCount=count()
```

#### Krok 5.3 - Utworz alert w portalu

W Azure Portal:

1. Otworz `log-samplestore`
2. Wejdz w `Alerts`
3. `Create` -> `Alert rule`
4. Jako condition wybierz `Custom log search`
5. Wklej query z poprzedniego kroku
6. Ustaw evaluation frequency na 5 minut
7. Ustaw threshold: `ErrorCount > 5`
8. Dla labu nie musisz podpinaac action group - celem jest poznanie mechanizmu

> W przyszlych labach observability rozbudujesz to o Action Groups, metryki i Application Insights.

---

### ETAP 6: Troubleshooting i obserwacje

#### Problem 6.1 - Widze tylko `ContainerAppConsoleLogs_CL`

To najczestszy przypadek. Przyczyny:
- nie bylo jeszcze zadnego restartu, nowej rewizji ani scale eventu
- logi systemowe jeszcze sie nie zaindeksowaly
- workspace uzywa nowych tabel bez `_CL`

Dzialanie:
- wygeneruj revision event przez `az containerapp update`
- odczekaj kilka minut
- uruchom zapytania z `union isfuzzy=true`

#### Problem 6.2 - Query zwraca zero wynikow

Sprawdz po kolei:

```bash
az containerapp env show \
  --name cae-samplestore \
  --resource-group $RESOURCE_GROUP \
  --query "properties.appLogsConfiguration" \
  -o json

az monitor log-analytics workspace show \
  --resource-group $RESOURCE_GROUP \
  --workspace-name $WORKSPACE_NAME \
  --query "{name:name, customerId:customerId}" \
  -o json
```

Jesli konfiguracja wyglada poprawnie:
- wygeneruj ruch jeszcze raz
- poszerz okno czasu z `ago(30m)` do `ago(2h)`
- odczekaj 2-5 minut

#### Problem 6.3 - Daily cap ustawiony za nisko

Objawy:
- logi przestaja doplywac mimo dzialajacych aplikacji
- wiesz, ze ruch istnieje, ale workspace "milczy"

Rozwiazanie:
- podnies `logAnalyticsDailyQuotaGb`
- w srodowisku produkcyjnym nie ustawiaj go na slepo - najpierw zmierz realny ingestion

#### Problem 6.4 - Co oznacza `dailyQuotaGb = -1`

To brak limitu dziennego ingestii. Nie oznacza "za darmo" ani "bez ograniczen wydajnosciowych" - oznacza tylko, ze workspace nie ma bezpiecznika kosztowego.

---

## Cleanup

Po zakonczonym labie masz dwie opcje:

```bash
# Opcja 1: zostaw srodowisko na kolejne laby
# nic nie usuwaj

# Opcja 2: zgodnie z konwencja kursu usun cala RG
az group delete --name rg-samplestore --yes --no-wait
```

> Jesli idziesz od razu do kolejnego labu, praktyczniej bedzie zostawic zasoby jeszcze przez chwile i usunac je po zamknieciu calej sesji nauki.

---

## Podsumowanie - kluczowe wnioski do notatek

| Temat | Kluczowa wiedza |
|------|-----------------|
| Log Analytics w ACA | Workspace przechowuje logi, ale samo podlaczenie odbywa sie przez `appLogsConfiguration` w CAE |
| Retencja | `retentionInDays` decyduje jak dlugo dane sa przechowywane |
| Daily cap | `workspaceCapping.dailyQuotaGb` chroni koszt, ale moze uciac ingestie po przekroczeniu limitu |
| Console vs System logs | `console` to logi aplikacji, `system` to eventy platformy ACA |
| Brak `ContainerAppSystemLogs` | Czesto normalny, jesli nie bylo eventow platformowych |
| `_CL` vs brak `_CL` | Nazwy tabel zaleza od formatu tabeli i czasu utworzenia workspace |
| KQL operacyjne | `union isfuzzy=true` pomaga pisac query odporne na roznice nazw tabel |

---

## Materialy do dalszej nauki

- [Log monitoring in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/log-monitoring)
- [Manage Log Analytics workspaces in Azure Monitor](https://learn.microsoft.com/en-us/azure/azure-monitor/logs/quick-create-workspace)
- [Kusto Query Language quick reference](https://learn.microsoft.com/en-us/azure/data-explorer/kql-quick-reference)
- [Azure Monitor alerts overview](https://learn.microsoft.com/en-us/azure/azure-monitor/alerts/alerts-overview)

---

## Nastepny lab

→ [Lab 02.3 - Limity, kvoty i polityki srodowiska](./lab02-3-quotas-policies.md)

---

*Czas wykonania: ~30-45 minut | Koszt: pomijalny, o ile nie generujesz duzego ruchu | Cleanup: opcjonalny jesli przechodzisz od razu do kolejnego labu*
