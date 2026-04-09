# Notatki - Lab 06.2: NSG - Zabezpieczanie ruchu do srodowiska ACA

Data rozpoczecia: 2026-04-01
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# Lista reguł NSG
az network nsg rule list -g rg-samplestore --nsg-name nsg-samplestore-aca \
  --query "[].{priority:priority, name:name, direction:direction, access:access, destPort:destinationPortRange}" \
  -o table

# Sprawdz czy NSG jest skojarzone z subnetem
az network vnet subnet show -g rg-samplestore \
  --vnet-name <vnet-name> -n subnet-aca \
  --query "{name:name, nsg:networkSecurityGroup.id}" -o json

# Reguły NSG wlacznie z domyslnymi
az network nsg rule list -g rg-samplestore --nsg-name nsg-samplestore-aca \
  --include-default -o table
```

## Problemy napotkane i rozwiazania

| Problem | Rozwiazanie |
|---------|-------------|
| | |

## Co mnie zaskoczylo / Co bylo trudne

-

## Pytania do sprawdzenia pozniej

-

## Powiazane dokumenty

- [ACA NSG Requirements](https://learn.microsoft.com/en-us/azure/container-apps/firewall-integration#nsg-allow-rules)
- [NSG Flow Logs](https://learn.microsoft.com/en-us/azure/network-watcher/nsg-flow-logs-overview)

---

## Podsumowanie po ukonczeniu

Data ukonczenia: 2026-04-01
Czas: ~40 minut

### Kluczowe wnioski

Brak dodatkowych notatek.

### Status weryfikacji

- [x] Wszystkie kroki labu wykonane
- [x] Cleanup zasobow Azure wykonany
- [ ] Notatki uzupelnione
