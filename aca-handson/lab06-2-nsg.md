# Lab 06.2 - NSG: Zabezpieczanie ruchu do srodowiska ACA

## Scenariusz

Po wdrozeniu VNet-injected ACA w Lab 06.1 Twoj Security Officer wraca z kolejnym wymaganiem. Audyt wykazal, ze subnet `subnet-aca` w VNet nie ma zadnych Network Security Group - caly ruch TCP/UDP wewnątrz VNet jest dozwolony bez ograniczen. Zgodnie z polityką firmy kazdy subnet produkcyjny **musi** miec przypisane NSG z regułami least-privilege.

Twoim zadaniem jest:
1. Stworzyc modul Bicep `infra/core/network/nsg.bicep` z regułami NSG zgodnymi z wymaganiami Azure Container Apps
2. Skojarzyc NSG z subnetem ACA
3. Zweryfikowac, ze srodowisko ACA nadal dziala poprawnie po dodaniu NSG
4. Zrozumiec, jakie porty i kierunki ruchu sa niezbedne dla ACA - i dlaczego

> **Kontekst:** Bez VNet integration (Consumption Only environment) NSG jest niemozliwe - brak subnetu. Ten lab jest mozliwy wylacznie po wykonaniu Lab 06.1 (lub z jego infrastrukturą jako bazą).

---

## Cel labu

Skonfigurowac Network Security Group z minimalnym zestawem reguł wymaganych przez Azure Container Apps i skojarzyc NSG z subnetem ACA bez przerwy w dzialaniu srodowiska.

---

## Co bede umial po tym labie

- Tworzyc modul Bicep `nsg.bicep` z regułami inbound i outbound dla ACA
- Wymienic wymagane porty dla ACA Workload Profiles environment (inbound: 30000-32767, outbound: 443, 53)
- Rozroznic ruch wymagany przez platformę ACA od ruchu aplikacyjnego
- Skojarzyc NSG z subnetem przez Bicep (atrybut `networkSecurityGroup` subnetu)
- Weryfikowac skutecznosc reguł przez `az network nsg rule list` i NSG flow logs
- Diagnozowac typowe problemy: blokada KEDA, ACR, Log Analytics przez zbyt restrykcyjne NSG
- Wyjasnic dlaczego priorytety reguł NSG maja znaczenie (kolejnosc ewaluacji)

---

## Krotki opis

Lab sklada sie z czterech etapow:

1. **Analiza** - dokumentacja Microsoft dotyczaca wymaganych portow ACA + analiza istniejacej infrastruktury
2. **Bicep** - nowy modul `nsg.bicep` + rozszerzenie `vnet.bicep` o asocjacje NSG
3. **Deploy** - wdrozenie NSG i weryfikacja ze srodowisko dziala
4. **Diagnostyka** - przeglad reguł, flow logs, symulacja blokowania

Calkowity czas: ~35-45 minut.

---

## Wymagania wstepne

- Ukonczony Lab 06.1 (VNet-injected ACA) - NSG jest mozliwe tylko z VNet integration
- Infrastruktura z Lab 06.1 **wciaz wdrozona** (lub mozliwos wykonania `deploy.sh` z VNet)
- Azure CLI >= 2.60 z rozszerzeniem `containerapp`
- Uprawnienia Contributor do Resource Group

> **Jesli nie masz zasobow z Lab 06.1:** Wykonaj najpierw deploy z Lab 06.1:
> ```bash
> ./deploy.sh --environment-name "samplestore" --location "polandcentral" --image-tag "lab06"
> ```

---

## Szczegolowe kroki

### ETAP 1: Analiza - Wymagania sieciowe ACA

#### Krok 1.1 - Jakie porty sa wymagane przez Azure Container Apps?

Azure Container Apps z Workload Profiles environment (VNet-injected) wymaga konkretnych reguł NSG. Dokumentacja Microsoft definiuje nastepujacy minimalny zestaw:

**Reguły INBOUND (ruch przychodzacy do subnetu ACA):**

| Priorytet | Nazwa | Port | Protokol | Zrodlo | Przeznaczenie | Akcja |
|-----------|-------|------|----------|--------|----------------|-------|
| 100 | AllowAcaRuntimeInbound | 30000-32767 | TCP | VirtualNetwork | VirtualNetwork | Allow |
| 110 | AllowHttpsInbound | 443 | TCP | * | * | Allow |
| 4096 | DenyAllInbound | * | * | * | * | Deny |

**Reguły OUTBOUND (ruch wychodzacy z subnetu ACA):**

| Priorytet | Nazwa | Port | Protokol | Zrodlo | Przeznaczenie | Akcja |
|-----------|-------|------|----------|--------|----------------|-------|
| 100 | AllowAcaRuntimeOutbound | 30000-32767 | TCP | VirtualNetwork | VirtualNetwork | Allow |
| 110 | AllowHttpsOutbound | 443 | TCP | * | Internet | Allow |
| 120 | AllowDnsOutbound | 53 | UDP | * | * | Allow |
| 130 | AllowNtpOutbound | 123 | UDP | * | Internet | Allow |
| 4096 | DenyAllOutbound | * | * | * | * | Deny |

**Dlaczego porty 30000-32767?**
To zakres portow uzywany przez Kubernetes (ACA jest zbudowane na K8s) dla NodePort i wewnetrznej komunikacji miedzy nodami (kubelet, kube-proxy). ACA wymaga tych portow dla:
- Health probes platformy
- Runtime communication (Dapr, KEDA scalers)
- Inter-node traffic

**Dlaczego port 443 outbound?**
ACA musi sie polaczyc z zewnetrznymi serwisami Azure:
- `*.azurecr.io` - pobieranie obrazow z Container Registry
- `*.monitor.azure.com` - wysylanie metryk do Azure Monitor
- `*.ods.opinsights.azure.com` - Log Analytics
- `management.azure.com` - ARM API
- `mcr.microsoft.com` - Microsoft Container Registry (obrazy bazowe)

> **Wazne:** Reguły NSG sa ewaluowane od najnizszego numeru priorytetu (100) do najwyzszego (4096). Pierwsza pasujaca reguła decyduje. Regula `DenyAll` na końcu blokuje wszystko co nie zostalo explicite dozwolone.

#### Krok 1.2 - Sprawdzenie aktualnego stanu subnetu

```bash
RESOURCE_GROUP="rg-samplestore"

# Sprawdz czy VNet istnieje
az network vnet list -g $RESOURCE_GROUP -o table

# Sprawdz konfiguracje subnetu
az network vnet subnet show \
  -g $RESOURCE_GROUP \
  --vnet-name $(az network vnet list -g $RESOURCE_GROUP --query "[0].name" -o tsv) \
  -n subnet-aca \
  --query "{name:name, addressPrefix:addressPrefix, nsg:networkSecurityGroup, delegation:delegations[0].properties.serviceName}" \
  -o json
```

Oczekiwany output (pole `nsg` bedzie `null` - brak NSG):
```json
{
  "name": "subnet-aca",
  "addressPrefix": "10.0.0.0/27",
  "nsg": null,
  "delegation": "Microsoft.App/environments"
}
```

#### Krok 1.3 - Weryfikacja stanu przed zmianami

Zanim dodasz NSG, potwierdz ze system dziala:

```bash
# Pobierz URL InventoryApi
INVENTORY_URL=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name,'inventory')].properties.configuration.ingress.fqdn" \
  -o tsv)
echo "Inventory URL: https://$INVENTORY_URL"

# Test health
curl -s "https://$INVENTORY_URL/health"
```

Zapisz ten URL - bedziesz go uzywac do weryfikacji po dodaniu NSG.

---

### ETAP 2: Bicep - Modul NSG i aktualizacja VNet

#### Krok 2.1 - Stworzenie modulu `infra/core/network/nsg.bicep`

Stworz nowy plik `infra/core/network/nsg.bicep`:

```bicep
@description('Nazwa Network Security Group')
param name string

@description('Lokalizacja zasobu')
param location string = resourceGroup().location

@description('Tagi dla zasobow')
param tags object = {}

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    securityRules: [
      // ── INBOUND ────────────────────────────────────────────────────────────
      {
        name: 'AllowAcaRuntimeInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRange: '30000-32767'
          description: 'ACA internal node communication (Kubernetes NodePort range)'
        }
      }
      {
        name: 'AllowHttpsInbound'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
          description: 'HTTPS inbound dla dostepu zewnetrznego do aplikacji'
        }
      }
      {
        name: 'DenyAllInbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
          description: 'Blokuj caly pozostaly ruch przychodzacy'
        }
      }
      // ── OUTBOUND ────────────────────────────────────────────────────────────
      {
        name: 'AllowAcaRuntimeOutbound'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'VirtualNetwork'
          destinationPortRange: '30000-32767'
          description: 'ACA internal node communication outbound'
        }
      }
      {
        name: 'AllowHttpsOutbound'
        properties: {
          priority: 110
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '443'
          description: 'HTTPS outbound: ACR, Log Analytics, ARM API, MCR'
        }
      }
      {
        name: 'AllowDnsOutbound'
        properties: {
          priority: 120
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '53'
          description: 'DNS resolution - wymagane dla resolwowania FQDN'
        }
      }
      {
        name: 'AllowNtpOutbound'
        properties: {
          priority: 130
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Udp'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: 'Internet'
          destinationPortRange: '123'
          description: 'NTP time sync - wymagane dla node clock sync'
        }
      }
      {
        name: 'DenyAllOutbound'
        properties: {
          priority: 4096
          direction: 'Outbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
          description: 'Blokuj caly pozostaly ruch wychodzacy'
        }
      }
    ]
  }
}

@description('ID zasobu NSG')
output nsgId string = nsg.id

@description('Nazwa NSG')
output nsgName string = nsg.name
```

#### Krok 2.2 - Aktualizacja `infra/core/network/vnet.bicep` - dodanie NSG

Zaktualizuj istniejacy `infra/core/network/vnet.bicep`, aby przyjmowal opcjonalny parametr `nsgId` i skojarzal NSG z subnetem:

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

@description('ID Network Security Group do skojarzenia z subnetem ACA (opcjonalne)')
param nsgId string = ''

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
          delegations: [
            {
              name: 'aca-delegation'
              properties: {
                serviceName: 'Microsoft.App/environments'
              }
            }
          ]
          // Skojarz NSG jesli podano nsgId
          networkSecurityGroup: !empty(nsgId) ? {
            id: nsgId
          } : null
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

#### Krok 2.3 - Aktualizacja `infra/main.bicep` - dodanie modułu NSG

W `infra/main.bicep` dodaj modul NSG i przekaz `nsgId` do modulu VNet.

Znajdz sekcje gdzie jest wywoływany modul `vnet` (lub gdzie sa definiowane zasoby sieciowe) i dodaj przed nim:

```bicep
// NSG dla subnetu ACA
module nsg 'core/network/nsg.bicep' = {
  name: 'nsg'
  scope: rg
  params: {
    name: 'nsg-${environmentName}-aca'
    location: location
    tags: tags
  }
}
```

Nastepnie zaktualizuj wywolanie modulu `vnet`, dodajac parametr `nsgId`:

```bicep
module vnet 'core/network/vnet.bicep' = {
  name: 'vnet'
  scope: rg
  params: {
    name: 'vnet-${environmentName}'
    location: location
    tags: tags
    nsgId: nsg.outputs.nsgId   // ← NOWA LINIA
  }
}
```

> **Kolejnosc zaleznoci w Bicep:** Poniewaz `vnet` uzywa `nsg.outputs.nsgId`, Bicep automatycznie zadeplojuje NSG przed VNet. Nie musisz recznie deklarowac `dependsOn`.

#### Krok 2.4 - Sprawdzenie konfiguracji Bicep przed deployem

Zweryfikuj poprawnosc szablonow:

```bash
cd /home/seba/Repos/aca-workshop

# Sprawdz czy nowy plik istnieje
ls -la infra/core/network/

# Bicep lint - sprawdz bledy
az bicep lint --file infra/core/network/nsg.bicep
az bicep lint --file infra/core/network/vnet.bicep
az bicep lint --file infra/main.bicep

# Bicep build - kompilacja do ARM (wykryje bledy referencji)
az bicep build --file infra/main.bicep
```

Oczekiwany output: brak bledow, plik `infra/main.json` zostanie wygenerowany lub zaktualizowany.

---

### ETAP 3: Deploy i weryfikacja

#### Krok 3.1 - Deploy z NSG

```bash
./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab06"
```

> **Uwaga:** Jezeli masz juz zasoby z Lab 06.1 wdrozone, ten deploy zaktualizuje tylko VNet (dodajac NSG) i stworzy nowy zasob NSG. Container Apps Environment nie bedzie rekonfigurowane - NSG jest asocjowane z subnetem, nie ze srodowiskiem ACA bezposrednio.
>
> **Czas wykonania:** ~5-8 minut (juz sa obrazy w ACR z poprzedniego labu, tylko infrastruktura jest aktualizowana).

Obserwuj output. Powinienes zobaczyc:
```
Deploying: nsg          ← Nowy zasob NSG
Updating:  vnet         ← Aktualizacja VNet (dodanie NSG do subnetu)
```

#### Krok 3.2 - Weryfikacja NSG zostal stworzony i skojarzony

```bash
RESOURCE_GROUP="rg-samplestore"
VNET_NAME=$(az network vnet list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
NSG_NAME="nsg-samplestore-aca"

# Sprawdz zasob NSG
az network nsg show -g $RESOURCE_GROUP -n $NSG_NAME \
  --query "{name:name, location:location, rules:length(securityRules)}" \
  -o json

# Sprawdz asocjacje NSG z subnetem
az network vnet subnet show \
  -g $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  -n subnet-aca \
  --query "{name:name, nsg:networkSecurityGroup.id}" \
  -o json
```

Oczekiwany output - pole `nsg` nie powinno byc juz `null`:
```json
{
  "name": "subnet-aca",
  "nsg": "/subscriptions/.../resourceGroups/rg-samplestore/providers/Microsoft.Network/networkSecurityGroups/nsg-samplestore-aca"
}
```

#### Krok 3.3 - Weryfikacja reguł NSG

```bash
# Lista wszystkich reguł NSG
az network nsg rule list \
  -g $RESOURCE_GROUP \
  --nsg-name $NSG_NAME \
  --query "[].{priority:priority, name:name, direction:direction, access:access, destPort:destinationPortRange}" \
  -o table
```

Oczekiwany output:
```
Priority  Name                       Direction  Access  DestPort
--------  -------------------------  ---------  ------  ---------
100       AllowAcaRuntimeInbound     Inbound    Allow   30000-32767
110       AllowHttpsInbound          Inbound    Allow   443
4096      DenyAllInbound             Inbound    Deny    *
100       AllowAcaRuntimeOutbound    Outbound   Allow   30000-32767
110       AllowHttpsOutbound         Outbound   Allow   443
120       AllowDnsOutbound           Outbound   Allow   53
130       AllowNtpOutbound           Outbound   Allow   123
4096      DenyAllOutbound            Outbound   Deny    *
```

#### Krok 3.4 - Weryfikacja ze ACA nadal dziala po dodaniu NSG

Po wdrozeniu NSG Container Apps Environment musi nadal funkcjonowac poprawnie.

```bash
# Pobierz URL InventoryApi
INVENTORY_URL=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name,'inventory')].properties.configuration.ingress.fqdn" \
  -o tsv)
echo "Inventory URL: https://$INVENTORY_URL"

# Test health - InventoryApi
curl -sv "https://$INVENTORY_URL/health" 2>&1 | grep -E "< HTTP|{|status"

# Test endpoint inwentarza
curl -s "https://$INVENTORY_URL/inventory" | head -c 200
```

> **Jesli `internal: true` (z Lab 06.1):** InventoryApi nie ma publicznego URL. W takim przypadku sprawdz stan replik z CLI:
> ```bash
> az containerapp revision list -g $RESOURCE_GROUP \
>   -n $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name,'inventory')].name" -o tsv) \
>   --query "[?properties.active==\`true\`].{revision:name, state:properties.runningState, replicas:properties.replicas}" \
>   -o table
> ```
> Oczekiwany stan: `Running` z >=1 replikami.

#### Krok 3.5 - Sprawdzenie logow systemowych ACA po zmianie NSG

```bash
LOG_ANALYTICS_ID=$(az monitor log-analytics workspace list \
  -g $RESOURCE_GROUP \
  --query "[0].customerId" -o tsv)

# Logi systemowe z ostatnich 15 minut - szukaj bledow po NSG
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where TimeGenerated > ago(15m)
    | project TimeGenerated, ContainerAppName_s, Type_s, Log_s
    | order by TimeGenerated desc
    | take 30
  " \
  -o table
```

Szukaj czy pojawily sie zdarzenia `Failed`, `Error` lub `NetworkError` po czasie deployu NSG. Ich brak oznacza ze NSG jest poprawnie skonfigurowane.

---

### ETAP 4: Diagnostyka i troubleshooting

#### Krok 4.1 - Przeglad reguł NSG - wartosc edukacyjna

Zwroc uwage na **domyslne reguly** ktore Azure dodaje automatycznie do kazdego NSG (sa ukryte, ale aktywne):

```bash
# Wszystkie reguly wlacznie z domyslnymi (priorities >= 65000)
az network nsg rule list \
  -g $RESOURCE_GROUP \
  --nsg-name $NSG_NAME \
  --include-default \
  --query "[].{priority:priority, name:name, direction:direction, access:access, src:sourceAddressPrefix, dest:destinationAddressPrefix}" \
  -o table
```

Domyslne reguly Azure:
- `AllowVnetInBound` (65000): Caly ruch wewnatrz VNet dozwolony
- `AllowAzureLoadBalancerInBound` (65001): Ruch z Azure Load Balancer
- `DenyAllInBound` (65500): Blokada wszystkiego
- `AllowVnetOutBound` (65000): Caly ruch wychodzacy w VNet
- `AllowInternetOutBound` (65001): Ruch do internetu
- `DenyAllOutBound` (65500): Blokada wszystkiego

> **Dlaczego nasze DenyAll ma priorytet 4096 a nie blokuje juz domyslnych?**
> Nasze reguły z priorytetem 4096 sa ewaluowane PRZED domyslnymi Azure (65000+), wiec nasze `DenyAll` zadziala wcześniej. Domyslne reguły Azure sa tylko "safety net" - w praktyce nasze 4096 Deny juz blokuje.

#### Krok 4.2 - Symulacja: co by sie stalo bez reguly AllowHttpsOutbound?

Mozesz przetestowac skutki blokowania HTTPS outbound tymczasowo przez CLI. **Uwaga: to jest eksperyment - powinienes przywrocic reguły po weryfikacji.**

```bash
# Tymczasowe usuniecie reguły AllowHttpsOutbound
az network nsg rule delete \
  -g $RESOURCE_GROUP \
  --nsg-name $NSG_NAME \
  -n AllowHttpsOutbound

echo "Regula usunieta. Czekaj 2-3 minuty na efekty..."
sleep 60

# Sprawdz logi - powinny pojawic sie bledy ACR lub Log Analytics
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_ID \
  --analytics-query "
    ContainerAppSystemLogs_CL
    | where TimeGenerated > ago(5m)
    | where Log_s contains 'error' or Log_s contains 'failed'
    | project TimeGenerated, ContainerAppName_s, Log_s
    | order by TimeGenerated desc
  " \
  -o table

# PRZYWROC regule
az network nsg rule create \
  -g $RESOURCE_GROUP \
  --nsg-name $NSG_NAME \
  -n AllowHttpsOutbound \
  --priority 110 \
  --direction Outbound \
  --access Allow \
  --protocol Tcp \
  --destination-address-prefix Internet \
  --destination-port-range 443 \
  --description "HTTPS outbound: ACR, Log Analytics, ARM API, MCR"

echo "Regula przywrocona."
```

> **ZASADA #3:** Zmiany przez `az network nsg rule` sa tymczasowe i zostana nadpisane przez Bicep przy kolejnym wdrozeniu. Jesli chcesz trwalej zmiany, modyfikuj `nsg.bicep`.

#### Krok 4.3 - NSG Flow Logs (opcjonalnie - wymaga Storage Account)

Flow logs pozwalaja zobaczyc ktory ruch byl Allow/Deny przez NSG. To zaawansowana diagnostyka - przydatna gdy ACA zachowuje sie dziwnie i podejrzewasz blokade NSG.

```bash
# Sprawdz czy flow logs sa wlaczone
az network nsg show \
  -g $RESOURCE_GROUP \
  -n $NSG_NAME \
  --query "flowLogs" \
  -o json
```

Konfiguracja flow logs wymaga Storage Account - w tym labie pomijamy dla oszczednosci kosztow. Jesli chcesz zobaczyc flow logs:

```bash
# Stworz storage account dla flow logs
STORAGE_NAME="st$(az account show --query id -o tsv | tr -d '-' | head -c 8)nsgflow"
az storage account create \
  -g $RESOURCE_GROUP \
  -n $STORAGE_NAME \
  --sku Standard_LRS \
  --kind StorageV2

# Wlacz flow logs
az network watcher flow-log create \
  --location polandcentral \
  --resource-group $RESOURCE_GROUP \
  --name "fl-nsg-aca" \
  --nsg $NSG_NAME \
  --storage-account $STORAGE_NAME \
  --enabled true \
  --retention 7 \
  --format JSON \
  --log-version 2
```

> **Koszt flow logs:** ~$0.10/GB danych. Dla labu generuje minimalne koszty. Pamietaj o cleanup.

#### Krok 4.4 - Typowe bledy NSG blokujace ACA

Ponizej lista najczestszych problemow przy zbyt restrykcyjnych NSG:

**Problem 1: KEDA scaler nie dziala**

Objaw: `az containerapp revision list` pokazuje repliki nie skaluja sie mimo ruchu.
Przyczyna: KEDA musi sie polaczyc z Azure Service Bus / Storage Queue przez HTTPS (443 outbound).
Rozwiazanie: Upewnij sie ze `AllowHttpsOutbound` jest aktywne.

**Problem 2: Obrazy Docker nie sa pobierane (image pull failure)**

Objaw: Repliki w stanie `Failed`, logi systemowe: `Failed to pull image`.
Przyczyna: Container Registry (`*.azurecr.io`) jest dostepne przez HTTPS (443 outbound) - blokada portu 443 outbound uniemozliwia pull.
Sprawdzenie:
```bash
az containerapp logs show -g $RESOURCE_GROUP \
  -n $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name,'products')].name" -o tsv) \
  --type system --tail 30
```

**Problem 3: Log Analytics nie otrzymuje logow**

Objaw: KQL queries w Log Analytics nie zwracaja nowych danych.
Przyczyna: ACA wysyla logi do Log Analytics przez HTTPS (443 outbound).
Diagnostyka: `az monitor log-analytics query` z timerange ostatnie 5 minut - brak danych = problem z outbound 443.

**Problem 4: Health probes platformy ACA failuja**

Objaw: Rewizje w stanie `Degraded`, mimo ze aplikacja zdaje sie dzialac.
Przyczyna: ACA uzywa portow 30000-32767 dla wewnetrznej komunikacji platformy (health check z perspektywy K8s node).
Sprawdzenie:
```bash
az containerapp revision list -g $RESOURCE_GROUP \
  -n $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name,'inventory')].name" -o tsv) \
  --query "[?properties.active==\`true\`].{name:name, state:properties.runningState}" \
  -o table
```

---

## Cleanup

```bash
# Usun cala Resource Group
az group delete --name rg-samplestore --yes --no-wait

# Sprawdz postep usuwania
az group show --name rg-samplestore --query "properties.provisioningState" -o tsv
# "Deleting" podczas usuwania, blad gdy RG juz nie istnieje
```

> **Uwaga do Lab 06.3:** Infrastruktura Bicep z tego labu (VNet + NSG + ACA w VNet) bedzie baza dla Lab 06.3 (Azure Firewall + UDR). Jesli planujesz od razu przejsc do Lab 06.3, mozesz **nie robic cleanup** i zostac z zasobami.

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Stworzyles modul Bicep `nsg.bicep` z minimalnym zestawem reguł wymaganych przez ACA Workload Profiles
- Rozumiesz dlaczego porty 30000-32767 sa wymagane (K8s NodePort range, ACA runtime communication)
- Rozumiesz dlaczego outbound 443 jest niezbedny (ACR, Log Analytics, ARM API)
- Potraﬁsz skojarzyc NSG z subnetem przez Bicep (atrybut `networkSecurityGroup` w definicji subnetu)
- Zweryfikowales ze ACA nadal dziala po dodaniu NSG
- Wiesz jak diagnozowac problemy z NSG blokujacym ruch ACA

---

## Materialy do dalszej nauki

- [ACA VNet NSG Requirements](https://learn.microsoft.com/en-us/azure/container-apps/firewall-integration#nsg-allow-rules)
- [NSG Overview](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview)
- [NSG Flow Logs](https://learn.microsoft.com/en-us/azure/network-watcher/nsg-flow-logs-overview)
- [ACA Networking Architecture](https://learn.microsoft.com/en-us/azure/container-apps/networking)

---

## Nastepny lab

→ [Lab 06.3 - Azure Firewall + UDR: Kontrola ruchu wychodzacego](./lab06-3-firewall-udr.md)

---

*Czas wykonania: ~35-45 minut | Koszt: ~$0.20-0.50 USD | Cleanup: obowiazkowy (lub zostan z zasobami dla Lab 06.3)*
