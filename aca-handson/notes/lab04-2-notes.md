# Notatki - Lab 04.2: Montowanie sekretow jako woluminow

Data rozpoczecia: 2026-03-30
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Sprawdz woluminy Container App
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.template.volumes" -o json

# Sprawdz volume mounts kontenera
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.template.containers[0].volumeMounts" -o json

# Lista plikow w /mnt/secrets/ wewnatrz kontenera
az containerapp exec -g rg-samplestore -n <app-name> --command "/bin/sh"
# wewnatrz: ls -la /mnt/secrets/

# Sprawdz uprawnienia pliku (read-only 0444)
# wewnatrz: stat /mnt/secrets/inventory-db-connection-string

# Purge soft-deleted Key Vault po cleanup
az keyvault list-deleted --query "[].{name:name, location:properties.location}" -o table
az keyvault purge --name <kv-name> --location polandcentral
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

- [ACA Secret Volumes](https://learn.microsoft.com/en-us/azure/container-apps/manage-secrets?tabs=azure-cli#secrets-volume-mounts)
- [ASP.NET Core AddKeyPerFile](https://learn.microsoft.com/en-us/dotnet/api/microsoft.extensions.configuration.keyperfileconfigurationbuilderextensions.addkeyperfile)
