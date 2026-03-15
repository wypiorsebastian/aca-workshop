# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

SampleStore is a full-stack microservices application with a React frontend and two .NET backend APIs. All data is in-memory (no database) using Bogus for fake data generation with seed 12345 for consistency.

## Architecture

```
StoreFrontend (React 19 + Vite 8)  →  InventoryApi (.NET 10)  →  ProductsApi (.NET 10)
     :5173                                 :5023                      :5001
```

- **StoreFrontend**: React SPA that displays inventory data from InventoryApi
- **InventoryApi**: Manages inventory items, calls ProductsApi for product data
- **ProductsApi**: Manages product catalog (CRUD operations)

## Build and Run Commands

### Frontend (StoreFrontend/)
```bash
npm install        # Install dependencies
npm run dev        # Start Vite dev server with HMR
npm run build      # TypeScript compile + Vite build
npm run lint       # ESLint check
```

### Backend
```bash
dotnet build                       # Build entire solution
dotnet run --project ProductsApi   # Run ProductsApi on :5001
dotnet run --project InventoryApi  # Run InventoryApi on :5023
```

### Docker
```bash
docker build -f ProductsApi/Dockerfile .
docker build -f InventoryApi/Dockerfile .
```

## Key Patterns

- **Minimal APIs**: Endpoints defined in Program.cs using MapGroup
- **Repository Pattern**: IProductRepository/IInventoryRepository with in-memory implementations
- **Inter-service HTTP**: InventoryApi uses ProductsApiClient to fetch from ProductsApi
- **CORS**: InventoryApi allows all origins for frontend access
- **Environment Config**: Frontend uses `VITE_API_URL` to override API endpoint

## Key Endpoints

| Service | Endpoint | Description |
|---------|----------|-------------|
| ProductsApi | GET/POST /products | Product CRUD |
| InventoryApi | GET /inventory | List inventory items |
| InventoryApi | POST /inventory/sync | Sync inventory with ProductsApi products |
| Both APIs | GET /health | Health check |

## Configuration

- **InventoryApi** → ProductsApi URL: configured in `InventoryApi/appsettings.json` under `ProductsApi:BaseUrl`
- **Frontend** → InventoryApi URL: `VITE_API_URL` env var (defaults to `http://localhost:5023`)
