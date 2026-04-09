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
