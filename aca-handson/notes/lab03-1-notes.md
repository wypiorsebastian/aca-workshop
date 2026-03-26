# Notatki - Lab 03.1: Ingress: External, Internal, HTTP i TCP

Data rozpoczecia: 2026-03-18
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

- `ProductsApi` bez ingress nie moze juz wystawiac `fqdn` ani `externalUrl` w outputach Bicepa.
- `productsApi.outputs.internalUrl` nadal ma sens i to ten output powinien byc przekazywany do `InventoryApi` jako `ProductsApi__BaseUrl`.
- Publiczne SPA przestaje dzialac z internal-only `InventoryApi`, bo frontend wykonuje requesty z przegladarki, a nie "wewnatrz ACA".
- Przy testach ingressu latwo pomylic aktywna rewizje z historycznym URL-em starszej rewizji.

## Polecenia ktore warto zapamietac

```bash
# Sprawdzenie konfiguracji ingress wybranej aplikacji
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.configuration.ingress" -o json

# Lista rewizji i ich stanu
az containerapp revision list -g rg-samplestore -n <app-name> -o table

# Logi systemowe ACA
az containerapp logs show -g rg-samplestore -n <app-name> --type system --tail 100

# Logi aplikacji
az containerapp logs show -g rg-samplestore -n <app-name> --type console --tail 100

# Jaki obraz naprawde trafl do rewizji
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.template.containers[0].image" -o tsv

# Prawidlowy redeploy samego Bicepa bez placeholder image
az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters environmentName="samplestore" location="polandcentral" \
  --parameters productsApiImageTag="latest" inventoryApiImageTag="latest" storeFrontendImageTag="latest" \
  --parameters usePlaceholderImage=false \
  --name "samplestore-update-$(date +%Y%m%d-%H%M%S)"
```

## Problemy napotkane i rozwiazania

| Problem | Rozwiazanie |
|---------|-------------|
| Deployment padal dla `ProductsApi` na outputach `fqdn` / `externalUrl` | Zmienic outputy w module bazowym tak, aby byly warunkowe przy `ingressEnabled: false`, a w `products-api.bicep` nie traktowac `fqdn` jako obowiazkowego outputu |
| Nowa rewizja `InventoryApi` miala `activation failed` i probe'y padaly | Okazalo sie, ze po `deploy.sh --skip-build` zostal placeholder image, ktory sluchal na innym porcie niz probe'y ACA |
| Frontend po zmianie ingressu zaczal rzucac bledem CORS | To nie byl blad samego CORS w kodzie, tylko efekt tego, ze `InventoryApi` stalo sie internal-only, a SPA probowalo dalej wywolywac je bezposrednio z przegladarki |
| Testy ingressu byly mylace, bo mozna bylo trafic w stary adres rewizji | Do weryfikacji trzeba zawsze sprawdzic aktywna rewizje i biezaca konfiguracje przez `az containerapp show` oraz `az containerapp revision list` |

## Co mnie zaskoczylo / Co bylo trudne

- `deploy.sh --skip-build` w tym repo nie oznacza tylko pominięcia budowania obrazow - moze zostawic nowa rewizje na placeholder image.
- "Blad CORS" w przegladarce nie zawsze oznacza problem w `AddCors()` - czasem to skutek blednej architektury ruchu.
- Samo wylaczenie external ingress dla API zmienia zachowanie calego flow frontend -> backend, nawet jesli kod aplikacji sie nie zmienil.

## Pytania do sprawdzenia pozniej

- Czy `deploy.sh` powinien byc uproszczony tak, aby `--skip-build` nadal wykonywal finalny deploy z `usePlaceholderImage=false`?
- Czy w kolejnych labach CORS powinien byc kontrolowany tylko na poziomie ACA ingress, czy rowniez w kodzie aplikacji?
- Kiedy lepiej uzyc internal ingress + gateway niz bezposredniego publicznego API?

## Powiazane dokumenty

- [Oficjalna dokumentacja](https://learn.microsoft.com/en-us/azure/container-apps/)
