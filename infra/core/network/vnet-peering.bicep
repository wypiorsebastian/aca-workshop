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
