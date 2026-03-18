# Lab 03.2 - CORS, IP Restrictions i Session Affinity

## Scenariusz

Frontend SampleStore jest teraz serwowany z domeny `store.contoso.com`. Security team wymaga, aby:

1. `InventoryApi` akceptowalo ruch cross-origin tylko z tej jednej domeny
2. Publiczny dostep do `InventoryApi` byl ograniczony do zaufanych adresow IP i sieci CIDR
3. Uzytkownik sklepu trafial na te sama replike backendu podczas serii kolejnych requestow HTTP

To oznacza, ze samo ustawienie `external: true` nie wystarcza. Musisz potraktowac ingress jako warstwe bezpieczenstwa i polityki ruchu:

- CORS ogranicza, kto moze wywolac API z przegladarki
- IP restrictions ograniczaja, skad mozna polaczyc sie do endpointu
- sticky sessions stabilizuja zachowanie aplikacji stanowych lub polstanowych

W tym labie nie budujesz nowej architektury od zera. Rozszerzasz istniejace moduly Bicep tak, aby `InventoryApi` mialo publiczny ingress, ale pod kontrola i z dodatkowymi politykami.

---

## Cel labu

Skonfigurowac `InventoryApi` w Azure Container Apps tak, aby mialo scisly CORS, restrykcje IP oraz wlaczona session affinity przy zachowaniu wdrozenia przez Bicep.

---

## Co bede umial po tym labie

- Wyjasnic roznice miedzy CORS, IP restrictions i sticky sessions w kontekscie ACA
- Rozszerzyc generyczny modul `infra/core/host/container-app.bicep` o dodatkowe ustawienia ingress
- Skonfigurowac `corsPolicy` dla whitelisty originow zamiast dopuszczania `*`
- Dodac `ipSecurityRestrictions` i rozumiec kolejnosc oraz sens regul allow/deny
- Wlaczyc `stickySessions.affinity = 'sticky'` i wiedziec, kiedy to ma sens
- Zweryfikowac konfiguracje przez `az containerapp show` i testy `curl`
- Rozpoznac ograniczenia sticky sessions w aplikacji skalowanej i wielorewizyjnej

---

## Krotki opis

Lab sklada sie z pieciu etapow:

1. Sprawdzasz aktualny stan ingress i przygotowujesz bezpieczny punkt startowy
2. Rozszerzasz modul generyczny Bicep o CORS, restrykcje IP i sticky sessions
3. Konfigurujesz `InventoryApi` jako publiczny endpoint z whitelistami
4. Wdrazasz zmiany i testujesz CORS oraz restrykcje IP
5. Weryfikujesz session affinity i interpretujesz kompromisy architektoniczne

Calkowity czas: ~45-60 minut.

---

## Wymagania wstepne

- Wdrozone srodowisko SampleStore w `rg-samplestore`
- Zaliczony `Lab 01.1` albo rownowazny deployment wykonany przez `deploy.sh`
- Azure CLI z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowanie do Azure: `az account show`
- Katalog roboczy: `/home/seba/Repos/aca-workshop`

> **Wazne:** Jesli wykonales wczesniej `Lab 03.1`, to bardzo mozliwe, ze `InventoryApi` ma teraz `external: false`. W tym labie swiadomie przywrocisz publiczny ingress dla `InventoryApi`, ale od razu zabezpieczysz go przez CORS i ograniczenia IP.

> **Wazne 2:** Zanim wdrozysz restrykcje IP, dopisz do allowlisty swoj aktualny publiczny adres IP w notacji `/32`. W przeciwnym razie mozesz sam odciac sobie dostep testowy do API.

---

## Szczegolowe kroki

### ETAP 1: Sprawdzenie punktu startowego

#### Krok 1.1 - Zweryfikuj stan aplikacji i ingress

Najpierw sprawdz aktualny stan:

```bash
RESOURCE_GROUP="rg-samplestore"

az containerapp list -g $RESOURCE_GROUP -o table
```

Nastepnie pobierz tylko najwazniejsze informacje dla `InventoryApi`:

```bash
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'inventory')].name | [0]" -o tsv)

az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "{
    name:name,
    external:properties.configuration.ingress.external,
    targetPort:properties.configuration.ingress.targetPort,
    transport:properties.configuration.ingress.transport,
    cors:properties.configuration.ingress.corsPolicy,
    ipRules:properties.configuration.ingress.ipSecurityRestrictions,
    sticky:properties.configuration.ingress.stickySessions,
    fqdn:properties.configuration.ingress.fqdn
  }" -o json
```

Jesli `external` ma wartosc `false`, to jest to spodziewane po `Lab 03.1`. W tym labie zmienisz ten stan na publiczny ingress, ale tylko dla precyzyjnie dopuszczonych przypadkow.

#### Krok 1.2 - Ustal aktualny publiczny IP swojej stacji

Pobierz swoj publiczny adres IP:

```bash
CURRENT_PUBLIC_IP=$(curl -s https://api.ipify.org)
echo "$CURRENT_PUBLIC_IP"
```

Zanotuj go jako `CURRENT_PUBLIC_IP/32`. Ta wartosc bedzie potrzebna do testowej allowlisty.

#### Krok 1.3 - Przypomnij sobie roznice miedzy trzema warstwami kontroli

W tym labie konfigurujesz trzy rozne mechanizmy:

1. **CORS**
   Ogranicza wywolania z przegladarki na podstawie naglowka `Origin`. To nie jest kontrola sieciowa.

2. **IP restrictions**
   Ograniczaja, kto moze nawiazac polaczenie do endpointu na poziomie adresu IP.

3. **Sticky sessions**
   Utrzymuja kolejne requesty klienta na tej samej replice przez cookie ustawiane przez ingress ACA.

To trzy rozne problemy i nie nalezy ich mylic.

---

### ETAP 2: Rozszerzenie modulu Bicep

#### Krok 2.1 - Otworz pliki do modyfikacji

Pracujesz glownie w tych plikach:

- `infra/core/host/container-app.bicep`
- `infra/app/inventory-api.bicep`
- opcjonalnie `infra/main.bicep`, jesli chcesz wypchnac nowe wartosci przez parametry wyzszego poziomu

Twoim celem jest znow **rozszerzenie istniejacego modulu**, a nie napisanie go od nowa.

#### Krok 2.2 - Dodaj nowe parametry ingress do modulu generycznego

W `infra/core/host/container-app.bicep` dodaj parametry opisujace:

```bicep
param corsAllowedOrigins array = []
param corsAllowedMethods array = []
param corsAllowedHeaders array = []
param corsExposeHeaders array = []
param corsAllowCredentials bool = false
param corsMaxAge int = 0

param ipSecurityRestrictions array = []

@allowed([
  'none'
  'sticky'
])
param stickySessionAffinity string = 'none'
```

To podejscie pozwala Ci:

- nie wymuszac CORS na kazdej aplikacji
- nie wymuszac restrykcji IP na kazdej aplikacji
- wlaczac sticky sessions tylko tam, gdzie to ma sens

#### Krok 2.3 - Rozszerz obiekt `configuration.ingress`

W sekcji `properties.configuration.ingress` dodaj kolejne elementy polityki ingress:

```bicep
ingress: ingressEnabled ? {
  external: ingressExternal
  targetPort: ingressTargetPort
  transport: ingressTransport
  allowInsecure: allowInsecure
  corsPolicy: empty(corsAllowedOrigins) ? null : {
    allowedOrigins: corsAllowedOrigins
    allowedMethods: corsAllowedMethods
    allowedHeaders: corsAllowedHeaders
    exposeHeaders: corsExposeHeaders
    allowCredentials: corsAllowCredentials
    maxAge: corsMaxAge
  }
  ipSecurityRestrictions: ipSecurityRestrictions
  stickySessions: stickySessionAffinity == 'sticky' ? {
    affinity: stickySessionAffinity
  } : null
} : null
```

> **Uwaga praktyczna:** Najwazniejsze jest zachowanie docelowej semantyki. Jesli musisz lekko dopasowac zapis do aktualnej struktury pliku lub walidacji Bicep, zrob to bez przepisywania modulu od zera.

#### Krok 2.4 - Skonfiguruj `InventoryApi` jako publiczny endpoint z whitelistami

W `infra/app/inventory-api.bicep` ustaw:

- `ingressEnabled: true`
- `ingressExternal: true`
- `ingressTransport: 'http'`
- `allowInsecure: false`

Nastepnie dodaj konfiguracje CORS:

```bicep
corsAllowedOrigins: [
  'https://store.contoso.com'
]
corsAllowedMethods: [
  'GET'
  'POST'
  'OPTIONS'
]
corsAllowedHeaders: [
  'content-type'
  'authorization'
]
corsExposeHeaders: []
corsAllowCredentials: false
corsMaxAge: 3600
```

Dodaj tez przykladowe restrykcje IP. Minimalny zestaw do bezpiecznego testu:

```bicep
ipSecurityRestrictions: [
  {
    name: 'allow-current-workstation'
    description: 'Tymczasowy dostep testowy z aktualnej stacji'
    ipAddressRange: '<TU_WSTAW_CURRENT_PUBLIC_IP>/32'
    action: 'Allow'
  }
]
stickySessionAffinity: 'sticky'
```

Jesli chcesz odwzorowac scenariusz bardziej realistycznie, dopisz kolejne reguly `Allow` dla znanych zakresow biurowych lub reverse proxy. W praktyce w ACA najbezpieczniej myslec o tej konfiguracji jako o allowliscie.

#### Krok 2.5 - Zastanow sie, gdzie trzymac wartosci zmienne dla labu

Masz dwa sensowne warianty:

1. Na potrzeby labu wpisac wartosci bezposrednio w `infra/app/inventory-api.bicep`
2. Przeniesc je wyzej do `infra/main.bicep` i parametrow, jesli chcesz potem latwo zmieniac je per srodowisko

W tym kursie oba podejscia sa akceptowalne. Jesli dopiero uczysz sie modelu ingress ACA, pierwsza opcja jest prostsza i szybsza.

---

### ETAP 3: Wdrozenie zmian

#### Krok 3.1 - Uruchom deployment z nowym tagiem

Wykonaj pelny deployment:

```bash
chmod +x deploy.sh

./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab03-2"
```

Po wdrozeniu zapisz URL `InventoryApi`:

```bash
INVENTORY_URL=$(az deployment sub show \
  --name main \
  --query "properties.outputs.INVENTORY_API_URL.value" -o tsv 2>/dev/null)

echo "$INVENTORY_URL"
```

Jesli powyzszy output jest pusty, pobierz URL bezposrednio z aplikacji:

```bash
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name, 'inventory')].name | [0]" -o tsv)

INVENTORY_URL="https://$(az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP --query properties.configuration.ingress.fqdn -o tsv)"
echo "$INVENTORY_URL"
```

#### Krok 3.2 - Zweryfikuj konfiguracje ingress po deploymencie

```bash
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.configuration.ingress" -o json
```

Sprawdz, czy widzisz:

- `external: true`
- `corsPolicy`
- `ipSecurityRestrictions`
- `stickySessions`

---

### ETAP 4: Weryfikacja CORS i IP restrictions

#### Krok 4.1 - Sprawdz dozwolony origin

Wyslij preflight request dla poprawnej domeny:

```bash
curl -i -X OPTIONS "$INVENTORY_URL/inventory" \
  -H "Origin: https://store.contoso.com" \
  -H "Access-Control-Request-Method: GET"
```

Szukaj w odpowiedzi naglowkow podobnych do:

- `access-control-allow-origin: https://store.contoso.com`
- `access-control-allow-methods`

#### Krok 4.2 - Sprawdz niedozwolony origin

Powtorz test dla domeny spoza whitelisty:

```bash
curl -i -X OPTIONS "$INVENTORY_URL/inventory" \
  -H "Origin: https://evil.contoso.net" \
  -H "Access-Control-Request-Method: GET"
```

Interpretacja:

- brak `access-control-allow-origin` oznacza, ze CORS nie dopuszcza tej domeny
- sam status HTTP nie zawsze wystarczy do interpretacji, bo CORS to glownie polityka przegladarki i naglowkow

#### Krok 4.3 - Sprawdz dostep z adresu dozwolonego

Jesli Twoj aktualny publiczny IP jest na allowliscie, request powinien przejsc:

```bash
curl -i "$INVENTORY_URL/health"
```

#### Krok 4.4 - Zweryfikuj blokade dla adresu spoza allowlisty

Najprostszy wariant warsztatowy:

1. Tymczasowo usun swoj aktualny adres z `ipSecurityRestrictions`
2. Wdroz jeszcze raz
3. Ponow test `curl -i "$INVENTORY_URL/health"`
4. Potwierdz, ze ruch jest odrzucony
5. Natychmiast przywroc swoj adres i wdroz ponownie

> **Wazne:** To bezpieczny test tylko wtedy, gdy masz przygotowany kolejny deployment przywracajacy poprawna allowliste. Nie zostawiaj aplikacji w stanie, w ktorym nie masz juz do niej dostepu testowego.

---

### ETAP 5: Weryfikacja sticky sessions i interpretacja

#### Krok 5.1 - Sprawdz, czy ingress ma wlaczona affinity

```bash
az containerapp show -g $RESOURCE_GROUP -n $INVENTORY_APP \
  --query "properties.configuration.ingress.stickySessions" -o json
```

Oczekujesz:

```json
{
  "affinity": "sticky"
}
```

#### Krok 5.2 - Sprawdz, czy odpowiedzi ustawiaj cookie session affinity

Wyslij kilka requestow i zachowaj cookies:

```bash
rm -f cookies.txt

curl -c cookies.txt -b cookies.txt -i "$INVENTORY_URL/inventory" > /tmp/inventory-request-1.txt
curl -c cookies.txt -b cookies.txt -i "$INVENTORY_URL/inventory" > /tmp/inventory-request-2.txt
curl -c cookies.txt -b cookies.txt -i "$INVENTORY_URL/inventory" > /tmp/inventory-request-3.txt

sed -n '1,40p' cookies.txt
```

Jesli session affinity dziala, ingress ACA powinien pracowac z cookie utrzymujacym kolejne requesty klienta przy tej samej replice, o ile replika nadal istnieje.

#### Krok 5.3 - Zrozum ograniczenia sticky sessions

Sticky sessions **nie oznaczaja**:

- gwarancji, ze klient zawsze trafi do tej samej repliki po restarcie
- rownomiernego load balancingu
- rozwiazania problemu stanu aplikacji na zawsze

Sticky sessions **maja sens**, gdy:

- masz krotkotrwaly stan sesji po stronie backendu
- chcesz ograniczyc efekt "skakania" miedzy replikami
- aplikacja nie jest jeszcze w pelni bezstanowa

Sticky sessions **nie powinny byc pierwszym wyborem**, gdy:

- chcesz skalowac bardzo agresywnie
- oczekujesz idealnie rownego rozkladu ruchu
- mozesz trzymac stan poza procesem, np. w Redis lub bazie danych

#### Krok 5.4 - Podsumuj decyzje architektoniczna

Po tym labie `InventoryApi`:

- jest publiczne, ale nie otwarte dla wszystkich
- dopuszcza tylko znany frontend przez CORS
- dopuszcza tylko wybrane adresy IP
- moze utrzymywac session affinity dla kolejnych requestow HTTP

To duzo dojrzalszy model niz proste `external: true`.

---

## Cleanup

Po zakonczeniu sesji usun zasoby:

```bash
az group delete --name rg-samplestore --yes --no-wait
```

Jesli od razu przechodzisz do kolejnego labu i chcesz zachowac srodowisko, cleanup wykonaj dopiero na koncu calego bloku pracy.
