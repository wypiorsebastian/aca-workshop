# Notatki - Lab 05.1: HTTP Scaling i tuning concurrent requests

Data rozpoczecia: 2026-03-30
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Liczba aktywnych replik Container App
az containerapp replica list \
  --resource-group rg-samplestore \
  --name <nazwa-app> \
  --query "length(@)" --output tsv

# Konfiguracja scale dla Container App
az containerapp show \
  --resource-group rg-samplestore \
  --name <nazwa-app> \
  --query "properties.template.scale" --output json

# Test obciazeniowy (hey): 50 concurrent przez 60s
hey -c 50 -z 60s "https://<fqdn>/inventory"

# Watch na repliki podczas testu
watch -n 10 "az containerapp replica list --resource-group rg-samplestore --name <app> --query 'length(@)' -o tsv"

# KQL - zdarzenia skalowania
# ContainerAppSystemLogs_CL | where Type_s == "ScaleChanged" | order by TimeGenerated desc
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

- [Oficjalna dokumentacja ACA Scaling](https://learn.microsoft.com/en-us/azure/container-apps/scale-app)
- [KEDA HTTP Add-on](https://keda.sh/docs/scalers/http/)
- [hey - HTTP load testing tool](https://github.com/rakyll/hey)
