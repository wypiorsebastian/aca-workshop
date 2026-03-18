# Notatki - Lab 02.3: Limity, kvoty i polityki środowiska ACA

Data rozpoczęcia: 2026-03-16
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia które warto zapamiętać

```bash
# Pełne właściwości środowiska
az containerapp env show --name cae-samplestore --resource-group rg-samplestore -o json

# Status mTLS
az containerapp env show --name cae-samplestore --resource-group rg-samplestore \
  --query "properties.peerAuthentication" -o json

# Quotas przez REST API
az rest --method GET \
  --url "https://management.azure.com/subscriptions/$(az account show --query id -o tsv)/providers/Microsoft.App/locations/polandcentral/usages?api-version=2024-03-01" \
  --query "value[].{name:name.localizedValue, current:currentValue, limit:limit}" -o table

# Historia rewizji
az containerapp revision list -g rg-samplestore -n <app-name> \
  --query "[].{name:name, active:properties.active, created:properties.createdTime}" -o table
```

## Wyniki inspekcji środowiska

| Właściwość | Wartość |
|-----------|---------|
| `staticIp` | |
| `defaultDomain` | |
| `infrastructureResourceGroup` | |
| `peerAuthentication` (przed) | |
| `peerAuthentication` (po) | |

## Problemy napotkane i rozwiązania

| Problem | Rozwiązanie |
|---------|-------------|
| | |

## Co mnie zaskoczyło / Co było trudne

-

## Pytania do sprawdzenia później

-

## Powiązane dokumenty

- [ACA Quotas](https://learn.microsoft.com/en-us/azure/container-apps/quotas)
- [mTLS in ACA](https://learn.microsoft.com/en-us/azure/container-apps/mtls)
- [Revision change types](https://learn.microsoft.com/en-us/azure/container-apps/revisions#change-types)
