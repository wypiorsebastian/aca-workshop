# Lab 03.1 - Ingress: External, Internal, HTTP i TCP

## Scenariusz

Security review dla SampleStore wykazal, ze aktualna ekspozycja serwisow jest zbyt szeroka:

- `ProductsApi` nie powinien miec ingress w ogole - ma byc serwisem backendowym dostepnym tylko dla innych workloadow w tym samym srodowisku ACA
- `InventoryApi` nie powinien byc publicznie dostepny z internetu - ma byc osiagalny tylko wewnatrz Container Apps Environment
- `StoreFrontend` ma pozostac publicznym punktem wejscia dla uzytkownikow

Masz przygotowac nowa konfiguracje ingress w Azure Container Apps tak, aby odzwierciedlala te wymagania i jednoczesnie dobrze rozumiec roznice miedzy:

- aplikacja bez ingress
- ingress internal
- ingress external
- transportem `http`, `http2` i `tcp`

To jest pierwszy lab, w ktorym przestajesz patrzec na Container App jak na "po prostu kontener z URL-em", a zaczynasz traktowac ingress jako swiadoma decyzje architektoniczna i bezpieczenstwa.

---

## Cel labu

Zmodyfikowac konfiguracje ingress trzech serwisow SampleStore tak, aby tylko frontend byl publiczny, InventoryApi bylo dostepne wewnetrznie w srodowisku ACA, a ProductsApi nie mialo ingress wcale.

---

## Co bede umial po tym labie

- Wyjasnic roznice miedzy aplikacja bez ingress, ingress internal i ingress external w ACA
- Rozpoznac, kiedy serwis powinien miec publiczny URL, a kiedy tylko wewnetrzny dostep
- Rozszerzyc istniejace moduly Bicep o parametry ingress zamiast przepisywac je od zera
- Zweryfikowac konfiguracje ingress przez `az containerapp show` i interpretowac wynik
- Odroznic transport `http`, `http2` i `tcp` oraz wskazac sensowne przypadki uzycia
- Rozumiec, kiedy `allowInsecure` powinno pozostac wylaczone

---

## Krotki opis

W tym labie pracujesz na istniejacej architekturze SampleStore i zmieniasz tylko warstwe ekspozycji ruchu:

1. Analizujesz aktualna konfiguracje i model ruchu
2. Rozszerzasz istniejacy modul `infra/core/host/container-app.bicep`
3. Aktualizujesz konfiguracje aplikacji w `infra/app/*.bicep`
4. Wdrazasz zmiany przez Bicep
5. Weryfikujesz, ktore serwisy sa publiczne, ktore wewnetrzne, a ktore bez ingress
6. Dokumentujesz kiedy uzywa sie `http`, `http2` i `tcp`

Calkowity czas: ~45-60 minut.

---

## Wymagania wstepne

- Uzytkownik przeszedl co najmniej bazowy deployment z `Lab 01.1` lub ma dzialajace srodowisko `rg-samplestore`
- Zalecane: znajomosc wnioskow z Modulu 2 o Container Apps Environment
- Azure CLI z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowanie do Azure: `az account show`
- Katalog roboczy: `/home/seba/Repos/aca-workshop`

> **Wazne:** Ten lab zaklada, ze masz juz wdrozone SampleStore i potrafisz wykonac ponowny deployment infrastruktury. Jesli nie masz aktualnie zasobow w Azure, zacznij od `Lab 01.1`.

---

## Szczegolowe kroki

### ETAP 1: Zrozumienie aktualnego modelu ingress

#### Krok 1.1 - Przypomnienie architektury ruchu

Punktem startowym jest architektura z poprzednich labow:

```text
Internet
  |
  `-- StoreFrontend [external ingress]
        |
        v
     InventoryApi [external ingress]
        |
        v
     ProductsApi [internal ingress]
```

Po tym labie chcesz osiagnac docelowy model:

```text
Internet
  |
  `-- StoreFrontend [external ingress]

Container Apps Environment
  |
  +-- InventoryApi [internal ingress only]
  `-- ProductsApi [no ingress]
```

Kluczowa roznica:

- `StoreFrontend` pozostaje publiczny
- `InventoryApi` nadal ma endpoint sieciowy, ale tylko wewnatrz srodowiska ACA
- `ProductsApi` nie ma endpointu ingress wcale

#### Krok 1.2 - Sprawdzenie aktualnej konfiguracji przez CLI

Najpierw sprawdz aktualny stan:

```bash
RESOURCE_GROUP="rg-samplestore"

az containerapp list -g $RESOURCE_GROUP -o table
```

Dla kazdej aplikacji pobierz sekcje ingress:

```bash
for app in $(az containerapp list -g $RESOURCE_GROUP --query "[].name" -o tsv); do
  echo "=== $app ==="
  az containerapp show -g $RESOURCE_GROUP -n $app \
    --query "{name:name, ingress:properties.configuration.ingress}" -o json
done
```

Zwroc uwage na pola:

- `external`
- `targetPort`
- `transport`
- `allowInsecure`
- `fqdn`

#### Krok 1.3 - Interpretacja stanow ingress

Zapamietaj trzy stany:

1. **Brak ingress**
   Aplikacja nie ma sekcji `ingress`, wiec nie ma routowanego ruchu przychodzacego przez warstwe ingress ACA.

2. **Ingress internal**
   Aplikacja ma ingress, ale `external: false`, wiec nie jest wystawiona publicznie i jest osiagalna tylko wewnatrz srodowiska.

3. **Ingress external**
   Aplikacja ma ingress i `external: true`, wiec dostaje publiczny FQDN.

#### Krok 1.4 - Dlaczego ProductsApi powinno byc bez ingress

W tym scenariuszu `ProductsApi` jest serwisem czysto wewnetrznym. Jesli:

- tylko inne serwisy maja z nim rozmawiac
- nie ma potrzeby wystawiania go przez HTTP gateway
- nie potrzebujesz osobnego URL ani testow end-userowych

to najlepsza decyzja to **brak ingress**, a nie tylko `external: false`.

To upraszcza powierzchnie ekspozycji i eliminuje pokuse traktowania serwisu jako osobnego punktu wejsciowego.

---

### ETAP 2: Analiza i rozszerzenie Bicepa

#### Krok 2.1 - Przeglad aktualnego modulu generycznego

Otworz:

- `infra/core/host/container-app.bicep`
- `infra/app/products-api.bicep`
- `infra/app/inventory-api.bicep`
- `infra/app/store-frontend.bicep`

Twoim celem jest **rozszerzenie istniejacego modulu**, nie przepisanie go od nowa.

#### Krok 2.2 - Zaprojektowanie parametrow ingress

W module generycznym warto wydzielic co najmniej nastepujace parametry:

```bicep
param ingressEnabled bool = true
param ingressExternal bool = true
param ingressTargetPort int = 8080
param ingressTransport string = 'http'
param allowInsecure bool = false
```

Dzieki temu:

- frontend moze miec `ingressEnabled: true` i `ingressExternal: true`
- inventory moze miec `ingressEnabled: true` i `ingressExternal: false`
- products moze miec `ingressEnabled: false`

#### Krok 2.3 - Warunkowe wlaczenie sekcji ingress

W `container-app.bicep` sekcja `configuration.ingress` powinna byc tworzona tylko wtedy, gdy `ingressEnabled` jest `true`.

Podejscie, do ktorego dazysz:

```bicep
configuration: {
  ingress: ingressEnabled ? {
    external: ingressExternal
    targetPort: ingressTargetPort
    transport: ingressTransport
    allowInsecure: allowInsecure
  } : null
}
```

> **Uwaga praktyczna:** Dokladny zapis moze zalezec od obecnej struktury modulu i wersji API w Bicep. Najwazniejsza idea jest taka, by `ProductsApi` nie dostawalo sekcji ingress w ogole.

#### Krok 2.4 - Konfiguracja docelowa dla SampleStore

Docelowo ustaw:

- `StoreFrontend`
  - `ingressEnabled: true`
  - `ingressExternal: true`
  - `ingressTransport: 'http'`
  - `allowInsecure: false`

- `InventoryApi`
  - `ingressEnabled: true`
  - `ingressExternal: false`
  - `ingressTransport: 'http'`
  - `allowInsecure: false`

- `ProductsApi`
  - `ingressEnabled: false`

#### Krok 2.5 - Gdzie ma sens `http2` i `tcp`

SampleStore pozostaje aplikacja HTTP, ale ten lab ma nauczyc cie rozroznienia transportow:

- `http`
  Dla klasycznych API i frontendu HTTP/HTTPS.

- `http2`
  Przydatne dla gRPC lub scenariuszy wymagajacych HTTP/2.

- `tcp`
  Dla workloadow nie-HTTP, np. niestandardowy protokol binarny albo serwis, ktory nie korzysta z HTTP semantics.

W tym konkretnym labie nie przelaczasz SampleStore na `tcp`, bo aplikacja jest webowa. Masz jednak umiec wyjasnic, **dlaczego TCP to inny model ekspozycji niz HTTP ingress**.

---

### ETAP 3: Implementacja zmian

#### Krok 3.1 - Zmiana modulu `container-app.bicep`

Rozszerz generyczny modul o parametry ingress oraz warunkowe tworzenie sekcji ingress.

Zadbaj o to, aby:

- stare zachowanie pozostalo domyslnie kompatybilne
- brak ingress byl swiadoma opcja konfiguracyjna
- `allowInsecure` domyslnie pozostawal `false`

#### Krok 3.2 - Zmiana konfiguracji `products-api.bicep`

Wylacz ingress dla `ProductsApi`.

Po tej zmianie aplikacja:

- nie powinna miec publicznego FQDN
- nie powinna miec nawet internal ingress endpointu przez warstwe ingress ACA

#### Krok 3.3 - Zmiana konfiguracji `inventory-api.bicep`

Ustaw ingress jako wewnetrzny:

- ingress wlaczony
- `external: false`
- transport `http`

To oznacza, ze frontend publiczny nie powinien juz odpytywac go bezposrednio z internetu. W praktyce taka architektura jest sygnalem, ze w kolejnym kroku potrzebujesz dodatkowej warstwy edge lub routingu.

#### Krok 3.4 - Zmiana konfiguracji `store-frontend.bicep`

Frontend pozostaje jedyna aplikacja z publicznym ingress.

Sprawdz, czy:

- `external: true`
- `allowInsecure: false`
- port docelowy odpowiada konfiguracji nginx

---

### ETAP 4: Wdrozenie zmian

#### Krok 4.1 - Walidacja Bicepa przed deployem

Uruchom szybka walidacje:

```bash
az bicep build --file infra/main.bicep
```

Jesli masz osobny mechanizm walidacji lub deployment what-if, mozesz tez uzyc:

```bash
az deployment sub what-if \
  --location polandcentral \
  --name samplestore-ingress-preview \
  --template-file infra/main.bicep \
  --parameters @infra/main.parameters.json
```

#### Krok 4.2 - Wdrozenie

Poniewaz zmieniasz konfiguracje platformowa, a nie kod aplikacji, mozesz uzyc istniejacego tagu obrazow albo nowego, np.:

```bash
chmod +x deploy.sh
./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab03-1"
```

> **Wazne:** Jesli obrazy z tagiem `lab03-1` nie istnieja jeszcze w ACR, uzyj tagu ktory juz masz dostepny albo pozwol `deploy.sh` zbudowac i wypchnac obrazy. Najwazniejsza zmiana w tym labie dotyczy ingress, nie kodu aplikacji.

---

### ETAP 5: Weryfikacja po wdrozeniu

#### Krok 5.1 - Sprawdzenie frontendu

Frontend powinien nadal byc publiczny:

```bash
FRONTEND_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'frontend')].name" -o tsv)

az containerapp show -g $RESOURCE_GROUP -n $FRONTEND_APP \
  --query "{name:name, ingress:properties.configuration.ingress, latestRevision:properties.latestRevisionName}" -o json
```

Oczekujesz:

- `external: true`
- niepusty `fqdn`
- transport HTTP

#### Krok 5.2 - Sprawdzenie InventoryApi

```bash
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'inventory')].name" -o tsv)

az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "{name:name, ingress:properties.configuration.ingress}" -o json
```

Oczekujesz:

- ingress istnieje
- `external: false`
- brak publicznej ekspozycji porownywalnej z frontendem

#### Krok 5.3 - Sprawdzenie ProductsApi

```bash
PRODUCTS_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'products')].name" -o tsv)

az containerapp show -g $RESOURCE_GROUP -n $PRODUCTS_APP \
  --query "{name:name, ingress:properties.configuration.ingress}" -o json
```

Oczekujesz:

- `ingress` jest `null` albo nie zawiera skonfigurowanej ekspozycji

#### Krok 5.4 - Weryfikacja zachowania funkcjonalnego

Sprawdz publiczny frontend:

```bash
FRONTEND_FQDN=$(az containerapp show -g $RESOURCE_GROUP -n $FRONTEND_APP --query "properties.configuration.ingress.fqdn" -o tsv)
curl -I "https://$FRONTEND_FQDN"
```

Sprawdz, ze InventoryApi nie jest juz publicznym punktem wejscia dla przegladarki lub prostego ruchu z internetu tak jak w poprzedniej konfiguracji.

#### Krok 5.5 - Wnioski architektoniczne

Po tej zmianie frontend nadal jest publiczny, ale backend API nie musi byc publiczne. To prowadzi do waznego pytania:

**Jak frontend ma teraz rozmawiac z InventoryApi?**

Mozliwe odpowiedzi w architekturze enterprise:

- przez reverse proxy w frontendzie
- przez wspolny gateway
- przez path-based routing
- przez App Gateway lub Front Door

To naturalne przejscie do kolejnych labow o routingu i edge.

---

### ETAP 6: Podsumowanie wiedzy o transporcie

#### Krok 6.1 - HTTP vs HTTP/2 vs TCP

Zapisz do notatek:

| Transport | Kiedy uzywac | Co daje |
|-----------|--------------|---------|
| `http` | klasyczne REST API, frontend | najprostszy model webowy |
| `http2` | gRPC, nowoczesne protokoly nad HTTP/2 | multiplexing, lepsze wsparcie dla gRPC |
| `tcp` | workloady nie-HTTP | surowe polaczenie na porcie, bez semantyki HTTP |

#### Krok 6.2 - Kiedy aplikacja nie powinna miec ingress

Brak ingress ma sens gdy:

- workload jest uruchamiany tylko jako worker lub backend helper
- ruch przychodzi wylacznie przez inny serwis
- nie potrzebujesz endpointu publicznego ani nawet wewnetrznego HTTP ingress
- chcesz maksymalnie ograniczyc powierzchnie ekspozycji

---

## Cleanup

Po zakonczeniu sesji usun zasoby, jesli nie beda Ci dalej potrzebne:

```bash
az group delete --name rg-samplestore --yes --no-wait
```

Jesli planujesz od razu przejsc do kolejnego labu z tego samego modulu, mozesz tymczasowo zostawic zasoby, ale pamietaj, ze generuja koszt.

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Rozumiesz trzy podstawowe modele ekspozycji aplikacji w ACA
- Potrafisz swiadomie decydowac, ktory serwis ma byc publiczny, wewnetrzny albo bez ingress
- Umiesz rozszerzyc istniejacy Bicep o parametry ingress bez psucia calej struktury projektu
- Wiesz, kiedy transport `tcp` ma sens, nawet jesli SampleStore pozostaje aplikacja HTTP
- Widzisz, ze decyzja o ingress to nie detal techniczny, tylko element architektury i bezpieczenstwa

---

## Materialy do dalszej nauki

- [Ingress in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/ingress-overview)
- [Networking in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/networking)
- [Azure Container Apps Bicep examples](https://learn.microsoft.com/en-us/azure/container-apps/azure-resource-manager-api-spec)

---

## Nastepny lab

-> [Lab 03.2 - CORS, IP Restrictions i Session Affinity](./lab03-2-cors-ip-session.md)

---

*Czas wykonania: ~45-60 minut | Koszt: niski, jesli korzystasz z istniejacych zasobow | Cleanup: zalecany po zakonczeniu sesji*
