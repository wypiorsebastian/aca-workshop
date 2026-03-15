namespace InventoryApi.Models;

public class InventoryItem
{
    public int Id { get; set; }
    public int ProductId { get; set; }
    public string ProductName { get; set; } = string.Empty;
    public int Quantity { get; set; }
    public string Warehouse { get; set; } = string.Empty;
    public DateTime LastUpdated { get; set; }
}
