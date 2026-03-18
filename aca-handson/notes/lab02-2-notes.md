# Notatki - Lab 02.2: Log Analytics i konfiguracja logowania środowiska ACA

Data rozpoczęcia: 2026-03-16
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia które warto zapamiętać

```bash
# Sprawdź konfigurację workspace
az monitor log-analytics workspace show \
  --resource-group rg-samplestore \
  --workspace-name log-samplestore \
  --query "{retentionDays:retentionInDays, dailyQuotaGb:workspaceCapping.dailyQuotaGb}" -o json

# Live tail logów aplikacji
az containerapp logs show -g rg-samplestore -n <app-name> --type console --follow --tail 50

# Live tail logów systemowych ACA
az containerapp logs show -g rg-samplestore -n <app-name> --type system --follow --tail 30

# Workspace ID (potrzebny do KQL przez CLI)
az monitor log-analytics workspace show -g rg-samplestore -n log-samplestore --query customerId -o tsv
```

## Moje KQL queries (do zachowania)

```kusto
// Query 1: orientacja - ostatnie logi
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(30m)
| project TimeGenerated, ContainerAppName_s, Log_s
| order by TimeGenerated desc
| take 50

// Query 2: zdarzenia systemowe ACA
ContainerAppSystemLogs_CL
| where TimeGenerated > ago(2h)
| project TimeGenerated, ContainerAppName_s, Type_s, Log_s
| order by TimeGenerated desc
```

## Problemy napotkane i rozwiązania

| Problem | Rozwiązanie |
|---------|-------------|
| | |

## Tabela wyników - nazwy tabel w moim workspace

| Tabela | Czy istnieje? | Liczba rekordów (1h) |
|--------|---------------|----------------------|
| ContainerAppConsoleLogs_CL | | |
| ContainerAppSystemLogs_CL | | |
| ContainerAppConsoleLogs | | |

## Co mnie zaskoczyło / Co było trudne

-

## Pytania do sprawdzenia później

-

## Powiązane dokumenty

- [Log monitoring in ACA](https://learn.microsoft.com/en-us/azure/container-apps/log-monitoring)
- [KQL quick reference](https://learn.microsoft.com/en-us/azure/data-explorer/kql-quick-reference)
