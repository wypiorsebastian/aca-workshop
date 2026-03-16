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

---

## ACA Learning Project Context

This repository is **also a structured learning environment** for Azure Container Apps. The three SampleStore services are the hands-on vehicle for learning every ACA feature end-to-end.

### Learning Materials (aca-handson/)

```
aca-handson/
├── PLAN.md                        # Master curriculum: 15 modules, 37 labs
├── PROGRESS.md                    # Lab completion tracker (update after each lab)
├── lab01-initial-deployment.md    # Detailed lab walkthrough (example)
├── labXX-<name>.md                # Additional labs (generated on demand)
└── notes/                         # Personal lab notes (created during labs)
    └── labXX-notes.md
```

### Learning Conventions

- **Language**: Polish (instructions, notes, comments)
- **IaC**: Bicep-first; `az` CLI only when Bicep cannot express something
- **Shell**: bash (`deploy.sh`) - never PowerShell
- **Cost model**: Delete all resources after each lab (PAYG subscription)
- **Resource Group**: Always `rg-samplestore` (or `rg-samplestore-<labname>` for labs needing isolation)
- **Default region**: `polandcentral`
- **Skill triggers**: Use `aca-start-lab` skill to begin a lab, `aca-end-lab` to finish it

### Lab File Naming

| Pattern | Example |
|---------|---------|
| `labMM-N-<kebab-name>.md` | `lab03-4-revisions-traffic-splitting.md` |

### When Helping with Labs

- Always check `aca-handson/PROGRESS.md` to understand current context
- If a lab file does not exist yet, generate it following the template in `lab01-initial-deployment.md`
- Every Bicep change should extend existing modules - never rewrite from scratch
- All `az` commands should be usable as-is (correct flags, real resource names)
- Remind the user to run cleanup at the end of each lab session
