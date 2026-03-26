# Notatki - Lab 03.3: Path-Based Routing (Rule-Based Routing)

Data rozpoczecia: 2026-03-18
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

- `httpRouteConfigs` w ACA najlepiej modelowac jako osobny child resource managed environment, a nie dopisywac na sile do modulu pojedynczej aplikacji.
- W osobnym module nie przekazuje sie calego obiektu environment jako parametru - przekazuje sie jego nazwe, a w module odtwarza jako `existing resource`.
- `parent: containerAppsEnvironment` dziala dopiero wtedy, gdy w module istnieje definicja `existing` dla `Microsoft.App/managedEnvironments`.
- Rule-based routing dziala na poziomie managed environment, a nie na poziomie pojedynczej Container App.
- `prefixRewrite` jest potrzebny, bo zewnetrzna sciezka `/api/inventory` albo `/api/products` nie odpowiada bezposrednio endpointom backendu `/inventory` i `/products`.
- Kolejnosc regul ma znaczenie: bardziej specyficzne trasy API musza byc przed catch-all dla frontendu.
- Jesli backend ma byc targetem route config, musi byc routowalny HTTP - brak ingress w `ProductsApi` wymaga swiadomej decyzji, czy przywracac internal ingress.

## Polecenia ktore warto zapamietac

```bash
# Sprawdzenie stanu aplikacji i ich ingress
az containerapp list -g rg-samplestore -o table

for app in $(az containerapp list -g rg-samplestore --query "[].name" -o tsv); do
  echo "=== $app ==="
  az containerapp show -g rg-samplestore -n $app \
    --query "{name:name, ingress:properties.configuration.ingress}" -o json
done

# Walidacja Bicepa
az bicep build --file infra/main.bicep

# Preview zmian przed deployem
az deployment sub what-if \
  --location polandcentral \
  --name samplestore-routing-preview \
  --template-file infra/main.bicep \
  --parameters @infra/main.parameters.json

# Redeploy Bicepa bez placeholder image
az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters environmentName="samplestore" location="polandcentral" \
  --parameters productsApiImageTag="latest" inventoryApiImageTag="latest" storeFrontendImageTag="latest" \
  --parameters usePlaceholderImage=false \
  --name "samplestore-routing-$(date +%Y%m%d-%H%M%S)"
```

## Problemy napotkane i rozwiazania

| Problem | Rozwiazanie |
|---------|-------------|
| Nie bylo jasne, jak przekazac `managedEnvironment` do `httpRouteConfigs` | W osobnym module trzeba przekazac nazwe environment i zdefiniowac go lokalnie jako `existing resource`, a dopiero potem uzyc go w `parent` |
| `parent: containerAppsEnvironment` nie mial sensu bez dodatkowego kontekstu | Trzeba bylo dodac w module `aca-route-config.bicep` definicje `resource containerAppsEnvironment ... existing = { name: containerAppsEnvironmentName }` |
| Routing po sciezce nie pasowal bezposrednio do endpointow backendu | Trzeba bylo uzyc `prefixRewrite`, np. `/api/inventory` -> `/inventory`, `/api/products` -> `/products` |
| `ProductsApi` po `Lab 03.1` moglo nie miec ingress wcale | Przy targetowaniu przez route config trzeba bylo uwzglednic, ze backend bez routowalnego HTTP nie jest dobrym kandydatem na target dla trasy `/api/products/*` |

## Co mnie zaskoczylo / Co bylo trudne

- Najbardziej mylace bylo to, ze `httpRouteConfigs` jest child resource managed environment i nie mozna po prostu "przekazac obiektu resource" do modulu.
- Preview API dla route config oznacza, ze trzeba uwazniej czytac dokumentacje i nie zakladac, ze wszystko zachowuje sie jak stabilne zasoby ACA.
- Sam routing to nie wszystko - trzeba jeszcze dopasowac zewnetrzne sciezki do rzeczywistych endpointow backendow.
- Catch-all dla frontendu jest prosty do zapisania, ale latwo nim przypadkiem przykryc bardziej specyficzne reguly API.

## Pytania do sprawdzenia pozniej

- Czy `ProductsApi` powinno byc targetem route config przez internal ingress, czy lepiej zostawic je bez ingress i rozwiazac to inaczej architektonicznie?
- Jakie sa praktyczne ograniczenia `httpRouteConfigs` w ACA preview wzgledem Application Gateway i Azure Front Door?
- Czy warto w przyszlosci uogolnic modul `aca-route-config.bicep`, aby przyjmowal tablice regul zamiast trzech wpisow na sztywno?

## Powiazane dokumenty

- [Oficjalna dokumentacja](https://learn.microsoft.com/en-us/azure/container-apps/)
