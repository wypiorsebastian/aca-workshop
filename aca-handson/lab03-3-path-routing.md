# Lab 03.3 - Path-Based Routing (Rule-Based Routing)

## Scenariusz

Firma chce uproscic ekspozycje SampleStore. Zamiast utrzymywac osobne URL-e dla frontendu i API, architekt platformy chce jeden zewnetrzny punkt wejscia dla calej aplikacji.

Docelowy model ma wygladac tak:

- requesty do `/api/products/*` trafiaja do `ProductsApi`
- requesty do `/api/inventory/*` trafiaja do `InventoryApi`
- pozostaly ruch, w tym `/`, trafia do `StoreFrontend`

To oznacza, ze przestajesz myslec o ingressie tylko jako "URL per aplikacja", a zaczynasz myslec o nim jak o warstwie routingu HTTP na poziomie srodowiska ACA.

W tym labie:

- poznasz mechanizm rule-based routing w Azure Container Apps
- rozszerzysz Bicep o konfiguracje tras na poziomie managed environment
- skonfigurujesz jeden punkt wejscia z routingiem po sciezce
- przetestujesz, jak ruch jest dystrybuowany miedzy frontend i backendy

> **Wazne:** Rule-based routing / HTTP route config w ACA jest funkcjonalnoscia rozwijana przez platforme i moze wymagac preview API. W tym labie swiadomie pracujesz na tej warstwie jako elemencie nauki platformy.

---

## Cel labu

Skonfigurowac path-based routing w Azure Container Apps tak, aby jeden publiczny endpoint kierowal ruch do `StoreFrontend`, `InventoryApi` i `ProductsApi` na podstawie sciezki URL.

---

## Co bede umial po tym labie

- Wyjasnic, czym jest rule-based routing w ACA i czym rozni sie od klasycznego "jeden URL na aplikacje"
- Rozszerzyc Bicep o konfiguracje tras HTTP na poziomie managed environment
- Skonfigurowac reguly routingu po sciezce dla `/api/products`, `/api/inventory` i `/`
- Zrozumiec role `prefixRewrite` i kiedy jest potrzebny
- Zweryfikowac zachowanie routingu przez `curl` i `az containerapp show`
- Rozroznic ACA HTTP Routes od Application Gateway i Azure Front Door

---

## Krotki opis

Lab sklada sie z pieciu etapow:

1. Sprawdzasz punkt startowy i aktualna ekspozycje aplikacji
2. Ustalasz docelowy model routingu i wymagane backendy
3. Rozszerzasz Bicep o route config na poziomie srodowiska ACA
4. Wdrazasz routing i testujesz kazda sciezke
5. Interpretujesz kompromisy architektoniczne i ograniczenia podejscia

Calkowity czas: ~45-60 minut.

---

## Wymagania wstepne

- Wdrozone srodowisko SampleStore w `rg-samplestore`
- Zaliczony `Lab 01.1` albo rownowazny deployment wykonany przez `deploy.sh`
- Azure CLI z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowanie do Azure: `az account show`
- Katalog roboczy: `/home/seba/Repos/aca-workshop`

> **Wazne:** Jesli po `Lab 03.1` wylaczyles ingress dla `ProductsApi`, to w tym labie mozesz potrzebowac przywrocic mu przynajmniej wewnetrzny model routowalny HTTP, aby route config mial prawidlowy backend do obslugi `/api/products/*`.

> **Wazne 2:** Jesli wykonales `Lab 03.2` i masz wlaczone restrykcje IP lub bardzo waski CORS, wez to pod uwage podczas testow, bo moga one wygladac jak problem z routingiem, chociaz dotyczace sa polityk ingressu.

---

## Szczegolowe kroki

### ETAP 1: Sprawdzenie punktu startowego

#### Krok 1.1 - Zidentyfikuj aktualne aplikacje i URL-e

Na poczatku sprawdz, jakie aplikacje sa wdrozone:

```bash
RESOURCE_GROUP="rg-samplestore"

az containerapp list -g $RESOURCE_GROUP -o table
```

Zapisz nazwy:

- `StoreFrontend`
- `InventoryApi`
- `ProductsApi`

#### Krok 1.2 - Sprawdz biezacy model ingress

Pobierz konfiguracje ingress dla wszystkich trzech aplikacji:

```bash
for app in $(az containerapp list -g $RESOURCE_GROUP --query "[].name" -o tsv); do
  echo "=== $app ==="
  az containerapp show -g $RESOURCE_GROUP -n $app \
    --query "{name:name, ingress:properties.configuration.ingress}" -o json
done
```

Zwroc uwage:

- ktore aplikacje sa publiczne
- ktore maja ingress wewnetrzny
- czy `ProductsApi` nadal nie ma ingress wcale

#### Krok 1.3 - Ustal stan wyjsciowy dla `ProductsApi`

Jesli `ProductsApi` po `Lab 03.1` ma nadal `ingress: null`, zanotuj to.

W praktyce:

- path-based routing potrzebuje backendu, do ktorego moze przekierowac request
- jesli `ProductsApi` nie ma zadnego routowalnego punktu HTTP, nie bedzie dobrym celem dla trasy `/api/products/*`

W tym labie rozwazysz, czy:

- przywrocic mu internal ingress
- albo inaczej przygotowac backend do obslugi route config

---

### ETAP 2: Zrozumienie modelu rule-based routing

#### Krok 2.1 - Zdefiniuj docelowy model URL

Docelowo chcesz miec jeden zewnetrzny adres, np.:

```text
https://<shared-endpoint>/
```

i routing:

- `/api/products` -> `ProductsApi`
- `/api/inventory` -> `InventoryApi`
- `/` -> `StoreFrontend`

#### Krok 2.2 - Zrozum role `prefixRewrite`

Jesli frontend lub backend oczekuje innej sciezki niz ta, ktora przychodzi na wejsciu, mozesz potrzebowac `prefixRewrite`.

Przyklad:

- klient wywoluje `/api/inventory`
- backend `InventoryApi` wystawia endpoint `/inventory`

Wtedy route config moze:

- dopasowac `/api/inventory`
- przepisac prefix do `/inventory`

To samo dotyczy `ProductsApi` i `/products`.

#### Krok 2.3 - Rozroznij trzy poziomy odpowiedzialnosci

W tym labie dobrze rozrozniac:

1. **Container App ingress**
   Definiuje, czy aplikacja jest routowalna i jak przyjmuje ruch.

2. **Managed Environment route config**
   Decyduje, dokad wyslac request na podstawie sciezki.

3. **Kod aplikacji**
   Oczekuje konkretnych endpointow, np. `/inventory` albo `/products`.

---

### ETAP 3: Rozszerzenie Bicepa

#### Krok 3.1 - Zlokalizuj miejsce dla route config

Przejrzyj:

- `infra/core/host/container-apps-environment.bicep`
- `infra/main.bicep`

Path-based routing w tym scenariuszu bedziesz modelowac na poziomie managed environment, a nie per aplikacja.

#### Krok 3.2 - Przygotuj parametry tras

Przyjmij model, w ktorym route config ma co najmniej trzy reguly:

- dla `/api/products`
- dla `/api/inventory`
- dla `/`

W praktyce warto opisac je jako tablice obiektow lub jawnie jako trzy osobne wpisy.

#### Krok 3.3 - Ustal targety backendowe

Przykladowa logika:

- `/api/products` -> `ProductsApi`
- `/api/inventory` -> `InventoryApi`
- `/` -> `StoreFrontend`

Jesli backendy oczekuja endpointow bez `/api`, dodaj `prefixRewrite`.

Przykladowo:

- `/api/products` moze byc rewrite do `/products`
- `/api/inventory` moze byc rewrite do `/inventory`

#### Krok 3.4 - Uporzadkuj stan `ProductsApi`

Jesli `ProductsApi` ma obecnie brak ingress, zanotuj decyzje projektowa:

- w tym labie przywracasz mu wewnetrzny routowalny endpoint HTTP
- ale nie robisz go publicznym

To jest wazne rozroznienie:

- publiczny punkt wejscia jest jeden
- backend nadal moze byc tylko wewnetrznym celem routingu

#### Krok 3.5 - Kolejnosc regul ma znaczenie

Pamietaj:

- bardziej specyficzne sciezki powinny byc zdefiniowane przed catch-all
- `/api/products` i `/api/inventory` musza byc przed `/`

W przeciwnym razie ruch zostanie zlapany przez frontend.

---

### ETAP 4: Wdrozenie zmian

#### Krok 4.1 - Zweryfikuj Bicep przed deploymentem

Uruchom:

```bash
az bicep build --file infra/main.bicep
```

Jesli chcesz zobaczyc przewidywany diff:

```bash
az deployment sub what-if \
  --location polandcentral \
  --name samplestore-routing-preview \
  --template-file infra/main.bicep \
  --parameters @infra/main.parameters.json
```

#### Krok 4.2 - Wdroz routing

Jesli nie zmieniales kodu aplikacji ani obrazow, wdrazaj tylko Bicep z istniejacym tagiem obrazow i bez placeholdera:

```bash
az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters environmentName="samplestore" location="polandcentral" \
  --parameters productsApiImageTag="latest" inventoryApiImageTag="latest" storeFrontendImageTag="latest" \
  --parameters usePlaceholderImage=false \
  --name "samplestore-routing-$(date +%Y%m%d-%H%M%S)"
```

> **Wazne:** Uzyj tagu obrazow, ktory rzeczywiscie istnieje w ACR. Nie uruchamiaj tej operacji tak, by przypadkiem zostac na placeholder image.

---

### ETAP 5: Weryfikacja routingu

#### Krok 5.1 - Sprawdz aktualny punkt wejscia

Pobierz publiczny endpoint, ktory ma obslugiwac routing:

```bash
FRONTEND_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'frontend')].name | [0]" -o tsv)

SHARED_FQDN=$(az containerapp show -g $RESOURCE_GROUP -n $FRONTEND_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

echo "$SHARED_FQDN"
```

> W zaleznosci od implementacji route config, wspolny punkt wejscia moze byc zwiazany z istniejacym frontendem lub z definicja srodowiskowa. Najwazniejsze jest to, by testowac jeden publiczny adres.

#### Krok 5.2 - Przetestuj frontend

```bash
curl -I "https://$SHARED_FQDN/"
```

Oczekujesz poprawnej odpowiedzi dla frontendu.

#### Krok 5.3 - Przetestuj routing do `InventoryApi`

```bash
curl -i "https://$SHARED_FQDN/api/inventory"
```

Zwroc uwage:

- czy request trafia do backendu
- czy rewrite daje oczekiwany endpoint
- czy nie blokuje Cie poprzednia polityka CORS / IP restriction

#### Krok 5.4 - Przetestuj routing do `ProductsApi`

```bash
curl -i "https://$SHARED_FQDN/api/products"
```

Jesli request nie dziala:

- sprawdz, czy `ProductsApi` jest poprawnym celem routingu
- sprawdz, czy ma odpowiedni model HTTP dla tej trasy
- sprawdz, czy rewrite jest zgodny z endpointami backendu

#### Krok 5.5 - Sprawdz catch-all

Sprawdz, czy ruch nie-API dalej trafia do frontendu:

```bash
curl -I "https://$SHARED_FQDN/some-random-path"
```

Jesli frontend jest SPA, odpowiedz moze nadal prowadzic do `index.html`.

---

### ETAP 6: Interpretacja architektoniczna

#### Krok 6.1 - Kiedy ACA HTTP Routes ma sens

To podejscie ma sens, gdy:

- chcesz uproscic liczbe publicznych punktow wejscia
- masz prosty routing po sciezce
- chcesz cwiczyc routing wewnatrz ACA bez dokładania osobnego gatewaya

#### Krok 6.2 - Kiedy lepiej uzyc czegos innego

W bardziej produkcyjnych scenariuszach lepsze moga byc:

- Application Gateway
- Azure Front Door
- reverse proxy kontrolowane przez Ciebie

Powody:

- bardziej rozbudowane polityki L7
- WAF
- TLS i domeny custom
- centralny edge dla wielu aplikacji

#### Krok 6.3 - Co zapamietac

- path-based routing upraszcza ekspozycje aplikacji
- bardziej specyficzne reguly musza byc przed catch-all
- rewrite czesto jest konieczny, bo backend nie zna zewnetrznej sciezki
- internal backend nadal moze byc ukryty za jednym publicznym punktem wejscia

---

## Cleanup

Po zakonczeniu sesji usun zasoby, jesli nie beda dalej potrzebne:

```bash
az group delete --name rg-samplestore --yes --no-wait
```

Jesli planujesz od razu przejsc do kolejnych labow z tego modulu, mozesz tymczasowo zostawic zasoby, ale pamietaj o kosztach.

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Rozumiesz, jak ACA moze routowac ruch po sciezce URL
- Potrafisz przygotowac jeden punkt wejscia dla wielu aplikacji
- Wiesz, kiedy potrzebny jest `prefixRewrite`
- Potrafisz rozroznic routing w ACA od klasycznych gatewayow typu App Gateway i Front Door
- Rozumiesz kompromisy miedzy prostota jednego endpointu a zlozonoscia konfiguracji backendow

---

## Materialy do dalszej nauki

- [Use rule-based routing in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/rule-based-routing)
- [Ingress in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/ingress-overview)
- [Networking in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/networking)

---

## Nastepny lab

-> [Lab 03.4 - Rewizje: Single vs Multiple Mode, Labels i Traffic Splitting](./lab03-4-revisions-traffic.md)

---

*Czas wykonania: ~45-60 minut | Koszt: niski, jesli korzystasz z istniejacych zasobow | Cleanup: zalecany po zakonczeniu sesji*
