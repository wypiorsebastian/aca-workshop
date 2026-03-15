using Bogus;
using ProductsApi.Models;

namespace ProductsApi.Repositories;

public class InMemoryProductRepository : IProductRepository
{
    private readonly List<Product> _products;
    private int _nextId;

    public InMemoryProductRepository()
    {
        Randomizer.Seed = new Random(12345);

        var faker = new Faker<Product>()
            .RuleFor(p => p.Id, f => f.IndexFaker + 1)
            .RuleFor(p => p.Name, f => f.Commerce.ProductName())
            .RuleFor(p => p.Description, f => f.Commerce.ProductDescription())
            .RuleFor(p => p.Price, f => decimal.Parse(f.Commerce.Price()))
            .RuleFor(p => p.Category, f => f.Commerce.Categories(1)[0])
            .RuleFor(p => p.Stock, f => f.Random.Int(0, 100));

        _products = faker.Generate(20);
        _nextId = _products.Max(p => p.Id) + 1;
    }

    public IEnumerable<Product> GetAll() => _products;

    public Product? GetById(int id) => _products.FirstOrDefault(p => p.Id == id);

    public Product Add(Product product)
    {
        product.Id = _nextId++;
        _products.Add(product);
        return product;
    }

    public Product? Update(Product product)
    {
        var existing = GetById(product.Id);
        if (existing == null) return null;

        existing.Name = product.Name;
        existing.Description = product.Description;
        existing.Price = product.Price;
        existing.Category = product.Category;
        existing.Stock = product.Stock;

        return existing;
    }

    public bool Delete(int id)
    {
        var product = GetById(id);
        if (product == null) return false;

        _products.Remove(product);
        return true;
    }
}
