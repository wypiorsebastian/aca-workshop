# Lab 06.3 - Azure Firewall + UDR: Kontrola ruchu wychodzacego

## Scenariusz

Twoj CISO dostal raport z systemu monitorowania kosztow: srodowisko ACA SampleStore pobiera obrazy Docker z internetu, wysyla logi do Log Analytics i odpytuje ARM API - a ty nie wiesz *dokladnie* co jeszcze wychodzi z Twojej sieci. Polityka bezpieczenstwa firmy wymaga, aby caly ruch wychodzacy z produkcyjnego srodowiska przechodził przez centralny **Azure Firewall** w architekturze hub-and-spoke. Bez tego audit SOC2 bedzie niemozliwy.

Twoim zadaniem jest:
1. Zbudowac hub VNet z Azure Firewall
2. Speerowac hub VNet z spoke VNet (gdzie jest ACA)
3. Skonfigurowac UDR (User Defined Routes) na subnecie ACA - wymuszajac ruch przez Firewall
4. Dodac reguly Firewall whitelist-ujace serwisy wymagane przez ACA
5. Zweryfikowac ze ruch ACA jest widoczny w logach Firewalla

> **Uwaga na koszt:** Azure Firewall Standard kosztuje ~**$1.25/godzine** niezaleznie od ruchu. Ten lab bedzie kosztowac $2-4 przy czasie wykonania 2-3 godziny. Wykonaj cleanup natychmiast po zakonczeniu!

---

## Cel labu

Wdrozyc architekture hub-and-spoke z Azure Firewall jako centralnym punktem kontroli ruchu wychodzacego z ACA, z UDR wymuszajacym routing przez Firewall.

---

## Co bede umial po tym labie

- Projektowac architekture hub-and-spoke dla ACA w Bicep
- Tworzyc Azure Firewall z Firewall Policy i zestawem reguł Application + Network
- Konfigurować UDR (Route Table) z trasą `0.0.0.0/0 → Firewall private IP`
- Skojarzac Route Table z subnetem ACA przez Bicep
- Skonfigurowac VNet Peering (dwukierunkowy) miedzy hub a spoke VNet
- Wymienic FQDN wymagane przez ACA do poprawnego dzialania (ACR, Log Analytics, ARM, AAD)
- Weryfikowac ze ruch ACA jest widoczny w Diagnostic Logs Firewalla
- Rozroznic reguly Application (FQDN-based) od Network (IP/port-based) w Azure Firewall

---

## Krotki opis

Lab sklada sie z pieciu etapow:

1. **Architektura** - zrozumienie hub-and-spoke i roli UDR
2. **Hub VNet + Firewall** - nowe moduly Bicep
3. **UDR + Route Table** - module Bicep i asocjacja z subnetem ACA
4. **Deploy i weryfikacja** - wdrozenie i sprawdzenie logow Firewalla
5. **Diagnostyka** - symulacja blokowania przez brakujaca regule

Calkowity czas: ~60-90 minut.

---

## Wymagania wstepne

- Zrozumienie Lab 06.1 (VNet integration) i Lab 06.2 (NSG) - Bicep z VNet i NSG jest baza
- Azure CLI >= 2.60 z rozszerzeniem `containerapp`
- Uprawnienia Contributor do subskrypcji (tworzenie Firewalla wymaga tez rejestracji providera)
- Rejestracja providera (jednorazowo):
  ```bash
  az provider register --namespace Microsoft.Network
  ```

> **Jesli nie masz zasobow z poprzednich labow:** wykonaj deploy od zera - ten lab rozszerza infrastrukture Bicep ktora budowales w Lab 06.1 i 06.2. Pliki `infra/core/network/vnet.bicep`, `infra/core/network/nsg.bicep` musza juz istniec.

---

## Szczegolowe kroki

### ETAP 1: Architektura - Hub-and-Spoke z Azure Firewall

#### Krok 1.1 - Zrozumienie architektury hub-and-spoke

Przed zmianami:
```
Internet
    │
    ├──► StoreFrontend   [spoke VNet: 10.0.0.0/22, subnet-aca: 10.0.0.0/27]
    └──► InventoryApi    [bez kontroli ruchu wychodzacego!]
    
Ruch wychodzacy ACA (outbound):
    ACA subnet → Internet (bezposrednio, bez inspekcji)
```

Po wdrozeniu hub-and-spoke z Firewall:
```
Internet
    │  ▲ inbound/outbound przez publiczny IP Firewalla
    │
  [Azure Firewall]  ← Hub VNet: 10.1.0.0/22
    │  AzureFirewallSubnet: 10.1.0.0/26
    │
  [VNet Peering]
    │
  [ACA subnet]  ← Spoke VNet: 10.0.0.0/22, subnet-aca: 10.0.0.0/27
    │  Route Table: 0.0.0.0/0 → Firewall private IP (10.1.0.4)
    │
  StoreFrontend / InventoryApi / ProductsApi
```

**Kluczowe mechanizmy:**
- **UDR (User Defined Route):** trasa `0.0.0.0/0` kieruje caly ruch wychodzacy z subnetu ACA do prywatnego IP Firewalla - *zamiast* do domyslnej bramy Azure
- **VNet Peering:** pozwala routowac ruch miedzy hub i spoke VNet
- **Azure Firewall SNAT:** Firewall wykonuje Source NAT - zamienia prywatne IP poda ACA na swoj publiczny IP. Bez SNAT ruch zwrotny z internetu nie dotarlby do ACA
- **Asymmetric routing problem:** jezeli VNet peering nie jest skonfigurowany poprawnie lub reguly NSG blokuja ruch z hub, ACA bedzie w petli - pakiety wychodza przez Firewall ale odpowiedz nie wraca

#### Krok 1.2 - Planowanie przestrzeni adresowej

Dla tego labu uzyjemy:

| Siec | CIDR | Przeznaczenie |
|------|------|----------------|
| Hub VNet | `10.1.0.0/22` | Azure Firewall i inne centralne zasoby |
| Hub - AzureFirewallSubnet | `10.1.0.0/26` | Wymagane przez Azure Firewall (min /26) |
| Spoke VNet | `10.0.0.0/22` | Z Lab 06.1 - srodowisko ACA |
| Spoke - subnet-aca | `10.0.0.0/27` | Z Lab 06.1 - ACA Environment |

> **Dlaczego /26 dla Firewalla?** Azure Firewall wymaga subnetu o nazwie dokladnie `AzureFirewallSubnet` i rozmiarze minimum /26 (64 adresy). Azure rezerwuje adresy dla instancji Firewalla (jest aktywnie-aktywne z wieloma instancjami dla HA).

#### Krok 1.3 - Jakie FQDN musi whitelist-owac Firewall dla ACA?

ACA potrzebuje dostac sie do nastepujacych serwisow przez HTTPS (443):

**Wymagane FQDN (Application rules - Firewall):**

| FQDN | Przeznaczenie |
|------|----------------|
| `*.azurecr.io` | Azure Container Registry - pull obrazow |
| `mcr.microsoft.com` | Microsoft Container Registry - obrazy bazowe .NET, nginx |
| `*.data.mcr.microsoft.com` | MCR data endpoint |
| `management.azure.com` | Azure Resource Manager API |
| `login.microsoftonline.com` | Azure Active Directory - autoryzacja Managed Identity |
| `*.monitor.azure.com` | Azure Monitor - metryki |
| `*.ods.opinsights.azure.com` | Log Analytics - wysylanie logow |
| `*.oms.opinsights.azure.com` | Log Analytics OMS endpoint |
| `*.blob.core.windows.net` | Azure Storage - wewnetrzne operacje ACA |

**Wymagane reguly sieciowe (Network rules):**

| Protokol | Port | Przeznaczenie |
|----------|------|----------------|
| UDP | 53 | DNS resolution |
| UDP | 123 | NTP - synchronizacja czasu nodow |

---

### ETAP 2: Bicep - Hub VNet i Azure Firewall

#### Krok 2.1 - Stworzenie modulu `infra/core/network/hub-vnet.bicep`

```bicep
@description('Nazwa Hub Virtual Network')
param name string

@description('Lokalizacja zasobu')
param location string = resourceGroup().location

@description('Tagi dla zasobow')
param tags object = {}

@description('Przestrzen adresowa Hub VNet')
param hubVnetAddressPrefix string = '10.1.0.0/22'

@description('Przestrzen adresowa subnetu dla Azure Firewall (wymagane: AzureFirewallSubnet, min /26)')
param firewallSubnetPrefix string = '10.1.0.0/26'

resource hubVnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        hubVnetAddressPrefix
      ]
    }
    subnets: [
      {
        // Nazwa musi byc dokladnie 'AzureFirewallSubnet' - wymaganie Azure Firewall
        name: 'AzureFirewallSubnet'
        properties: {
          addressPrefix: firewallSubnetPrefix
        }
      }
    ]
  }
}

@description('ID zasobu Hub VNet')
output hubVnetId string = hubVnet.id

@description('Nazwa Hub VNet')
output hubVnetName string = hubVnet.name

@description('ID subnetu AzureFirewallSubnet')
output firewallSubnetId string = hubVnet.properties.subnets[0].id
```

#### Krok 2.2 - Stworzenie modulu `infra/core/network/firewall.bicep`

```bicep
@description('Nazwa Azure Firewall')
param name string

@description('Lokalizacja zasobu')
param location string = resourceGroup().location

@description('Tagi dla zasobow')
param tags object = {}

@description('ID subnetu AzureFirewallSubnet')
param firewallSubnetId string

@description('Nazwa publicznego IP dla Firewalla')
param publicIpName string

resource firewallPublicIp 'Microsoft.Network/publicIPAddresses@2024-01-01' = {
  name: publicIpName
  location: location
  tags: tags
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource firewallPolicy 'Microsoft.Network/firewallPolicies@2024-01-01' = {
  name: '${name}-policy'
  location: location
  tags: tags
  properties: {
    sku: {
      tier: 'Standard'
    }
    threatIntelMode: 'Alert'
  }
}

resource firewallRuleCollectionGroup 'Microsoft.Network/firewallPolicies/ruleCollectionGroups@2024-01-01' = {
  name: 'aca-rules'
  parent: firewallPolicy
  properties: {
    priority: 100
    ruleCollections: [
      // ── APPLICATION RULES (FQDN-based) ──────────────────────────────────
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'aca-required-fqdn'
        priority: 100
        action: {
          type: 'Allow'
        }
        rules: [
          {
            ruleType: 'ApplicationRule'
            name: 'allow-acr'
            protocols: [ { protocolType: 'Https', port: 443 } ]
            targetFqdns: [ '*.azurecr.io' ]
            sourceAddresses: [ '*' ]
            description: 'Azure Container Registry - pull obrazow Docker'
          }
          {
            ruleType: 'ApplicationRule'
            name: 'allow-mcr'
            protocols: [ { protocolType: 'Https', port: 443 } ]
            targetFqdns: [ 'mcr.microsoft.com', '*.data.mcr.microsoft.com' ]
            sourceAddresses: [ '*' ]
            description: 'Microsoft Container Registry - obrazy bazowe .NET, nginx'
          }
          {
            ruleType: 'ApplicationRule'
            name: 'allow-azure-management'
            protocols: [ { protocolType: 'Https', port: 443 } ]
            targetFqdns: [
              'management.azure.com'
              'login.microsoftonline.com'
            ]
            sourceAddresses: [ '*' ]
            description: 'Azure ARM API i AAD - Managed Identity autoryzacja'
          }
          {
            ruleType: 'ApplicationRule'
            name: 'allow-log-analytics'
            protocols: [ { protocolType: 'Https', port: 443 } ]
            targetFqdns: [
              '*.ods.opinsights.azure.com'
              '*.oms.opinsights.azure.com'
              '*.monitor.azure.com'
            ]
            sourceAddresses: [ '*' ]
            description: 'Log Analytics i Azure Monitor - logi i metryki ACA'
          }
          {
            ruleType: 'ApplicationRule'
            name: 'allow-storage'
            protocols: [ { protocolType: 'Https', port: 443 } ]
            targetFqdns: [ '*.blob.core.windows.net' ]
            sourceAddresses: [ '*' ]
            description: 'Azure Storage - wewnetrzne operacje platformy ACA'
          }
        ]
      }
      // ── NETWORK RULES (port/protocol-based) ─────────────────────────────
      {
        ruleCollectionType: 'FirewallPolicyFilterRuleCollection'
        name: 'aca-required-network'
        priority: 200
        action: {
          type: 'Allow'
        }
        rules: [
          {
            ruleType: 'NetworkRule'
            name: 'allow-dns'
            ipProtocols: [ 'UDP' ]
            sourceAddresses: [ '*' ]
            destinationAddresses: [ '*' ]
            destinationPorts: [ '53' ]
            description: 'DNS resolution'
          }
          {
            ruleType: 'NetworkRule'
            name: 'allow-ntp'
            ipProtocols: [ 'UDP' ]
            sourceAddresses: [ '*' ]
            destinationAddresses: [ '*' ]
            destinationPorts: [ '123' ]
            description: 'NTP - synchronizacja czasu nodow ACA'
          }
        ]
      }
    ]
  }
}

resource firewall 'Microsoft.Network/azureFirewalls@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    sku: {
      name: 'AZFW_VNet'
      tier: 'Standard'
    }
    firewallPolicy: {
      id: firewallPolicy.id
    }
    ipConfigurations: [
      {
        name: 'fw-ip-config'
        properties: {
          subnet: {
            id: firewallSubnetId
          }
          publicIPAddress: {
            id: firewallPublicIp.id
          }
        }
      }
    ]
  }
  dependsOn: [
    firewallRuleCollectionGroup
  ]
}

@description('Prywatny IP Azure Firewall (uzywany jako next hop w UDR)')
output firewallPrivateIp string = firewall.properties.ipConfigurations[0].properties.privateIPAddress

@description('Publiczny IP Azure Firewall')
output firewallPublicIp string = firewallPublicIp.properties.ipAddress

@description('ID zasobu Azure Firewall')
output firewallId string = firewall.id
```

#### Krok 2.3 - Stworzenie modulu `infra/core/network/route-table.bicep`

```bicep
@description('Nazwa Route Table (UDR)')
param name string

@description('Lokalizacja zasobu')
param location string = resourceGroup().location

@description('Tagi dla zasobow')
param tags object = {}

@description('Prywatny IP Azure Firewall - next hop dla trasy domyslnej')
param firewallPrivateIp string

resource routeTable 'Microsoft.Network/routeTables@2024-01-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    // Wylacz propagacje tras BGP - chcemy aby nasza trasa miala pierwszenstwo
    disableBgpRoutePropagation: true
    routes: [
      {
        name: 'route-to-firewall'
        properties: {
          // Caly ruch wychodzacy kieruj przez Firewall
          addressPrefix: '0.0.0.0/0'
          nextHopType: 'VirtualAppliance'
          nextHopIpAddress: firewallPrivateIp
        }
      }
    ]
  }
}

@description('ID zasobu Route Table')
output routeTableId string = routeTable.id

@description('Nazwa Route Table')
output routeTableName string = routeTable.name
```

#### Krok 2.4 - Aktualizacja `infra/core/network/vnet.bicep` - dodanie Route Table

Rozszerz istniejacy `infra/core/network/vnet.bicep` o opcjonalny parametr `routeTableId`:

```bicep
@description('ID Route Table do skojarzenia z subnetem ACA (opcjonalne)')
param routeTableId string = ''
```

Nastepnie w definicji subnetu dodaj atrybut `routeTable`:

```bicep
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
      networkSecurityGroup: !empty(nsgId) ? { id: nsgId } : null
      // ← NOWY ATRYBUT: Route Table skojarzony z subnetem
      routeTable: !empty(routeTableId) ? { id: routeTableId } : null
    }
  }
]
```

#### Krok 2.5 - Aktualizacja `infra/main.bicep` - dodanie hub VNet, Firewalla, UDR i peeringu

Dodaj nowe parametry na poczatku `main.bicep`:

```bicep
@description('Czy wdrozyc Azure Firewall z hub-and-spoke (wymaga vnetEnabled = true)')
param firewallEnabled bool = false
```

Dodaj nowe zmienne:

```bicep
var hubVnetName = 'vnet-hub-${environmentName}'
var firewallName = 'fw-${environmentName}'
var routeTableName = 'rt-${environmentName}-aca'
```

Dodaj moduly (po definicji modulu `nsg`):

```bicep
// Hub VNet z subnetem dla Azure Firewall
module hubVnet 'core/network/hub-vnet.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'hub-vnet'
  scope: rg
  params: {
    name: hubVnetName
    location: location
    tags: tags
  }
}

// Azure Firewall w hub VNet
module firewall 'core/network/firewall.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'firewall'
  scope: rg
  params: {
    name: firewallName
    location: location
    tags: tags
    firewallSubnetId: hubVnet.outputs.firewallSubnetId
    publicIpName: 'pip-fw-${environmentName}'
  }
}

// Route Table: 0.0.0.0/0 → Firewall private IP
module routeTable 'core/network/route-table.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'route-table'
  scope: rg
  params: {
    name: routeTableName
    location: location
    tags: tags
    firewallPrivateIp: firewall.outputs.firewallPrivateIp
  }
}

// VNet Peering: Spoke → Hub
module spokePeeringToHub 'core/network/vnet-peering.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'spoke-to-hub-peering'
  scope: rg
  params: {
    localVnetName: vnetName
    remoteVnetId: hubVnet.outputs.hubVnetId
    peeringName: 'spoke-to-hub'
    allowForwardedTraffic: true
    useRemoteGateways: false
  }
}

// VNet Peering: Hub → Spoke
module hubPeeringToSpoke 'core/network/vnet-peering.bicep' = if (vnetEnabled && firewallEnabled) {
  name: 'hub-to-spoke-peering'
  scope: rg
  params: {
    localVnetName: hubVnetName
    remoteVnetId: vnet.outputs.vnetId
    peeringName: 'hub-to-spoke'
    allowForwardedTraffic: true
    useRemoteGateways: false
    allowGatewayTransit: false
  }
}
```

Zaktualizuj wywolanie modulu `vnet` aby przekazac `routeTableId`:

```bicep
module vnet 'core/network/vnet.bicep' = if (vnetEnabled) {
  name: 'vnet'
  scope: rg
  params: {
    name: vnetName
    location: location
    tags: tags
    nsgId: nsg.outputs.nsgId
    routeTableId: (vnetEnabled && firewallEnabled) ? routeTable.outputs.routeTableId : ''
  }
}
```

Dodaj output:

```bicep
output AZURE_FIREWALL_PUBLIC_IP string = (vnetEnabled && firewallEnabled) ? firewall.outputs.firewallPublicIp : ''
```

#### Krok 2.6 - Stworzenie modulu `infra/core/network/vnet-peering.bicep`

```bicep
@description('Nazwa lokalnego VNet (w ktorym tworzymy peering)')
param localVnetName string

@description('ID zdalnego VNet')
param remoteVnetId string

@description('Nazwa peeringu')
param peeringName string

@description('Czy zezwolic na forwarded traffic')
param allowForwardedTraffic bool = true

@description('Czy uzywac zdalnych gateway (dla VPN/ExpressRoute)')
param useRemoteGateways bool = false

@description('Czy zezwolic na gateway transit (strona gateway)')
param allowGatewayTransit bool = false

resource localVnet 'Microsoft.Network/virtualNetworks@2024-01-01' existing = {
  name: localVnetName
}

resource peering 'Microsoft.Network/virtualNetworks/virtualNetworkPeerings@2024-01-01' = {
  name: peeringName
  parent: localVnet
  properties: {
    remoteVirtualNetwork: {
      id: remoteVnetId
    }
    allowVirtualNetworkAccess: true
    allowForwardedTraffic: allowForwardedTraffic
    allowGatewayTransit: allowGatewayTransit
    useRemoteGateways: useRemoteGateways
  }
}

@description('ID zasobu peeringu')
output peeringId string = peering.id
```

#### Krok 2.7 - Aktualizacja NSG o reguły dla ruchu z hub VNet

NSG na subnecie ACA musi przepuszczac ruch z hub VNet (Firewall odpowiedzi wracajace z internetu):

Zaktualizuj `infra/core/network/nsg.bicep` dodajac regule inbound dla hub VNet:

```bicep
{
  name: 'AllowHubVnetInbound'
  properties: {
    priority: 90
    direction: 'Inbound'
    access: 'Allow'
    protocol: '*'
    sourceAddressPrefix: '10.1.0.0/22'   // Hub VNet CIDR
    sourcePortRange: '*'
    destinationAddressPrefix: 'VirtualNetwork'
    destinationPortRange: '*'
    description: 'Ruch powrotny z Firewalla (hub VNet) do ACA'
  }
}
```

> **Dlaczego ta reguła jest potrzebna?** Bez niej NSG `DenyAllInbound` (priorytet 4096) blokuje ruch zwrotny z Firewalla. Firewall wykonuje SNAT, wiec ruch zwrotny przychodzi z prywatnego IP Firewalla (10.1.0.4), ktory jest w hub VNet (10.1.0.0/22) - nie z `VirtualNetwork` tag spoke.

#### Krok 2.8 - Weryfikacja Bicep przed deployem

```bash
cd /home/seba/Repos/aca-workshop

# Sprawdz nowe pliki
ls -la infra/core/network/

# Lint wszystkich nowych modulow
az bicep lint --file infra/core/network/hub-vnet.bicep
az bicep lint --file infra/core/network/firewall.bicep
az bicep lint --file infra/core/network/route-table.bicep
az bicep lint --file infra/core/network/vnet-peering.bicep
az bicep lint --file infra/main.bicep

# Kompilacja - wykryje bledy referencji miedzy modulami
az bicep build --file infra/main.bicep
```

---

### ETAP 3: Deploy

#### Krok 3.1 - Deploy z Azure Firewall

```bash
RESOURCE_GROUP="rg-samplestore"
IMAGE_TAG="lab06-3"

az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters \
    environmentName="samplestore" \
    location="polandcentral" \
    usePlaceholderImage=false \
    productsApiImageTag="$IMAGE_TAG" \
    inventoryApiImageTag="$IMAGE_TAG" \
    storeFrontendImageTag="$IMAGE_TAG" \
    vnetEnabled=true \
    internalOnly=false \
    firewallEnabled=true \
  --name "samplestore-lab063-$(date +%Y%m%d-%H%M%S)"
```

> **Czas wdrozenia:** Azure Firewall zajmuje **8-12 minut** do wdrozenia. Caly deployment to ~15-20 minut.
>
> **Obrazy Docker:** Jesli nie masz obrazow z tagiem `lab06-3`, mozesz uzyc `lab06` lub `lab06-2` z poprzednich labow (obrazy sie nie zmienily - zmieniamy tylko infrastrukture).

#### Krok 3.2 - Weryfikacja deployment zakonczonego sukcesem

```bash
# Sprawdz zasoby w RG
az resource list -g $RESOURCE_GROUP \
  --query "[].{name:name, type:type}" \
  -o table

# Powinny byc m.in.:
# fw-samplestore       Microsoft.Network/azureFirewalls
# vnet-hub-samplestore Microsoft.Network/virtualNetworks
# rt-samplestore-aca   Microsoft.Network/routeTables
# pip-fw-samplestore   Microsoft.Network/publicIPAddresses

# Sprawdz prywatny IP Firewalla
FW_PRIVATE_IP=$(az network firewall show \
  -g $RESOURCE_GROUP \
  -n "fw-samplestore" \
  --query "ipConfigurations[0].properties.privateIPAddress" -o tsv)
echo "Firewall private IP: $FW_PRIVATE_IP"

# Sprawdz publiczny IP Firewalla
FW_PUBLIC_IP=$(az network public-ip show \
  -g $RESOURCE_GROUP \
  -n "pip-fw-samplestore" \
  --query "ipAddress" -o tsv)
echo "Firewall public IP: $FW_PUBLIC_IP"
```

#### Krok 3.3 - Weryfikacja UDR na subnecie ACA

```bash
VNET_NAME=$(az network vnet list -g $RESOURCE_GROUP \
  --query "[?!contains(name,'hub')].name" -o tsv)

# Sprawdz Route Table skojarzona z subnetem ACA
az network vnet subnet show \
  -g $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  -n subnet-aca \
  --query "{name:name, routeTable:routeTable.id, nsg:networkSecurityGroup.id}" \
  -o json

# Sprawdz trasy w Route Table
RT_NAME=$(az network route-table list -g $RESOURCE_GROUP \
  --query "[0].name" -o tsv)
az network route-table route list \
  -g $RESOURCE_GROUP \
  --route-table-name $RT_NAME \
  -o table
```

Oczekiwany output dla tras:
```
Name                AddressPrefix    NextHopType       NextHopIpAddress
------------------  ---------------  ----------------  ----------------
route-to-firewall   0.0.0.0/0        VirtualAppliance  10.1.0.4
```

#### Krok 3.4 - Weryfikacja VNet Peering

```bash
# Peering na spoke VNet (powinien byc Connected)
az network vnet peering list \
  -g $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --query "[].{name:name, state:peeringState, remote:remoteVirtualNetwork.id}" \
  -o table

# Peering na hub VNet (powinien byc Connected)
HUB_VNET_NAME="vnet-hub-samplestore"
az network vnet peering list \
  -g $RESOURCE_GROUP \
  --vnet-name $HUB_VNET_NAME \
  --query "[].{name:name, state:peeringState}" \
  -o table
```

Oba peeringi musza miec stan `Connected`. Jesli jeden jest `Initiated` - peering nie jest jeszcze kompletny (oba kierunki musza byc skonfigurowane).

#### Krok 3.5 - Weryfikacja ze ACA nadal dziala

```bash
# Pobierz URL InventoryApi
INVENTORY_URL=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name,'inventory')].properties.configuration.ingress.fqdn" \
  -o tsv)
echo "Inventory URL: https://$INVENTORY_URL"

# Test health
curl -sv "https://$INVENTORY_URL/health" 2>&1 | grep -E "< HTTP|status"

# Test endpoint
curl -s "https://$INVENTORY_URL/inventory" | head -c 300
```

Jesli aplikacja odpowiada - ruch wychodzacy (do ACR przy pull, do Log Analytics, do ARM API) przechodzi przez Firewall zgodnie z regułami.

---

### ETAP 4: Weryfikacja logow Firewalla

#### Krok 4.1 - Wlaczenie Diagnostic Settings dla Firewalla

Firewall domyslnie nie wysyla logow. Musisz wlaczyc Diagnostic Settings:

```bash
LOG_ANALYTICS_ID=$(az monitor log-analytics workspace list \
  -g $RESOURCE_GROUP \
  --query "[0].id" -o tsv)

FW_ID=$(az network firewall show \
  -g $RESOURCE_GROUP \
  -n "fw-samplestore" \
  --query "id" -o tsv)

az monitor diagnostic-settings create \
  --name "fw-diagnostics" \
  --resource $FW_ID \
  --workspace $LOG_ANALYTICS_ID \
  --logs '[
    {"category":"AzureFirewallApplicationRule","enabled":true},
    {"category":"AzureFirewallNetworkRule","enabled":true}
  ]' \
  --metrics '[
    {"category":"AllMetrics","enabled":true}
  ]'
```

#### Krok 4.2 - Wygenerowanie ruchu testowego

```bash
# Wygeneruj kilka requestow przez InventoryApi
for i in {1..5}; do
  curl -s -o /dev/null "https://$INVENTORY_URL/inventory"
  curl -s -o /dev/null -X POST "https://$INVENTORY_URL/inventory/sync"
  echo "Request $i"
  sleep 3
done

echo "Odczekaj 3-5 minut na pojawienie sie logow w Log Analytics..."
sleep 180
```

#### Krok 4.3 - Zapytania KQL do logow Firewalla

```bash
LOG_ANALYTICS_WORKSPACE_ID=$(az monitor log-analytics workspace list \
  -g $RESOURCE_GROUP \
  --query "[0].customerId" -o tsv)

# Application Rules - ruch HTTPS/FQDN przez Firewall
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_WORKSPACE_ID \
  --analytics-query "
    AzureDiagnostics
    | where Category == 'AzureFirewallApplicationRule'
    | where TimeGenerated > ago(30m)
    | project TimeGenerated, msg_s, Protocol_s, FQDN_s, Action_s
    | order by TimeGenerated desc
    | take 30
  " \
  -o table
```

```bash
# Network Rules - DNS i NTP przez Firewall
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_WORKSPACE_ID \
  --analytics-query "
    AzureDiagnostics
    | where Category == 'AzureFirewallNetworkRule'
    | where TimeGenerated > ago(30m)
    | project TimeGenerated, msg_s, Protocol_s, DestinationPort_d, Action_s
    | order by TimeGenerated desc
    | take 20
  " \
  -o table
```

Powinienes zobaczyc logi z `Action: Allow` dla FQDN takich jak `*.azurecr.io`, `management.azure.com`, `login.microsoftonline.com`.

---

### ETAP 5: Diagnostyka - symulacja blokowania

#### Krok 5.1 - Usuniecie reguly dla ACR i obserwacja efektow

```bash
# Znajdz ID Rule Collection Group
FW_POLICY_NAME="fw-samplestore-policy"

# Usun regule allow-acr z kolekcji (CLI - tymczasowe)
az network firewall policy rule-collection-group collection rule remove \
  -g $RESOURCE_GROUP \
  --policy-name $FW_POLICY_NAME \
  --rule-collection-group-name "aca-rules" \
  --collection-name "aca-required-fqdn" \
  --name "allow-acr"

echo "Regula usunieta. Czekaj na efekt - ACA probuje co jakis czas pobrac obraz..."
sleep 60

# Sprawdz logi systemowe ACA - bledy pull
az containerapp logs show \
  -g $RESOURCE_GROUP \
  -n $(az containerapp list -g $RESOURCE_GROUP --query "[?contains(name,'products')].name" -o tsv) \
  --type system --tail 20
```

Powinienes zobaczyc w logach `Failed to pull image` lub `connection refused` po kilku minutach (ACA nie probuje pullic przy kazdym restarcie - tylko gdy rewizja jest niedostepna lub podczas tworzenia nowych replik).

```bash
# Sprawdz Firewall logi - powinny byc Deny dla *.azurecr.io
az monitor log-analytics query \
  --workspace $LOG_ANALYTICS_WORKSPACE_ID \
  --analytics-query "
    AzureDiagnostics
    | where Category == 'AzureFirewallApplicationRule'
    | where TimeGenerated > ago(10m)
    | where Action_s == 'Deny'
    | project TimeGenerated, FQDN_s, msg_s
  " \
  -o table
```

#### Krok 5.2 - Przywrocenie reguly

```bash
# Przywroc przez ponowny deploy (najpewniejsza metoda)
az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters \
    environmentName="samplestore" \
    location="polandcentral" \
    usePlaceholderImage=false \
    productsApiImageTag="lab06-3" \
    inventoryApiImageTag="lab06-3" \
    storeFrontendImageTag="lab06-3" \
    vnetEnabled=true \
    internalOnly=false \
    firewallEnabled=true \
  --name "samplestore-restore-$(date +%Y%m%d-%H%M%S)"
```

---

## Cleanup

> **WAZNE:** Azure Firewall kosztuje ~$1.25/h. Usun zasoby natychmiast po zakonczeniu labu!

```bash
az group delete --name rg-samplestore --yes --no-wait

# Monitoruj postep - Firewall moze sie dluzej usuwac
watch -n 30 "az group show --name rg-samplestore --query properties.provisioningState -o tsv 2>/dev/null || echo 'RG usunieta'"
```

> **Alternatywa przed Lab 06.4:** Jesli planujesz od razu robic Lab 06.4 (Private Endpoints), mozesz pozostawic zasoby. Jednak ze wzgledu na koszt Firewalla ($1.25/h) zalecam cleanup i odtworzenie przy nastepnej sesji.

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Zaprojektowales i wdrozyłes architekture hub-and-spoke z Azure Firewall w Bicep
- Rozumiesz role UDR (`0.0.0.0/0 → VirtualAppliance`) w wymuszaniu ruchu przez Firewall
- Wiesz ze VNet Peering musi byc **dwukierunkowy** (spoke→hub i hub→spoke)
- Skonfigururowaes reguly Application (FQDN) i Network (port/protokol) w Azure Firewall Policy
- Wiesz ze NSG na subnecie ACA musi przepuszczac ruch zwrotny z hub VNet (Firewall SNAT)
- Zweryfikowales ruch ACA w logach Firewalla przez KQL
- Rozumiesz koszt Azure Firewall i wiesz kiedy NAT Gateway jest tansza alternatywa

---

## Materialy do dalszej nauki

- [ACA Firewall Integration](https://learn.microsoft.com/en-us/azure/container-apps/firewall-integration)
- [Azure Firewall Overview](https://learn.microsoft.com/en-us/azure/firewall/overview)
- [UDR Overview](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview)
- [Hub-and-Spoke Network Topology](https://learn.microsoft.com/en-us/azure/architecture/networking/hub-spoke-vnet-architecture)
- [NAT Gateway jako alternatywa](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview)

---

## Nastepny lab

→ [Lab 06.4 - Private Endpoints dla zaleznosci](./lab06-4-private-endpoints.md)

---

*Czas wykonania: ~60-90 minut | Koszt: ~$2-4 USD (Firewall ~$1.25/h!) | Cleanup: OBOWIAZKOWY natychmiast*
