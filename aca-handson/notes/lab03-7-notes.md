# Notatki - Lab 03.7: Zasoby, zmienne środowiskowe, init containers i sidecar

Data rozpoczęcia: 2026-03-27
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia które warto zapamiętać

```bash
# Sprawdzenie listy kontenerów w replice
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.containers[].name" \
  --output table

# Logi konkretnego kontenera w replice
az containerapp logs show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --replica $REPLICA \
  --container otel-collector \
  --tail 50

# Exec do kontenera (jak kubectl exec)
az containerapp exec \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --replica $REPLICA \
  --container otel-collector \
  --command /bin/sh

# Sprawdzenie init containers
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.initContainers[].name" \
  --output table

# Sprawdzenie woluminów
az containerapp show \
  --name ca-inventory-$TOKEN \
  --resource-group rg-samplestore \
  --query "properties.template.volumes" \
  --output json
```

## Problemy napotkane i rozwiązania

| Problem | Rozwiązanie |
|---------|-------------|
| Init container (curlimages/curl - Alpine/musl) nie mógł rozwiązać krótkiej nazwy DNS `http://ca-products-heyrinfiekoka` | Przekazać pełne FQDN z Bicep output (`productsApi.outputs.fqdn`). musl libc (Alpine) nie rozwiązuje short-form DNS bez search domains tak jak glibc (.NET). Użyć `http://ca-products-heyrinfiekoka.internal.xxx.azurecontainerapps.io` |

## Co mnie zaskoczyło / Co było trudne

- **musl vs glibc DNS**: .NET (glibc) rozwiązuje `http://ca-app-name` przez search domains automatycznie. Alpine/musl tego nie robi — wymaga pełnego FQDN. Problem nie był widoczny z aplikacji .NET, tylko z init containera opartego na Alpine.
- **Debugowanie init containera**: po zakończeniu init containera ACA usuwa go z repliki — `az containerapp logs show --container check-products-api` zwraca "Could not find container". Logi z init containera trzeba czytać bardzo szybko po starcie repliki lub przez Log Analytics.

## Pytania do sprawdzenia później

-

## Powiązane dokumenty

- [Oficjalna dokumentacja - Multi-container pods](https://learn.microsoft.com/en-us/azure/container-apps/containers)
- [Init containers w ACA](https://learn.microsoft.com/en-us/azure/container-apps/init-containers)
- [Woluminy efemeryczne w ACA](https://learn.microsoft.com/en-us/azure/container-apps/storage-mounts)
- [OTel Collector - konfiguracja](https://opentelemetry.io/docs/collector/configuration/)
