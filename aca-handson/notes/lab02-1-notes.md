# Notatki - Lab 02.1: Workload Profiles: Consumption vs Dedicated

Data rozpoczęcia: 2026-03-16
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia które warto zapamiętać

```bash
# Sprawdź profile workload w środowisku
az containerapp env show --name cae-samplestore --resource-group rg-samplestore \
  --query "properties.workloadProfiles" -o json

# Sprawdź na którym profilu działa Container App
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.workloadProfileName" -o tsv

# Lista profili workload
az containerapp env workload-profile list \
  --name cae-samplestore --resource-group rg-samplestore -o table
```

## Problemy napotkane i rozwiązania

| Problem | Rozwiązanie |
|---------|-------------|
| | |

## Co mnie zaskoczyło / Co było trudne

-

## Wyniki pomiarów latencji

| Konfiguracja | Wywołanie 1 | 2 | 3 | 4 | 5 | Średnia |
|-------------|-------------|---|---|---|---|---------|
| Consumption (baseline) | | | | | | |
| Dedicated D4 | | | | | | |

## Pytania do sprawdzenia później

-

## Powiązane dokumenty

- [Workload profiles overview](https://learn.microsoft.com/en-us/azure/container-apps/workload-profiles-overview)
- [ACA Pricing](https://azure.microsoft.com/en-us/pricing/details/container-apps/)
