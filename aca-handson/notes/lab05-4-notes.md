# Notatki - Lab 05.4: CPU/Memory Scaling i skalowalność mieszana

Data rozpoczecia: 2026-03-31
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Sprawdz aktualne reguly skalowania Container App
az containerapp show \
  --resource-group rg-samplestore \
  --name <nazwa-app> \
  --query "properties.template.scale" \
  --output json

# Obserwuj repliki w czasie rzeczywistym
watch -n 15 "az containerapp replica list \
  --resource-group rg-samplestore \
  --name <nazwa-app> \
  --query 'length(@)' \
  --output tsv"

# Metryki CPU z Azure Monitor
az monitor metrics list \
  --resource <resource-id> \
  --metric "CpuUsageNanoCores" \
  --aggregation Average \
  --interval PT1M \
  --output table

# Weryfikacja Bicep
az bicep build --file infra/main.bicep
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

- [ACA Scale Rules](https://learn.microsoft.com/en-us/azure/container-apps/scale-app)
- [KEDA CPU Scaler](https://keda.sh/docs/scalers/cpu/)
- [KEDA Memory Scaler](https://keda.sh/docs/scalers/memory/)
