using InventoryApi.Models;

namespace InventoryApi.Repositories;

public interface IInventoryRepository
{
    IEnumerable<InventoryItem> GetAll();
    InventoryItem? GetById(int id);
    IEnumerable<InventoryItem> GetByProductId(int productId);
    InventoryItem Add(InventoryItem item);
    InventoryItem? Update(InventoryItem item);
    bool Delete(int id);
}
