# Notatki - Lab 04.1: Sekrety wbudowane ACA i referencje do Key Vault

Data rozpoczecia: 2026-03-30
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Lista sekretow w Container App (wartosci ukryte)
az containerapp secret list -g rg-samplestore -n <app-name> -o table

# Dodaj sekret inline przez CLI
az containerapp secret set -g rg-samplestore -n <app-name> --secrets "klucz=wartosc"

# Usun sekret przez CLI
az containerapp secret remove -g rg-samplestore -n <app-name> --secret-names "klucz"

# Historia wersji sekretu w Key Vault
az keyvault secret list-versions --vault-name <kv-name> --name <secret-name> -o table

# Sprawdz role RBAC na Key Vault
az role assignment list --assignee <principal-id> --scope <kv-id> -o table

# Purge soft-deleted Key Vault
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

- [ACA Manage Secrets](https://learn.microsoft.com/en-us/azure/container-apps/manage-secrets)
- [ACA Key Vault References](https://learn.microsoft.com/en-us/azure/container-apps/key-vault-references)
- [Azure Key Vault RBAC](https://learn.microsoft.com/en-us/azure/key-vault/general/rbac-guide)
