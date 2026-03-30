# Lab 04.2 - Montowanie sekretow jako woluminow

## Scenariusz

Twoja aplikacja .NET 10 (InventoryApi) wymaga, aby sekrety (connection stringi, klucze API) były dostępne jako pliki na dysku zamiast zmiennych środowiskowych - wymaganie legacy systemu integracyjnego, który skanuje katalog `/mnt/secrets/`. Dodatkowo chcesz wykorzystać mechanizm `AddKeyPerFile` ASP.NET Core, który natywnie odczytuje konfigurację z plików bez dodatkowego kodu.

Twoim zadaniem jest:
1. Zrozumieć mechanizm `storageType: 'Secret'` w ACA volumes
2. Zmontować sekrety z Key Vault jako pliki w `/mnt/secrets/`
3. Skonfigurować ASP.NET Core do odczytu konfiguracji z plików
4. Zweryfikować zawartość woluminu wewnątrz kontenera
5. Zrozumieć różnicę i wiedzieć kiedy używać volume mount vs env var secretRef

---

## Cel labu

Rozszerzyć InventoryApi o montowanie sekretów ACA jako pliki w woluminie `Secret`, skonfigurować `AddKeyPerFile` w ASP.NET Core i zweryfikować zawartość katalogu `/mnt/secrets/` wewnątrz działającego kontenera.

---

## Co bede umial po tym labie

- Wyjasnic jak dziala `storageType: 'Secret'` w ACA volumes (vs EmptyDir, AzureFile)
- Skonfigurowac montowanie wszystkich sekretow vs wybranych z niestandardowymi nazwami plikow
- Dodac `AddKeyPerFile` do `Program.cs` ASP.NET Core i odczytac konfiguracje z pliku
- Zweryfikowac zawartosc `/mnt/secrets/` przez `az containerapp exec`
- Uzyc endpointu diagnostycznego pokazujacego aktywna konfiguracje
- Wyjasnic roznice i przypadki uzycia: env var secretRef vs volume mount

---

## Krotki opis

Lab sklada sie z czterech etapow:

1. **Teoria** - jak dziala Secret volume, format plikow, porownanie z env var
2. **Bicep** - dodanie `storageType: 'Secret'` do woluminow inventory-api.bicep
3. **.NET** - `AddKeyPerFile` w Program.cs + endpoint diagnostyczny
4. **Deploy i weryfikacja** - sprawdzenie plików w kontenerze, odczyt konfiguracji

Calkowity czas: ~45-60 minut.

---

## Wymagania wstepne

- Ukonczony Lab 04.1 (sekrety ACA + Key Vault skonfigurowane w Bicep)
- Sekrety `inventory-db-connection-string` i `payment-api-key` zdefiniowane w `infra/core/security/key-vault-secrets.bicep`
- Parametr `secrets` dodany do `infra/core/host/container-app.bicep`
- Azure CLI z rozszerzeniem containerapp
- Docker uruchomiony

---

## Szczegolowe kroki

### ETAP 1: Teoria - Secret volumes w ACA

#### Krok 1.1 - Jak dziala Secret volume

ACA oferuje woluminy typu `Secret` ktore montuja sekrety jako pliki:

```
Sekret w ACA Configuration:
  name: "inventory-db-connection-string"
  keyVaultUrl: "https://kv-xxx.vault.azure.net/secrets/..."
         │
         ▼ (ACA pobiera wartość z KV przez Managed Identity)
         │
  Volume type: Secret
  name: "app-secrets"
  mountPath: "/mnt/secrets/"
         │
         ▼
  Plik w kontenerze:
  /mnt/secrets/inventory-db-connection-string
  Zawartość: "Server=db.contoso.com;Database=SampleStore;..."
```

**Kluczowe cechy:**
- Jeden plik = jeden sekret (nazwa pliku = nazwa sekretu)
- Pliki sa **read-only** (uprawnienia 0444)
- Wartosci sa synchronizowane z KV (to samo okno ~30 min co env var)
- Mozna montowac WSZYSTKIE sekrety lub wybrane z niestandardowymi nazwami

#### Krok 1.2 - Dwa tryby montowania

**Tryb 1: Wszystkie sekrety** (brak pola `secrets` w volume)
```bicep
{
  name: 'app-secrets'
  storageType: 'Secret'
  // brak 'secrets' = montuj wszystkie sekrety z configuration.secrets
}
```
Wynik: `/mnt/secrets/inventory-db-connection-string`, `/mnt/secrets/payment-api-key`

**Tryb 2: Wybrane sekrety z niestandardowymi ścieżkami**
```bicep
{
  name: 'app-secrets'
  storageType: 'Secret'
  secrets: [
    {
      secretRef: 'inventory-db-connection-string'
      path: 'Database__ConnectionString'  // ASP.NET Core nested key format
    }
    {
      secretRef: 'payment-api-key'
      path: 'Payment__ApiKey'
    }
  ]
}
```
Wynik: `/mnt/secrets/Database__ConnectionString`, `/mnt/secrets/Payment__ApiKey`

> **Uwaga o nazewnictwie ASP.NET Core:** `AddKeyPerFile` traktuje nazwe pliku jako klucz konfiguracji. Dwojny podkreslnik `__` jest separatorem sekcji (odpowiada `:` w appsettings.json). Plik `Database__ConnectionString` mapuje na `Configuration["Database:ConnectionString"]`.

#### Krok 1.3 - env var secretRef vs volume mount - kiedy co

| Cecha | env var secretRef | Volume mount (Secret) |
|-------|------------------|----------------------|
| Format dostepu | `Environment.GetEnvironmentVariable()` | Plik na dysku |
| Natywna integracja .NET | `IConfiguration` przez env | `AddKeyPerFile` |
| Legacy aplikacje | Nie zawsze | TAK (skanowanie katalogu) |
| Rotacja widoczna bez restartu | NIE (wymaga restart) | TAK (plik jest aktualizowany) |
| Wiele wartosci w jednym sekrecie | Nie (1 sekret = 1 env var) | TAK (duzy plik JSON) |
| **Rekomendacja** | Nowe aplikacje 12-factor | Legacy, certyfikaty, JSON config |

---

### ETAP 2: Bicep - Secret volume w inventory-api.bicep

#### Krok 2.1 - Dodaj parametr sterujacy montowaniem

Otwierz `infra/app/inventory-api.bicep` i dodaj nowy parametr po `paymentApiKeySecretUri`:

```bicep
@description('Czy montowac sekrety jako pliki w /mnt/secrets/')
param mountSecretsAsVolume bool = false
```

#### Krok 2.2 - Rozszerz definicje woluminow

W wywolaniu `module inventoryApi '../core/host/container-app.bicep'` znajdz sekcje `volumes` i zaktualizuj:

```bicep
volumes: concat(
  enableOtelSidecar ? [
    {
      name: 'otel-data'
      storageType: 'EmptyDir'
    }
  ] : [],
  (mountSecretsAsVolume && (!empty(dbConnectionStringSecretUri) || !empty(paymentApiKeySecretUri))) ? [
    {
      name: 'app-secrets'
      storageType: 'Secret'
      secrets: concat(
        !empty(dbConnectionStringSecretUri) ? [
          {
            secretRef: 'inventory-db-connection-string'
            path: 'inventory-db-connection-string'
          }
        ] : [],
        !empty(paymentApiKeySecretUri) ? [
          {
            secretRef: 'payment-api-key'
            path: 'payment-api-key'
          }
        ] : []
      )
    }
  ] : []
)
```

#### Krok 2.3 - Rozszerz volume mounts glownego kontenera

Znajdz `containerVolumeMounts` i zaktualizuj:

```bicep
containerVolumeMounts: concat(
  enableOtelSidecar ? [
    {
      volumeName: 'otel-data'
      mountPath: '/tmp/otel-data'
    }
  ] : [],
  mountSecretsAsVolume ? [
    {
      volumeName: 'app-secrets'
      mountPath: '/mnt/secrets'
    }
  ] : []
)
```

#### Krok 2.4 - Przekaz parametr z main.bicep

Otwierz `infra/main.bicep` i dodaj parametr do modulu `inventoryApi`:

```bicep
module inventoryApi 'app/inventory-api.bicep' = {
  name: 'inventory-api'
  scope: rg
  params: {
    // ... istniejace parametry ...
    dbConnectionStringSecretUri: keyVaultSecrets.outputs.dbConnectionStringSecretUri
    paymentApiKeySecretUri: keyVaultSecrets.outputs.paymentApiKeySecretUri
    mountSecretsAsVolume: true   // <-- DODAJ
  }
}
```

#### Krok 2.5 - Weryfikacja Bicep

```bash
cd /home/seba/Repos/aca-workshop

az bicep build --file infra/app/inventory-api.bicep
az bicep build --file infra/main.bicep
```

Oczekiwany output: brak bledow.

---

### ETAP 3: .NET - AddKeyPerFile w InventoryApi

#### Krok 3.1 - Dodaj AddKeyPerFile do Program.cs

Otwierz `InventoryApi/Program.cs` i dodaj konfiguracje plikow sekretow.

Po linii `var builder = WebApplication.CreateBuilder(args);` dodaj:

```csharp
// Odczyt konfiguracji z plikow (Secret volume mount w ACA)
// Pliki sa dostepne w /mnt/secrets/ gdy mountSecretsAsVolume = true w Bicep
var secretsPath = builder.Configuration["SecretsPath"] ?? "/mnt/secrets";
if (Directory.Exists(secretsPath))
{
    builder.Configuration.AddKeyPerFile(
        directoryPath: secretsPath,
        optional: true,      // nie rzucaj wyjatku jesli katalog nie istnieje
        reloadOnChange: true // obserwuj zmiany plikow (rotacja sekretow)
    );
}
```

> **Dlaczego `optional: true`?** Lokalnie nie masz katalogu `/mnt/secrets/`. Ta flaga zapobiega bledom podczas lokalnego developmentu. W ACA katalog bedzie istniał po zamontowaniu woluminu.

> **Dlaczego `reloadOnChange: true`?** ACA aktualizuje pliki woluminu gdy sekret zmieni sie w Key Vault (~30 min). Z `reloadOnChange: true` ASP.NET Core automatycznie przeladuje konfiguracje bez restartu procesu.

#### Krok 3.2 - Dodaj endpoint diagnostyczny

Dodaj endpoint diagnostyczny do odczytu konfiguracji (tymczasowy - tylko dla tego labu):

W `InventoryApi/Program.cs`, po `app.UseCors();` dodaj:

```csharp
// Endpoint diagnostyczny - tylko dla Lab 04.2 (usun po labie lub zabezpiecz)
if (app.Environment.IsProduction())
{
    app.MapGet("/debug/secrets-info", (IConfiguration config) =>
    {
        // Pokazuje czy klucze sa dostepne - NIE pokazuje wartosci
        return new
        {
            DbConnectionStringPresent = !string.IsNullOrEmpty(config["inventory-db-connection-string"]),
            PaymentApiKeyPresent = !string.IsNullOrEmpty(config["payment-api-key"]),
            SecretsPathExists = Directory.Exists(config["SecretsPath"] ?? "/mnt/secrets"),
            SecretFiles = Directory.Exists(config["SecretsPath"] ?? "/mnt/secrets")
                ? Directory.GetFiles(config["SecretsPath"] ?? "/mnt/secrets")
                           .Select(Path.GetFileName)
                           .ToArray()
                : Array.Empty<string>()
        };
    });
}
```

> **Uwaga bezpieczenstwa:** Endpoint `/debug/secrets-info` pokazuje tylko **nazwy** kluczy i czy sa obecne - nigdy wartosci. Mimo to w produkcji usunialbys go lub zabezpieczyl przez auth. Po wykonaniu tego labu mozesz go usunac.

#### Krok 3.3 - Build i weryfikacja lokalna

```bash
cd /home/seba/Repos/aca-workshop
dotnet build InventoryApi/
```

Oczekiwany output: brak bledow kompilacji.

---

### ETAP 4: Deploy i weryfikacja

#### Krok 4.1 - Deploy

```bash
cd /home/seba/Repos/aca-workshop
RESOURCE_GROUP="rg-samplestore"

./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab04-2"
```

> **Czas wykonania:** ~15-20 minut.

#### Krok 4.2 - Weryfikacja konfiguracji Container App

```bash
RESOURCE_GROUP="rg-samplestore"
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'inventory')].name" -o tsv)
echo "InventoryApi: $INVENTORY_APP"

# Sprawdz woluminy
az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "properties.template.volumes" \
  -o json
```

Oczekiwany output: powinien byc wolumin `app-secrets` z `storageType: Secret` oraz `otel-data` z `storageType: EmptyDir`.

```bash
# Sprawdz volume mounts glownego kontenera
az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "properties.template.containers[0].volumeMounts" \
  -o json
```

Oczekiwany output: dwa volume mounts - `/mnt/secrets` i `/tmp/otel-data`.

#### Krok 4.3 - Weryfikacja plikow wewnatrz kontenera

```bash
# Wejdz do kontenera
az containerapp exec \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --command "/bin/sh"
```

Wewnatrz kontenera:

```sh
# Lista plikow w katalogu sekretow
ls -la /mnt/secrets/

# Sprawdz uprawnienia - powinny byc read-only (0444)
stat /mnt/secrets/inventory-db-connection-string

# Odczytaj zawartosc pliku (wartosc sekretu)
cat /mnt/secrets/inventory-db-connection-string

# Sprawdz plik klucza API
cat /mnt/secrets/payment-api-key

# Proba zapisu - powinna sie nie udac (read-only)
echo "test" > /mnt/secrets/inventory-db-connection-string
# Oczekiwany blad: "Read-only file system" lub "Permission denied"

exit
```

Oczekiwany output `ls -la /mnt/secrets/`:
```
total 8
drwxr-xr-x 2 root root   80 Jan 01 10:00 .
drwxr-xr-x 3 root root   60 Jan 01 10:00 ..
-r--r--r-- 1 root root  xxx Jan 01 10:00 inventory-db-connection-string
-r--r--r-- 1 root root  xxx Jan 01 10:00 payment-api-key
```

> **Kluczowa obserwacja:** Uprawnienia `-r--r--r--` (0444) - pliki sa read-only dla wszystkich uzytkownikow. Proba zapisu zwroci blad - to wbudowane zabezpieczenie ACA.

#### Krok 4.4 - Weryfikacja przez endpoint diagnostyczny

```bash
INVENTORY_API_URL=$(az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "properties.configuration.ingress.fqdn" -o tsv)

curl -s "https://$INVENTORY_API_URL/debug/secrets-info" | python3 -m json.tool
```

Oczekiwany output:
```json
{
  "dbConnectionStringPresent": true,
  "paymentApiKeyPresent": true,
  "secretsPathExists": true,
  "secretFiles": [
    "inventory-db-connection-string",
    "payment-api-key"
  ]
}
```

> Jesli widzisz `"dbConnectionStringPresent": true` - oznacza to ze `AddKeyPerFile` poprawnie zaladowalo konfiguracje z plikow woluminu.

#### Krok 4.5 - Weryfikacja health endpoints (brak regresu)

```bash
# Sprawdz ze aplikacja nadal dziala poprawnie
curl -s "https://$INVENTORY_API_URL/health" | python3 -m json.tool
curl -s "https://$INVENTORY_API_URL/inventory" | python3 -m json.tool | head -20
```

Oba endpointy powinny zwracac HTTP 200.

#### Krok 4.6 - Test rotacji przez pliki (opcjonalny)

Ten test pokazuje ze rotacja sekretu w KV aktualizuje plik (nie wymaga restartu):

```bash
KV_NAME=$(az keyvault list -g $RESOURCE_GROUP --query "[0].name" -o tsv)

# Zmien wartosc sekretu w KV
az keyvault secret set \
  --vault-name $KV_NAME \
  --name "inventory-db-connection-string" \
  --value "Server=db.contoso.com;Database=SampleStore;User Id=inventory_svc;Password=RotatedV2-$(date +%s)!;Encrypt=True;"

echo "Sekret zaktualizowany w KV. Czekaj ~30 minut na propagacje do woluminu."
echo "Mozesz sprawdzac co kilka minut: az containerapp exec ... --command 'cat /mnt/secrets/inventory-db-connection-string'"
```

> **Okno propagacji:** Zmiana w Key Vault propaguje sie do plikow woluminu w ciagu ~30 minut. W odroznieniu od env var secretRef, tutaj **nie potrzeba restartu procesu** - ASP.NET Core z `reloadOnChange: true` automatycznie wykrywa zmiane pliku.

---

### ETAP 5: Porzadkowanie wiedzy

#### Krok 5.1 - Kiedy uzywac volume mount

Uzywaj `storageType: 'Secret'` gdy:
- Aplikacja legacy skanuje katalog z plikami konfiguracyjnymi
- Sekret to duzy blok danych (np. certyfikat PEM, plik JSON z konfiguracja)
- Potrzebujesz rotacji bez restartu procesu (`reloadOnChange: true`)
- Uzywasz `AddKeyPerFile` w ASP.NET Core jako provider konfiguracji

Uzywaj `env var secretRef` gdy:
- Nowa aplikacja 12-factor app (konfiguracja przez env)
- Maly sekret (klucz API, haslo)
- Prostota konfiguracji jest priorytetem
- Chcesz standardowego `IConfiguration["Key"]` bez dodatkowej konfiguracji

#### Krok 5.2 - Diagram: obydwa mechanizmy razem

W tym labie `inventory-api.bicep` konfiguruje oba mechanizmy jednoczesnie:

```
Key Vault secret "inventory-db-connection-string"
         │
         ├─► ACA Secret (name: "inventory-db-connection-string")
         │          │
         │          ├─► Env var DB_CONNECTION_STRING (secretRef) ────► kontener widzi env var
         │          │
         │          └─► Volume "app-secrets" (storageType: Secret)
         │                       │
         │                       └─► /mnt/secrets/inventory-db-connection-string ─► AddKeyPerFile → IConfiguration
         │
         └─► (wartość pobierana raz, używana w obu mechanizmach)
```

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait

# Sprawdz czy soft-deleted Key Vault wymaga purge
az keyvault list-deleted \
  --query "[].{name:name, location:properties.location}" \
  -o table

# Jezeli KV wymaga purge przed nastepnym labem:
# az keyvault purge --name <nazwa> --location polandcentral
```

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Rozumiesz jak dziala `storageType: 'Secret'` - sekrety ACA montowane jako read-only pliki
- Potrafisz skonfigurowac montowanie wszystkich sekretow i wybranych z niestandardowymi sciezkami
- Dodales `AddKeyPerFile` do ASP.NET Core z `reloadOnChange: true` dla rotacji bez restartu
- Zweryfikowales zawartosc `/mnt/secrets/` przez `az containerapp exec`
- Wiesz kiedy uzywac volume mount vs env var secretRef

---

## Materialy do dalszej nauki

- [ACA Secret Volumes](https://learn.microsoft.com/en-us/azure/container-apps/manage-secrets?tabs=azure-cli#secrets-volume-mounts)
- [ASP.NET Core AddKeyPerFile](https://learn.microsoft.com/en-us/dotnet/api/microsoft.extensions.configuration.keyperfileconfigurationbuilderextensions.addkeyperfile)
- [ASP.NET Core Configuration Providers](https://learn.microsoft.com/en-us/aspnet/core/fundamentals/configuration/)
- [ACA Volumes Overview](https://learn.microsoft.com/en-us/azure/container-apps/storage-mounts)

---

## Nastepny lab

→ [Lab 05.1 - HTTP Scaling i tuning concurrent requests](./lab05-1-http-scaling.md)

---

*Czas wykonania: ~45-60 minut | Koszt: ~$0.50-1.00 USD | Cleanup: obowiazkowy (soft-delete Key Vault!)*
