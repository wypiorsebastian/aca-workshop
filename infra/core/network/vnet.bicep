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

@description('ID Route Table do skojarzenia z subnetem ACA (opcjonalne)')
param routeTableId string = ''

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
          routeTable: !empty(routeTableId) ? { id: routeTableId } : null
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
