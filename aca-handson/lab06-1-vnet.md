# Lab 06.1 - Custom VNet Integration

## Scenariusz

Awansujesz do roli Cloud Infrastructure Lead w firmie produkujacej oprogramowanie B2B. Security Officer wlasnie przeprowadzil audit i wystawil Critical Finding: srodowisko ACA SampleStore jest wdrozone bez VNet integration, co oznacza ze wszystkie Container Apps sa dostepne przez publiczne IP Azure. Polityka bezpieczenstwa firmy wymaga, aby produkcyjne workloady byly w prywatnej sieci z kontrolowanym dostepem.

Twoim zadaniem jest migracja srodowiska ACA do VNet-injected. Po tej zmianie:
- Srodowisko ACA bedzie podlaczone do prywatnej sieci Azure VNet
- `internal: true` oznacza brak publicznych IP - dostep tylko przez VPN/ExpressRoute lub z VM w VNet
- Prywatna strefa DNS bedzie automatycznie tworzona przez ACA

To jest pierwszy krok w budowaniu enterprise-grade networking - kolejne laby (NSG, Firewall, Private Endpoints) beda rozszerzac te baze.

---

## Cel labu

Wdrozyc srodowisko Azure Container Apps z custom VNet integration (VNet-injected) i zrozumiec roznice miedzy `internal: true` i `internal: false` w kontekscie izolacji sieciowej.

---

## Co bede umial po tym labie

- Stworzyc modul Bicep dla VNet z subnetem o poprawnym rozmiarze dla ACA Workload Profiles
- Rozszerzac istniejacy modul `container-apps-environment.bicep` o `vnetConfiguration`
- Rozroznic tryb `internal: true` (ILB - tylko prywatne IP) od `internal: false` (zewnetrzny LB w VNet)
- Wyjasnic wymagania dotyczace rozmiaru subnetu dla ACA z Workload Profiles (`/27` minimum)
- Weryfikowac izolacje sieciowa przez `az containerapp env show` i brak dostepu z publicznego internetu
- Wyjasnic jak dziala automatyczna prywatna strefa DNS w VNet-injected ACA

---

## Krotki opis

Lab sklada sie z czterech etapow:

1. **Analiza** - zrozumienie architektury VNet-injected ACA i wymagania sieciowe
2. **Bicep** - nowy modul VNet + rozszerzenie srodowiska ACA
3. **Deploy** - wdrozenie z VNet integration
4. **Weryfikacja** - potwierdzenie izolacji i sprawdzenie DNS

Calkowity czas: ~40-50 minut (wlacznie z czasem wdrozenia Azure Resource).

---

## Wymagania wstepne

- Ukonczony lub rozumiany Lab 01.1 (podstawy deploymentu SampleStore)
- Azure CLI >= 2.60 z rozszerzeniem `containerapp`
- Uprawnienia do tworzenia VNet w subskrypcji (Contributor lub Owner)
- Rejestracja providerow (jesli nie zrobiona):
  ```bash
  az provider register --namespace Microsoft.Network
  az provider register --namespace Microsoft.App
  ```

---

## Szczegolowe kroki

### ETAP 1: Analiza - VNet-injected ACA i wymagania sieciowe

#### Krok 1.1 - Zrozumienie architektury VNet-injected

Bez VNet (obecny stan):
```
Internet
    │
    ├──► StoreFrontend  [publiczne FQDN: ca-frontend-xxx.polandcentral.azurecontainerapps.io]
    ├──► InventoryApi   [publiczne FQDN: ca-inventory-xxx.polandcentral.azurecontainerapps.io]
    └──► ProductsApi    [tylko wewnetrzny DNS w srodowisku ACA]
```

Z VNet integration (`internal: true`):
```
Internet                      VNet: 10.0.0.0/22
    │                               │
    ✗ BRAK DOSTEPU        ┌─────────┴──────────────────────┐
                          │  Subnet ACA: 10.0.0.0/27       │
                          │  ┌──────────────────────────┐  │
                          │  │  ACA Environment (ILB)   │  │
                          │  │  Static IP: 10.0.0.4     │  │
                          │  │                          │  │
                          │  │  StoreFrontend  [int.]   │  │
                          │  │  InventoryApi   [int.]   │  │
                          │  │  ProductsApi    [int.]   │  │
                          │  └──────────────────────────┘  │
                          └────────────────────────────────┘
                          Dostep tylko z VM w VNet / VPN / ExpressRoute
```

Z VNet integration (`internal: false`):
```
Internet → Load Balancer (Public IP, ale routowany przez VNet) → ACA Environment
         Aplikacje nadal maja publiczne FQDN, ale sa w VNet
         Mozna dolozyc NSG/Firewall na subnetem
```

**Kluczowa roznica:**
- `internal: true` = ILB (Internal Load Balancer) - BRAK publicznych IP, srodowisko niedostepne z internetu
- `internal: false` + VNet = zewnetrzny LB, ale ruch wychodzi przez VNet (dobra baza pod NSG/Firewall)

#### Krok 1.2 - Wymagania dotyczace subnetu

> **WAZNE:** Obecna konfiguracja uzywa Workload Profiles (z typem Consumption). To ma inne wymagania niz Consumption-only.

Wymagania podsieci dla **Workload Profiles environment** (nasza konfiguracja):
- Minimalny rozmiar subnetu dla Consumption workload profile: **/27** (32 adresy, ale Azure rezerwuje 5, wiec 27 uzytecznych)
- Dla dedicated profili (np. D4): osobne subnety
- Subnet **musi byc delegowany** do `Microsoft.App/environments`
- Subnet **nie moze** byc wspoldzielony z innymi zasobami (VM, AKS itp.)

Dla naszego labu uzymy:
- VNet: `10.0.0.0/22` (1024 adresy - miejsce na przyszlosc)
- Subnet dla ACA: `10.0.0.0/27` (32 adresy, minimum dla Workload Profiles)

Sprawdz aktualna konfiguracje srodowiska (bez VNet):
```bash
az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query '{vnetConfig: properties.vnetConfiguration, staticIp: properties.staticIp, defaultDomain: properties.defaultDomain}' \
  -o json
```

> **Oczekiwany wynik:** `vnetConfig` bedzie `null` - normalne, jesli nie wdrozyles jeszcze z VNet. `staticIp` to publiczne IP Azure, a `defaultDomain` zawiera `azurecontainerapps.io`.

---

### ETAP 2: Bicep - nowy modul VNet

#### Krok 2.1 - Stworz modul VNet

Stworz nowy plik `infra/core/network/vnet.bicep`:

```bash
mkdir -p infra/core/network
```

Tresc pliku `infra/core/network/vnet.bicep`:

```bicep
@description('Nazwa Virtual Network')
param name string

@description('Lokalizacja zasobu')
param location string = resourceGroup().location

@description('Tagi dla zasobow')
param tags object = {}

@description('Przestrzen adresowa VNet (CIDR)')
param vnetAddressPrefix string = '10.0.0.0/22'

@description('Przestrzen adresowa subnetu dla ACA (minimum /27 dla Workload Profiles)')
param acaSubnetPrefix string = '10.0.0.0/27'

@description('Nazwa subnetu dla ACA')
param acaSubnetName string = 'subnet-aca'

resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        vnetAddressPrefix
      ]
    }
    subnets: [
      {
        name: acaSubnetName
        properties: {
          addressPrefix: acaSubnetPrefix
          // Delegacja wymagana dla ACA Workload Profiles environment
          delegations: [
            {
              name: 'aca-delegation'
              properties: {
                serviceName: 'Microsoft.App/environments'
              }
            }
          ]
        }
      }
    ]
  }
}

@description('ID zasobu VNet')
output vnetId string = vnet.id

@description('Nazwa VNet')
output vnetName string = vnet.name

@description('ID subnetu dla ACA')
output acaSubnetId string = vnet.properties.subnets[0].id

@description('Przestrzen adresowa VNet')
output addressPrefix string = vnetAddressPrefix
```

#### Krok 2.2 - Rozszerz container-apps-environment.bicep o VNet

Otworz `infra/core/host/container-apps-environment.bicep` i dodaj parametry VNet oraz `vnetConfiguration`:

```bicep
// Dodaj po istniejacych parametrach (przed resource):

@description('ID subnetu dla VNet-injected ACA. Pozostaw puste dla srodowiska bez VNet.')
param infrastructureSubnetId string = ''

@description('Czy srodowisko ma byc dostepne tylko wewnetrznie (ILB). true = brak publicznego IP.')
param internalOnly bool = false
```

W sekcji `properties` zasobu `containerAppsEnvironment`, dodaj warunkowe `vnetConfiguration`:

```bicep
properties: {
  appLogsConfiguration: {
    destination: 'log-analytics'
    logAnalyticsConfiguration: {
      customerId: logAnalyticsCustomerId
      sharedKey: logAnalyticsSharedKey
    }
  }
  // Dodaj to - warunkowe VNet configuration:
  vnetConfiguration: !empty(infrastructureSubnetId) ? {
    infrastructureSubnetId: infrastructureSubnetId
    internal: internalOnly
  } : null
  workloadProfiles: [
    {
      name: 'Consumption'
      workloadProfileType: 'Consumption'
    }
  ]
}
```

> **UWAGA:** Po zmianie na VNet-injected srodowisko musi byc **niszczone i tworzone od nowa** - nie mozna zmieniac VNet configuration istniejacego srodowiska `az containerapp env update` nie wspiera tej zmiany. Bicep wykryje Conflict i zaproponuje recreate.

#### Krok 2.3 - Dodaj parametry i modul VNet do main.bicep

Otwieramy `infra/main.bicep` i dodajemy:

**Nowe parametry** (po istniejacych parametrach, przed `var resourceToken`):

```bicep
@description('Czy wdrozyc ACA w custom VNet (VNet-injected)')
param vnetEnabled bool = false

@description('Czy srodowisko ACA ma byc wewnetrzne (ILB, brak publicznego IP). Wymaga vnetEnabled = true.')
param internalOnly bool = false
```

**Nowe zmienne** (po `var keyVaultName`):

```bicep
var vnetName = 'vnet-${environmentName}'
```

**Nowy modul VNet** (po module `keyVaultSecrets`, przed modulem `containerAppsEnvironment`):

```bicep
// Opcjonalny VNet dla enterprise networking (Lab 06+)
module vnet 'core/network/vnet.bicep' = if (vnetEnabled) {
  name: 'vnet'
  scope: rg
  params: {
    name: vnetName
    location: location
    tags: tags
  }
}
```

**Rozszerzenie modulu `containerAppsEnvironment`** - dodaj dwa parametry:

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
    // Nowe parametry VNet:
    infrastructureSubnetId: vnetEnabled ? vnet.outputs.acaSubnetId : ''
    internalOnly: internalOnly
  }
}
```

**Nowy output** na koncu pliku:

```bicep
output AZURE_VNET_NAME string = vnetEnabled ? vnet.outputs.vnetName : ''
```

---

### ETAP 3: Deploy z VNet integration

#### Krok 3.1 - Pelne wdrozenie (internal: false - VNet + publiczny dostep)

Zaczynamy od trybu `internal: false` - srodowisko w VNet, ale aplikacje nadal dostepne przez internet. To pozwoli nam zweryfikowac ze deployment dziala przed pelna izolacja.

```bash
# Upewnij sie ze jestes w katalogu projektu
cd /home/seba/Repos/aca-workshop

# Zbuduj i wdroz z VNet (bez internal mode na start)
./deploy.sh lab06 \
  -p vnetEnabled=true \
  -p internalOnly=false
```

Alternatywnie, jesli uzywasz bezposrednio `az deployment sub create`:

```bash
az deployment sub create \
  --name "deploy-lab06-vnet" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json \
  --parameters vnetEnabled=true internalOnly=false \
  --parameters usePlaceholderImage=false \
  --parameters productsApiImageTag=lab06 \
  --parameters inventoryApiImageTag=lab06 \
  --parameters storeFrontendImageTag=lab06
```

> **Czas wdrozenia:** ~10-15 minut (VNet + srodowisko ACA z VNet-injection trwa dluzej niz standardowe).

#### Krok 3.2 - Obserwacja wdrozenia

W trakcie wdrozenia mozesz sledzic postep:

```bash
# W osobnym terminalu - obserwuj zasoby w RG
watch -n 10 "az resource list --resource-group rg-samplestore --query '[].{name:name, type:type, provisioningState:properties.provisioningState}' -o table"
```

Spodziewaj sie zobaczenia nowych zasobow:
- `vnet-samplestore` (Microsoft.Network/virtualNetworks)
- Zmieniony `cae-samplestore` - teraz z `staticIp` z zakresu `10.0.0.0/27`

---

### ETAP 4: Weryfikacja

#### Krok 4.1 - Sprawdz konfiguracje srodowiska po wdrozeniu

```bash
az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query '{
    staticIp: properties.staticIp,
    defaultDomain: properties.defaultDomain,
    vnetSubnetId: properties.vnetConfiguration.infrastructureSubnetId,
    internal: properties.vnetConfiguration.internal,
    infraResourceGroup: properties.infrastructureResourceGroup
  }' \
  -o json
```

**Oczekiwane wyniki:**
- `staticIp`: adres IP z zakresu `10.0.0.0/27` (np. `10.0.0.4`) - to jest teraz prywatne IP!
- `vnetSubnetId`: pelny resource ID subnetu ACA
- `internal`: `false` (w tym kroku jeszcze external LB)
- `infraResourceGroup`: **UWAGA** - dla VNet-injected environment Azure tworzy dodatkowa RG (`ME_*`) na zasoby infrastrukturalne (Load Balancer, NIC itp.). To jest normalne zachowanie!

> **Nota:** Dla srodowisk **bez VNet** (poprzednie laby) `infrastructureResourceGroup` byl `null`. Teraz zobaczysz `ME_rg-samplestore_cae-samplestore_polandcentral` lub podobna nazwe. Sprawdz:
> ```bash
> az group list --query "[?starts_with(name, 'ME_')].name" -o tsv
> ```

#### Krok 4.2 - Sprawdz VNet i subnet

```bash
# Sprawdz VNet
az network vnet show \
  --name vnet-samplestore \
  --resource-group rg-samplestore \
  --query '{
    name: name,
    addressSpace: properties.addressSpace.addressPrefixes,
    subnets: properties.subnets[].{name: name, prefix: properties.addressPrefix, delegation: properties.delegations[0].properties.serviceName}
  }' \
  -o json
```

**Oczekiwane wyniki:**
- `addressSpace`: `["10.0.0.0/22"]`
- Subnet `subnet-aca` z prefiksem `10.0.0.0/27` i delegacja `Microsoft.App/environments`

#### Krok 4.3 - Sprawdz DNS srodowiska

```bash
# Pobierz defaultDomain
DEFAULT_DOMAIN=$(az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query 'properties.defaultDomain' -o tsv)

echo "Default domain: $DEFAULT_DOMAIN"
# Powinien wygladac jak: cae-samplestore.polandcentral.azurecontainerapps.io

# Sprawdz prywatna stref DNS (tworzona automatycznie przez ACA)
az network private-dns zone list \
  --resource-group rg-samplestore \
  -o table
```

> **UWAGA:** Prywatna strefa DNS jest tworzona w grupie zasobow srodowiska ACA. Jesli nie widzisz jej w `rg-samplestore`, sprawdz RG `ME_*`:
> ```bash
> ME_RG=$(az group list --query "[?starts_with(name, 'ME_')].name" -o tsv)
> az network private-dns zone list --resource-group $ME_RG -o table
> ```

#### Krok 4.4 - Weryfikacja aplikacji (internal: false)

W trybie `internal: false` z VNet, aplikacje nadal maja publiczne FQDN:

```bash
# Pobierz URL frontendu
FRONTEND_URL=$(az containerapp show \
  --name $(az containerapp list --resource-group rg-samplestore --query "[?contains(name, 'frontend')].name" -o tsv) \
  --resource-group rg-samplestore \
  --query 'properties.configuration.ingress.fqdn' -o tsv)

echo "Frontend URL: https://$FRONTEND_URL"

# Sprawdz health endpoint
curl -s "https://$FRONTEND_URL" | head -c 200
```

Aplikacja powinna dzialac normalnie - `internal: false` + VNet to VNet-injected bez izolacji od internetu.

#### Krok 4.5 - Przelaczenie na tryb internal: true (pelna izolacja)

> **WAZNE:** Zmiana `internal` na istniejacym srodowisku wymaga jego **usuniecia i ponownego stworzenia** - Azure nie pozwala na zmiane tego parametru in-place. Bicep wykryje conflict przy `az deployment` i poinformuje o koniecznosci recreate.

**Opcja A: Pelne ponowne wdrozenie (destroy + create)**

```bash
# Krok 1: Usun stare srodowisko ACA (ale zachowaj reszte)
az containerapp env delete \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --yes

# Krok 2: Wdróz ponownie z internal: true
az deployment sub create \
  --name "deploy-lab06-internal" \
  --location polandcentral \
  --template-file infra/main.bicep \
  --parameters @params.json \
  --parameters vnetEnabled=true internalOnly=true \
  --parameters usePlaceholderImage=false \
  --parameters productsApiImageTag=lab06 \
  --parameters inventoryApiImageTag=lab06 \
  --parameters storeFrontendImageTag=lab06
```

> **Czas wdrozenia po usunieciu:** ~15-20 minut (srodowisko ACA jest odtwarzane od zera).

#### Krok 4.6 - Weryfikacja izolacji (internal: true)

Po wdrozeniu z `internal: true`:

```bash
# Sprawdz ze internal = true
az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query 'properties.vnetConfiguration.internal' \
  -o tsv
# Oczekiwane: true

# Pobierz FQDN frontendu
FRONTEND_FQDN=$(az containerapp show \
  --name $(az containerapp list --resource-group rg-samplestore --query "[?contains(name, 'frontend')].name" -o tsv) \
  --resource-group rg-samplestore \
  --query 'properties.configuration.ingress.fqdn' -o tsv)

echo "Frontend FQDN: $FRONTEND_FQDN"

# Proba dostepu z publicznego internetu (powinno FAIL)
curl -v --max-time 10 "https://$FRONTEND_FQDN" 2>&1 | tail -20
```

**Oczekiwany wynik:** `curl: (6) Could not resolve host` lub timeout - domena rozwiazuje sie do prywatnego IP, ktore jest niedostepne spoza VNet. To jest poprawne i oczekiwane zachowanie!

#### Krok 4.7 - Test DNS z VM w VNet (opcjonalny)

Dla pelnego testu mozna stworzyc VM w VNet i sprawdzic dostep:

```bash
# Stworz VM testowa w VNet (bardzo mala, na chwile)
az vm create \
  --resource-group rg-samplestore \
  --name vm-test \
  --image Ubuntu2404 \
  --size Standard_B1s \
  --vnet-name vnet-samplestore \
  --subnet subnet-aca \
  --admin-username azureuser \
  --generate-ssh-keys \
  --public-ip-sku Standard \
  --no-wait

# Poczekaj az VM bedzie gotowa (~2-3 min)
az vm wait --name vm-test --resource-group rg-samplestore --created

# Pobierz publiczne IP VM (samo VM ma publiczne IP do zarzadzania)
VM_IP=$(az vm show --resource-group rg-samplestore --name vm-test \
  --show-details --query publicIps -o tsv)
echo "VM IP: $VM_IP"

# SSH do VM i test dostepu do aplikacji wewnatrz VNet
ssh -o StrictHostKeyChecking=no azureuser@$VM_IP \
  "curl -s --max-time 10 https://$FRONTEND_FQDN -k | head -c 100 || echo 'BLAD: sprawdz DNS'"
```

> **Uwaga:** W trybie `internal: true` prywatna strefa DNS ACA jest linkowana do VNet - VM w tym samym VNet powinna rozwiazac FQDN na prywatne IP i miec dostep.

---

### ETAP 5: Analiza i wnioski

#### Krok 5.1 - Podsumowanie roznic

Uruchom porownanie:

```bash
# Sprawdz finalny stan srodowiska
az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query '{
    staticIp: properties.staticIp,
    internal: properties.vnetConfiguration.internal,
    subnetId: properties.vnetConfiguration.infrastructureSubnetId,
    defaultDomain: properties.defaultDomain
  }' -o json
```

**Tabela roznic: bez VNet vs VNet (internal:false) vs VNet (internal:true)**

| Cecha | Bez VNet | VNet + internal:false | VNet + internal:true |
|-------|----------|----------------------|---------------------|
| staticIp | Publiczne IP Azure | Prywatne IP z subnetu | Prywatne IP z subnetu |
| Dostep z internetu | TAK | TAK (przez public LB) | NIE |
| Dostep z VNet | TAK | TAK | TAK |
| NSG na subnetem | - | Mozliwy (Lab 06.2) | Mozliwy (Lab 06.2) |
| Firewall/UDR | - | Mozliwy (Lab 06.3) | Mozliwy (Lab 06.3) |
| `ME_*` RG | NIE | TAK | TAK |
| Prywatna strefa DNS | NIE | TAK (linkowana do VNet) | TAK (linkowana do VNet) |

#### Krok 5.2 - Sprawdz zasoby w ME_* RG

```bash
ME_RG=$(az group list --query "[?starts_with(name, 'ME_')].name" -o tsv)
echo "Infrastructure RG: $ME_RG"

az resource list \
  --resource-group "$ME_RG" \
  --query '[].{name:name, type:type}' \
  -o table
```

Zobaczysz m.in.:
- Load Balancer (lub Internal LB w trybie internal:true)
- Network Interfaces
- Prywatna strefa DNS (`.azurecontainerapps.io`)

#### Krok 5.3 - Kiedy uzywac internal:true vs internal:false?

**`internal: true` (ILB):** Uzywaj gdy:
- Wymagana pelna izolacja sieciowa (compliance, regulacje)
- Dostep tylko przez ExpressRoute/VPN
- Bedziesz doklada Application Gateway lub Azure Front Door jako publiczny punkt wejscia (Lab 06.5, 06.6)
- Zero-trust architecture

**`internal: false` z VNet:** Uzywaj gdy:
- Chcesz kontrole przez NSG i Firewall bez utraty bezposredniego dostepu
- Masz juz publiczne DNS i certyfikaty (nie chcesz zmienic FQDN)
- Potrzebujesz tylko ograniczenia ruchu wychodzacego (kontrola przez Firewall)
- To etap posredni przed pelna izolacja

---

## Cleanup

```bash
# Usun cala resource group ze wszystkimi zasobami (lacznie z vnet i ME_* RG)
az group delete --name rg-samplestore --yes --no-wait

# Sprawdz czy ME_* RG tez zostanie usunieta
# (ACA usuwa ja automatycznie przy usuwaniu srodowiska)
az group list --query "[?starts_with(name, 'ME_')].name" -o tsv
```

> **UWAGA:** `az group delete` usuwa `rg-samplestore`. Grupa `ME_*` jest tworzona i zarzadzana przez ACA - jest usuwana automatycznie gdy srodowisko ACA zostanie usuniete. Jesli po 5 minutach nadal istnieje, usun ja recznie:
> ```bash
> ME_RG=$(az group list --query "[?starts_with(name, 'ME_')].name" -o tsv)
> az group delete --name "$ME_RG" --yes --no-wait
> ```

---

## Czesto popelniane bledy

| Blad | Przyczyna | Rozwiazanie |
|------|-----------|-------------|
| `SubnetNotDelegatedToRequiredService` | Subnet bez delegacji `Microsoft.App/environments` | Dodaj delegacje w Bicep |
| `InvalidSubnetSize` | Subnet mniejszy niz /27 | Uzyj /27 lub wiekszy |
| `SubnetAlreadyInUse` | Subnet zajety przez inne zasoby | Uzyj dedykowanego subnetu |
| `Conflict` przy update | Proba zmiany `internal` na istniejacym srodowisku | Usun CAE i wdroz ponownie |
| `curl: (6) Could not resolve host` po internal:true | DNS rozwiazuje na prywatne IP niedostepne z publicznego internetu | Oczekiwane zachowanie! |

---

## Powiazane materialy

- [ACA VNet Integration](https://learn.microsoft.com/en-us/azure/container-apps/vnet-custom)
- [ACA Workload Profiles Networking](https://learn.microsoft.com/en-us/azure/container-apps/networking)
- [Subnet size requirements](https://learn.microsoft.com/en-us/azure/container-apps/vnet-custom#subnet-requirements)
- Nastepny lab: [Lab 06.2 - NSG](./lab06-2-nsg.md) - zabezpieczanie VNet-injected ACA przez Network Security Groups
