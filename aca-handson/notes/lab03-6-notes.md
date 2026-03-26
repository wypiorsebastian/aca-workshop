# Notatki - Lab 03.6: Health Probes: Liveness, Readiness i Startup

Data rozpoczecia: 2026-03-26
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Sprawdz proby dla container app
az containerapp show -n ca-inventory-api -g rg-samplestore \
  --query "properties.template.containers[0].probes" -o json

# Strumieniuj logi systemowe (probe events, restarts)
az containerapp logs show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --type system \
  --follow

# Strumieniuj logi konsoli (aplikacja)
az containerapp logs show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --type console \
  --follow

# Sprawdz stan rewizji
az containerapp revision list \
  --name ca-products-api \
  --resource-group rg-samplestore \
  -o table

# Sprawdz proby wszystkich serwisow naraz
for app in ca-products-api ca-inventory-api ca-store-frontend; do
  echo "=== $app ==="
  az containerapp show -n $app -g rg-samplestore \
    --query "properties.template.containers[0].probes[].{type:type, path:httpGet.path, period:periodSeconds, failure:failureThreshold}" \
    -o table
done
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

- [Health probes w ACA - dokumentacja](https://learn.microsoft.com/en-us/azure/container-apps/health-probes)
- [ASP.NET Core Health Checks](https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/health-checks)
- [Oficjalna dokumentacja ACA](https://learn.microsoft.com/en-us/azure/container-apps/)
