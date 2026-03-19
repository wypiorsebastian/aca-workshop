# Troubleshooting Reference - Hands-on Notes

Ten plik zbiera problemy, na ktore trafilem podczas labow ACA i rzeczy, o ktorych warto pamietac przy kolejnych probach.

Cel:
- miec jedno stale miejsce z "lessons learned"
- szybciej diagnozowac typowe problemy
- nie powtarzac tych samych bledow w kolejnych labach

---

## Problem 1 - `deploy.sh --skip-build` zostawil rewizje na placeholder image

### Objawy

- nowa rewizja nie przechodzi activation
- replika wpada w restart loop
- w system logs widac:
  - `Probe of Readiness failed`
  - `Probe of Liveness failed`
  - `failed liveness probe, will be restarted`
- w console logs widac cos w stylu:
  - `Listening on :80...`
- probe'y ACA sa ustawione na port `8080`

### Co bylo prawdziwa przyczyna

Problem nie wyniknal z kodu `InventoryApi`, tylko z przeplywu w `deploy.sh`.

Skrypt dziala dwuetapowo:

1. najpierw wdraza infrastrukture z `usePlaceholderImage=true`
2. dopiero pozniej, po build/push, robi finalny redeploy z `usePlaceholderImage=false`

Jesli uruchomie:

```bash
./deploy.sh -e samplestore -l polandcentral -t latest --skip-build
```

to:
- krok z placeholder image nadal sie wykona
- build i push obrazow zostana pominiete
- finalny redeploy na prawdziwe obrazy tez zostanie pominiety

Efekt:
- nowa rewizja zostaje na domyslnym placeholder image
- placeholder nasluchuje na innym porcie niz moja aplikacja
- ACA odpytuje probe'y na `8080`
- rewizja pada mimo ze Bicep sie wdrozyl

### Jak to szybko rozpoznac

Sprawdz rewizje:

```bash
RESOURCE_GROUP="rg-samplestore"
APP_NAME="<nazwa-appki>"

az containerapp revision list -g $RESOURCE_GROUP -n $APP_NAME -o table
```

Sprawdz logi systemowe:

```bash
az containerapp logs show -g $RESOURCE_GROUP -n $APP_NAME --type system --tail 100
```

Sprawdz logi aplikacji:

```bash
az containerapp logs show -g $RESOURCE_GROUP -n $APP_NAME --type console --tail 100
```

Sprawdz jaki obraz naprawde jest na rewizji:

```bash
az containerapp show -g $RESOURCE_GROUP -n $APP_NAME \
  --query "properties.template.containers[0].image" -o tsv
```

Jesli zobacze cos w stylu:

```text
mcr.microsoft.com/azuredocs/containerapps-helloworld:latest
```

to znaczy, ze rewizja stoi na placeholder image.

Sprawdz probe'y:

```bash
az containerapp show -g $RESOURCE_GROUP -n $APP_NAME \
  --query "properties.template.containers[0].probes" -o json
```

### Jak naprawic

Nie uzywac `deploy.sh --skip-build` do samego redeployu IaC, jesli skrypt nadal robi pierwszy etap z placeholderem.

Zamiast tego wykonac bezposrednio finalny redeploy Bicepa z:

```bash
az deployment sub create \
  --location "polandcentral" \
  --template-file infra/main.bicep \
  --parameters environmentName="samplestore" location="polandcentral" imageTag="latest" usePlaceholderImage=false \
  --name "samplestore-update-$(date +%Y%m%d-%H%M%S)"
```

Warunek:
- `imageTag` musi wskazywac na tag, ktory juz istnieje w ACR

### Co zapamietac

- `--skip-build` w tym repo nie oznacza tylko "nie buduj obrazow"
- w praktyce moze zostawic rewizje na placeholder image
- gdy rewizja nagle slucha na zlym porcie, najpierw sprawdz obraz kontenera

### Krotki troubleshooting

1. Czy rewizja jest aktywna?
2. Czy system logs pokazuja `ProbeFailed`?
3. Czy console logs pokazuja inny port niz oczekiwany?
4. Czy obraz to placeholder Microsoft?
5. Czy redeploy byl z `usePlaceholderImage=false`?

---

## Problem 2 - Po wylaczeniu `external ingress` dla `InventoryApi` frontend zaczal wywalac CORS

### Objawy

W przegladarce frontend zaczal rzucac blad typu:

```text
Access to fetch at 'https://ca-inventory-.../inventory' from origin 'https://ca-frontend-...' has been blocked by CORS policy
```

Na pierwszy rzut oka wyglada to jak problem z konfiguracja CORS w `.NET`.

### Co bylo prawdziwa przyczyna

To nie byl glownie problem samego CORS w kodzie aplikacji.

Prawdziwy powod byl architektoniczny:

- `StoreFrontend` jest publicznym SPA
- SPA wykonuje sie w **przegladarce uzytkownika**
- przegladarka dziala **poza** Container Apps Environment
- `InventoryApi` po zmianie mialo `external: false`
- czyli przestalo byc publicznym endpointem dla ruchu z internetu

Frontend nadal probowal wywolywac `InventoryApi` bezposrednio po URL zapisanym w `VITE_API_URL`, ale browser nie jest "wewnatrz ACA". Dla browsera to jest nadal zewnetrzny request.

### Dlaczego error wygladal jak CORS

Frontend robi fetch po stronie klienta:

```ts
const response = await fetch(`${API_URL}/inventory`);
```

Poniewaz odpowiedz nie przechodzila poprawnie przez warstwe aplikacyjna tak jak w scenariuszu publicznego API, przegladarka pokazala blad CORS.

Wniosek:
- nie kazdy "CORS error" oznacza zla konfiguracje `AddCors()` w backendzie
- czasem to po prostu objaw tego, ze browser probuje wejsc do endpointu, ktory nie jest juz publicznie dostepny

### Jak to szybko rozpoznac

Sprawdz frontend:

```bash
az containerapp show -g rg-samplestore -n <frontend-app> \
  --query "properties.configuration.ingress.fqdn" -o tsv
```

Sprawdz `InventoryApi`:

```bash
az containerapp show -g rg-samplestore -n <inventory-app> \
  --query "properties.configuration.ingress" -o json
```

Jesli:
- frontend jest publiczny
- `InventoryApi` ma `external: false`

to obecny model "SPA w browserze -> bezposrednio InventoryApi" nie ma prawa dzialac jako publiczny flow.

### Jak naprawic

Mam kilka opcji, zaleznie od celu:

#### Opcja A - cel labowy / eksperyment z ingress

Zostawic `InventoryApi` jako internal-only i zaakceptowac, ze obecny frontend nie bedzie dzialal end-to-end.

To jest poprawny wniosek architektoniczny z labu o ingress.

#### Opcja B - przywrocic dzialajacy frontend

Przywrocic publiczny ingress dla `InventoryApi`, a potem zabezpieczyc go:

- CORS
- IP restrictions
- session affinity

To jest naturalne przejscie do kolejnego labu.

#### Opcja C - zmienic architekture komunikacji

Zamiast browser -> API bezposrednio:

- reverse proxy w frontendzie
- path-based routing
- wspolny gateway
- App Gateway / Front Door

### Co zapamietac

- SPA nie wykonuje sie "w ACA", tylko w browserze uzytkownika
- internal ingress blokuje browserowi bezposredni dostep do backendu
- po zmianie `external: false` dla API obecny frontend moze zaczac rzucac bledami CORS, mimo ze backendowy `AddCors()` jest poprawny

### Krotki troubleshooting

1. Czy frontend to publiczne SPA?
2. Czy API zostalo przestawione na `external: false`?
3. Czy frontend nadal ma zaszyty publiczny `VITE_API_URL`?
4. Czy browser probuje wywolywac API bezposrednio?
5. Czy problem jest naprawde w CORS, czy w tym, ze endpoint nie powinien byc publiczny?

---

## Szybka checklista po zmianach w ingress

Po kazdej zmianie ingress warto sprawdzic:

```bash
RESOURCE_GROUP="rg-samplestore"
APP_NAME="<nazwa-appki>"
```

### 1. Aktualna konfiguracja ingress

```bash
az containerapp show -g $RESOURCE_GROUP -n $APP_NAME \
  --query "properties.configuration.ingress" -o json
```

### 2. Rewizje i ich stan

```bash
az containerapp revision list -g $RESOURCE_GROUP -n $APP_NAME -o table
```

### 3. Logi systemowe

```bash
az containerapp logs show -g $RESOURCE_GROUP -n $APP_NAME --type system --tail 50
```

### 4. Logi aplikacji

```bash
az containerapp logs show -g $RESOURCE_GROUP -n $APP_NAME --type console --tail 100
```

### 5. Jaki obraz naprawde jest wdrozony

```bash
az containerapp show -g $RESOURCE_GROUP -n $APP_NAME \
  --query "properties.template.containers[0].image" -o tsv
```

### 6. Jakie probe'y naprawde trafily do rewizji

```bash
az containerapp show -g $RESOURCE_GROUP -n $APP_NAME \
  --query "properties.template.containers[0].probes" -o json
```

---

## Reguly, ktore warto pamietac

1. Najpierw sprawdz, jaki obraz rzeczywiscie stoi na rewizji, zanim zaczniesz debugowac kod.
2. Nie kazdy blad CORS oznacza blad konfiguracji CORS w aplikacji.
3. `external: false` dla API i publiczne SPA to konflikt, jesli SPA robi fetch bezposrednio z browsera.
4. Przy ACA bardzo duzo problemow da sie szybko wyjasnic przez:
   - `revision list`
   - `logs show --type system`
   - `logs show --type console`
   - `show --query ingress`
   - `show --query image`

---

Ten plik warto uzupelniac po kazdym labie o rzeczy typu:
- symptom
- prawdziwa przyczyna
- jak to rozpoznac
- jak to naprawic
- co zapamietac na przyszlosc
