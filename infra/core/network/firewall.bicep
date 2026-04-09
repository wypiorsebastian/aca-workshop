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
