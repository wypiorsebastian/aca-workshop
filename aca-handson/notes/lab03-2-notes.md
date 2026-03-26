# Notatki - Lab 03.2: CORS, IP Restrictions i Session Affinity

Data rozpoczecia: 2026-03-18
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

- `external: true` + `ipSecurityRestrictions` oznacza "publiczny endpoint z filtrem po IP", a nie "endpoint niewidoczny z Internetu".
- CORS nie jest kontrola sieciowa - ogranicza tylko browser-side requesty na podstawie `Origin`.
- Wpisanie URL API bezposrednio w pasek przegladarki nie jest sensownym testem CORS.
- W tym repo CORS byl jednoczesnie ustawiany w ACA ingress i w samej aplikacji ASP.NET Core, co potrafilo mylic interpretacje wynikow.
- `AllowAnyOrigin()` w `InventoryApi/Program.cs` potrafi "maskowac" efekt whitelisty z ACA ingress.
- Po refaktorze modulu bazowego trzeba pilnowac zgodnosci `targetPort` i `ingressTargetPort`, bo inaczej frontend moze wygladac na zdrowy, a ruch user traffic bedzie trafial w zly port.

## Polecenia ktore warto zapamietac

```bash
# Sprawdzenie ingress, CORS, IP rules i sticky sessions
az containerapp show -g rg-samplestore -n <inventory-app> \
  --query "{
    external:properties.configuration.ingress.external,
    targetPort:properties.configuration.ingress.targetPort,
    cors:properties.configuration.ingress.corsPolicy,
    ipRules:properties.configuration.ingress.ipSecurityRestrictions,
    sticky:properties.configuration.ingress.stickySessions,
    fqdn:properties.configuration.ingress.fqdn
  }" -o json

# Test dozwolonego originu
curl -i "https://<inventory-fqdn>/inventory" \
  -H "Origin: https://store.contoso.com"

# Test niedozwolonego originu
curl -i "https://<inventory-fqdn>/inventory" \
  -H "Origin: https://evil.example.com"

# Sprawdzenie aktywnej rewizji i jej stanu
az containerapp revision list -g rg-samplestore -n <app-name> -o table

# Logi systemowe przy problemach z aktywacja lub ruchem
az containerapp logs show -g rg-samplestore -n <app-name> --type system --tail 50

# Logi aplikacji
az containerapp logs show -g rg-samplestore -n <app-name> --type console --tail 100

# Sprawdzenie obrazu i probe'ow rewizji
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.template.containers[0].image" -o tsv
az containerapp show -g rg-samplestore -n <app-name> \
  --query "properties.template.containers[0].probes" -o json
```

## Problemy napotkane i rozwiazania

| Problem | Rozwiazanie |
|---------|-------------|
| Frontend rzucal bledem `upstream connect error ... Connection refused` | Przyczyna byla niespojnosc portow po refaktorze modulu: frontend sluchal na `80`, ale ingress dalej celowal w `8080`. Trzeba bylo ustawic zgodny `ingressTargetPort` dla frontendu |
| Testy CORS byly mylace, bo API nadal dzialalo z browsera mimo whitelisty `store.contoso.com` | Okazalo sie, ze w kodzie `InventoryApi` nadal bylo `AllowAnyOrigin()` i `app.UseCors()`, wiec app-level CORS otwieral ruch szerzej niz zakladal sam ingress ACA |
| Nadal moglem wejsc z Internetu na `InventoryApi`, mimo ze byly CORS i IP restrictions | To bylo poprawne zachowanie: endpoint byl publiczny (`external: true`), a moj IP byl na allowliscie. CORS nie blokuje zwyklego otwarcia URL w przegladarce |
| Wczesniej frontend po `external: false` dla `InventoryApi` zaczal rzucac CORS | To byl efekt architektoniczny: SPA dziala w przegladarce uzytkownika, wiec internal-only API nie jest dla niego bezposrednio dostepne |

## Co mnie zaskoczylo / Co bylo trudne

- CORS, IP restrictions i `external ingress` to trzy rozne warstwy kontroli i latwo je pomylic.
- "Moge wejsc w URL z przegladarki" nie oznacza, ze whitelisty CORS nie dzialaja.
- Najbardziej mylace bylo jednoczesne istnienie CORS w ACA ingress i `AllowAnyOrigin()` w samej aplikacji.
- Bledy typu `Connection refused` po wdrozeniu nie musza oznaczac problemu z backendem - czasem chodzi tylko o zly `ingressTargetPort`.

## Pytania do sprawdzenia pozniej

- Czy dla tego repo lepiej testowac CORS tylko na poziomie ACA ingress, czy usunac / zaostrzyc CORS w kodzie `InventoryApi`?
- Czy w kolejnych labach zostawic `InventoryApi` jako publiczne z restrykcjami, czy przejsc do modelu z jednym gatewayem / path-based routing?
- Czy modul bazowy `container-app.bicep` powinien miec tylko jeden port domyslny, a osobny port probe tylko jako opcjonalny override?

## Powiazane dokumenty

- [Oficjalna dokumentacja](https://learn.microsoft.com/en-us/azure/container-apps/)
