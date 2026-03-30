using InventoryApi.Models;
using InventoryApi.Repositories;
using InventoryApi.Services;

var builder = WebApplication.CreateBuilder(args);

var secretsPath = builder.Configuration["SecretsPath"] ?? "/mnt/secrets";
if (Directory.Exists(secretsPath))
{
    builder.Configuration.AddKeyPerFile(
        directoryPath: secretsPath,
        optional: true,      // nie rzucaj wyjatku jesli katalog nie istnieje
        reloadOnChange: true // obserwuj zmiany plikow (rotacja sekretow)
    );
}

// Add services to the container.
// Learn more about configuring OpenAPI at https://aka.ms/aspnet/openapi
builder.Services.AddOpenApi();

var productsApiBaseUrl = builder.Configuration["ProductsApi:BaseUrl"] ?? "http://localhost:5001";

builder.Services.AddHealthChecks()
    .Add(new Microsoft.Extensions.Diagnostics.HealthChecks.HealthCheckRegistration(
        "products-api",
        serviceProvider => new InventoryApi.Services.ProductsApiHealthCheck(
            serviceProvider.GetRequiredService<IHttpClientFactory>(),
            productsApiBaseUrl),
        failureStatus: Microsoft.Extensions.Diagnostics.HealthChecks.HealthStatus.Unhealthy,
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

// Configure the HTTP request pipeline.
if (app.Environment.IsDevelopment())
{
    app.MapOpenApi();
}

app.UseCors();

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
    {
        return Results.Ok(items);
    }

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

inventory.MapDelete("/{id:int}", (int id, IInventoryRepository repo) =>
    repo.Delete(id)
        ? Results.NoContent()
        : Results.NotFound())
    .WithName("DeleteInventoryItem");

// Endpoint to sync inventory with products from ProductsApi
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