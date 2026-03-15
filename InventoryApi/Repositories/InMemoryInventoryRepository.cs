using Bogus;
using InventoryApi.Models;

namespace InventoryApi.Repositories;

public class InMemoryInventoryRepository : IInventoryRepository
{
    private readonly List<InventoryItem> _inventory;
    private int _nextId;

    public InMemoryInventoryRepository()
    {
        Randomizer.Seed = new Random(12345);

        var warehouses = new[] { "Warehouse-A", "Warehouse-B", "Warehouse-C" };

        var faker = new Faker<InventoryItem>()
            .RuleFor(i => i.Id, f => f.IndexFaker + 1)
            .RuleFor(i => i.ProductId, f => f.Random.Int(1, 20))
            .RuleFor(i => i.ProductName, f => f.Commerce.ProductName())
            .RuleFor(i => i.Quantity, f => f.Random.Int(0, 500))
            .RuleFor(i => i.Warehouse, f => f.PickRandom(warehouses))
            .RuleFor(i => i.LastUpdated, f => f.Date.Recent(30));

        _inventory = faker.Generate(50);
        _nextId = _inventory.Max(i => i.Id) + 1;
    }

    public IEnumerable<InventoryItem> GetAll() => _inventory;

    public InventoryItem? GetById(int id) => _inventory.FirstOrDefault(i => i.Id == id);

    public IEnumerable<InventoryItem> GetByProductId(int productId) =>
        _inventory.Where(i => i.ProductId == productId);

    public InventoryItem Add(InventoryItem item)
    {
        item.Id = _nextId++;
        item.LastUpdated = DateTime.UtcNow;
        _inventory.Add(item);
        return item;
    }

    public InventoryItem? Update(InventoryItem item)
    {
        var existing = GetById(item.Id);
        if (existing == null) return null;

        existing.ProductId = item.ProductId;
        existing.ProductName = item.ProductName;
        existing.Quantity = item.Quantity;
        existing.Warehouse = item.Warehouse;
        existing.LastUpdated = DateTime.UtcNow;

        return existing;
    }

    public bool Delete(int id)
    {
        var item = GetById(id);
        if (item == null) return false;

        _inventory.Remove(item);
        return true;
    }
}
