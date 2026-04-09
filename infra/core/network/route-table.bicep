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
