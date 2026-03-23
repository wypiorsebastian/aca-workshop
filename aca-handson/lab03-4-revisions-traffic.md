# Lab 03.4 - Rewizje: Single vs Multiple Mode, Labels i Traffic Splitting

## Scenariusz

Chcesz wdrozyc nowa wersje `InventoryApi` bez downtime. Nowa wersja ma dodac endpoint `GET /inventory/search`, ale nie chcesz robic "big bang deploy" na 100% ruchu od razu.

Twoj plan wdrozenia wyglada tak:

1. Ustalic, ktore zmiany w ACA tworza nowa rewizje, a ktore tylko modyfikuja cala aplikacje
2. Wdrozyc jawnie nazwana rewizje stabilna `stable`
3. Wdrozyc nowa rewizje `canary` z nowym obrazem i nowym endpointem
4. Skierowac 10% ruchu z glownego URL na `canary`, a 90% zostawic na `stable`
5. Zachowac stara rewizje dostepna przez dedykowany label URL do testow i rollbacku
6. Po walidacji przelaczyc 100% ruchu na nowa wersje albo szybko cofnac ruch na stara rewizje

W tym labie uczysz sie, ze Azure Container Apps ma dwa wazne poziomy zmian:

- **revision-scope** - tworzy nowa rewizje
- **application-scope** - nie tworzy nowej rewizji, ale zmienia zachowanie calej aplikacji

To rozroznienie jest kluczowe dla kazdego rolloutu canary i blue/green.

---

## Cel labu

Skonfigurowac `InventoryApi` tak, aby dzialalo w trybie wielu rewizji, wdrozyc wersje `stable` i `canary`, rozdzielic ruch 90/10 oraz zrozumiec role labeli i rollbacku w Azure Container Apps.

---

## Co bede umial po tym labie

- Wyjasnic roznice miedzy `Single` i `Multiple` revision mode
- Rozroznic zmiany `revision-scope` od `application-scope`
- Dodac do aplikacji nowa funkcjonalnosc i wdrozyc ja jako osobna rewizje
- Rozszerzyc Bicep tak, aby wspieral `activeRevisionsMode`, `revisionSuffix` i kontrolowany rollout
- Przeprowadzic canary release 90/10 dla `InventoryApi`
- Uzyc labeli rewizji do testow i szybkiego rollbacku
- Zweryfikowac zachowanie rewizji poleceniami `az containerapp revision *` i `az containerapp ingress traffic *`

---

## Krotki opis

Lab sklada sie z szesciu etapow:

1. Sprawdzasz stan wyjsciowy `InventoryApi` i aktualny model rewizji
2. Przygotowujesz dwie wersje obrazu: `stable` oraz `canary`
3. Rozszerzasz Bicep o parametry potrzebne do pracy z rewizjami
4. Wdrazasz rewizje `stable`, a potem `canary`
5. Testujesz traffic split, label URL i rollback
6. Porzadkujesz stan srodowiska i zapisujesz obserwacje

Calkowity czas: ~60-90 minut.

---

## Wymagania wstepne

- Wdrozone srodowisko SampleStore w `rg-samplestore`
- Zaliczony `Lab 01.1` albo rownowazny deployment wykonany przez `deploy.sh`
- Azure CLI z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowanie do Azure: `az account show`
- Katalog roboczy: `/home/seba/Repos/aca-workshop`

> **Wazne:** `Lab 03.4` nie wymaga ukonczenia `Lab 03.3`, ale jesli masz jeszcze aktywne zmiany z routingu HTTP na poziomie environment, zanotuj to. W tym labie skupiasz sie na rewizjach jednej aplikacji, a nie na route config srodowiska.

> **Wazne 2:** Jesli po `Lab 03.2` masz wlaczone `sticky sessions`, testy 90/10 wykonywane z jednego klienta moga wygladac "dziwnie", bo wiele kolejnych requestow bedzie przyklejonych do tej samej rewizji. To nie musi oznaczac bledu traffic split.

> **Wazne 3:** Jesli masz restrykcje IP dla `InventoryApi`, testy z innego adresu niz dozwolony moga byc blokowane. To nie jest problem rewizji, tylko polityki ingressu.

---

## Szczegolowe kroki

### ETAP 1: Sprawdzenie punktu startowego

#### Krok 1.1 - Zidentyfikuj aplikacje i aktualny tryb rewizji

Ustal nazwe wdrozonego `InventoryApi`:

```bash
RESOURCE_GROUP="rg-samplestore"

INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'ca-inventory')].name | [0]" -o tsv)

echo "$INVENTORY_APP"
```

Nastepnie sprawdz podstawowa konfiguracje aplikacji:

```bash
az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "{name:name, revisionMode:properties.configuration.activeRevisionsMode, ingress:properties.configuration.ingress}" \
  -o json
```

Zwracaj uwage na:

- `activeRevisionsMode`
- konfiguracje ingress
- czy aplikacja ma publiczny FQDN
- czy widzisz elementy, ktore pamietasz z `Lab 03.1` i `Lab 03.2`

#### Krok 1.2 - Sprawdz liste rewizji

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o table
```

Jesli aplikacja jest w trybie `Single`, najczesciej zobaczysz jedna aktywna rewizje. To dobry punkt odniesienia przed przejsciem na model canary.

#### Krok 1.3 - Rozroznij revision-scope i application-scope

Zanim cokolwiek zmienisz, uporzadkuj model mentalny:

- **revision-scope**: zmiany w `properties.template`, np. obraz kontenera, `revisionSuffix`, env vars kontenera, skala
- **application-scope**: zmiany w `properties.configuration`, np. ingress, traffic split, labels

Praktyczny wniosek:

- zmiana obrazu `InventoryApi` stworzy nowa rewizje
- zmiana rozdzialu ruchu 90/10 nie stworzy nowej rewizji
- dodanie labeli tez nie stworzy nowej rewizji

To jest najwazniejsze rozroznienie calego labu.

---

### ETAP 2: Przygotowanie wersji `stable` i `canary`

#### Krok 2.1 - Przygotuj jawnie wersje bazowa `stable`

Zanim dodasz nowy endpoint, zbuduj i wypchnij obraz reprezentujacy stan stabilny:

```bash
ACR_NAME=$(az acr list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
ACR_LOGIN_SERVER=$(az acr show -g $RESOURCE_GROUP -n $ACR_NAME --query loginServer -o tsv)

az acr login -n $ACR_NAME

docker build -f InventoryApi/Dockerfile \
  -t $ACR_LOGIN_SERVER/inventory-api:lab03-4-v1 \
  .

docker push $ACR_LOGIN_SERVER/inventory-api:lab03-4-v1
```

> **Dlaczego to robisz?** Chcesz miec kontrolowany punkt odniesienia `v1`, zamiast polegac na "tym co akurat jest teraz wdrozone".

#### Krok 2.2 - Dodaj nowy endpoint `/inventory/search`

W `InventoryApi/Program.cs` dodaj endpoint wyszukiwania, np. po fragmencie nazwy produktu lub magazynie.

Przykladowa implementacja:

```csharp
inventory.MapGet("/search", (string? query, IInventoryRepository repo) =>
{
    var items = repo.GetAll();

    if (string.IsNullOrWhiteSpace(query))
    {
        return Results.Ok(items);
    }

    var filtered = items.Where(item =>
        item.ProductName.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        item.Warehouse.Contains(query, StringComparison.OrdinalIgnoreCase));

    return Results.Ok(filtered);
}).WithName("SearchInventory");
```

Po zmianie sprawdz build:

```bash
dotnet build InventoryApi
```

#### Krok 2.3 - Zbuduj obraz `canary`

Nowa funkcjonalnosc ma trafic tylko do nowej rewizji:

```bash
docker build -f InventoryApi/Dockerfile \
  -t $ACR_LOGIN_SERVER/inventory-api:lab03-4-v2 \
  .

docker push $ACR_LOGIN_SERVER/inventory-api:lab03-4-v2
```

Masz teraz dwa jawne tagi:

- `lab03-4-v1` - wersja stabilna
- `lab03-4-v2` - wersja canary z nowym endpointem

---

### ETAP 3: Rozszerzenie Bicepa o rewizje

#### Krok 3.1 - Rozszerz generyczny modul `container-app.bicep`

Otworz `infra/core/host/container-app.bicep` i dodaj wsparcie dla:

- `activeRevisionsMode`
- `revisionSuffix`
- `traffic`

Docelowo modul powinien pozwalac:

- pozostac przy domyslnym `Single`
- przelaczyc wybrana aplikacje na `Multiple`
- nadawac przewidywalne suffixy rewizji, np. `stable`, `canary`
- deklarowac traffic split w ingressie

Szukaj miejsc:

- `properties.configuration.activeRevisionsMode`
- `properties.configuration.ingress`
- `properties.template`

Minimalny kierunek zmian:

```bicep
@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'

param revisionSuffix string = ''
param traffic array = []
```

Nastepnie:

- ustaw `activeRevisionsMode` z parametru zamiast na stale
- dodaj `template.revisionSuffix`, jesli parametr nie jest pusty
- dodaj `ingress.traffic`, jesli przekazano jawne reguly

#### Krok 3.2 - Rozszerz `infra/app/inventory-api.bicep`

Ten modul powinien dostac parametry specyficzne dla `InventoryApi`, np.:

- `inventoryApiImageTag`
- `activeRevisionsMode`
- `revisionSuffix`
- `traffic`

Wazne: obecny `main.bicep` zaklada jeden wspolny `imageTag` dla wszystkich aplikacji. Do canary dla jednego serwisu potrzebujesz mozliwosci nadpisania tagu tylko dla `InventoryApi`.

Przyklad kierunku:

```bicep
param inventoryApiImageTag string = imageTag
param activeRevisionsMode string = 'Single'
param revisionSuffix string = ''
param traffic array = []
```

I dalej przekaz te wartosci do modulu `../core/host/container-app.bicep`.

#### Krok 3.3 - Rozszerz `infra/main.bicep`

Dodaj parametry sterujace rolloutem `InventoryApi`, np.:

- `inventoryApiImageTag`
- `inventoryApiActiveRevisionsMode`
- `inventoryApiRevisionSuffix`
- `inventoryApiTraffic`

Przydadza Ci sie tez przewidywalne nazwy rewizji:

```bicep
var inventoryStableRevisionName = '${inventoryApiName}-stable'
var inventoryCanaryRevisionName = '${inventoryApiName}-canary'
```

Nastepnie przekaz nowe parametry do modulu `inventoryApi`.

#### Krok 3.4 - Przygotuj dwa warianty deploymentu

Najwygodniej przygotowac dwa osobne zestawy parametrow:

1. `stable`:
   - `inventoryApiImageTag = lab03-4-v1`
   - `inventoryApiActiveRevisionsMode = Multiple`
   - `inventoryApiRevisionSuffix = stable`
   - 100% ruchu na rewizje `stable`

2. `canary`:
   - `inventoryApiImageTag = lab03-4-v2`
   - `inventoryApiActiveRevisionsMode = Multiple`
   - `inventoryApiRevisionSuffix = canary`
   - ruch `stable = 90`, `canary = 10`
   - label `stable` dla starej rewizji i `canary` dla nowej

Mozesz to zrobic:

- przez osobne pliki parametrow Bicep
- albo przez jawne `--parameters` w `az deployment sub create`

---

### ETAP 4: Wdrozenie rewizji `stable` i `canary`

#### Krok 4.1 - Wdroz jawna rewizje `stable`

Wykonaj deployment subskrypcyjny z parametrami dla wersji stabilnej:

```bash
az deployment sub create \
  --name lab03-4-stable \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters environmentName=samplestore \
  --parameters location=polandcentral \
  --parameters imageTag=lab03-4-v1 \
  --parameters inventoryApiImageTag=lab03-4-v1 \
  --parameters inventoryApiActiveRevisionsMode=Multiple \
  --parameters inventoryApiRevisionSuffix=stable
```

Po deploymencie sprawdz rewizje:

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o table
```

Powinienes zobaczyc rewizje z suffixem `stable`.

#### Krok 4.2 - Wdroz rewizje `canary` z traffic split 90/10

Teraz wykonaj drugi deployment, tym razem z nowym tagiem i ruchem 90/10.

Docelowa logika traffic:

```text
stable -> 90%
canary -> 10%
```

Jesli modelujesz to w Bicep, spodziewaj sie wpisow podobnych do:

```bicep
[
  {
    revisionName: inventoryStableRevisionName
    label: 'stable'
    weight: 90
  }
  {
    revisionName: inventoryCanaryRevisionName
    label: 'canary'
    weight: 10
  }
]
```

Po wdrozeniu sprawdz stan:

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o table

az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o json
```

> **Wazne:** Jesli na etapie eksperymentow ustawisz traffic split lub labels przez `az containerapp ...`, potraktuj to jako zmiane tymczasowa. Kolejny deployment Bicep moze to nadpisac.

---

### ETAP 5: Weryfikacja, labels i rollback

#### Krok 5.1 - Zweryfikuj aplikacyjny URL i zachowanie 90/10

Pobierz glowny URL aplikacji:

```bash
INVENTORY_URL=$(az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

echo "https://$INVENTORY_URL"
```

Wykonaj serie requestow:

```bash
for i in $(seq 1 30); do
  curl -s "https://$INVENTORY_URL/inventory/search?query=ware" | jq 'length' || true
done
```

Interpretacja:

- jesli trafiasz na `canary`, endpoint `/inventory/search` odpowiada poprawnie
- jesli trafiasz na `stable`, mozesz zobaczyc `404`, bo ta wersja nie zna nowego endpointu

To jest zamierzone i dobrze pokazuje, ze ruch faktycznie trafia do dwoch rewizji.

#### Krok 5.2 - Zweryfikuj labels

Sprawdz, czy label `stable` i `canary` sa przypisane zgodnie z oczekiwaniem.

Jesli pracujesz deklaratywnie w Bicep, potwierdz je przez:

```bash
az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o json
```

Jesli chcesz awaryjnie przypiac label z CLI:

```bash
az containerapp revision label add \
  --resource-group $RESOURCE_GROUP \
  --revision ${INVENTORY_APP}-stable \
  --label stable
```

> **Pamietaj:** label daje dedykowany URL do jednej rewizji i nie wymaga procentowego traffic split.

#### Krok 5.3 - Przelacz 100% ruchu na `canary`

Po walidacji ustaw:

- `stable -> 0%`
- `canary -> 100%`

Zrob to w Bicep albo tymczasowo w CLI:

```bash
az containerapp ingress traffic set \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --revision-weight ${INVENTORY_APP}-stable=0 ${INVENTORY_APP}-canary=100
```

Ponownie sprawdz:

```bash
az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  -o json
```

#### Krok 5.4 - Zasymuluj rollback

Rollback w tym modelu nie wymaga rebuildu obrazu. Wystarczy ponownie zmienic traffic split:

```bash
az containerapp ingress traffic set \
  --resource-group $RESOURCE_GROUP \
  --name $INVENTORY_APP \
  --revision-weight ${INVENTORY_APP}-stable=100 ${INVENTORY_APP}-canary=0
```

To jest jedna z najwazniejszych zalet rewizji: szybki powrot do starej wersji bez przebudowywania aplikacji.

---

### ETAP 6: Podsumowanie i cleanup

#### Krok 6.1 - Zanotuj obserwacje

W notatkach odpowiedz sobie krotko:

- Co w Twoim wdrozeniu bylo `revision-scope`?
- Co bylo `application-scope`?
- Jak zachowywal sie traffic split przy `sticky sessions`?
- Czy label okazal sie wygodniejszy do testow niz zwykly procentowy routing?

#### Krok 6.2 - Przywroc docelowy stan

Na koniec zdecyduj, jaki stan zostawiasz:

- `stable 100%`
- albo `canary 100%`

Jesli to srodowisko sluzy tylko do nauki i chcesz trzymac koszty nisko:

```bash
az group delete --name rg-samplestore --yes --no-wait
```

> **Cleanup:** W tym kursie usuwanie zasobow po zakonczonej sesji jest domyslnym modelem pracy PAYG.
