using ProductsApi.Models;
using ProductsApi.Repositories;

var builder = WebApplication.CreateBuilder(args);

// Add services to the container.
// Learn more about configuring OpenAPI at https://aka.ms/aspnet/openapi
builder.Services.AddOpenApi();
builder.Services.AddHealthChecks();
builder.Services.AddSingleton<IProductRepository, InMemoryProductRepository>();

var app = builder.Build();

// Configure the HTTP request pipeline.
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