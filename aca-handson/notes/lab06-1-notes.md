# Notatki - Lab 06.1: Custom VNet Integration

Data rozpoczecia: 2026-03-31
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Sprawdz konfiguracje VNet srodowiska ACA
az containerapp env show \
  --name cae-samplestore \
  --resource-group rg-samplestore \
  --query '{staticIp: properties.staticIp, vnetConfig: properties.vnetConfiguration, infraRG: properties.infrastructureResourceGroup}' \
  -o json

# Znajdz automatycznie tworzona grupe zasobow infrastrukturalnych
az group list --query "[?starts_with(name, 'ME_')].name" -o tsv

# Sprawdz prywatna stref DNS w ME_* RG
ME_RG=$(az group list --query "[?starts_with(name, 'ME_')].name" -o tsv)
az network private-dns zone list --resource-group "$ME_RG" -o table

# Weryfikacja delegacji subnetu
az network vnet subnet show \
  --name subnet-aca \
  --vnet-name vnet-samplestore \
  --resource-group rg-samplestore \
  --query 'delegations[].properties.serviceName' -o tsv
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

- [ACA VNet Integration](https://learn.microsoft.com/en-us/azure/container-apps/vnet-custom)
- [Subnet requirements](https://learn.microsoft.com/en-us/azure/container-apps/networking)
- [Plik labu](../lab06-1-vnet.md)
