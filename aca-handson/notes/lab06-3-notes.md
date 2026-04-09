# Notatki - Lab 06.3: Azure Firewall + UDR: Kontrola ruchu wychodzacego

Data rozpoczecia: 2026-04-01
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Prywatny IP Firewalla
az network firewall show -g rg-samplestore -n fw-samplestore \
  --query "ipConfigurations[0].properties.privateIPAddress" -o tsv

# Trasy w Route Table
az network route-table route list -g rg-samplestore \
  --route-table-name rt-samplestore-aca -o table

# Stan VNet Peering
az network vnet peering list -g rg-samplestore \
  --vnet-name vnet-samplestore -o table

# Logi Firewalla - Application Rules
# (w Log Analytics KQL)
# AzureDiagnostics
# | where Category == 'AzureFirewallApplicationRule'
# | where TimeGenerated > ago(30m)
# | project TimeGenerated, FQDN_s, Action_s
# | order by TimeGenerated desc
```

## Problemy napotkane i rozwiazania

| Problem | Rozwiazanie |
|---------|-------------|
| | |

## Co mnie zaskoczylo / Co bylo trudne

-

## Pytania do sprawdzenia pozniej

-

## Powiazane dokumenty

- [ACA Firewall Integration](https://learn.microsoft.com/en-us/azure/container-apps/firewall-integration)
- [Azure Firewall Overview](https://learn.microsoft.com/en-us/azure/firewall/overview)
- [UDR Overview](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview)
