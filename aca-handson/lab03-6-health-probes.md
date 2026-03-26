# Lab 03.6 - Health Probes: Liveness, Readiness i Startup

## Scenariusz

SRE team raportuje krytyczny problem na produkcji: po wdrozeniu nowej wersji ProductsApi (z dlugim startem — ladowanie 5000+ produktow wygenerowanych przez Bogus) serwis przez 2 minuty zwraca bledy HTTP 503. Analiza logów ujawnia przyczynę: brak **startup probe** powoduje, ze **readiness probe** zaczyna sprawdzac serwis zbyt wczesnie i uznaje kontener za chorý, zanim ten zdaży sie w pełni uruchomic. ACA restartuje replike w kólko, zamiast dac jej czas na inicjalizacje.

Twoim zadaniem jest:

1. Rozdzielic endpoint `/health` na osobne `/health/live` i `/health/ready` w kodzie .NET
2. Dodac startup probe do Bicep — tak, zeby ACA czekało na ukonczenie startu przed oddaniem ruchu
3. Skonfigurowac optymalne wartosci `initialDelaySeconds`, `periodSeconds`, `failureThreshold` dla kazdego typu proby
4. Zasymulowac powolny start i zaobserwowac zachowanie srodowiska w logach

---

## Cel labu

Skonfigurowac wszystkie trzy typy health probe (Liveness, Readiness, Startup) dla serwisów SampleStore i zrozumiec kiedy kazdy z nich jest uzywany, jakie sa konsekwencje ich niepowodzenia i jak debugowac problemy przez logi ACA.

---

## Co bede umial po tym labie

- Rozroznic trzy typy probe i opisac konsekwencje ich niepowodzenia:
  - **Startup**: blokuje inne proby; niepowodzenie → restart kontenera
  - **Readiness**: wyjecie z load balancera (503); restart NIE nastepuje
  - **Liveness**: restart kontenera po przekroczeniu `failureThreshold`
- Dodac oddzielne endpointy `/health/live` i `/health/ready` w ASP.NET Core przy uzyciu `AspNetCore.HealthChecks`
- Rozszerzyc `container-app.bicep` o parametry dla kazdego typu proby niezaleznie
- Dobrac wartosci `initialDelaySeconds`, `periodSeconds`, `failureThreshold` do charakteru serwisu
- Zasymulowac powolny start (`Task.Delay`) i zaobserwowac ze startup probe go poprawnie obsluzy
- Czytac logi `az containerapp logs show` w celu debugowania probe failures
- Uzywac exec probe i TCP probe — zrozumiec kiedy sa potrzebne

---

## Krotki opis

Lab sklada sie z czterech etapow:

1. **Analiza stanu obecnego** — zrozumienie co juz istnieje w Bicep i kodzie
2. **Rozszerzenie kodu .NET** — osobne endpointy liveness/readiness
3. **Rozszerzenie Bicep** — dodanie startup probe, parametryzacja wszystkich prob
4. **Symulacja i obserwacja** — slow start, probe failures, logi

Calkowity czas: ~50-70 minut.

---

## Wymagania wstepne

- Ukonczony lub rozumiany Lab 03.4 (rewizje) lub Lab 03.5 (blue/green) — wymagana znajomosc Bicep i `deploy.sh`
- Azure CLI >= 2.60 z rozszerzeniem `containerapp`
- Docker uruchomiony
- Zalogowany do Azure: `az account show`
- Srodowisko z Lab 03.5 usunięte lub nowe: `az group delete --name rg-samplestore --yes`

---

## Teoria: Trzy typy probe — kiedy ACA ich uzywa

### Diagram flow przy starcie kontenera

```
Kontener startuje
       │
       ▼
[STARTUP PROBE] ─── sprawdza co periodSeconds ───► jesli failureThreshold przekroczony → RESTART
       │
       │ successThreshold osiagniety (kontener sie uruchomil)
       ▼
[READINESS PROBE] ─── sprawdza co periodSeconds ───► niepowodzenie → WYJECIE Z LB (503, brak restartu)
       │
       │ (rownolegle)
[LIVENESS PROBE]  ─── sprawdza co periodSeconds ───► niepowodzenie → RESTART kontenera
```

### Tabela porownawcza

| Cecha | Startup | Readiness | Liveness |
|-------|---------|-----------|----------|
| Cel | Czy kontener ukonczyl inicjalizacje? | Czy kontener jest gotowy na ruch? | Czy kontener jest zdrowy? |
| Efekt niepowodzenia | **RESTART** | Wyjecie z LB (brak 503 ACA side) | **RESTART** |
| Kiedy aktywna | Tylko podczas startu | Przez caly czas zycia | Po zakonczeniu startup probe |
| Wyzwala restart | TAK | NIE | TAK |
| Blokuje inne proby | TAK | NIE | NIE |

### Problem "bez startup probe"

```
t=0s  Kontener startuje (laduje 5000 produktów Bogus ~20s)
t=5s  Readiness probe: GET /health → Connection refused → FAIL (1/3)
t=15s Readiness probe: GET /health → Connection refused → FAIL (2/3)
t=25s Readiness probe: GET /health → Connection refused → FAIL (3/3) → RESTART!
t=25s Kontener startuje od nowa... (petla nieskonczonych restartow)
```

### Rozwiazanie: z startup probe

```
t=0s  Kontener startuje
t=5s  Startup probe: GET /health/live → Connection refused → FAIL (1/10)
t=15s Startup probe: GET /health/live → Connection refused → FAIL (2/10)
t=25s Startup probe: GET /health/live → 200 OK → SUCCESS ✓
t=25s Readiness + Liveness probe zaczynaja dzialac
t=35s Readiness: /health/ready → 200 OK → serwis w LB ✓
```

---

## Szczegolowe kroki

### ETAP 1: Analiza stanu obecnego

#### Krok 1.1 — Sprawdz aktualna konfiguracje probe w Bicep

Aktualny `infra/core/host/container-app.bicep` ma juz Liveness i Readiness probe, ale obie uzywaja tego samego parametru `healthProbePath`:

```bicep
// infra/core/host/container-app.bicep (obecny stan — fragment)
param healthProbePath string = '/health'

probes: [
  {
    type: 'Liveness'
    httpGet: {
      path: healthProbePath   // ← oba typy wskazuja na ten sam path
      port: targetPort
    }
    initialDelaySeconds: 10
    periodSeconds: 30
  }
  {
    type: 'Readiness'
    httpGet: {
      path: healthProbePath
      port: targetPort
    }
    initialDelaySeconds: 5
    periodSeconds: 10
  }
  // brak Startup probe!
]
```

**Problemy tego stanu:**
- Brak startup probe — readiness odpali sie zbyt wczesnie
- Oba probe wskazuja na ten sam endpoint — brak semantycznego rozroznienia
- Hardkodowane wartosci `initialDelaySeconds` — nie mozna dostosowac per-serwis

#### Krok 1.2 — Sprawdz aktualne endpointy health w kodzie .NET

Oba serwisy maja identyczny endpoint:

```bash
# Sprawdz lokalnie (opcjonalne)
curl http://localhost:5001/health   # ProductsApi → {"status":"Healthy"}
curl http://localhost:5023/health   # InventoryApi → {"status":"Healthy"}
```

Aktualnie `app.MapHealthChecks("/health")` zwraca jeden response dla obu live i ready — za malo granularne.

#### Krok 1.3 — Wdróz srodowisko bazowe (bez zmian)

Przed wprowadzaniem zmian, wdroz aktualna wersje, zeby miec punkt odniesienia:

```bash
cd /home/seba/Repos/aca-workshop
./deploy.sh
```

Zapisz URL-e:
```bash
INVENTORY_URL=$(az containerapp show -n ca-inventory-api -g rg-samplestore --query properties.configuration.ingress.fqdn -o tsv)
PRODUCTS_URL=$(az containerapp show -n ca-products-api -g rg-samplestore --query properties.configuration.ingress.fqdn -o tsv 2>/dev/null || echo "internal-only")

echo "InventoryApi: https://$INVENTORY_URL"
echo "ProductsApi: $PRODUCTS_URL"
```

Sprawdz aktualne proby w deploymencie:
```bash
az containerapp show -n ca-inventory-api -g rg-samplestore \
  --query "properties.template.containers[0].probes" -o json
```

---

### ETAP 2: Rozszerzenie kodu .NET — osobne endpointy health

#### Krok 2.1 — Rozszerzenie ProductsApi o `/health/live` i `/health/ready`

Otwórz `ProductsApi/Program.cs` i zastap pojedynczy endpoint health dwoma semantycznymi:

**Plik:** `ProductsApi/Program.cs`

Zamien linie `app.MapHealthChecks("/health");` na:

```csharp
// Liveness: czy proces zyje i nie jest w stanie catastrophic failure
app.MapHealthChecks("/health/live", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = _ => false  // zadnych checkow - jesli aplikacja odpowiada, jest alive
});

// Readiness: czy aplikacja jest gotowa na przyjmowanie ruchu
app.MapHealthChecks("/health/ready", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = healthCheck => healthCheck.Tags.Contains("ready")
});

// Backward compatibility
app.MapHealthChecks("/health");
```

> **Dlaczego `Predicate = _ => false` dla liveness?**
> Liveness probe pyta tylko: "czy proces zyje i odpowiada?". Nie powinien sprawdzac zaleznosci zewnetrznych (baza, inne API) — to zrobi Readiness. Jesli baza nie dziala, liveness powinien nadal zwracac 200 — restartowanie kontenera nie rozwiaze problemu z baza.

**Pelny zaktualizowany `ProductsApi/Program.cs`:**

```csharp
using ProductsApi.Models;
using ProductsApi.Repositories;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddOpenApi();
builder.Services.AddHealthChecks();
builder.Services.AddSingleton<IProductRepository, InMemoryProductRepository>();

var app = builder.Build();

if (app.Environment.IsDevelopment())
{
    app.MapOpenApi();
}

app.UseHttpsRedirection();

app.MapHealthChecks("/health/live", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = _ => false
});

app.MapHealthChecks("/health/ready", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = healthCheck => healthCheck.Tags.Contains("ready")
});

app.MapHealthChecks("/health");

var products = app.MapGroup("/products");

products.MapGet("/", (IProductRepository repo) => repo.GetAll())
    .WithName("GetAllProducts");

products.MapGet("/{id:int}", (int id, IProductRepository repo) =>
    repo.GetById(id) is Product product
        ? Results.Ok(product)
        : Results.NotFound())
    .WithName("GetProductById");

products.MapPost("/", (Product product, IProductRepository repo) =>
{
    var created = repo.Add(product);
    return Results.Created($"/products/{created.Id}", created);
}).WithName("CreateProduct");

products.MapPut("/{id:int}", (int id, Product product, IProductRepository repo) =>
{
    product.Id = id;
    return repo.Update(product) is Product updated
        ? Results.Ok(updated)
        : Results.NotFound();
}).WithName("UpdateProduct");

products.MapDelete("/{id:int}", (int id, IProductRepository repo) =>
    repo.Delete(id)
        ? Results.NoContent()
        : Results.NotFound())
    .WithName("DeleteProduct");

app.Run();
```

#### Krok 2.2 — Rozszerzenie InventoryApi o `/health/live` i `/health/ready`

InventoryApi ma zewnetrzna zaleznosc — ProductsApi. Mozemy uzyc tego jako health check dla readiness.

**Plik:** `InventoryApi/Program.cs`

Zamien `builder.Services.AddHealthChecks();` na:

```csharp
builder.Services.AddHealthChecks()
    .AddUrlGroup(
        new Uri($"{builder.Configuration["ProductsApi:BaseUrl"] ?? "http://localhost:5001"}/health"),
        name: "products-api",
        tags: ["ready"]
    );
```

Nastepnie tak jak w ProductsApi, zamien `app.MapHealthChecks("/health");` na trzy endpointy.

> **Uwaga:** Readiness InventoryApi sprawdza czy ProductsApi jest dostepne. Jesli ProductsApi nie odpowiada, InventoryApi wychodzi z load balancera. Liveness natomiast nie sprawdza ProductsApi — restartowanie InventoryApi nie naprawiloby niedostepnosci ProductsApi.

> **Uwaga ZASADA #1:** Musisz dodac nuget package `Microsoft.Extensions.Diagnostics.HealthChecks.EntityFrameworkCore` lub `AspNetCore.HealthChecks.Uris` dla `AddUrlGroup`. Prościej — ponizej uzywamy wbudowanego mechanizmu bez zewnetrznego packageu.

Najprostsze podejscie bez zewnetrznych packageow — wlasny health check:

**Pelny zaktualizowany `InventoryApi/Program.cs`:**

```csharp
using InventoryApi.Models;
using InventoryApi.Repositories;
using InventoryApi.Services;
using Microsoft.Extensions.Diagnostics.HealthChecks;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddOpenApi();

// Rejestracja health check sprawdzajacego ProductsApi (uzywany przez /health/ready)
var productsApiBaseUrl = builder.Configuration["ProductsApi:BaseUrl"] ?? "http://localhost:5001";
builder.Services.AddHealthChecks()
    .Add(new HealthCheckRegistration(
        "products-api",
        serviceProvider =>
        {
            var httpClientFactory = serviceProvider.GetRequiredService<IHttpClientFactory>();
            return new ProductsApiHealthCheck(httpClientFactory, productsApiBaseUrl);
        },
        failureStatus: HealthStatus.Unhealthy,
        tags: ["ready"]
    ));

builder.Services.AddSingleton<IInventoryRepository, InMemoryInventoryRepository>();

builder.Services.AddHttpClient<ProductsApiClient>(client =>
{
    client.BaseAddress = new Uri(productsApiBaseUrl);
});

builder.Services.AddHttpClient("health-check");

builder.Services.AddCors(options =>
{
    options.AddDefaultPolicy(policy =>
    {
        policy.AllowAnyOrigin()
              .AllowAnyMethod()
              .AllowAnyHeader();
    });
});

var app = builder.Build();

if (app.Environment.IsDevelopment())
{
    app.MapOpenApi();
}

app.UseCors();
app.UseHttpsRedirection();

app.MapHealthChecks("/health/live", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = _ => false
});

app.MapHealthChecks("/health/ready", new Microsoft.AspNetCore.Diagnostics.HealthChecks.HealthCheckOptions
{
    Predicate = healthCheck => healthCheck.Tags.Contains("ready")
});

app.MapHealthChecks("/health");

var inventory = app.MapGroup("/inventory");

inventory.MapGet("/", (IInventoryRepository repo) => repo.GetAll())
    .WithName("GetAllInventory");

inventory.MapGet("/{id:int}", (int id, IInventoryRepository repo) =>
    repo.GetById(id) is InventoryItem item
        ? Results.Ok(item)
        : Results.NotFound())
    .WithName("GetInventoryById");

inventory.MapGet("/search", (string? query, IInventoryRepository repo) =>
{
    var items = repo.GetAll();
    if (string.IsNullOrWhiteSpace(query))
        return Results.Ok(items);

    var filtered = items.Where(item =>
        item.ProductName.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        item.Warehouse.Contains(query, StringComparison.OrdinalIgnoreCase));

    return Results.Ok(filtered);
}).WithName("SearchInventory");

inventory.MapGet("/product/{productId:int}", (int productId, IInventoryRepository repo) =>
    repo.GetByProductId(productId))
    .WithName("GetInventoryByProductId");

inventory.MapPost("/", (InventoryItem item, IInventoryRepository repo) =>
{
    var created = repo.Add(item);
    return Results.Created($"/inventory/{created.Id}", created);
}).WithName("CreateInventoryItem");

inventory.MapPut("/{id:int}", (int id, InventoryItem item, IInventoryRepository repo) =>
{
    item.Id = id;
    return repo.Update(item) is InventoryItem updated
        ? Results.Ok(updated)
        : Results.NotFound();
}).WithName("UpdateInventoryItem");

inventory.MapDelete("/{id:int}", (int id, InventoryItem repo) =>
    repo.Delete(id)
        ? Results.NoContent()
        : Results.NotFound())
    .WithName("DeleteInventoryItem");

inventory.MapPost("/sync", async (ProductsApiClient productsClient, IInventoryRepository repo) =>
{
    var products = await productsClient.GetProductsAsync();
    var existingProductIds = repo.GetAll().Select(i => i.ProductId).Distinct().ToHashSet();

    var newItems = new List<InventoryItem>();
    foreach (var product in products.Where(p => !existingProductIds.Contains(p.Id)))
    {
        var item = repo.Add(new InventoryItem
        {
            ProductId = product.Id,
            ProductName = product.Name,
            Quantity = product.Stock,
            Warehouse = "Warehouse-A"
        });
        newItems.Add(item);
    }

    return Results.Ok(new { SyncedItems = newItems.Count, Items = newItems });
}).WithName("SyncInventoryWithProducts");

app.Run();
```

Stworz plik `InventoryApi/ProductsApiHealthCheck.cs`:

```csharp
using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace InventoryApi.Services;

public class ProductsApiHealthCheck : IHealthCheck
{
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly string _productsApiBaseUrl;

    public ProductsApiHealthCheck(IHttpClientFactory httpClientFactory, string productsApiBaseUrl)
    {
        _httpClientFactory = httpClientFactory;
        _productsApiBaseUrl = productsApiBaseUrl;
    }

    public async Task<HealthCheckResult> CheckHealthAsync(
        HealthCheckContext context,
        CancellationToken cancellationToken = default)
    {
        try
        {
            var client = _httpClientFactory.CreateClient("health-check");
            client.Timeout = TimeSpan.FromSeconds(5);
            var response = await client.GetAsync($"{_productsApiBaseUrl}/health", cancellationToken);

            return response.IsSuccessStatusCode
                ? HealthCheckResult.Healthy("ProductsApi is reachable")
                : HealthCheckResult.Unhealthy($"ProductsApi returned {response.StatusCode}");
        }
        catch (Exception ex)
        {
            return HealthCheckResult.Unhealthy($"ProductsApi is unreachable: {ex.Message}");
        }
    }
}
```

> **Uwaga:** Powyzszy HealthCheck w InventoryApi sprawdza dostepnosc ProductsApi przy kazdym wywolaniu `/health/ready`. Jesli nie chcesz takiej zaleznosci w labie (upraszcza to konfiguracje), mozesz uzyc tej samej prostej konfiguracji co ProductsApi (`Predicate = _ => false` takze dla ready). W srodowisku produkcyjnym health check z zaleznoscia zewnetrzna jest cenniejszy.

#### Krok 2.3 — Weryfikacja lokalna

Zbuduj i przetestuj lokalnie:

```bash
cd /home/seba/Repos/aca-workshop
dotnet build

# Terminal 1: uruchom ProductsApi
dotnet run --project ProductsApi --urls http://localhost:5001

# Terminal 2: przetestuj endpointy
curl -s http://localhost:5001/health/live   # {"status":"Healthy"}
curl -s http://localhost:5001/health/ready  # {"status":"Healthy"} (brak checkow tagged "ready")
curl -s http://localhost:5001/health        # {"status":"Healthy"}
```

---

### ETAP 3: Rozszerzenie Bicep o Startup Probe i pelna parametryzacje

#### Krok 3.1 — Dodanie parametrow do `container-app.bicep`

Aktualnie `container-app.bicep` ma jeden parametr `healthProbePath`. Rozszerz go o osobne parametry dla kazdego typu proby i dodaj Startup probe.

Otwórz `infra/core/host/container-app.bicep` i wprowadz zmiany:

**Nowe parametry (dodaj po istniejacym `param healthProbePath string = '/health'`):**

```bicep
// Health probe paths (osobne dla kazdego typu)
@description('The path for liveness probe')
param livenessProbePath string = '/health/live'

@description('The path for readiness probe')
param readinessProbePath string = '/health/ready'

@description('The path for startup probe')
param startupProbePath string = '/health/live'

// Startup probe konfiguracja
@description('Initial delay seconds for startup probe')
param startupInitialDelaySeconds int = 0

@description('Period seconds for startup probe')
param startupPeriodSeconds int = 10

@description('Failure threshold for startup probe - ilosc prob przed restartem')
param startupFailureThreshold int = 30

// Liveness probe konfiguracja
@description('Initial delay seconds for liveness probe')
param livenessInitialDelaySeconds int = 0

@description('Period seconds for liveness probe')
param livenessPeriodSeconds int = 30

@description('Failure threshold for liveness probe')
param livenessFailureThreshold int = 3

// Readiness probe konfiguracja
@description('Initial delay seconds for readiness probe')
param readinessInitialDelaySeconds int = 0

@description('Period seconds for readiness probe')
param readinessPeriodSeconds int = 15

@description('Failure threshold for readiness probe')
param readinessFailureThreshold int = 3

@description('Success threshold for readiness probe')
param readinessSuccessThreshold int = 1
```

**Zaktualizuj sekcje `probes` w szablonie kontenera:**

```bicep
probes: [
  {
    type: 'Startup'
    httpGet: {
      path: startupProbePath
      port: targetPort
    }
    initialDelaySeconds: startupInitialDelaySeconds
    periodSeconds: startupPeriodSeconds
    failureThreshold: startupFailureThreshold
    timeoutSeconds: 3
  }
  {
    type: 'Liveness'
    httpGet: {
      path: livenessProbePath
      port: targetPort
    }
    initialDelaySeconds: livenessInitialDelaySeconds
    periodSeconds: livenessPeriodSeconds
    failureThreshold: livenessFailureThreshold
    timeoutSeconds: 3
  }
  {
    type: 'Readiness'
    httpGet: {
      path: readinessProbePath
      port: targetPort
    }
    initialDelaySeconds: readinessInitialDelaySeconds
    periodSeconds: readinessPeriodSeconds
    failureThreshold: readinessFailureThreshold
    successThreshold: readinessSuccessThreshold
    timeoutSeconds: 3
  }
]
```

> **ZASADA #3:** Zmiany w `container-app.bicep` sa zmianami IaC — beda stosowane przy kazdym kolejnym `deploy.sh`. To jest prawidlowe podejscie (zmiana trwala w Bicep, nie tymczasowa przez CLI).

#### Krok 3.2 — Zaktualizuj `inventory-api.bicep` aby przekazywac nowe parametry

Otwórz `infra/app/inventory-api.bicep` i dodaj do wywolania modulu `inventoryApi`:

```bicep
// Health probes - osobne endpointy
livenessProbePath: '/health/live'
readinessProbePath: '/health/ready'
startupProbePath: '/health/live'
// Startup probe: do 300s (30 prob * 10s) na inicjalizacje
startupInitialDelaySeconds: 0
startupPeriodSeconds: 10
startupFailureThreshold: 30
// Liveness: sprawdzaj co 30s, 3 failure = restart
livenessInitialDelaySeconds: 0
livenessPeriodSeconds: 30
livenessFailureThreshold: 3
// Readiness: sprawdzaj co 15s, wyjdz z LB po 3 failure
readinessInitialDelaySeconds: 0
readinessPeriodSeconds: 15
readinessFailureThreshold: 3
readinessSuccessThreshold: 1
```

Podobnie zaktualizuj `infra/app/products-api.bicep` — ProductsApi jest szybki wiec mozemy dac mniejsze `startupFailureThreshold`:

```bicep
livenessProbePath: '/health/live'
readinessProbePath: '/health/ready'
startupProbePath: '/health/live'
startupInitialDelaySeconds: 0
startupPeriodSeconds: 5
startupFailureThreshold: 12   // 60s max startup dla ProductsApi
livenessInitialDelaySeconds: 0
livenessPeriodSeconds: 30
livenessFailureThreshold: 3
readinessInitialDelaySeconds: 0
readinessPeriodSeconds: 10
readinessFailureThreshold: 3
readinessSuccessThreshold: 1
```

#### Krok 3.3 — Wdróz i weryfikuj proby

Zbuilduj i wdroz z nowymi tagami:

```bash
cd /home/seba/Repos/aca-workshop

# Zaktualizuj tagi w deploy.sh lub ustaw zmiennie:
# (zakladamy ze deploy.sh uzywa tagów z parametrów lub hardkodowanych)
./deploy.sh
```

Po deploymencie sprawdz konfiguracje probe:

```bash
# Sprawdz proby InventoryApi
az containerapp show -n ca-inventory-api -g rg-samplestore \
  --query "properties.template.containers[0].probes" -o json

# Oczekiwany output:
# [
#   { "type": "Startup", "httpGet": { "path": "/health/live", "port": 8080 }, ... }
#   { "type": "Liveness", "httpGet": { "path": "/health/live", "port": 8080 }, ... }
#   { "type": "Readiness", "httpGet": { "path": "/health/ready", "port": 8080 }, ... }
# ]
```

Przetestuj endpointy przez zewnetrzny URL:

```bash
INVENTORY_URL=$(az containerapp show -n ca-inventory-api -g rg-samplestore \
  --query properties.configuration.ingress.fqdn -o tsv)

curl -s "https://$INVENTORY_URL/health/live"
# {"status":"Healthy"}

curl -s "https://$INVENTORY_URL/health/ready"
# {"status":"Healthy"} lub {"status":"Unhealthy",...} jesli ProductsApi niedostepne
```

---

### ETAP 4: Symulacja powolnego startu i obserwacja

#### Krok 4.1 — Dodaj sztuczne opoznienie startu do ProductsApi

Zmodyfikuj `ProductsApi/Program.cs` dodajac symulowany powolny start. Dodaj po `var app = builder.Build();`:

```csharp
// SYMULACJA: Powolny start (ladownie danych)
// W prawdziwym scenariuszu: ladowanie cache, polaczenie z baza, warmup
var startupDelay = int.TryParse(Environment.GetEnvironmentVariable("STARTUP_DELAY_SECONDS"), out var delay)
    ? delay : 0;
if (startupDelay > 0)
{
    app.Logger.LogInformation("Symulacja powolnego startu: czekam {Seconds}s...", startupDelay);
    await Task.Delay(TimeSpan.FromSeconds(startupDelay));
    app.Logger.LogInformation("Inicjalizacja zakonczona po {Seconds}s", startupDelay);
}
```

> **Dlaczego przez zmienną srodowiskowa?** Pozwala to wlaczyc opoznienie tylko dla testow, bez zmiany kodu przed kazdym testem. W deploymencie produkcyjnym zmienna nie jest ustawiana.

#### Krok 4.2 — Wdroz z opoznieniem 45s

Zaktualizuj `infra/app/products-api.bicep` dodajac zmienna srodowiskowa do tablicy `env`:

```bicep
env: [
  {
    name: 'ASPNETCORE_ENVIRONMENT'
    value: 'Production'
  }
  {
    name: 'STARTUP_DELAY_SECONDS'
    value: '45'    // 45 sekund opoznienia startu
  }
]
```

Wdroz:
```bash
./deploy.sh
```

#### Krok 4.3 — Obserwuj zachowanie startup probe w logach

W trakcie deploymentu lub zaraz po nim obserwuj logi:

```bash
# Strumieniowanie logow systemu (probe events)
az containerapp logs show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --type system \
  --follow

# Oczekiwane wpisy w logach:
# Startup probe failed - Container "ca-products-api" failed probe...
# (logi pojawia sie podczas oczekiwania)
# Startup probe succeeded - Container "ca-products-api" ...
```

Obserwuj logi aplikacji:

```bash
az containerapp logs show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --type console \
  --follow
```

Oczekujesz:
```
Symulacja powolnego startu: czekam 45s...
(cisza przez 45s)
Inicjalizacja zakonczona po 45s
```

#### Krok 4.4 — Sprawdz status rewizji podczas startu

```bash
# Sprawdz stan repliki podczas startu
az containerapp revision list \
  --name ca-products-api \
  --resource-group rg-samplestore \
  -o table

# Sprawdz stan szczegolowy ostatniej rewizji
LATEST_REVISION=$(az containerapp revision list \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --query "[0].name" -o tsv)

az containerapp revision show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --revision $LATEST_REVISION \
  --query "{name:name,healthState:properties.healthState,trafficWeight:properties.trafficWeight,replicas:properties.replicas}" \
  -o json
```

#### Krok 4.5 — Symulacja braku startup probe (Readiness Death Loop)

Teraz zasymuluj problem ze scenariusza — ustaw opoznienie 45s ale usuń startup probe. Zmodyfikuj czasowo `container-app.bicep` usuwajac blok `Startup` z `probes`, ponownie ustaw `STARTUP_DELAY_SECONDS=45` i wdroz.

Obserwuj co sie stanie:

```bash
az containerapp logs show \
  --name ca-products-api \
  --resource-group rg-samplestore \
  --type system \
  --follow
```

Zobaczysz "Readiness probe failed" i eventualnie restart kontenera, ktory zacznie cykl od nowa.

> **Po tym eksperymencie:** Przywroc startup probe w Bicep i wdroz z `STARTUP_DELAY_SECONDS=0` (lub usun zmienna).

#### Krok 4.6 — Usuń symulacje opoznienia

Po obserwacjach przywroc czysty stan:

1. Usun `STARTUP_DELAY_SECONDS` z `infra/app/products-api.bicep`
2. Upewnij sie ze startup probe jest z powrotem w `container-app.bicep`
3. Wdroz koncowa wersje:

```bash
./deploy.sh
```

---

### ETAP 5: Exec Probe i TCP Probe — teoria i przyklad

#### Krok 5.1 — Kiedy uzywac Exec Probe

Exec probe wykonuje polecenie wewnatrz kontenera. Uzywaj gdy:
- Serwis nie ma HTTP (np. worker service, daemon)
- Chcesz sprawdzic stan pliku PID lub flagi gotowosci
- Nie mozesz wystawic HTTP health endpointu

Przyklad konfiguracji Bicep:

```bicep
{
  type: 'Liveness'
  exec: {
    command: ['cat', '/tmp/healthy']
  }
  initialDelaySeconds: 10
  periodSeconds: 30
  failureThreshold: 3
}
```

Serwis uzywa: `touch /tmp/healthy` gdy gotowy, `rm /tmp/healthy` gdy chce wymagac restartu.

> **Ograniczenia ACA:** Exec probe jest dostepny, ale trudniejszy do debugowania. Uzywaj HTTP probe zawsze gdy masz HTTP serwis.

#### Krok 5.2 — TCP Probe

TCP probe tylko sprawdza czy port jest otwarty (nie wysyla HTTP). Uzywany dla:
- Serwisów TCP nie-HTTP (np. gRPC przed HTTP/2, raw TCP)
- Szybkie sprawdzenie dostepnosci portu

```bicep
{
  type: 'Liveness'
  tcpSocket: {
    port: 8080
  }
  initialDelaySeconds: 5
  periodSeconds: 20
}
```

> **Uwaga:** TCP probe nie rozroznia miedzy "port otwarty, ale serwis nie odpowiada na requesty" a "serwis dziala". Uzywaj HTTP probe gdy to mozliwe.

---

### ETAP 6: Weryfikacja end-to-end

#### Krok 6.1 — Pelna weryfikacja

Po finalnym deploymencie sprawdz ze wszystko dziala:

```bash
INVENTORY_URL=$(az containerapp show -n ca-inventory-api -g rg-samplestore \
  --query properties.configuration.ingress.fqdn -o tsv)
FRONTEND_URL=$(az containerapp show -n ca-store-frontend -g rg-samplestore \
  --query properties.configuration.ingress.fqdn -o tsv)

# Health endpoints
curl -s "https://$INVENTORY_URL/health/live"
curl -s "https://$INVENTORY_URL/health/ready"

# Business endpoint
curl -s "https://$INVENTORY_URL/inventory" | jq '. | length'

# Frontend
echo "Frontend: https://$FRONTEND_URL"
```

#### Krok 6.2 — Sprawdz konfiguracje probe dla kazdego serwisu

```bash
for app in ca-products-api ca-inventory-api ca-store-frontend; do
  echo "=== $app ==="
  az containerapp show -n $app -g rg-samplestore \
    --query "properties.template.containers[0].probes[].{type:type, path:httpGet.path, period:periodSeconds, failure:failureThreshold}" \
    -o table
done
```

---

## Podsumowanie konfiguracji health probe

| Serwis | Startup | Liveness | Readiness |
|--------|---------|----------|-----------|
| ProductsApi | `/health/live` (12x5s = 60s max) | `/health/live` co 30s | `/health/ready` co 10s |
| InventoryApi | `/health/live` (30x10s = 300s max) | `/health/live` co 30s | `/health/ready` co 15s (sprawdza ProductsApi) |
| StoreFrontend | `/health` (nginx default) | `/health` co 30s | `/health` co 15s |

---

## Wazne wartosci probe — jak dobierac

| Parametr | Opis | Zalecenia |
|----------|------|-----------|
| `startupFailureThreshold * periodSeconds` | Maksymalny czas startu | Ustaw na 2x oczekiwany czas startu |
| `livenessPeriodSeconds` | Jak czesto sprawdzac zywotnosc | 30-60s — zbyt czesto generuje koszty |
| `readinessPeriodSeconds` | Jak szybko wykryc problemy z dostepnoscia | 10-15s — balans miedzy reagowaniem a nakladem |
| `failureThreshold` dla readiness | Po ilu failure wyj z LB | 3 — unikaj flapping (1 = zbyt czuły) |
| `timeoutSeconds` | Timeout pojedynczej proby | 3-5s — nie za krotki przy wolnych sieciach |

---

## Cleanup

```bash
az group delete --name rg-samplestore --yes --no-wait
echo "Cleanup zainicjowany. Zasoby beda usuniete w ciagu kilku minut."
```

---

## Kluczowe wnioski

1. **Startup probe jest niezbedny** dla serwisów z dlugim inicjowaniem — bez niego Readiness probe zabije kontener przed zakonczeniem startu.

2. **Liveness != Readiness** — to fundamentalne rozroznienie:
   - Liveness sprawdza czy kontener nie jest "zawieszony" → restart jesli tak
   - Readiness sprawdza czy moze przyjac ruch → usuwany z LB jesli nie

3. **Nie sprawdzaj zaleznosci zewnetrznych w Liveness** — jesli baza nie dziala, restartowanie Twojego serwisu nic nie da. Zaleznosci zewnetrzne idą do Readiness.

4. **`/health/live` vs `/health/ready`** — dwa endpointy zamiast jednego daja Ci kontrole co kazdy typ probe sprawdza.

5. **Exec i TCP probe** sa dostepne ale HTTP probe jest zawsze preferowany dla serwisów HTTP.
