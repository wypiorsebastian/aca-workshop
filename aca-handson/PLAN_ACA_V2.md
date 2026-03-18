# Azure Container Apps — plan nauki v2 dla senior .NET developera

> Wersja przerobiona na podstawie Twojego pierwotnego planu `PLAN.md`.
> Cel tej wersji: zamienić szeroką roadmapę tematyczną na plan wykonawczy, który najpierw buduje poprawny model platformy ACA, a dopiero potem rozszerza go o wzorce enterprise i ścieżki opcjonalne.

---

## Założenia

- Uczysz się jako **senior .NET developer**, więc plan nie skupia się na podstawach Dockera ani podstawach HTTP.
- Bazowa aplikacja pozostaje ta sama: **SampleStore** (ProductsApi, InventoryApi, StoreFrontend).
- Priorytetem jest:
  1. poprawny model mentalny ACA,
  2. umiejętność samodzielnego deployu, debugowania i diagnozy,
  3. zrozumienie kiedy ACA jest dobrym wyborem architektonicznym,
  4. dopiero potem wzorce rozszerzone: Dapr, Functions on ACA, global edge, governance.
- IaC pozostaje w **Bicep**, CLI w **Azure CLI**, aplikacje w **.NET**.

---

## Dlaczego plan został przebudowany

W oryginalnym planie zakres był bardzo dobry, ale kolejność nie była optymalna.

Najważniejsze zmiany:

1. **Observability wchodzi dużo wcześniej**
   - bez logów, metryk i podstawowego KQL uczysz się platformy „na ślepo”,
   - scaling, revisions, jobs i networking trudniej wtedy zrozumieć.

2. **Jobs wchodzą wcześniej**
   - ACA to nie tylko hosting API, ale też platforma dla skończonych zadań i event-driven processing.

3. **CI/CD wchodzi wcześniej**
   - po pierwszym sensownym deploymencie powinieneś przejść do powtarzalnego pipeline’u build → push → deploy.

4. **Dapr i Functions on ACA stają się ścieżkami opcjonalnymi / specjalizacyjnymi**
   - są ważne, ale nie są wymagane do zrozumienia samego rdzenia ACA.

5. **Zaawansowany networking i global edge przesuwają się później**
   - App Gateway, Front Door, Private Link, multi-region i governance są ważne, ale to już warstwa platform engineering wokół ACA, a nie fundament samej usługi.

---

## Jak pracować z tym planem

Każdy moduł ma:

- **cel poznawczy**,
- **efekt praktyczny**,
- **listę labów**,
- **Definition of Done**,
- **priorytet**:
  - **Core** — obowiązkowe,
  - **Recommended** — bardzo wskazane,
  - **Optional** — specjalizacja / rozszerzenie.

Zasada realizacji:

- najpierw opanuj cały blok **Core**,
- dopiero potem wybierz ścieżki rozszerzone,
- nie przechodź dalej, jeśli po danym module nie umiesz samodzielnie wyjaśnić „co platforma robi pod spodem” i „jak poznać, że działa poprawnie”.

---

# Faza 1 — Core platform mastery

To jest właściwe „uczę się Azure Container Apps”.
Jeżeli przerobisz rzetelnie tylko tę fazę, będziesz już miał praktyczny, seniorski poziom pracy z ACA dla typowych API, workerów i prostych mikroserwisów.

---

## Moduł 0 — Setup i decyzja architektoniczna
**Priorytet:** Core

### Cel
Przygotować środowisko i zbudować właściwy model: **kiedy wybieram ACA, a kiedy nie**.

### Laby

#### Lab 00.1 — Tooling i baseline środowiska
- Azure CLI i extension `containerapp`
- Bicep CLI
- Docker
- logowanie do subskrypcji
- rejestracja providerów
- wybór regionu testowego

#### Lab 00.2 — ACA vs App Service vs Functions vs AKS vs ACI
- porównanie usług pod kątem:
  - HTTP API,
  - background worker,
  - queue consumer,
  - batch/task,
  - full Kubernetes control,
  - scale-to-zero,
  - revisions,
  - custom networking,
  - cost model
- zapisanie własnych heurystyk wyboru do notatek / ADR

#### Lab 00.3 — Struktura repo i kontrakt pracy
- porządek katalogów `infra/`, `apps/`, `docs/`, `scripts/`
- standard nazw zasobów
- parametry środowisk `dev/staging/prod`
- konwencje tagów

### Definition of Done
- Umiesz uzasadnić, kiedy **nie** wybrałbyś ACA.
- Masz działające local/dev prerequisites.
- Masz gotową strukturę repo pod dalsze laby.

---

## Moduł 1 — Pierwsze wdrożenie i model platformy
**Priorytet:** Core

### Cel
Wdrożyć bazowy system i zrozumieć trzy podstawowe pojęcia:

1. **managed environment**,
2. **container app**,
3. **revision**.

### Laby

#### Lab 01.1 — Initial deployment SampleStore
- pierwsze wdrożenie placeholder images
- build i push obrazów do ACR
- redeploy z właściwymi obrazami
- walidacja endpointów
- przegląd zasobów w Azure

#### Lab 01.2 — Model zasobów ACA
- `managedEnvironments`
- `containerApps`
- relacja environment ↔ apps ↔ jobs
- co jest environment-scope, co app-scope

#### Lab 01.3 — Revisions: podstawy bez canary
- co tworzy nową rewizję
- jak odczytywać revision history
- jak szybko wrócić do poprzedniej rewizji

### Definition of Done
- Umiesz wdrożyć trzy serwisy end-to-end.
- Rozumiesz, że environment to granica bezpieczeństwa i współdzielonych capabilities.
- Potrafisz wskazać, które zmiany tworzą rewizję, a które nie.

---

## Moduł 2 — Environment fundamentals
**Priorytet:** Core

### Cel
Zrozumieć środowisko ACA jako obiekt platformowy, nie tylko „coś, co trzeba mieć”.

### Laby

#### Lab 02.1 — Workload profiles: model i wybór
- workload profiles environment jako domyślna ścieżka
- consumption profile vs dedicated profile vs flex profile
- kiedy API ma sens na dedicated, a kiedy consumption wystarczy
- wpływ na koszt, cold start i dostępne scenariusze sieciowe

#### Lab 02.2 — Właściwości managed environment
- `az containerapp env show`
- identyfikacja kluczowych sekcji właściwości
- `defaultDomain`, `staticIp`, `workloadProfiles`, logging, networking
- co zmieniasz w Bicepie na poziomie environment, a czego nie

#### Lab 02.3 — Environment networking basics
- external vs internal environment
- podstawowy model inbound/outbound
- subnet sizing i konsekwencje wyboru subnetu
- co oznacza „environment jako granica sieciowa”

#### Lab 02.4 — Quotas i limity
- odczyt aktualnych quotas
- odróżnienie limitów środowiska od limitów appki
- planowanie skali na podstawie realnych wartości z subskrypcji

### Definition of Done
- Umiesz wyjaśnić różnicę między workload profiles environment a consumption-only environment.
- Potrafisz odczytać i zinterpretować właściwości environment.
- Nie traktujesz quota table jako „stałej prawdy”, tylko jako coś, co trzeba sprawdzić w danej subskrypcji.

---

## Moduł 3 — App model: ingress, probes, config, secrets
**Priorytet:** Core

### Cel
Opanować konfigurację pojedynczej Container App od strony praktycznej operatorskiej.

### Laby

#### Lab 03.1 — Ingress fundamentals
- external vs internal ingress
- HTTP / HTTP2 / TCP
- `allowInsecure`
- kiedy appka nie powinna mieć ingress wcale

#### Lab 03.2 — Health probes
- liveness
- readiness
- startup
- mapowanie na endpointy .NET
- typowe błędy: restart loop, zbyt agresywne proby, false-positive ready

#### Lab 03.3 — Resources, env vars, volumes
- CPU / memory per container
- env vars vs `secretRef`
- volume mount
- konfiguracja plikowa vs konfiguracja przez env

#### Lab 03.4 — Secrets i Key Vault references
- sekrety wbudowane ACA
- Key Vault references
- Managed Identity + RBAC do Key Vault
- rotacja i wpływ na rewizje

#### Lab 03.5 — Multi-container app i init containers
- sidecar
- init container
- współdzielony wolumin
- kiedy multi-container ma sens, a kiedy to już zapach złej separacji odpowiedzialności

### Definition of Done
- Umiesz samodzielnie skonfigurować appkę produkcyjną z probes, sekretami i sensownym ingress.
- Potrafisz rozróżnić config aplikacyjny od sekretów i od ustawień platformy.

---

## Moduł 4 — Observability od początku
**Priorytet:** Core

### Cel
Zobaczyć platformę, zanim zaczniesz ją skalować i komplikować.

### Laby

#### Lab 04.1 — Log Analytics baseline
- podłączenie workspace
- logi systemowe vs aplikacyjne
- pierwsze zapytania KQL
- filtrowanie po app, revision, czasie i kategorii

#### Lab 04.2 — Metrics i alerty
- podstawowe metryki platformowe
- alert na błędy i alert na brak oczekiwanego zachowania
- analiza cold start, restartów i błędów ingress

#### Lab 04.3 — Application Insights w .NET
- traces, dependencies, exceptions
- correlation między frontendem a API
- co robi SDK aplikacyjne, a co daje sama platforma

#### Lab 04.4 — Log streaming i szybki troubleshooting
- `az containerapp logs show`
- `az containerapp exec`
- różnica między diagnozą runtime a diagnozą deploymentu

### Definition of Done
- Potrafisz znaleźć odpowiedź na pytanie: „czy to problem aplikacji, rewizji, skali, ingressu czy środowiska?”.
- Masz gotowe bazowe dashboardy i zapytania KQL do codziennej pracy.

---

## Moduł 5 — Scaling fundamentals
**Priorytet:** Core

### Cel
Zrozumieć, jak ACA naprawdę skaluje workloady HTTP i event-driven.

### Laby

#### Lab 05.1 — HTTP scaling
- `concurrentRequests`
- `minReplicas`, `maxReplicas`
- cold start
- scale-to-zero
- wpływ `minReplicas=1` na zależne API

#### Lab 05.2 — KEDA z Service Bus
- queue-driven worker w .NET
- scaler `azure-servicebus`
- auth przez Managed Identity lub sekret, zależnie od scenariusza
- analiza czasu skali w górę i w dół

#### Lab 05.3 — CPU i memory scaling
- kiedy ma sens
- kiedy nie zastępuje HTTP scalerów
- mieszanie reguł i logika OR

#### Lab 05.4 — Storage Queue scaler
- porównanie z Service Bus
- kiedy Storage Queue jest wystarczające
- różnice semantyczne i wpływ na projekt workera

### Definition of Done
- Umiesz dobrać scaler do typu workloadu.
- Rozumiesz różnicę między skalowaniem HTTP, event-driven i resource-based.
- Umiesz przewidzieć konsekwencje `minReplicas=0` dla UX i dla integracji między serwisami.

---

## Moduł 6 — Jobs wcześniej, nie później
**Priorytet:** Core

### Cel
Włączyć do modelu ACA drugi filar platformy: **Jobs**.

### Laby

#### Lab 06.1 — Manual Job
- jednorazowa migracja danych
- execution history
- timeout, retry, completion count

#### Lab 06.2 — Scheduled Job
- cron
- izolowany worker uruchamiany nocą
- monitoring wykonań i alert przy niepowodzeniu

#### Lab 06.3 — Event-driven Job
- jeden event = jedno execution
- kiedy Job jest lepszy niż stale uruchomiony worker
- koszty i izolacja błędów

#### Lab 06.4 — App vs Job: decyzje architektoniczne
- queue consumer jako stale działająca appka
- queue consumer jako event-driven job
- batch migration jako job
- cleanup task jako job

### Definition of Done
- Umiesz odpowiedzieć: „czy to powinno być Container App, czy Job?”.
- Potrafisz zbudować zarówno workload stale działający, jak i skończony.

---

## Moduł 7 — Delivery baseline: CI/CD wcześnie
**Priorytet:** Core

### Cel
Przestać deployować ręcznie jako główną metodą pracy.

### Laby

#### Lab 07.1 — Pipeline podstawowy
- build obrazu
- push do ACR
- deploy do ACA
- wersjonowanie obrazów i powiązanie z rewizją

#### Lab 07.2 — Multi-environment pipeline
- dev / staging / prod
- parametry i sekrety pipeline
- separacja konfiguracji środowiskowej

#### Lab 07.3 — Revisions w delivery
- nowa rewizja po zmianie obrazu
- rollback pipeline
- podstawy progressive delivery

### Definition of Done
- Masz pipeline build → push → deploy.
- Umiesz powiązać rewizję ACA z konkretną zmianą w repo.

---

# Faza 2 — Production foundations

To jest warstwa, która robi z Ciebie człowieka zdolnego wdrażać ACA sensownie w środowisku firmowym, a nie tylko uruchamiać demo.

---

## Moduł 8 — Security i tożsamość
**Priorytet:** Recommended

### Cel
Zbudować poprawny model bezpieczeństwa dla ACA i zależności Azure.

### Laby

#### Lab 08.1 — Managed Identity
- system-assigned vs user-assigned
- `DefaultAzureCredential` w .NET
- dostęp do Storage, Key Vault, Service Bus bez connection stringów

#### Lab 08.2 — EasyAuth / built-in auth
- Microsoft Entra ID
- panel administracyjny lub endpointy wewnętrzne
- co daje platforma, a czego dalej musi pilnować kod aplikacji

#### Lab 08.3 — RBAC operacyjne
- Reader / Contributor / Operator
- scope: subskrypcja / RG / pojedyncza appka
- minimalne uprawnienia dla zespołu i pipeline’ów

#### Lab 08.4 — mTLS i client certificate auth
- peer authentication w environment
- client certificate mode na ingress
- kiedy potrzeba platformowego mTLS, a kiedy aplikacyjnego

### Definition of Done
- Umiesz odciąć system od connection stringów tam, gdzie to ma sens.
- Rozumiesz różnicę między auth na poziomie ingressu, auth aplikacyjnym i autoryzacją do usług Azure.

---

## Moduł 9 — Networking enterprise
**Priorytet:** Recommended

### Cel
Zrozumieć, jak ACA osadza się w prywatnej sieci i jak wygląda ruch do i z platformy.

### Laby

#### Lab 09.1 — Custom VNet i internal environment
- dedykowany subnet
- internal vs external environment
- publicNetworkAccess
- podstawowy model DNS

#### Lab 09.2 — Private Endpoints dla zależności
- ACR
- Key Vault
- private DNS zones
- troubleshooting name resolution

#### Lab 09.3 — Egress control
- NAT Gateway vs Azure Firewall
- kiedy potrzebujesz kontroli stałego adresu outbound
- kiedy potrzebujesz centralnej inspekcji ruchu

#### Lab 09.4 — App Gateway / Front Door jako edge
- kiedy wystarczy ingress ACA
- kiedy potrzebujesz WAF, global edge, custom domain strategy
- rozróżnienie odpowiedzialności ACA vs edge service

### Definition of Done
- Potrafisz zaprojektować prywatne środowisko ACA z prywatnym dostępem do zależności.
- Wiesz, kiedy dołożyć App Gateway albo Front Door, a kiedy to overengineering.

---

## Moduł 10 — Delivery advanced: progressive delivery
**Priorytet:** Recommended

### Cel
Nauczyć się wykorzystywać to, co ACA ma bardzo mocne: **revisions**.

### Laby

#### Lab 10.1 — Multiple revisions i traffic split
- canary
- labels
- rollout 90/10 → 100/0

#### Lab 10.2 — Blue/green
- testy na label URL
- pełny rollback
- warunki przełączenia ruchu

#### Lab 10.3 — Release verification
- smoke tests po deploymencie
- automatyczny rollback przy niespełnieniu warunku

### Definition of Done
- Umiesz zrobić wdrożenie bez downtime z szybkim powrotem.
- Potrafisz zdecydować: single revision mode czy multiple revisions mode.

---

# Faza 3 — Ścieżki specjalizacyjne

Te moduły nie są obowiązkowe do zrozumienia rdzenia ACA. Wchodź w nie wtedy, gdy naprawdę potrzebujesz danego wzorca.

---

## Moduł 11 — Dapr na ACA
**Priorytet:** Optional

### Kiedy robić
Tylko jeśli budujesz mikroserwisy, które realnie skorzystają z:
- service invocation,
- pub/sub,
- state store,
- component model.

### Laby
- service invocation
- state management
- pub/sub z Service Bus
- bindings i secret store

### Uwaga
Dapr nie jest „obowiązkowym sposobem używania ACA”. To osobna warstwa abstrakcji, która upraszcza część wzorców distributed systems, ale zwiększa też powierzchnię poznawczą i operacyjną.

---

## Moduł 12 — Azure Functions on ACA
**Priorytet:** Optional

### Kiedy robić
Jeżeli chcesz połączyć model Functions z capabilities ACA:
- wspólne environment,
- ten sam networking,
- wspólna obserwowalność,
- KEDA i workload profiles.

### Laby
- deploy Functions do ACA
- mapping triggerów do skalowania
- porównanie Functions on ACA vs natywna Container App vs Job

### Uwaga
To nie jest fundament ACA. To osobny model programowania hostowany na tej samej platformie.

---

## Moduł 13 — Self-hosted runners i workloady pomocnicze
**Priorytet:** Optional

### Kiedy robić
Jeżeli chcesz wykorzystać ACA Jobs do:
- self-hosted GitHub Actions runners,
- epizodycznych zadań build/test,
- izolowanych tasków administracyjnych.

### Laby
- dynamiczny runner jako ACA Job
- bezpieczeństwo tokenów runnera
- izolacja środowiska buildowego

---

# Faza 4 — Platform engineering i enterprise edge

To już nie jest „nauka ACA od zera”. To jest warstwa dla człowieka, który chce projektować platformę wokół ACA.

---

## Moduł 14 — Governance, koszt i operacyjność
**Priorytet:** Recommended

### Laby
- quotas i governance
- tagging strategy
- Azure Policy
- cost analysis
- budżety i alerty
- redukcja kosztu przez `minReplicas`, retencję logów, cleanup obrazów

### Definition of Done
- Umiesz uzasadnić koszt architektury ACA.
- Potrafisz nałożyć policy i ograniczyć chaos w subskrypcji.

---

## Moduł 15 — Multi-region i global edge
**Priorytet:** Optional / Advanced

### Laby
- multi-region deployment
- Front Door / Traffic Manager
- failover
- strategia DNS i certyfikatów
- regionalna obserwowalność i rollback

### Definition of Done
- Umiesz zaprojektować wariant active-passive lub active-active.
- Rozumiesz, że problem nie dotyczy już tylko ACA, ale całej warstwy edge + danych + operacji.

---

# Zalecana kolejność realizacji

## Ścieżka minimalna (najbardziej efektywna)
1. Moduł 0
2. Moduł 1
3. Moduł 2
4. Moduł 3
5. Moduł 4
6. Moduł 5
7. Moduł 6
8. Moduł 7
9. Moduł 8
10. Moduł 9
11. Moduł 10

To daje bardzo mocny praktyczny poziom pracy z ACA.

## Ścieżka rozszerzona
Po ścieżce minimalnej wybierz:
- **Dapr**, jeśli budujesz mikroserwisy z component model,
- **Functions on ACA**, jeśli chcesz model event-driven oparty o Functions,
- **global edge / multi-region**, jeśli interesuje Cię architektura platformowa,
- **governance/cost**, jeśli idziesz mocniej w platform engineering / DevOps.

---

# Mapa: jak przenieść Twój stary plan do nowego

## Zachować prawie bez zmian
- Moduł 0
- Moduł 1
- większość Modułu 3
- większość Modułu 4
- większość Modułu 5
- większość Modułu 7
- większość Modułu 9
- większość Modułu 12

## Przesunąć wcześniej
- Observability (stary Moduł 11) → do Fazy 1
- Jobs (stary Moduł 9) → do Fazy 1
- CI/CD basics (stary Moduł 12.1) → do Fazy 1

## Przesunąć później
- Dapr (stary Moduł 8)
- Functions on ACA (stary Moduł 10)
- Front Door / App Gateway / multi-region (stare 06.5, 06.6, 13.1)
- governance i cost jako osobna warstwa

## Przeredagować ostrożniej
- laby o mTLS i environment policy
- custom DNS suffix
- OpenTelemetry na poziomie environment
- statyczne tabele quota

---

# Co powinieneś umieć po każdej fazie

## Po Fazie 1
- wdrożyć i diagnozować aplikacje w ACA,
- rozumieć revisions, ingress, scaling i jobs,
- zbudować pipeline,
- zebrać logi i metryki,
- sensownie dobrać workload profile.

## Po Fazie 2
- projektować bezpieczne wdrożenia z identity, networkingiem i progressive delivery,
- wyjaśnić trade-offy między ingress ACA a usługami edge,
- prowadzić wdrożenia bliższe realnemu środowisku firmowemu.

## Po Fazie 3 i 4
- dobierać wyspecjalizowane wzorce pod konkretny typ systemu,
- budować platformę wokół ACA, a nie tylko deployować pojedyncze kontenery.

---

# Werdykt dla planu v2

Ten plan ma prowadzić do następującego efektu:

- **najpierw** uczysz się, czym ACA naprawdę jest,
- **potem** uczysz się tym operować,
- **dopiero na końcu** dokładane są ścieżki specjalistyczne i enterprise edge.

To jest lepsze niż równorzędne traktowanie wszystkich tematów, bo ACA ma wyraźny rdzeń:
- environment,
- apps,
- jobs,
- revisions,
- scaling,
- ingress,
- observability,
- delivery.

Jeżeli ten rdzeń opanujesz dobrze, reszta przestaje być zbiorem osobnych ficzerów i zaczyna układać się w spójny model platformy.

---

# Referencje do dalszego uszczegółowienia

- [Azure Container Apps overview](https://learn.microsoft.com/en-us/azure/container-apps/overview)
- [Azure Container Apps environments](https://learn.microsoft.com/en-us/azure/container-apps/environment)
- [Compare container options in Azure](https://learn.microsoft.com/en-us/azure/container-apps/compare-options)
- [Jobs in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/jobs)
- [Set scaling rules in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/scale-app)
- [Workload profiles in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/workload-profiles-overview)
- [Networking in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/networking)
- [Virtual network configuration](https://learn.microsoft.com/en-us/azure/container-apps/custom-virtual-networks)
- [Deploy to Azure Container Apps with GitHub Actions](https://learn.microsoft.com/en-us/azure/container-apps/github-actions)
- [Dapr overview in Azure Container Apps](https://learn.microsoft.com/en-us/azure/container-apps/dapr-overview)
- [Azure Functions on Azure Container Apps overview](https://learn.microsoft.com/en-us/azure/container-apps/functions-overview)
- [Azure Functions hosting on Azure Container Apps](https://learn.microsoft.com/en-us/azure/azure-functions/functions-container-apps-hosting)

