import { useEffect, useState } from 'react';
import type { InventoryItem } from '../types/InventoryItem';
import './InventoryList.css';

const API_URL = import.meta.env.VITE_API_URL || 'http://localhost:5023';

export function InventoryList() {
  const [inventory, setInventory] = useState<InventoryItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    fetchInventory();
  }, []);

  const fetchInventory = async () => {
    try {
      setLoading(true);
      const response = await fetch(`${API_URL}/inventory`);
      if (!response.ok) {
        throw new Error(`HTTP error! status: ${response.status}`);
      }
      const data = await response.json();
      setInventory(data);
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Failed to fetch inventory');
    } finally {
      setLoading(false);
    }
  };

  if (loading) {
    return <div className="loading">Loading inventory...</div>;
  }

  if (error) {
    return (
      <div className="error">
        <p>Error: {error}</p>
        <button onClick={fetchInventory}>Retry</button>
      </div>
    );
  }

  return (
    <div className="inventory-container">
      <h1>Store Inventory</h1>
      <button className="refresh-btn" onClick={fetchInventory}>
        Refresh
      </button>
      <table className="inventory-table">
        <thead>
          <tr>
            <th>ID</th>
            <th>Product Name</th>
            <th>Quantity</th>
            <th>Warehouse</th>
            <th>Last Updated</th>
          </tr>
        </thead>
        <tbody>
          {inventory.map((item) => (
            <tr key={item.id}>
              <td>{item.id}</td>
              <td>{item.productName}</td>
              <td className={item.quantity < 10 ? 'low-stock' : ''}>
                {item.quantity}
              </td>
              <td>{item.warehouse}</td>
              <td>{new Date(item.lastUpdated).toLocaleDateString()}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="total">Total items: {inventory.length}</p>
    </div>
  );
}
