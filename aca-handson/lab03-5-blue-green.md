# Lab 03.5 - Blue/Green Deployment

## Scenariusz

Twoj CTO wymaga wdrozenia nowej wersji `StoreFrontend` bez zadnego downtime. Nie wystarczy juz canary 90/10. Tym razem chcesz zastosowac klasyczny model blue/green:

1. aktualna wersja produkcyjna pozostaje jako `blue`
2. nowa wersja jest wdrazana jako `green`
3. smoke testy wykonujesz na dedykowanym URL etykiety `green`, bez mieszania ruchu produkcyjnego
4. po walidacji przelaczasz 100% ruchu na `green`
5. stary `blue` zostaje jako failback przez ograniczony czas

W Azure Container Apps da sie to osiagnac bez tworzenia drugiej osobnej aplikacji. Wystarcza:

- wiele rewizji (`Multiple`)
- przewidywalne suffixy rewizji
- etykiety rewizji (`blue`, `green`)
- kontrolowany traffic split i szybki rollback

---

## Cel labu

Skonfigurowac `StoreFrontend` do deploymentu blue/green w Azure Container Apps, wykonac smoke testy na rewizji `green`, przelaczyc 100% ruchu bez downtime i przygotowac szybki rollback do `blue`.

---

## Co bede umial po tym labie

- Wyjasnic roznice miedzy canary a blue/green deployment
- Rozszerzyc Bicep dla `StoreFrontend` o `activeRevisionsMode`, `revisionSuffix` i `traffic`
- Zbudowac dwa obrazy frontendu (`blue` i `green`) z poprawnym `VITE_API_URL`
- Uzyc etykiet rewizji do testow przed przelaczeniem produkcji
- Wykonac przelaczenie `blue -> green` bez przestoju
- Zweryfikowac zero-downtime seria ciaglych requestow HTTP
- Cofnac ruch do `blue` w czasie krotszym niz 30 sekund
- Zautomatyzowac rollout i rollback prostym skryptem bash

---

## Krotki opis

Lab sklada sie z szesciu etapow:

1. Sprawdzasz punkt startowy `StoreFrontend` i aktualne rewizje
2. Budujesz obraz bazowy `blue` oraz nowy obraz `green`
3. Rozszerzasz moduly Bicep dla `StoreFrontend`
4. Wdrazasz rewizje `blue`, potem `green`, i przypisujesz etykiety
5. Wykonujesz smoke testy, przelaczenie 100% ruchu i rollback
6. Automatyzujesz caly przeplyw skryptem bash

Calkowity czas: ~60-90 minut.

---

## Wymagania wstepne

- Wdrozone srodowisko SampleStore w `rg-samplestore`
- Zaliczony `Lab 01.1` albo rownowazny deployment wykonany przez `deploy.sh`
- Znajomosc rewizji z `Lab 03.4` jest bardzo pomocna
- Azure CLI z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowanie do Azure: `az account show`
- Katalog roboczy: `/home/seba/Repos/aca-workshop`

> **Wazne:** Ten lab rozszerza ten sam model rewizji, ktory byl wprowadzony w `Lab 03.4`, ale tym razem stosujesz go dla `StoreFrontend`, a nie `InventoryApi`.

> **Wazne 2:** `StoreFrontend` ma build-time zaleznosc od `VITE_API_URL`. Oznacza to, ze sam deployment rewizji nie wystarczy. Dla nowego obrazu musisz wykonac `docker build` z poprawnym `--build-arg VITE_API_URL=...`.

> **Wazne 3:** Jesli tymczasowo zmienisz labels albo traffic przez `az containerapp ...`, potraktuj to jako zmiane chwilowa. Kolejny deployment Bicep moze nadpisac ten stan.

---

## Szczegolowe kroki

### ETAP 1: Sprawdzenie punktu startowego

#### Krok 1.1 - Zidentyfikuj aplikacje `StoreFrontend`

```bash
RESOURCE_GROUP="rg-samplestore"

FRONTEND_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'ca-frontend')].name | [0]" -o tsv)

echo "$FRONTEND_APP"
```

Powinienes zobaczyc nazwe podobna do:

```text
ca-frontend-<token>
```

#### Krok 1.2 - Sprawdz tryb rewizji i ingress

```bash
az containerapp show \
  -g $RESOURCE_GROUP \
  -n $FRONTEND_APP \
  --query "{name:name, revisionMode:properties.configuration.activeRevisionsMode, ingress:properties.configuration.ingress}" \
  -o json
```

Zwracaj uwage na:

- `activeRevisionsMode`
- publiczny FQDN aplikacji
- aktualne ustawienia ingress

#### Krok 1.3 - Sprawdz aktualna liste rewizji

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o table
```

Jesli aplikacja dziala jeszcze w `Single`, prawdopodobnie zobaczysz jedna rewizje. To jest oczekiwany punkt startowy.

#### Krok 1.4 - Ustal adresy potrzebne do budowania obrazu

Frontend musi byc zbudowany z poprawnym URL do `InventoryApi`:

```bash
ACR_NAME=$(az acr list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
ACR_LOGIN_SERVER=$(az acr show -g $RESOURCE_GROUP -n $ACR_NAME --query loginServer -o tsv)

INVENTORY_FQDN=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'ca-inventory')].properties.configuration.ingress.fqdn | [0]" -o tsv)

INVENTORY_URL="https://$INVENTORY_FQDN"

echo "$ACR_LOGIN_SERVER"
echo "$INVENTORY_URL"
```

Zanotuj te wartosci w notatkach. Beda potrzebne do zbudowania obu obrazow frontendu.

---

### ETAP 2: Przygotowanie wersji `blue` i `green`

#### Krok 2.1 - Zbuduj i wypchnij wersje bazowa `blue`

Najpierw zapisz stabilny punkt odniesienia:

```bash
az acr login -n $ACR_NAME

docker build -f StoreFrontend/Dockerfile \
  --build-arg VITE_API_URL="$INVENTORY_URL" \
  -t $ACR_LOGIN_SERVER/store-frontend:lab03-5-blue \
  StoreFrontend/

docker push $ACR_LOGIN_SERVER/store-frontend:lab03-5-blue
```

> **Dlaczego to robisz?** Chcesz miec jawnie oznaczona wersje produkcyjna `blue`, zamiast polegac na tym, co "akurat teraz" jest wdrozone.

#### Krok 2.2 - Przygotuj widoczna zmiane dla `green`

Zmien `StoreFrontend/src/App.tsx`, aby nowa wersja byla latwa do odroznienia podczas smoke testow. Przykladowy kierunek:

```tsx
function App() {
  return (
    <div className="app">
      <header className="header">
        <p className="deployment-badge">Green candidate</p>
        <h1>Store Frontend</h1>
      </header>
      <main>
        <InventoryList />
      </main>
    </div>
  );
}
```

Jesli chcesz, dodaj tez prosty styl w `StoreFrontend/src/App.css`, np. zielona plakietke w naglowku.

Wazne, aby zmiana byla:

- widoczna w przegladarce
- bezpieczna funkcjonalnie
- latwa do rozpoznania na URL etykiety `green`

#### Krok 2.3 - Zweryfikuj lokalny build frontendu

```bash
cd /home/seba/Repos/aca-workshop/StoreFrontend
npm install
npm run build
cd /home/seba/Repos/aca-workshop
```

#### Krok 2.4 - Zbuduj i wypchnij wersje `green`

```bash
docker build -f StoreFrontend/Dockerfile \
  --build-arg VITE_API_URL="$INVENTORY_URL" \
  -t $ACR_LOGIN_SERVER/store-frontend:lab03-5-green \
  StoreFrontend/

docker push $ACR_LOGIN_SERVER/store-frontend:lab03-5-green
```

Masz teraz dwa jawne tagi:

- `lab03-5-blue`
- `lab03-5-green`

---

### ETAP 3: Rozszerzenie Bicepa dla `StoreFrontend`

`infra/core/host/container-app.bicep` ma juz wsparcie dla rewizji i trafficu. W tym labie rozszerzasz tylko warstwy, ktore wywoluje `StoreFrontend`.

#### Krok 3.1 - Rozszerz `infra/app/store-frontend.bicep`

Dodaj parametry:

```bicep
@description('Optional image tag override for Store Frontend')
param storeFrontendImageTag string = imageTag

@allowed([
  'Single'
  'Multiple'
])
param activeRevisionsMode string = 'Single'

param revisionSuffix string = ''
param traffic array = []
```

Nastepnie przekaz je do modulu `../core/host/container-app.bicep`:

- `imageName: 'store-frontend:${storeFrontendImageTag}'`
- `activeRevisionsMode: activeRevisionsMode`
- `revisionSuffix: revisionSuffix`
- `traffic: traffic`

#### Krok 3.2 - Rozszerz `infra/main.bicep`

Dodaj parametry sterujace rolloutem frontendu:

```bicep
@description('Optional image tag override for Store Frontend')
param storeFrontendImageTag string = imageTag

@allowed([
  'Single'
  'Multiple'
])
@description('Revision mode for Store Frontend')
param storeFrontendActiveRevisionsMode string = 'Single'

@description('Optional revision suffix for Store Frontend')
param storeFrontendRevisionSuffix string = ''

@description('Optional traffic split rules for Store Frontend ingress')
param storeFrontendTraffic array = []
```

I przekaz je do modulu `storeFrontend`.

#### Krok 3.3 - Przygotuj przewidywalne nazwy rewizji

W `infra/main.bicep` dodaj pomocnicze zmienne:

```bicep
var storeFrontendBlueRevisionName = '${storeFrontendName}-blue'
var storeFrontendGreenRevisionName = '${storeFrontendName}-green'
```

Te nazwy przydadza sie przy deklarowaniu traffic split i rollbacku.

#### Krok 3.4 - Przygotuj dwie konfiguracje deploymentu

Potrzebujesz dwoch wariantow:

1. `blue`
   - `storeFrontendImageTag = lab03-5-blue`
   - `storeFrontendActiveRevisionsMode = Multiple`
   - `storeFrontendRevisionSuffix = blue`
   - zachowujesz aktualne tagi pozostalych serwisow bez zmian
   - 100% ruchu na rewizje `blue`

2. `green`
   - `storeFrontendImageTag = lab03-5-green`
   - `storeFrontendActiveRevisionsMode = Multiple`
   - `storeFrontendRevisionSuffix = green`
   - zachowujesz aktualne tagi pozostalych serwisow bez zmian
   - produkcyjny ruch nadal 100% na `blue`
   - rewizja `green` dostaje etykiete do smoke testow

Przykladowy ksztalt traffic rules:

```bicep
[
  {
    revisionName: storeFrontendBlueRevisionName
    label: 'blue'
    weight: 100
  }
  {
    revisionName: storeFrontendGreenRevisionName
    label: 'green'
    weight: 0
  }
]
```

> **Uwaga praktyczna:** Jesli Twoj tenant lub wersja API odrzuci wpis z `weight: 0`, wdroz `green` bez ruchu produkcyjnego i przypnij label `green` pomocniczo poleceniem CLI. Potraktuj to jako obejscie tymczasowe, nie stan docelowy.

---

### ETAP 4: Wdrozenie `blue` i `green`

#### Krok 4.0 - Ustal aktualne tagi pozostalych serwisow

Kazda aplikacja ma teraz osobny parametr tagu w `main.bicep`: `productsApiImageTag`, `inventoryApiImageTag`, `storeFrontendImageTag`. Nie ma juz globalnego `imageTag`, wiec deployment frontendu nie tknie backendow, jesli im nie podasz nowego tagu.

Podaj tylko ten serwis, ktory ma sie zmienic. Pozostale przekaz ze swoimi aktualnymi tagami, zeby Bicep nie zresetowal ich do wartosci domyslnej (`latest`).

Odczytaj aktualne tagi:

```bash
PRODUCTS_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'ca-products')].name | [0]" -o tsv)

INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'ca-inventory')].name | [0]" -o tsv)

CURRENT_PRODUCTS_TAG=$(az containerapp show \
  -g $RESOURCE_GROUP -n $PRODUCTS_APP \
  --query "properties.template.containers[0].image" -o tsv | cut -d: -f2)

CURRENT_INVENTORY_TAG=$(az containerapp show \
  -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.template.containers[0].image" -o tsv | cut -d: -f2)

echo "ProductsApi tag:  $CURRENT_PRODUCTS_TAG"
echo "InventoryApi tag: $CURRENT_INVENTORY_TAG"
```

Zanotuj te wartosci w notatkach. Bedziesz je przekazywac do parametrow `productsApiImageTag` i `inventoryApiImageTag`, zeby backendowe aplikacje pozostaly bez zmian.

#### Krok 4.1 - Wdroz jawna rewizje `blue`

> **Wazne - rewizje sa immutable:** Rewizja z danym suffixem moze istniec tylko raz. Jesli juz wykonales ten krok i widzisz blad `revision with suffix blue already exists`, pominij deployment i przejdz bezposrednio do weryfikacji ponizej. Rewizja `blue` jest juz wdrozona i mozesz isc do Kroku 4.2.

```bash
az deployment sub create \
  --name lab03-5-blue \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters environmentName=samplestore \
  --parameters location=polandcentral \
  --parameters productsApiImageTag=$CURRENT_PRODUCTS_TAG \
  --parameters inventoryApiImageTag=$CURRENT_INVENTORY_TAG \
  --parameters storeFrontendImageTag=lab03-5-blue \
  --parameters storeFrontendActiveRevisionsMode=Multiple \
  --parameters storeFrontendRevisionSuffix=blue
```

Po deploymencie sprawdz rewizje:

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o table
```

#### Krok 4.2 - Wdroz rewizje `green` bez przelaczania produkcji

> **Wazne - format nazw rewizji:** ACA tworzy nazwy rewizji jako `<app-name>**--**<suffix>` (podwojny myslnik). Ustal dokladne nazwy przed deploymentem:
>
> ```bash
> REVISION_BLUE="${FRONTEND_APP}--blue"
> REVISION_GREEN="${FRONTEND_APP}--green"
> echo "Blue:  $REVISION_BLUE"
> echo "Green: $REVISION_GREEN"
> ```

Przekazanie tablicy `storeFrontendTraffic` bezposrednio przez `--parameters` w shellu jest podatne na bledy z cudzystowami i interpretacja JSON. Uzyj pliku parametrow:

```bash
cat > /tmp/lab03-5-green-params.json << EOF
{
  "\$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
  "contentVersion": "1.0.0.0",
  "parameters": {
    "environmentName":                     { "value": "samplestore" },
    "location":                            { "value": "polandcentral" },
    "productsApiImageTag":                 { "value": "$CURRENT_PRODUCTS_TAG" },
    "inventoryApiImageTag":                { "value": "$CURRENT_INVENTORY_TAG" },
    "storeFrontendImageTag":               { "value": "lab03-5-green" },
    "storeFrontendActiveRevisionsMode":    { "value": "Multiple" },
    "storeFrontendRevisionSuffix":         { "value": "green" },
    "storeFrontendTraffic": {
      "value": [
        { "revisionName": "$REVISION_BLUE",  "label": "blue",  "weight": 100 },
        { "revisionName": "$REVISION_GREEN", "label": "green", "weight": 0   }
      ]
    }
  }
}
EOF
```

Sprawdz wizualnie czy nazwy rewizji maja podwojny myslnik (`--`), a potem wdroz:

```bash
az deployment sub create \
  --name lab03-5-green \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @/tmp/lab03-5-green-params.json
```

> **Jesli deployment odrzuci `weight: 0`:** Usun wpis `green` z tablicy `storeFrontendTraffic` w pliku parametrow (zostaw tylko `blue` z `weight: 100`) i wdroz ponownie. Po deploymencie przypisz label `green` recznie przez CLI:
>
> ```bash
> az containerapp revision label add \
>   -g $RESOURCE_GROUP \
>   --app $FRONTEND_APP \
>   --revision $REVISION_GREEN \
>   --label green
> ```

#### Krok 4.3 - Zweryfikuj stan rewizji i traffic

```bash
az containerapp revision list \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o table

az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o json
```

Oczekiwany rezultat:

- rewizja `blue` jest aktywna
- rewizja `green` jest wdrozona
- produkcyjny ruch nadal trafia na `blue`
- label `green` daje Ci izolowany punkt do testow

---

### ETAP 5: Smoke testy, cutover i rollback

#### Krok 5.1 - Pobierz glowne URL aplikacji

```bash
FRONTEND_FQDN=$(az containerapp show \
  -g $RESOURCE_GROUP \
  -n $FRONTEND_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

echo "Main URL: https://$FRONTEND_FQDN"
```

Jesli label URL nie jest widoczny od razu w standardowym `show`, sprawdz wynik:

```bash
az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o json
```

Zanotuj:

- URL produkcyjny
- URL labela `green`

#### Krok 5.2 - Wykonaj smoke testy na `green`

Sprawdz na URL etykiety `green`:

- czy frontend wstaje
- czy widzisz nowy znacznik wersji, np. `Green candidate`
- czy lista inventory laduje dane z `InventoryApi`
- czy nie ma bledow JavaScript w konsoli

Przykladowe testy minimalne:

```bash
curl -I "https://<green-label-url>"
curl -s "https://<green-label-url>" | rg "Green candidate"
```

#### Krok 5.3 - Zweryfikuj zero-downtime ciaglymi requestami

W osobnym terminalu uruchom prosta petle:

```bash
while true; do
  date +"%H:%M:%S"
  curl -s -o /dev/null -w "%{http_code}\n" "https://$FRONTEND_FQDN"
  sleep 1
done
```

Podczas przelaczenia nie powinienes widziec serii `5xx`.

#### Krok 5.4 - Przelacz 100% ruchu na `green`

Docelowy stan:

- `blue -> 0%`
- `green -> 100%`

Mozesz osiagnac to deklaratywnie w Bicep albo tymczasowo przez CLI:

```bash
az containerapp ingress traffic set \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  --revision-weight ${FRONTEND_APP}-blue=0 ${FRONTEND_APP}-green=100
```

Nastepnie sprawdz:

```bash
az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o json
```

#### Krok 5.5 - Zweryfikuj produkcje po cutoverze

Sprawdz:

- glowny URL wyswietla wersje `green`
- brak bledow 5xx w petli testowej
- aplikacja pobiera dane inventory poprawnie

Jesli wszystko jest poprawne, zachowaj `blue` jako failback.

#### Krok 5.6 - Zasymuluj rollback do `blue`

Rollback nie wymaga nowego builda. Wystarczy ponownie przelaczyc ruch:

```bash
az containerapp ingress traffic set \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  --revision-weight ${FRONTEND_APP}-blue=100 ${FRONTEND_APP}-green=0
```

Po rollbacku ponownie sprawdz status:

```bash
az containerapp ingress traffic show \
  --resource-group $RESOURCE_GROUP \
  --name $FRONTEND_APP \
  -o json
```

To jest jedna z glownych zalet modelu blue/green: szybki failback bez przebudowy obrazu.

---

### ETAP 6: Automatyzacja w bash

#### Krok 6.1 - Przygotuj prosty skrypt rollout/rollback

Stworz np. `scripts/blue-green-frontend.sh` z parametrami:

- `deploy-blue`
- `deploy-green`
- `cutover-green`
- `rollback-blue`

Minimalny kierunek:

```bash
#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-}"
RESOURCE_GROUP="rg-samplestore"
LOCATION="polandcentral"

case "$ACTION" in
  deploy-blue)
    echo "TODO: build/push/deploy blue"
    ;;
  deploy-green)
    echo "TODO: build/push/deploy green"
    ;;
  cutover-green)
    echo "TODO: move traffic to green"
    ;;
  rollback-blue)
    echo "TODO: move traffic back to blue"
    ;;
  *)
    echo "Usage: $0 {deploy-blue|deploy-green|cutover-green|rollback-blue}"
    exit 1
    ;;
esac
```

Rozszerz go tak, aby:

- budowal odpowiedni obraz
- wykonywal `az deployment sub create`
- ustawial traffic split
- logowal najwazniejsze URL-e i stan ruchu

#### Krok 6.2 - Zanotuj obserwacje

W notatkach odpowiedz sobie krotko:

- Co odroznia blue/green od canary w ACA?
- Ktore zmiany byly `revision-scope`, a ktore `application-scope`?
- Jak wygladal smoke test na URL labela `green`?
- Czy rollback byl rzeczywiscie szybszy niz ponowny deploy?

#### Krok 6.3 - Przywroc stan docelowy lub wykonaj cleanup

Na koniec zdecyduj:

- zostawic `green 100%` i `blue` jako standby
- albo przywrocic `blue 100%`

Jesli to byla tylko sesja treningowa i chcesz ograniczyc koszty:

```bash
az group delete --name rg-samplestore --yes --no-wait
```

> **Cleanup:** W tym kursie usuwanie zasobow po zakonczonej sesji jest domyslnym modelem pracy PAYG.
