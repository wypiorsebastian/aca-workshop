# Lab 04.1 - Sekrety wbudowane ACA i referencje do Key Vault

## Scenariusz

Twoja aplikacja musi przechowywac connection string do zewnetrznej bazy danych i API key do serwisu platnosci. Security policy firmy zabrania hardkodowania sekretow w obrazach Docker, parametrach Bicep ani w zmiennych srodowiskowych jako plaintext. Twoim zadaniem jest:

1. Zrozumiec dwa modele sekretow w ACA: **inline (value)** i **Key Vault reference**
2. Zaimplementowac Azure Key Vault z sekretami dla SampleStore
3. Przekazac sekrety do InventoryApi przez `secretRef` w zmiennych srodowiskowych
4. Zweryfikowac, ze wartosci nie sa widoczne w konfiguracji Container App
5. Poznac mechanizm rotacji sekretow (Key Vault → ACA → kontener)

---

## Cel labu

Zaimplementowac bezpieczne zarzadzanie sekretami dla InventoryApi przy uzyciu Azure Key Vault i ACA Key Vault reference, weryfikujac ze zadna wartosc sekretu nie jest widoczna w konfiguracji zasobow Azure.

---

## Co bede umial po tym labie

- Wyjasnic roznice miedzy sekretami "inline" (value) a Key Vault reference w ACA
- Stworzyc Azure Key Vault w Bicep z odpowiednimi uprawnieniami RBAC dla Managed Identity
- Dodac parametr `secrets` do generycznego modulu `container-app.bicep`
- Skonfigurowac env var z `secretRef` zamiast wartosci tekstowej
- Zweryfikowac ze `az containerapp secret list` ukrywa wartosci
- Zrozumiec okno rotacji sekretow (~30 min) i wiedziec jak je wymusic
- Zarzadzac sekretami przez CLI (`az containerapp secret set/remove`)

---

## Krotki opis

Lab sklada sie z pieciu etapow:

1. **Teoria** - rozroznienie typow sekretow, model bezpieczenstwa ACA
2. **Bicep: Key Vault i uprawnienia** - nowy modul KV, rola `Key Vault Secrets User`
3. **Bicep: integracja z Container App** - rozszerzenie modulu o `secrets`, env z `secretRef`
4. **Deploy i weryfikacja** - sprawdzenie ze wartosci sa ukryte, test end-to-end
5. **Rotacja i CLI** - zmiana wartosci w KV, zarzadzanie przez CLI

Calkowity czas: ~60-75 minut.

---

## Wymagania wstepne

- Ukonczony Lab 01.1 (wdrozenie bazowe SampleStore)
- Azure CLI >= 2.60: `az --version`
- Rozszerzenie containerapp: `az extension add --name containerapp --upgrade`
- Zalogowany do Azure: `az account show`
- Uprawnienia: Contributor + User Access Administrator (lub Owner) na subskrypcji
  - Wymagane dla przypisywania ról RBAC w Bicep

---

## Szczegolowe kroki

### ETAP 1: Teoria - rodzaje sekretow w ACA

#### Krok 1.1 - Model sekretow w Azure Container Apps

ACA oferuje dwa modele przechowywania sekretow w sekcji `configuration.secrets`:

**Model 1: Inline (value)**
```json
{
  "name": "db-password",
  "value": "SuperSekretneHaslo123!"
}
```
- Wartosc jest przechowywana bezposrednio w konfiguracji Container App
- Po wdrozeniu wartosc jest **ukryta** (nie widac jej w `az containerapp show`)
- **Wada:** Wartosc laduje do ARM/Bicep state - widoczna w historii deployu
- **Kiedy uzywac:** Szybkie prototypowanie, sekrety bez cyklu zycia (np. stale klucze wewnetrzne)

**Model 2: Key Vault reference (keyVaultUrl)**
```json
{
  "name": "db-password",
  "keyVaultUrl": "https://kv-samplestore-xxx.vault.azure.net/secrets/db-connection-string"
}
```
- ACA pobiera wartosc z Key Vault **w czasie runtime** uzywajac Managed Identity
- Wartosc nigdy nie laduje do ARM/Bicep state ani do konfiguracji widocznej przez API
- **Rotacja:** ACA odswierza wartosc automatycznie (okno ~30 min) lub manualnie przez nowa rewizje
- **Kiedy uzywac:** Produkcja, sekrety z cyklem zycia, certyfikaty, connection stringi

#### Krok 1.2 - Jak env vars uzywaja sekretow

Sekrety w ACA nie sa bezposrednio zmiennymi srodowiskowymi. Masz dwa poziomy:

1. **Definicja sekretu** w `configuration.secrets` - przechowuje/referuje wartosc
2. **Env var** w `template.containers[].env` - wskazuje na sekret przez `secretRef`

```
Key Vault → ACA Secret (name: "db-conn") → Env Var (DB_CONNECTION_STRING, secretRef: "db-conn") → Kontener
```

Env var z `secretRef` jest **revision-scope change** - zmiana env var tworzy nowa rewizje.
Zmiana wartosci sekretu w Key Vault **nie** tworzy nowej rewizji - wymaga osobnego triggera (patrz Krok 5.2).

---

### ETAP 2: Bicep - Key Vault i uprawnienia

#### Krok 2.1 - Stworzenie modulu Key Vault

Stworz nowy plik `infra/core/security/key-vault.bicep`:

```bicep
@description('The name of the Key Vault')
param name string

@description('The location for the Key Vault')
param location string = resourceGroup().location

@description('Tags to apply to resources')
param tags object = {}

@description('Principal ID of the managed identity that needs secret access')
param managedIdentityPrincipalId string

resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: name
  location: location
  tags: tags
  properties: {
    sku: {
      family: 'A'
      name: 'standard'
    }
    tenantId: subscription().tenantId
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: 'Allow'
    }
  }
}

// Rola Key Vault Secrets User - pozwala odczytywac wartosci sekretow (nie zarzadzac nimi)
var kvSecretsUserRoleId = '4633458b-17de-408a-b874-0445c86b69e6'

resource kvSecretsUserAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(keyVault.id, managedIdentityPrincipalId, kvSecretsUserRoleId)
  scope: keyVault
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', kvSecretsUserRoleId)
    principalId: managedIdentityPrincipalId
    principalType: 'ServicePrincipal'
  }
}

@description('The resource ID of the Key Vault')
output id string = keyVault.id

@description('The name of the Key Vault')
output name string = keyVault.name

@description('The URI of the Key Vault')
output uri string = keyVault.properties.vaultUri
```

> **Dlaczego `enableRbacAuthorization: true`?** To wlacza model uprawnien RBAC zamiast starszego modelu Access Policy. RBAC jest preferowany przez Microsoft - pozwala na bardziej granularne uprawnienia i jest zgodny ze standardem governance.

> **Dlaczego `enableSoftDelete: true` z `softDeleteRetentionInDays: 7`?** To minimalna konfiguracja wymagana przez Azure (soft delete jest obowiazkowy od listopada 2024). Ustawiamy 7 dni (minimum) zamiast domyslnych 90 - na potrzeby labu where cleanup jest wazny.

#### Krok 2.2 - Stworz modul dla sekretow w Key Vault

Stworz plik `infra/core/security/key-vault-secrets.bicep`:

```bicep
@description('The name of the Key Vault')
param keyVaultName string

@description('Simulated database connection string')
@secure()
param dbConnectionString string = 'Server=db.contoso.com;Database=SampleStore;User Id=inventory_svc;Password=Placeholder-Rotated-By-KV;Encrypt=True;'

@description('Simulated payment API key')
@secure()
param paymentApiKey string = 'pay_live_sk_placeholder_rotated_by_kv_1234567890abcdef'

resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: keyVaultName
}

resource dbConnSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: 'inventory-db-connection-string'
  properties: {
    value: dbConnectionString
    contentType: 'text/plain'
    attributes: {
      enabled: true
    }
  }
}

resource paymentKeySecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: keyVault
  name: 'payment-api-key'
  properties: {
    value: paymentApiKey
    contentType: 'text/plain'
    attributes: {
      enabled: true
    }
  }
}

@description('URI of the database connection string secret (latest version)')
output dbConnectionStringSecretUri string = '${keyVault.properties.vaultUri}secrets/${dbConnSecret.name}'

@description('URI of the payment API key secret (latest version)')
output paymentApiKeySecretUri string = '${keyVault.properties.vaultUri}secrets/${paymentKeySecret.name}'
```

> **Uwaga:** Uzycie `@secure()` dla parametrow zapewnia, ze Bicep nie loguje ich wartosci w historii deployu. W tym labie uzywarny hardkodowanych wartosci demonstracyjnych - w prawdziwym projekcie przekazywalbys je jako parametry lub z Azure DevOps Variable Groups.

#### Krok 2.3 - Rozszerz container-app.bicep o parametr `secrets`

Otwierz `infra/core/host/container-app.bicep` i dodaj parametr secrets oraz uzywaj go w konfiguracji.

Dodaj po linii z parametrem `env array = []` (okolo linii 27):

```bicep
@description('Secrets for the container app (inline values or Key Vault references)')
param secrets array = []
```

Nastepnie w sekcji `configuration` (wewnątrz `properties: { configuration: { ... } }`), dodaj sekrety - po linii `activeRevisionsMode: activeRevisionsMode`:

```bicep
secrets: empty(secrets) ? null : secrets
```

Dokladne miejsce w pliku - po `activeRevisionsMode`:

```bicep
configuration: {
  activeRevisionsMode: activeRevisionsMode
  secrets: empty(secrets) ? null : secrets   // <-- DODAJ TEN WIERSZ
  ingress: ingressEnabled ? {
```

#### Krok 2.4 - Wykonaj edycje pliku container-app.bicep

Otwierz plik i wprowadz zmiany wedlug powyzszych instrukcji. Sprawdz wynik:

```bash
# Weryfikacja skladni Bicep
az bicep build --file infra/core/host/container-app.bicep
```

Oczekiwany output: brak bledow (polecenie konczy sie bez outputu lub z informacja o sukesie).

---

### ETAP 3: Bicep - integracja sekretow z InventoryApi

#### Krok 3.1 - Rozszerz inventory-api.bicep o parametry sekretow

Otwierz `infra/app/inventory-api.bicep` i dodaj parametry oraz konfiguracje sekretow.

Dodaj nowe parametry (po istniejacych parametrach, przed linią `module inventoryApi`):

```bicep
@description('URI sekretu connection string do bazy danych w Key Vault')
param dbConnectionStringSecretUri string = ''

@description('URI sekretu klucza API platnosci w Key Vault')
param paymentApiKeySecretUri string = ''
```

Nastepnie rozszerz wywoanie `module inventoryApi` o parametr `secrets`:

```bicep
secrets: [
  ...(!empty(dbConnectionStringSecretUri) ? [{
    name: 'inventory-db-connection-string'
    keyVaultUrl: dbConnectionStringSecretUri
    identity: userAssignedIdentityId
  }] : [])
  ...(!empty(paymentApiKeySecretUri) ? [{
    name: 'payment-api-key'
    keyVaultUrl: paymentApiKeySecretUri
    identity: userAssignedIdentityId
  }] : [])
]
```

I dodaj env vars z `secretRef` w sekcji `env`:

```bicep
env: [
  {
    name: 'ASPNETCORE_ENVIRONMENT'
    value: 'Production'
  }
  {
    name: 'ProductsApi__BaseUrl'
    value: productsApiUrl
  }
  // Dodaj ponizsze env vars:
  ...(!empty(dbConnectionStringSecretUri) ? [{
    name: 'DB_CONNECTION_STRING'
    secretRef: 'inventory-db-connection-string'
  }] : [])
  ...(!empty(paymentApiKeySecretUri) ? [{
    name: 'PAYMENT_API_KEY'
    secretRef: 'payment-api-key'
  }] : [])
  {
    name: 'OTEL_EXPORTER_OTLP_ENDPOINT'
    value: enableOtelSidecar ? 'http://localhost:4317' : ''
  }
  {
    name: 'OTEL_SERVICE_NAME'
    value: 'inventory-api'
  }
]
```

#### Krok 3.2 - Rozszerz main.bicep o Key Vault

Otwierz `infra/main.bicep` i dodaj:

1. Nowe zmienne dla nazwy Key Vault (po linii `var storeFrontendName`):

```bicep
var keyVaultName = 'kv-${resourceToken}'
```

> **Uwaga o nazewnictwie:** Key Vault musi byc globalnie unikalna (DNS namespace `*.vault.azure.net`). Dlatego uzywamy `resourceToken` - deterministyczny hash gwarantujacy unikalnosc.

2. Nowe moduly po module `registryAccess`:

```bicep
// Deploy Key Vault z uprawnieniami dla Managed Identity
module keyVault 'core/security/key-vault.bicep' = {
  name: 'key-vault'
  scope: rg
  params: {
    name: keyVaultName
    location: location
    tags: tags
    managedIdentityPrincipalId: userIdentity.outputs.principalId
  }
}

// Stworz sekrety w Key Vault
module keyVaultSecrets 'core/security/key-vault-secrets.bicep' = {
  name: 'key-vault-secrets'
  scope: rg
  params: {
    keyVaultName: keyVault.outputs.name
  }
}
```

3. Przekaz URI sekretow do modulu inventoryApi (dodaj do parametrow modulu `inventoryApi`):

```bicep
dbConnectionStringSecretUri: keyVaultSecrets.outputs.dbConnectionStringSecretUri
paymentApiKeySecretUri: keyVaultSecrets.outputs.paymentApiKeySecretUri
```

#### Krok 3.3 - Weryfikacja Bicep przed deployem

```bash
cd /home/seba/Repos/aca-workshop

# Build wszystkich plikow Bicep
az bicep build --file infra/main.bicep
az bicep build --file infra/core/security/key-vault.bicep
az bicep build --file infra/core/security/key-vault-secrets.bicep
az bicep build --file infra/app/inventory-api.bicep
az bicep build --file infra/core/host/container-app.bicep
```

Jesli wszystkie komendy zakonczą sie bez bledow - jestes gotowy do deployu.

---

### ETAP 4: Deploy i weryfikacja

#### Krok 4.1 - Deploy infrastruktury

```bash
cd /home/seba/Repos/aca-workshop

# Zmienna pomocnicza
RESOURCE_GROUP="rg-samplestore"

./deploy.sh \
  --environment-name "samplestore" \
  --location "polandcentral" \
  --image-tag "lab04"
```

> **Czas wykonania:** ~15-20 minut. Key Vault provisionuje szybko (~30s), ale tworzenie sekretow i propagacja uprawnien RBAC moze zajac 1-2 minuty.

Obserwuj output deploymentu. Powinienes zobaczyc nowe zasoby:
- `key-vault` - provisionowanie Key Vault
- `key-vault-secrets` - tworzenie sekretow w KV
- `inventory-api` - aktualizacja InventoryApi z sekretami

#### Krok 4.2 - Weryfikacja zasobow

```bash
RESOURCE_GROUP="rg-samplestore"

# Lista wszystkich zasobow - powinienes zobaczyc nowe Key Vault
az resource list -g $RESOURCE_GROUP \
  --query "[].{name:name, type:type}" \
  -o table
```

Powinienes zobaczyc nowy zasob typu `Microsoft.KeyVault/vaults`.

```bash
# Pobierz nazwe Key Vault
KV_NAME=$(az keyvault list -g $RESOURCE_GROUP --query "[0].name" -o tsv)
echo "Key Vault: $KV_NAME"

# Lista sekretow w Key Vault (nazwy - wartosci sa ukryte)
az keyvault secret list --vault-name $KV_NAME -o table
```

Powinienes zobaczyc dwa sekrety: `inventory-db-connection-string` i `payment-api-key`.

#### Krok 4.3 - Weryfikacja sekretow w Container App

```bash
INVENTORY_APP=$(az containerapp list -g $RESOURCE_GROUP \
  --query "[?contains(name, 'inventory')].name" -o tsv)
echo "InventoryApi: $INVENTORY_APP"

# Lista sekretow w Container App - wartosci sa ukryte
az containerapp secret list \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  -o table
```

Oczekiwany output (kolumna `Value` zawiera tylko gwiazdki lub jest pusta):
```
Name                              KeyVaultUrl                                                                          Value
--------------------------------  -----------------------------------------------------------------------------------  -------
inventory-db-connection-string    https://kv-xxx.vault.azure.net/secrets/inventory-db-connection-string              
payment-api-key                   https://kv-xxx.vault.azure.net/secrets/payment-api-key                             
```

> **Kluczowa obserwacja:** W kolumnie `Value` nie ma wartosci tekstowych - tylko pusta wartosc dla Key Vault references. Wartosci sa pobierane bezposrednio z KV przez kontener, nie przez konfiguracje ACA.

#### Krok 4.4 - Weryfikacja zmiennych srodowiskowych

```bash
# Sprawdz env vars - powinny byc widoczne NAZWY ale nie WARTOSCI
az containerapp show \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --query "properties.template.containers[0].env" \
  -o table
```

Oczekiwany output: kolumna `SecretRef` powinna miec wartosci `inventory-db-connection-string` i `payment-api-key` dla env vars `DB_CONNECTION_STRING` i `PAYMENT_API_KEY`. Kolumna `Value` jest pusta dla tych zmiennych.

#### Krok 4.5 - Weryfikacja wartosci wewnatrz kontenera

Sprawdz czy kontener faktycznie ma dostep do sekretow:

```bash
# Wejdz do kontenera InventoryApi
az containerapp exec \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --command "/bin/bash"
```

Wewnatrz kontenera:
```bash
# Sprawdz czy env vars sa dostepne z poprawnymi wartosciami
echo "DB_CONNECTION_STRING = $DB_CONNECTION_STRING"
echo "PAYMENT_API_KEY = $PAYMENT_API_KEY"

# Wyjdz z kontenera
exit
```

Powinienes zobaczyc wartosci pobrane z Key Vault (connection string i klucz API).

> **Uwaga:** Jesli `az containerapp exec` nie dziala (aplikacja .NET nie ma /bin/bash), sprobuj:
> ```bash
> az containerapp exec -g $RESOURCE_GROUP -n $INVENTORY_APP --command "/bin/sh"
> ```

#### Krok 4.6 - Weryfikacja ze sekret nie jest widoczny w historii deployu

```bash
# Sprawdz outputs ostatniego deploymentu Bicep - KV URI jest widoczny, ale nie wartosci
az deployment sub list \
  --query "[0].{name:name, state:properties.provisioningState}" \
  -o table

# Szczegoly (brak wartosci sekretow w outputach)
az deployment sub show \
  --name $(az deployment sub list --query "[0].name" -o tsv) \
  --query "properties.outputs" \
  -o json
```

Zwroc uwage ze w outputach deployu nie ma zadnych wartosci sekretow - tylko URI do Key Vault.

---

### ETAP 5: Rotacja sekretow i zarzadzanie przez CLI

#### Krok 5.1 - Symulacja rotacji sekretu w Key Vault

Zmien wartosc sekretu w Key Vault - symulacja rotacji hasla:

```bash
# Nowa wersja connection stringa (np. po zmianie hasla do bazy)
az keyvault secret set \
  --vault-name $KV_NAME \
  --name "inventory-db-connection-string" \
  --value "Server=db.contoso.com;Database=SampleStore;User Id=inventory_svc;Password=NewRotatedPassword2026!;Encrypt=True;"
```

Sprawdz wersje sekretu:
```bash
# Historia wersji sekretu
az keyvault secret list-versions \
  --vault-name $KV_NAME \
  --name "inventory-db-connection-string" \
  --query "[].{version:id, created:attributes.created, enabled:attributes.enabled}" \
  -o table
```

Powinienes zobaczyc dwie wersje - stara i nowa.

#### Krok 5.2 - Okno rotacji i wymuszenie aktualizacji

> **WAZNE - okno rotacji:** ACA automatycznie odswierza wartosci sekretow Key Vault w oknie **do 30 minut**. Kontener nie jest restartowany - wartosc sekretu jest odswiezana w tle. To oznacza ze przez maksymalnie 30 minut aplikacja moze uzywac starej wartosci.

Aby **natychmiast** wymusic aktualizacje, stwórz nowa rewizje:

```bash
# Opcja 1: Wymusz nowa rewizje przez CLI (zmiana revision-scope)
az containerapp update \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --set-env-vars "FORCE_REFRESH=true"

# Opcja 2 (lepsza): Wdróz przez Bicep (deploy.sh) - zawsze tworzy nowa rewizje
```

> **ZASADA #3:** Zmiana przez `az containerapp update` przez CLI jest tymczasowa i zostanie nadpisana przez Bicep przy kolejnym wdrozeniu. Opcja CLI sluzy tylko do testowania rotacji - w produkcji wymuszaj odswiezenie przez nowy deployment Bicep.

Sprawdz wartosc po aktualizacji:
```bash
# Wejdz do kontenera i sprawdz nowa wartosc
az containerapp exec \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --command "/bin/sh"

# Wewnatrz:
echo "DB_CONNECTION_STRING = $DB_CONNECTION_STRING"
exit
```

#### Krok 5.3 - Zarzadzanie sekretami przez CLI (inline secrets)

CLI umozliwia tez dodawanie prostych sekretow (inline) bez Key Vault:

```bash
# Dodaj nowy sekret inline przez CLI
az containerapp secret set \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --secrets "feature-flag-key=my-feature-flag-secret-value-123"
```

> **ZASADA #3:** Zmiana sekretow przez CLI jest tymczasowa - zostanie nadpisana przez kolejny deploy Bicep. Uzywaj CLI tylko do testowania.

```bash
# Sprawdz liste sekretow po dodaniu
az containerapp secret list \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  -o table

# Usun sekret (wymaga braku referencji w env vars)
az containerapp secret remove \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  --secret-names "feature-flag-key"

# Weryfikacja usuniecia
az containerapp secret list \
  -g $RESOURCE_GROUP \
  -n $INVENTORY_APP \
  -o table
```

> **Uwaga:** Nie mozna usunac sekretu ktory jest uzyywany przez env var (`secretRef`). Musisz najpierw usunac env var, nastepnie sekret.

#### Krok 5.4 - Sprawdzenie uprawnien Managed Identity do Key Vault

Zweryfikuj ze RBAC jest poprawnie skonfigurowany:

```bash
IDENTITY_NAME="id-samplestore"
IDENTITY_PRINCIPAL_ID=$(az identity show \
  -g $RESOURCE_GROUP \
  -n $IDENTITY_NAME \
  --query principalId -o tsv)

KV_ID=$(az keyvault show -g $RESOURCE_GROUP -n $KV_NAME --query id -o tsv)

# Sprawdz przypisania ról na zakresie Key Vault
az role assignment list \
  --assignee $IDENTITY_PRINCIPAL_ID \
  --scope $KV_ID \
  -o table
```

Powinienes zobaczyc przypisanie roli `Key Vault Secrets User` dla Managed Identity na zakresie Key Vault.

---

### ETAP 6: Porzadkowanie wiedzy

#### Krok 6.1 - Rozroznienie kiedy uzywac inline vs Key Vault reference

| Cecha | Inline (value) | Key Vault reference |
|-------|---------------|---------------------|
| Wartosc w ARM state | TAK | NIE |
| Wartosc widoczna przez API | NIE (ukryta) | NIE (ukryta) |
| Rotacja bez deployu | NIE | TAK (okno 30 min) |
| Audit trail | Ograniczony | Pelny (KV access logs) |
| Centralizacja | NIE | TAK (wiele apps) |
| Zlozone zasoby Azure | NIE | TAK |
| **Rekomendacja** | Prototyp/dev | **Produkcja** |

#### Krok 6.2 - Diagram przeplywu sekretow

```
Bicep deploy
    │
    ├─ tworzy Key Vault ──────────────────────────────────┐
    ├─ tworzy sekrety w KV (inventory-db-connection-string)│
    ├─ przypisuje rolę "KV Secrets User" do Managed Identity│
    │                                                       │
    └─ konfiguruje Container App:                          │
         secrets:                                          │
           - name: inventory-db-connection-string          │
             keyVaultUrl: https://kv-xxx.vault.azure.net/  │◄─── Managed Identity
             identity: /subscriptions/.../id-samplestore   │     pobiera wartosc
         env:                                              │
           - name: DB_CONNECTION_STRING                    │
             secretRef: inventory-db-connection-string     │
                                   │                       │
                                   ▼                       │
                            Kontener widzi:                │
                            DB_CONNECTION_STRING = <wartosc z KV>
```

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait

# Sprawdz postep
az group show --name rg-samplestore --query "properties.provisioningState" -o tsv 2>/dev/null || echo "RG usunieta"
```

> **Uwaga o soft delete Key Vault:** Po usunieciu RG, Key Vault bedzie w stanie "soft-deleted" przez 7 dni (skonfigurowalismy minimum). Jesli sprobuje ponownie stworzyc KV z ta sama nazwa, dostaniesz blad `VaultAlreadyExists`. Rozwiazanie:
> ```bash
> # Sprawdz soft-deleted vaults
> az keyvault list-deleted --query "[].{name:name, location:properties.location}" -o table
>
> # Purge (trwale usuniecie) - NIE mozna cofnac!
> az keyvault purge --name <nazwa-kv> --location polandcentral
> ```

---

## Podsumowanie - Co udalo sie osiagnac

Po wykonaniu tego labu:

- Rozumiesz roznice miedzy sekretami inline (value) a Key Vault reference i wiesz kiedy uzywac ktorego
- Stworzyłes Azure Key Vault z RBAC i podpiałes Managed Identity z rola `Key Vault Secrets User`
- Rozszerzyłes generyczny modul `container-app.bicep` o parametr `secrets`
- Zaimplementowales env vars z `secretRef` - wartosci nie sa widoczne w konfiguracji
- Wiesz jak dziala rotacja sekretow (okno ~30 min) i jak ja wymusic
- Potrafisz zarzadzac sekretami przez CLI (`az containerapp secret set/remove`)

---

## Materialy do dalszej nauki

- [ACA Manage Secrets](https://learn.microsoft.com/en-us/azure/container-apps/manage-secrets)
- [ACA Key Vault References](https://learn.microsoft.com/en-us/azure/container-apps/key-vault-references)
- [Azure Key Vault RBAC](https://learn.microsoft.com/en-us/azure/key-vault/general/rbac-guide)
- [Managed Identity Overview](https://learn.microsoft.com/en-us/entra/identity/managed-identities-azure-resources/overview)

---

## Nastepny lab

→ [Lab 04.2 - Montowanie sekretow jako woluminow](./lab04-2-secret-volumes.md)

---

*Czas wykonania: ~60-75 minut | Koszt: ~$0.50-1.00 USD | Cleanup: obowiazkowy (soft-delete Key Vault!)*
