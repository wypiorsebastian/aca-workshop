import { InventoryList } from './components/InventoryList';
import './App.css';

function App() {
  return (
    <div className="app">
      <header className="header">
        <p className="deployment-badge">Green candidate</p>
        <h1>Store Frontend</h1>
      </header>
      <main>
        <InventoryList />
      </main>
    </div>
  );
}

export default App;
