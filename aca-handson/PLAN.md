# Plan nauki Azure Container Apps - Hands-on Labs

> **Aplikacja bazowa:** SampleStore - trzy mikroserwisy (ProductsApi, InventoryApi, StoreFrontend) wdrozonych w ACA przy uzyciu Bicep.
> **Poziom:** Senior .NET Engineer wchodzacy w swiat ACA.
> **Podejscie:** Kazdy lab to scenariusz enterprise. Uczysz sie przez rozwiazywanie realnych zadan, nie tutorialiki.
> **Konwencje:** IaC = Bicep, shell = bash, po kazdym labie cleanup zasobow (PAYG-friendly).

---

## Jak korzystac z tego planu

1. Kazdy modul zawiera liste labow z krotkim opisem.
2. Kliknij link do szczegolowego pliku labu, aby przejsc do pelnego walkthrough.
3. Laby w ramach modulu sa numerowane sekwencyjnie, ale wiekszosc mozna robic niezaleznie (po uruchomieniu bazowej infrastruktury z Modulu 1).
4. Pliki labow beda generowane stopniowo - ten dokument to mapa drogowa.

---

## Modul 0: Przygotowanie srodowiska

> **Cel:** Upewnic sie, ze masz wszystkie narzedzia i skonfigurowane srodowisko przed pierwszym labem.

### Lab 00.1 - Weryfikacja i konfiguracja toolingu

- [ ] Instalacja i weryfikacja Azure CLI (`az --version >= 2.60`)
- [ ] Instalacja rozszerzenia Container Apps (`az extension add --name containerapp`)
- [ ] Weryfikacja Bicep CLI (`az bicep version`)
- [ ] Docker Desktop / Docker Engine - weryfikacja
- [ ] Logowanie do Azure (`az login`, `az account set`)
- [ ] Weryfikacja uprawnien w subskrypcji (Contributor na poziomie subskrypcji dla tworzenia RG)
- [ ] Konfiguracja domyslnej subskrypcji i regionu
- [ ] Rejestracja providerow: `Microsoft.App`, `Microsoft.OperationalInsights`

---

## Modul 1: Pierwsze wdrozenie SampleStore w ACA

> **Cel:** Wdrozyc trzy aplikacje SampleStore do Azure Container Apps przy uzyciu istniejacych modulow Bicep i skryptow deploy. Zrozumiec kazdy element infrastruktury.

### [Lab 01.1 - Enterprise Initial Deployment](./lab01-initial-deployment.md)

**Scenariusz:** Jestes senior engineerem, ktoremu powierzono wdrozenie nowego mikroserwisowego systemu SampleStore na Azure Container Apps. Masz gotowy kod trzech serwisow, Dockerfile'y i infrastrukture Bicep. Twoim zadaniem jest przeprowadzenie pierwszego wdrozenia produkcyjnego, weryfikacja dzialania systemu end-to-end oraz zapoznanie sie ze wszystkimi elementami infrastruktury.

- [ ] Analiza architektury: trzy serwisy, ich role i typy ingress
- [ ] Przeglad modulow Bicep: main.bicep, core/*, app/*
- [ ] Wykonanie `deploy.sh` - pierwsze wdrozenie z placeholder images
- [ ] Build i push obrazow Docker do ACR
- [ ] Drugie wdrozenie z rzeczywistymi obrazami
- [ ] Weryfikacja endpointow: `/health`, `/products`, `/inventory`
- [ ] Przeglad zasobow w Azure Portal: RG, ACR, CAE, Container Apps
- [ ] Pierwsza analiza logow w Log Analytics (KQL)
- [ ] Troubleshooting: najczestsze bledy przy pierwszym wdrozeniu

---

## Modul 2: ACA Environment - Konfiguracja i typy

> **Cel:** Doglebnie poznac Container Apps Environment - wszystkie opcje konfiguracyjne, typy srodowisk, workload profiles, limity i polityki.

### Lab 02.1 - Workload Profiles: Consumption vs Dedicated

**Scenariusz:** Architekt rozwiazania prosi Cie o rekomendacje, czy dla ProductsApi (wysoki i staly ruch) nalezy uzyc Dedicated workload profile zamiast domyslnego Consumption. Twoje zadanie: wdrozyc srodowisko z profilem Dedicated D4, porownac zachowanie obu profilów i udokumentowac decyzje architektoniczna.

- [ ] Rozroznienie typow srodowisk: Workload Profiles (domyslny) vs Consumption Only (legacy)
- [ ] Bicep: rozszerzenie `container-apps-environment.bicep` o workload profiles
- [ ] Dodanie profilu `D4` (Dedicated) do srodowiska
- [ ] Przypisanie ProductsApi do profilu Dedicated
- [ ] Porownanie zachowania skalowania: Consumption (scale-to-zero) vs Dedicated (min 1)
- [ ] Koszty: analiza roznic w modelu platnosci
- [ ] Bicep: parametryzacja workload profile jako opcji konfiguracyjnej
- [ ] Cleanup: powrot do Consumption (koszt)

### Lab 02.2 - Log Analytics i konfiguracja logowania srodowiska

**Scenariusz:** Twoj team SRE wymaga centralnego miejsca do analizy logow wszystkich serwisow. Masz skonfigurowac Log Analytics Workspace z odpowiednia retencja i kategoriami logow, oraz zweryfikowac, ze logi systemowe i aplikacyjne sa poprawnie zbierane.

- [ ] Przeglad `log-analytics.bicep` - retencja, SKU, daily cap
- [ ] Bicep: zmiana retencji na 90 dni, dodanie daily cap (oszczednosc kosztow)
- [ ] Weryfikacja `appLogsConfiguration` w srodowisku ACA
- [ ] KQL: pierwsze zapytania do `ContainerAppConsoleLogs_CL` i `ContainerAppSystemLogs_CL`
- [ ] KQL: filtrowanie po nazwie aplikacji, poziomie log, czasie
- [ ] Opcja logowania do Azure Monitor (zamiast Log Analytics) - kiedy i dlaczego
- [ ] Alerty: podstawowy alert na bledy (5xx) w logach

### Lab 02.3 - Limity, kvoty i polityki srodowiska

**Scenariusz:** Dzial bezpieczenstwa wymaga, aby w srodowisku produkcyjnym nie mozna bylo przypadkowo uruchamiac containerow bez health checkow ani przekraczac limitow zasobow. Masz skonfigurowac polityki i quotas na poziomie srodowiska.

- [ ] Przeglad domyslnych limitow ACA (quotas per subscription/environment)
- [ ] `az containerapp env show` - wszystkie wlasciwosci srodowiska
- [ ] Polityka automatycznego usuwania idle srodowisk (90-dniowy limit)
- [ ] Bicep: konfiguracja `peerAuthentication` (mTLS) na poziomie srodowiska
- [ ] Bicep: `openTelemetryConfiguration` - podstawy OTel w srodowisku
- [ ] Bicep: custom DNS suffix dla srodowiska (`environmentDnsPrefix`)
- [ ] Rozroznienie: zmiany application-scope vs revision-scope

---

## Modul 3: Container Apps - Konfiguracja gleboka

> **Cel:** Poznac kazda opcje konfiguracyjna Container App - od ingress po health probes, sidecar containers, volumes i graceful shutdown.

### Lab 03.1 - Ingress: External, Internal, HTTP i TCP

**Scenariusz:** Twoj security review wykazal, ze ProductsApi nie powinien byc w ogole dostepny z sieci zewnetrznej (nawet wewnatrz firmy - tylko serwisy w tym samym srodowisku ACA). InventoryApi musi byc dostepny tylko dla wewnetrznej sieci firmowej (nie publiczny internet). Frontend musi byc dostepny publicznie. Zmien konfiguracje ingress wszystkich trzech serwisow.

- [ ] Rozroznienie: `external: true/false` vs `ingressMode` (Environment/External)
- [ ] Bicep: zmiana ProductsApi na `ingress: disabled` (brak ingress, pure internal via Dapr/direct DNS)
- [ ] Bicep: zmiana InventoryApi na `ingressMode: 'environment'` (tylko wewnatrz CAE)
- [ ] Weryfikacja DNS: `http://ca-products-xxx` wewnatrz srodowiska
- [ ] Konfiguracja transport: `http`, `http2`, `tcp`
- [ ] TCP ingress: kiedy i jak uzywac (np. gRPC, WebSocket)
- [ ] `allowInsecure`: wymuszanie HTTPS
- [ ] Porownanie URL: FQDN zewnetrzny vs wewnetrzny DNS (`.internal`)

### Lab 03.2 - CORS, IP Restrictions i Session Affinity

**Scenariusz:** Frontend SampleStore jest teraz serwowany z domeny `store.contoso.com`. Security team wymaga: (1) CORS tylko dla tej domeny, (2) dostep do InventoryApi tylko z IP sieci biurowej i CIDR Azure Front Door, (3) sesje uzytkownikow sklepowych muszą trafiać na te sama replike (sticky sessions dla koszyka).

- [ ] Bicep: konfiguracja `corsPolicy` w ingress InventoryApi (origin whitelist, metody, headers)
- [ ] Weryfikacja CORS: `curl -H "Origin: https://store.contoso.com"` vs niedozwolona domena
- [ ] Bicep: `ipSecurityRestrictions` - rules allow/deny, kolejnosc, CIDR
- [ ] Testowanie IP restrictions: `curl` z roznych adresow/przez VPN
- [ ] Bicep: `stickySession: affinity: 'sticky'` - session affinity
- [ ] Weryfikacja sticky sessions: wielokrotne requesty i analiza `x-envoy-upstream-service-time`
- [ ] Rozroznienie: sticky sessions vs load balancing w kontekscie skalowania

### Lab 03.3 - Path-Based Routing (Rule-Based Routing)

**Scenariusz:** Firma chce uproscic infrastrukture - zamiast trzech osobnych URL-i, caly ruch ma isc przez jeden zewnetrzny punkt wejscia. Requests do `/api/products/*` maja trafiac do ProductsApi, `/api/inventory/*` do InventoryApi, a pozostale do frontendu. Zaimplementuj path-based routing w ACA Environment.

- [ ] Koncepcja rule-based routing w ACA (HTTP Routes na poziomie srodowiska)
- [ ] Bicep: konfiguracja `httpRoutes` w srodowisku
- [ ] Regula: `path: '/api/products'` → ProductsApi
- [ ] Regula: `path: '/api/inventory'` → InventoryApi  
- [ ] Regula: `path: '/'` (catch-all) → StoreFrontend
- [ ] Header-based routing i rewriting
- [ ] Testowanie routingu: weryfikacja ze wszystkie sciezki dzialaja
- [ ] Rozroznienie: ACA HTTP Routes vs Application Gateway vs Azure Front Door

### Lab 03.4 - Rewizje: Single vs Multiple Mode, Labels i Traffic Splitting

**Scenariusz:** Chcesz wdrozyc nowa wersje InventoryApi (v2 z nowym endpointem `/inventory/search`) bez downtime. Musisz: (1) wdrozyc v2 obok v1, (2) skierowac 10% ruchu na v2 (canary release), (3) po walidacji przeniesc 100% ruchu na v2, (4) zachowac v1 dostepna przez dedykowany URL dla wewnetrznych testow.

- [ ] Rozroznienie: revision-scope changes vs application-scope changes
- [ ] Bicep: przelaczenie InventoryApi na `activeRevisionsMode: 'Multiple'`
- [ ] Wdrozenie v2: nowy suffix rewizji, zmiana obrazu (nowy tag)
- [ ] Bicep: traffic splitting rules (90% v1 / 10% v2)
- [ ] Bicep: etykiety rewizji (`labels`) - `stable`, `canary`
- [ ] Weryfikacja: wiele requestow, statystyki trafien w obu rewizjach
- [ ] Pelne przelaczenie na v2: 100% ruchu
- [ ] Rollback: szybki powrot do v1 przez zmiane traffic split
- [ ] `az containerapp revision list` - historia rewizji, stany

### Lab 03.5 - Blue/Green Deployment

**Scenariusz:** Twoj CTO wymaga strategii deploymentu bez zadnego downtime dla StoreFrontend. Masz zaimplementowac pelny blue/green pipeline: srodowisko "green" otrzymuje nowa wersje, po smoke testach ruch przelaczany jest w 100%, "blue" pozostaje jako failback przez 24h.

- [ ] Bicep: konfiguracja srodowiska pod blue/green (deployment labels)
- [ ] Etykiety: `blue` (produkcja), `green` (staging)
- [ ] Wdrozenie nowej wersji do etykiety `green`
- [ ] Smoke testy na URL etykiety (nie-produkcyjny ruch)
- [ ] Jednoczesne przelaczenie: `green` → produkcja, `blue` → standby
- [ ] Weryfikacja zero-downtime z ciagłymi requestami
- [ ] Rollback: `blue` → produkcja w < 30 sekund
- [ ] Automatyzacja w skrypcie bash z parametrami

### Lab 03.6 - Health Probes: Liveness, Readiness i Startup

**Scenariusz:** SRE team raportuje, ze po wdrozeniu nowej wersji ProductsApi (z dlugim startem - ladowanie danych z zewnetrznego API) serwis przez 2 minuty zwraca 503. Problem: brak startup probe powoduje, ze readiness probe restartuje kontener zanim zdazy sie uruchomic. Skonfiguruj wszystkie trzy typy prob.

- [ ] Rozroznienie: Liveness (czy zyje?) / Readiness (czy gotowy?) / Startup (czy sie uruchomil?)
- [ ] Efekty niepowodzen: restart vs usuwanie z LB vs blokowanie startu
- [ ] Bicep: rozbudowa health probes w `container-app.bicep` - dodanie startup probe
- [ ] Konfiguracja: `initialDelaySeconds`, `periodSeconds`, `failureThreshold`, `successThreshold`, `timeoutSeconds`
- [ ] HTTP probe: `/health/ready` vs `/health/live` - rozroznienie w kodzie .NET
- [ ] Symulacja powolnego startu: `Thread.Sleep` w Program.cs i obserwacja zachowania
- [ ] `az containerapp logs` - obserwacja blokowania przez startup probe
- [ ] Exec probe: kiedy i jak uzywac (CLI `exec` zamiast httpGet)
- [ ] TCP probe: dla serwisow nie-HTTP

### Lab 03.7 - Zasoby, zmienne srodowiskowe, init containers i sidecar

**Scenariusz:** Twoj team dodaje sidecar do InventoryApi - agent zbierania metryk (OpenTelemetry Collector) jako dodatkowy kontener w tej samej replice. Ponadto: init container weryfikuje polaczenie z ProductsApi przed startem glownej aplikacji. Skonfiguruj multi-container pod w ACA.

- [ ] Bicep: wiele kontenerow w jednej Container App (`containers: [...]`)
- [ ] Alokacja zasobow: CPU i memory per kontener, relacja do profilu workload
- [ ] Init containers: `initContainers` - kontener sprawdzajacy dostepnosc ProductsApi
- [ ] Sidecar: dodanie OpenTelemetry Collector jako drugiego kontenera
- [ ] Zmienne srodowiskowe: value vs secretRef (referencja do sekretow ACA)
- [ ] Volume mount: wspolny wolumin `/tmp/otel-data` miedzy glownym kontenera a sidecar
- [ ] Secret volumes: montowanie sekretow jako plikow zamiast env vars
- [ ] Graceful shutdown: `terminationGracePeriodSeconds` w konfiguracji ACA

---

## Modul 4: Secrets Management

> **Cel:** Opanowac wszystkie sposoby zarzadzania sekretami w ACA - od prostych wartosci po integracje z Key Vault i rotacje.

### Lab 04.1 - Sekrety wbudowane ACA i referencje do Key Vault

**Scenariusz:** Twoja aplikacja musi przechowywac connection string do zewnetrznej bazy danych i API key do serwisu platnosci. Security policy zabrania hardkodowania sekretow w obrazach lub parametrach Bicep. Zaimplementuj sekrety z Key Vault reference z automatyczna rotacja.

- [ ] Rozroznienie: sekrety "inline" (value) vs Key Vault reference
- [ ] Bicep: tworzenie Azure Key Vault w nowym module `infra/core/security/key-vault.bicep`
- [ ] Bicep: przypisanie roli `Key Vault Secrets User` dla Managed Identity aplikacji
- [ ] Bicep: sekret w Key Vault - connection string (symulowany)
- [ ] Bicep: referencja do KV secret w Container App (`keyVaultUrl: ...`)
- [ ] Weryfikacja: `az containerapp secret list` - weryfikacja, ze wartosc jest ukryta
- [ ] Bicep: environment variable z `secretRef` zamiast wartosci
- [ ] Testowanie rotacji: zmiana wartosci w KV, obserwacja automatycznej aktualizacji (30 min window)
- [ ] `az containerapp secret set/remove` - zarzadzanie przez CLI

### Lab 04.2 - Montowanie sekretow jako woluminow

**Scenariusz:** Twoja aplikacja .NET wymaga pliku `appsettings.Production.json` z sekretami (connection strings, certyfikaty TLS) zamiast zmiennych srodowiskowych - wymaganie legacy systemu. Zaimplementuj montowanie sekretow ACA jako plikow.

- [ ] Bicep: volume type `Secret` w konfiguracji Container App
- [ ] Montowanie wszystkich sekretow do `/mnt/secrets/`
- [ ] Montowanie wybranych sekretow z niestandardowymi nazwami plikow
- [ ] Weryfikacja: `az containerapp exec` → `ls /mnt/secrets/` i odczyt zawartosci
- [ ] .NET: `WebApplication.CreateBuilder().Configuration.AddKeyPerFile("/mnt/secrets")`
- [ ] Bezpieczenstwo: permissions na pliki (read-only)
- [ ] Rozroznienie: env var ref vs volume mount - kiedy co stosowac

---

## Modul 5: Skalowanie

> **Cel:** Opanowac wszystkie mechanizmy skalowania ACA - HTTP, KEDA event-driven, CPU/memory i scale-to-zero.

### Lab 05.1 - HTTP Scaling i tuning concurrent requests

**Scenariusz:** Po uruchomieniu kampanii marketingowej ruch na StoreFrontend i InventoryApi wzrosl 20-krotnie. Twoje zadanie: sprawdzic jak ACA skaluje pod HTTP load, dostroic progi skalowania i zbadac zachowanie scale-to-zero dla serwisow low-traffic.

- [ ] Bicep: reguły skalowania HTTP z roznym `concurrentRequests` (10, 50, 100, 200)
- [ ] Narzedzie do testow obciazenia: `hey` lub `k6` - instalacja
- [ ] Test skalowania: 500 concurrent users na InventoryApi - obserwacja liczby replik
- [ ] `az containerapp revision replica list` - obserwacja replik w czasie rzeczywistym
- [ ] Log Analytics KQL: `ContainerAppSystemLogs_CL | where Type_s == "ScaleChanged"`
- [ ] Scale-to-zero: StoreFrontend z `minReplicas: 0` - obserwacja cold start (latencja)
- [ ] minReplicas: 1 dla ProductsApi - unikanie cold start w zaleznym serwisie
- [ ] `maxReplicas`: ograniczenie kosztow - konfiguracja i testowanie limitu
- [ ] Bicep: `cooldownPeriod` i `pollingInterval` w HTTP scaling rules

### Lab 05.2 - KEDA: Skalowanie na Azure Service Bus Queue

**Scenariusz:** Dodajesz do systemu SampleStore nowy serwis przetwarzania zamowien (`OrderProcessor`), ktory odbiera zamowienia z kolejki Service Bus. Musisz skonfigurowac event-driven scaling: 0 replik gdy kolejka pusta, 1 replika na 5 wiadomosci, max 10 replik.

- [ ] Bicep: nowy modul `infra/core/messaging/service-bus.bicep` - namespace i queue
- [ ] Bicep: rola `Azure Service Bus Data Receiver` dla Managed Identity
- [ ] Tworzenie prostego kontenera OrderProcessor (.NET Worker) - `IHostedService` z `ServiceBusClient`
- [ ] Bicep: Container App OrderProcessor z KEDA scale rule `azure-servicebus`
- [ ] Konfiguracja: `queueName`, `messageCount: 5`, `activationMessageCount: 1`
- [ ] KEDA auth: `TriggerAuthentication` z referencja do sekretu ACA
- [ ] Test: wysylanie 50 wiadomosci do kolejki, obserwacja skalowania
- [ ] Obserwacja czasu skalowania w gore i w dol
- [ ] Bicep: `pollingInterval` - optymalizacja dla reaktywnosci vs koszt API calls

### Lab 05.3 - KEDA: Skalowanie na Azure Storage Queue

**Scenariusz:** Istniejacy system legaccy wystawia zdarzenia przez Azure Storage Queue (nie Service Bus). Skonfiguruj drugi event-driven scaler dla innego serwisu pomocniczego.

- [ ] Bicep: Storage Account + Queue w nowym module
- [ ] Bicep: KEDA scaler `azure-queue` z `queueLength: 1`
- [ ] Porownanie: Service Bus scaler vs Storage Queue scaler - roznice w semantyce
- [ ] Test z wysylaniem wiadomosci i obserwacja skalowania
- [ ] KEDA scaler przez connection string vs Managed Identity (workload identity)
- [ ] Rozroznienie: Container App (ciagly procesor) vs Job (jeden event = jedno wykonanie)

### Lab 05.4 - CPU/Memory Scaling i skalowalnosc mieszana

**Scenariusz:** InventoryApi ma endpoint `/inventory/sync` wykonujacy computationally-intensive operacje (synchronizacja z ProductsApi dla 10000 produktow). Musisz skonfigurowac CPU-based scaling jako uzupelnienie HTTP scaling.

- [ ] Bicep: CPU scale rule - `cpuUtilizationPercentage: 70`
- [ ] Rozroznienie: CPU scaling nie pozwala na scale-to-zero (ograniczenie platformy)
- [ ] Test: endpoint `/inventory/sync` pod obciazeniem, obserwacja CPU i skalowania
- [ ] Kombinowanie wielu reguł skalowania (HTTP + CPU) - logika OR
- [ ] Memory scaling rule: `memoryUtilizationPercentage`
- [ ] Analiza: kiedy CPU/memory scaling vs HTTP scaling - roznice biznesowe i techniczne

---

## Modul 6: Networking Enterprise

> **Cel:** Opanowac enterprise-grade networking dla ACA - od custom VNet po Azure Front Door, WAF i Private Endpoints.

### Lab 06.1 - Custom VNet Integration

**Scenariusz:** Polityka bezpieczenstwa firmy wymaga, aby zadne zasoby produkcyjne nie byly dostepne bezposrednio przez publiczny internet bez przejscia przez zatwierdzony punkt wejscia. Wdrozenie musi byc w prywatnej sieci VNet z kontrola ruchu.

- [ ] Bicep: nowy modul `infra/core/network/vnet.bicep` - VNet (`/22`), subnet dla ACA (`/27` minimum dla Workload Profiles)
- [ ] Bicep: rozszerzenie `container-apps-environment.bicep` o `vnetConfiguration`
- [ ] Rozroznienie: `internal: true` (ILB) vs `internal: false` (zewnetrzny VIP w VNet)
- [ ] Wdrozenie srodowiska ACA w VNet
- [ ] Weryfikacja: aplikacje niedostepne z publicznego internetu
- [ ] DNS: automatyczna rejestracja DNS w prywatnej strefie Azure DNS
- [ ] Zmiana `publicNetworkAccess: Disabled` - wylaczenie publicznego dostepnu do srodowiska
- [ ] Testowanie dostepu: z VM w VNet vs z zewnatrz - potwierdzenie izolacji

### Lab 06.2 - NSG: Zabezpieczanie ruchu do srodowiska ACA

**Scenariusz:** Security team wymaga Network Security Group z regułami blokujacymi wszelki nieautoryzowany ruch do i z srodowiska ACA w VNet. Musisz skonfigurowac wymagane reguly zgodnie z dokumentacja Microsoft.

- [ ] Bicep: `infra/core/network/nsg.bicep` - NSG z wymaganymi regułami ACA
- [ ] Wymagane reguly inbound: 30000-32767 (ACA runtime), 443 (HTTPS)
- [ ] Wymagane reguly outbound: 443 (ACR, Key Vault, Azure Monitor), DNS (53)
- [ ] Asocjacja NSG z subnetem ACA
- [ ] Weryfikacja: flow logs NSG - czy ruch jest dozwolony/blokowany zgodnie z regułami
- [ ] `az network nsg rule list` - przeglad wszystkich reguł
- [ ] Troubleshooting: najczestsze bledy NSG blokujace ACA (KEDA, Log Analytics, ACR)

### Lab 06.3 - Azure Firewall + UDR: Kontrola ruchu wychodzacego

**Scenariusz:** Twoj CISO wymaga, aby caly ruch wychodzacy z ACA przechodzil przez centralny Azure Firewall w hub VNet (hub-and-spoke). Zaimplementuj UDR (User Defined Routes) kierujace ruch przez Firewall.

- [ ] Bicep: hub VNet z Azure Firewall (lub Firewall Policy)
- [ ] Bicep: `infra/core/network/firewall.bicep` - Firewall w hub VNet
- [ ] Bicep: `infra/core/network/route-table.bicep` - UDR z `0.0.0.0/0 → Firewall IP`
- [ ] Asocjacja route table z subnetem ACA
- [ ] Azure Firewall FQDN rules: whitelist wymaganych FQDN (*.azurecr.io, *.servicebus.windows.net, etc.)
- [ ] Weryfikacja: logi Firewalla - ruch ACA widoczny w logach
- [ ] Troubleshooting: bledy przy brakujacych regułach Firewalla
- [ ] NAT Gateway jako tansza alternatywa dla kontroli IP outbound

### Lab 06.4 - Private Endpoints dla zaleznosci

**Scenariusz:** ACR i Key Vault uzywane przez SampleStore musza byc dostepne tylko przez Private Endpoints (nie przez publiczny internet). Zaimplementuj private endpoints i odpowiednie DNS.

- [ ] Bicep: Private Endpoint dla ACR w VNet ACA
- [ ] Bicep: Private DNS Zone `privatelink.azurecr.io` - linkowanie do VNet
- [ ] Bicep: Private Endpoint dla Key Vault
- [ ] Bicep: Private DNS Zone `privatelink.vaultcore.azure.net`
- [ ] Wylaczenie publicznego dostepu do ACR i Key Vault (`publicNetworkAccess: 'Disabled'`)
- [ ] Weryfikacja: ACA moze pobrac obrazy z ACR i sekrety z KV przez Private Endpoint
- [ ] `az network private-endpoint dns-zone-group` - weryfikacja DNS resolution
- [ ] Troubleshooting: problemy z DNS resolution przez Private Endpoints

### Lab 06.5 - Application Gateway z WAF przed ACA

**Scenariusz:** Twoja architektura wymaga WAF (Web Application Firewall) przed StoreFrontend i InventoryApi. Zaimplementuj Application Gateway v2 z WAF Policy jako zewnetrzny punkt wejscia dla calego ruchu HTTP/HTTPS.

- [ ] Architektura: Internet → Application Gateway (WAF) → ACA (internal)
- [ ] Bicep: `infra/core/network/app-gateway.bicep` - AppGW v2 SKU WAF_v2
- [ ] Bicep: Backend Pool → FQDN wewnetrznych aplikacji ACA
- [ ] Bicep: HTTP Settings, Listener (HTTPS), routing rules
- [ ] Bicep: WAF Policy - OWASP 3.2, mode Detection → Prevention
- [ ] Certyfikat TLS: self-signed do testow
- [ ] Weryfikacja: ruch przez AppGW, blokowanie prosty SQL injection przez WAF
- [ ] Health probes AppGW → ACA health endpoints
- [ ] Bicep: zmiana ACA Environment na `internal: true` (tylko przez AppGW)

### Lab 06.6 - Azure Front Door + Private Link do ACA

**Scenariusz:** SampleStore ma byc dostepny globalnie z CDN, WAF i failover miedzy regionami. Zaimplementuj Azure Front Door Premium z polaczeniem przez Private Link do srodowiska ACA.

- [ ] Architektura: Globalni uzytkownicy → Azure Front Door (CDN + WAF) → Private Link → ACA
- [ ] Bicep: `infra/core/network/front-door.bicep` - AFD Premium profile
- [ ] Bicep: Origin Group z Private Link do ACA Environment
- [ ] Konfiguracja: zatwierdzanie Private Link connection po stronie ACA (`az containerapp env ...`)
- [ ] Bicep: WAF Policy dla AFD - DDoS, OWASP rules
- [ ] Bicep: Custom domain + managed TLS w AFD
- [ ] Weryfikacja: ruch przez AFD, sprawdzenie naglowkow `X-Azure-Ref`
- [ ] Analiza caching: Cache rules dla statycznych assetow frontendu
- [ ] Wylaczenie bezposredniego dostepu do ACA (tylko przez AFD)

### Lab 06.7 - mTLS: Mutual TLS miedzy serwisami

**Scenariusz:** Compliance wymaga wzajemnego uwierzytelnienia TLS (mTLS) miedzy InventoryApi a ProductsApi. Zadne polaczenie bez walidowanego certyfikatu klienta nie moze byc przyjete przez ProductsApi.

- [ ] Rozroznienie: mTLS na poziomie ACA Environment (peer authentication) vs custom mTLS w aplikacji
- [ ] Bicep: `peerAuthentication: mtls: enabled: true` w srodowisku
- [ ] Jak ACA implementuje mTLS: sidcar Envoy, automatyczne certyfikaty
- [ ] `az containerapp env show` - weryfikacja stanu mTLS
- [ ] Testowanie: czy serwisy komunikuja sie po wlaczeniu mTLS
- [ ] Client certificate auth (ingress): `clientCertificateMode` w ingress config
- [ ] Scenariusz: zewnetrzny klient z certyfikatem vs bez certyfikatu

### Lab 06.8 - Custom Domains i certyfikaty

**Scenariusz:** SampleStore przechodzi na domene produkcyjna `store.contoso.com`. Musisz skonfigurowac custom domain dla StoreFrontend z bezplatnym certyfikatem zarządzanym przez ACA (DigiCert) oraz dla InventoryApi z wlasnym certyfikatem (BYO).

- [ ] Wymagania: konto DNS (np. Azure DNS Zone)
- [ ] Bicep: `customDomains` w konfiguracji Container App
- [ ] Bicep: managed certificate (bezplatny, auto-odnawialny) dla frontendu
- [ ] Konfiguracja DNS: rekord A (apex) i CNAME (subdomain) + rekord TXT do weryfikacji
- [ ] `az containerapp hostname bind --validation-method CNAME`
- [ ] BYO Certificate: import wlasnego certyfikatu PFX
- [ ] Bicep: `infra/core/host/container-app-certificate.bicep`
- [ ] Weryfikacja: HTTPS na custom domain, certyfikat w przegladarce
- [ ] Auto-odnowienie: symulacja i weryfikacja mechanizmu

---

## Modul 7: Security

> **Cel:** Opanowac wszystkie aspekty bezpieczenstwa ACA - Managed Identity, RBAC, EasyAuth, mTLS i Confidential Computing.

### Lab 07.1 - Managed Identity: User-Assigned vs System-Assigned

**Scenariusz:** Podczas audytu bezpieczenstwa odkryto, ze InventoryApi uzywa klucza dostepu do Storage Account hardkodowanego w zmiennej srodowiskowej. Twoje zadanie: usunac klucze i zastapic je Managed Identity z dostepem RBAC do Storage.

- [ ] Rozroznienie: User-Assigned (wspoldzielona, persystentna) vs System-Assigned (1:1, z zasobem)
- [ ] Istniejaca infrastruktura: `user-assigned-identity.bicep` - analiza uzycia
- [ ] Bicep: dodanie System-Assigned Identity do InventoryApi
- [ ] Bicep: przypisanie roli `Storage Blob Data Contributor` dla identity
- [ ] .NET: `DefaultAzureCredential` zamiast connection string
- [ ] `az containerapp identity show` - weryfikacja przypisanych identity
- [ ] Federated credentials: kiedy uzywac (GitHub Actions workload identity)
- [ ] Czyszczenie: usuwanie nieuzywanych role assignments

### Lab 07.2 - Built-in Authentication (EasyAuth) z Microsoft Entra ID

**Scenariusz:** Wewnetrzny panel administracyjny SampleStore (`/admin`) musi byc dostepny tylko dla pracownikow z grupy `SampleStore-Admins` w Azure AD. Zaimplementuj EasyAuth bez pisania kodu uwierzytelniania.

- [ ] Architektura EasyAuth: sidecar middleware, `/.auth/` endpoints
- [ ] Rejestracja aplikacji w Microsoft Entra ID (`az ad app create`)
- [ ] Konfiguracja client secret dla EasyAuth
- [ ] `az containerapp auth microsoft update` - konfiguracja EasyAuth na Container App
- [ ] Tryby: `requireAuthentication: true` vs `allow unauthenticated` z redirect
- [ ] Testowanie: dostep bez logowania (401), logowanie przez Entra ID, dostep po zalogowaniu
- [ ] Naglowki: `X-MS-CLIENT-PRINCIPAL-ID`, `X-MS-CLIENT-PRINCIPAL-NAME` w aplikacji .NET
- [ ] Grupowa autoryzacja: weryfikacja czlonkostwa w grupie przez claims
- [ ] Bicep: `authConfig` w konfiguracji Container App (IaC dla EasyAuth)

### Lab 07.3 - RBAC dla ACA: Role i uprawnienia

**Scenariusz:** Twoj zespol ma rozne role: developers (read-only do prod, full do dev), DevOps (deploy do prod), SRE (restart, scale). Skonfiguruj RBAC na poziomie Resource Group i Container App.

- [ ] Wbudowane role ACA: `ContainerApp Reader`, `ContainerApp Contributor`, `ContainerApp Operator`
- [ ] Custom role: create z `microsoft.app/containerapps/*/action`
- [ ] Bicep: modul `infra/core/security/role-assignment.bicep` - parametryzowane przypisania ról
- [ ] Przypisanie ról dla service principal (symulacja team memberow)
- [ ] Weryfikacja: co moze `Operator` (restart) vs `Contributor` (deploy) vs `Reader`
- [ ] Audyt: `az role assignment list --resource-group rg-samplestore`

---

## Modul 8: Dapr - Distributed Application Runtime

> **Cel:** Opanowac integracje Dapr z ACA - service invocation, state management, pub/sub i bindings.

### Lab 08.1 - Wlaczenie Dapr i Service Invocation

**Scenariusz:** Chcesz zastapic bezposredni HTTP call z InventoryApi do ProductsApi komunikacja przez Dapr service invocation. Dapr zapewni automatyczne mTLS, retry i service discovery bez zmian w konfiguracji DNS.

- [ ] Koncepcja Dapr w ACA: sidecar na porcie 3500 (HTTP) i 50001 (gRPC)
- [ ] Bicep: rozszerzenie Container App o `dapr.enabled`, `dapr.appId`, `dapr.appPort`
- [ ] Wlaczenie Dapr dla ProductsApi (appId: `products-api`)
- [ ] Wlaczenie Dapr dla InventoryApi (appId: `inventory-api`)
- [ ] .NET: zmiana `ProductsApiClient` - HTTP call przez Dapr sidecar: `http://localhost:3500/v1.0/invoke/products-api/method/products`
- [ ] Weryfikacja: call przechodzi przez Dapr sidecar (logi Dapr)
- [ ] Automatyczne mTLS: Dapr szyftruje komunikacje miedzy serwisami
- [ ] `az containerapp show` - weryfikacja konfiguracji Dapr
- [ ] Dapr dashboard: `dapr dashboard` (optional, via port-forward)

### Lab 08.2 - Dapr State Management z Azure Cosmos DB

**Scenariusz:** InventoryApi musi przechowywac dane o stanie sesji uzytkownika (koszyk) poza pamiecią procesu (dla skalowania). Zaimplementuj Dapr State Store z Azure Cosmos DB.

- [ ] Bicep: `infra/core/data/cosmos.bicep` - Cosmos DB (serverless, min koszt)
- [ ] Bicep: `infra/core/dapr/statestore.bicep` - Dapr Component `state.azure.cosmosdb`
- [ ] Bicep: scoping komponentu Dapr do `inventory-api` (nie globalny)
- [ ] Managed Identity: `secretStoreComponent` zamiast connection stringa
- [ ] .NET: `DaprClient.SaveStateAsync()` i `GetStateAsync()` w InventoryApi
- [ ] Weryfikacja: dane zapisywane w Cosmos DB po zapytaniu do API
- [ ] Testowanie transakcji: `ExecuteStateTransactionAsync`
- [ ] Dapr state encryption at rest

### Lab 08.3 - Dapr Pub/Sub z Azure Service Bus

**Scenariusz:** Po zlozeniu zamowienia InventoryApi musi wyslac zdarzenie `order-placed` do Service Bus. OrderProcessor (z Lab 05.2) subskrybuje ten temat i przetwarza zamowienie. Zaimplementuj komunikacje async przez Dapr pub/sub.

- [ ] Bicep: `infra/core/dapr/pubsub.bicep` - Dapr Component `pubsub.azure.servicebus.topics`
- [ ] Bicep: Service Bus Topic `order-placed` + subscription
- [ ] .NET InventoryApi: `DaprClient.PublishEventAsync("order-events", "order-placed", orderData)`
- [ ] .NET OrderProcessor: kontroler z `[Topic("order-events", "order-placed")]`
- [ ] Weryfikacja: zdarzenie wyslane przez InventoryApi dociera do OrderProcessor
- [ ] Dead Letter Queue: obserwacja wiadomosci ktore nie moga byc przetworzone
- [ ] Retry policy: Dapr wbudowane retry dla pub/sub
- [ ] Declarative subscriptions: `subscription.yaml` jako Dapr component

### Lab 08.4 - Dapr Bindings i Secrets

**Scenariusz:** SampleStore musi wywolac zewnetrzny webhook (np. system logistyczny) gdy stan inwentarza spadnie ponizej progu. Zaimplementuj Dapr Output Binding do HTTP endpoint oraz Dapr Secrets do bezpiecznego przechowywania URL webhooka.

- [ ] Dapr Output Binding: `bindings.http` - wywolanie zewnetrznego HTTP
- [ ] Bicep: Dapr Component `bindings.http` z URL webhooka
- [ ] .NET: `DaprClient.InvokeBindingAsync("logistics-webhook", "create", payload)`
- [ ] Dapr Secrets Store: `secretstores.azure.keyvault` - Dapr czyta sekrety z Key Vault
- [ ] Bicep: Dapr Component dla secret store
- [ ] Uzycie Dapr secrets w innych komponentach: `secretKeyRef` w component YAML
- [ ] Input Binding: Dapr Cron binding jako prosty scheduler (alternatywa dla Jobs)

---

## Modul 9: ACA Jobs

> **Cel:** Opanowac wszystkie typy Jobs w ACA - manual, scheduled i event-driven.

### Lab 09.1 - Manual Job: Data Migration Task

**Scenariusz:** Musisz przeprowadzic jednorazowa migracje danych (uzupelnienie brakujacych pol w InMemory repository) przez uruchomienie skryptu .NET na zadanie. Zaimplementuj jako ACA Manual Job.

- [ ] Rozroznienie: Container App (dlugo zyjacy) vs Job (skonczony czas zycia)
- [ ] Bicep: nowy modul `infra/app/migration-job.bicep`
- [ ] Tworzenie prostego kontenera migracyjnego (.NET Console App)
- [ ] Bicep: Job z `triggerType: 'Manual'`, `replicaTimeout: 300`, `replicaRetryLimit: 1`
- [ ] `az containerapp job start` - uruchomienie manualnego joba
- [ ] `az containerapp job execution list` - historia wykonan
- [ ] Monitoring logow: `az containerapp job logs show`
- [ ] Override konfiguracji przy starcie: zmiana env var dla specyficznego uruchomienia
- [ ] Cleanup wykonan

### Lab 09.2 - Scheduled Job: Nocna synchronizacja inwentarza

**Scenariusz:** InventoryApi ma endpoint `/inventory/sync` ktory synchronizuje stan inwentarza z ProductsApi. Operacja ma byc wykonywana automatycznie co noc o 2:00 UTC. Zaimplementuj jako ACA Scheduled Job.

- [ ] Bicep: Job z `triggerType: 'Schedule'`, `cronExpression: '0 2 * * *'`
- [ ] Kontener: oddzielny obraz z `InventorySyncWorker` wywolujacy `/inventory/sync`
- [ ] Konfiguracja: `replicaCompletionCount: 1`, `parallelism: 1`
- [ ] Monitoring: logi wykonania, historia ostatnich 100 wykonan
- [ ] Testowanie: zmiana cron na `*/2 * * * *` (co 2 minuty) do weryfikacji
- [ ] Obsługa bledow: `replicaRetryLimit: 3` - retry przy niepowodzeniu
- [ ] Alerty: alert gdy job nie wykona sie pomyslnie w oczekiwanym oknie

### Lab 09.3 - Event-Driven Job: Przetwarzanie Zamowien z Service Bus

**Scenariusz:** Kazde zamowienie w kolejce Service Bus musi byc przetworzone przez oddzielna izolowana instancje (dla audytu i izolacji bledow). Jeden event = jeden Job execution. Zaimplementuj event-driven job skalujacy od 0 do 10 wykonan.

- [ ] Rozroznienie: event-driven Container App vs event-driven Job - kiedy co
- [ ] Bicep: Job z `triggerType: 'Event'`, KEDA scaler `azure-servicebus`
- [ ] Konfiguracja: `minExecutions: 0`, `maxExecutions: 10`, `pollingInterval: 30`
- [ ] KEDA auth: connection string przez sekret ACA
- [ ] Test: wyslanie 20 wiadomosci, obserwacja 20 niezaleznych wykonan
- [ ] Izolacja: kazde wykonanie ma oddzielne logi, niezaleznie od innych
- [ ] Job execution history: `az containerapp job execution list`

### Lab 09.4 - Self-Hosted GitHub Actions Runner jako ACA Job

**Scenariusz:** Twoj zespol chce uruchamiac pipeline CI/CD na self-hosted runnerach zamiast GitHub-hosted (powody: dostep do zasobow w prywatnym VNet, specyficzne narzedzia). Zaimplementuj dynamiczne runnery jako ACA Jobs - kazde uruchomienie pipeline startuje nowy runner.

- [ ] Koncepcja: ACA Job + GitHub Actions runner = ephemeral runner per workflow run
- [ ] Tworzenie GitHub PAT z uprawnieniami `repo` dla rejestracji runnera
- [ ] Bicep: Job z KEDA `github-runner` scaler
- [ ] Docker image: `myoung34/github-runner` lub wlasny z potrzebnymi narzediami
- [ ] Konfiguracja: `GITHUB_PAT`, `GITHUB_OWNER`, `GITHUB_REPO` jako sekrety ACA
- [ ] Weryfikacja: uruchomienie prostego GitHub Actions workflow na self-hosted runnerze
- [ ] Izolacja: kazdy run = nowy Job execution = czysty runner
- [ ] Cleanup: runner wyrejestrowuje sie po zakonczeniu joba

---

## Modul 10: Azure Functions on ACA

> **Cel:** Wdrozyc Azure Functions w srodowisku ACA - event-driven functions na tej samej platformie co pozostale serwisy.

### Lab 10.1 - Deploy Azure Functions do ACA Environment

**Scenariusz:** Twoj team Functions Developer chce uruchamiac Azure Functions w tym samym srodowisku ACA co SampleStore - wspolne VNet, logi, identity. Wdrozenie Functions app jako Container App.

- [ ] Rozroznienie: Functions Consumption (serverless) vs Functions on ACA (container)
- [ ] Tworzenie Functions App (.NET 8/10 Isolated) z HTTP trigger i Timer trigger
- [ ] Containeryzacja: `func init --docker` + dostosowanie Dockerfile
- [ ] Bicep: Functions App jako Container App w istniejacym srodowisku ACA
- [ ] Wymagania: Storage Account dla checkpointow Functions
- [ ] KEDA: Functions na ACA uzywa KEDA pod spodem do skalowania
- [ ] Weryfikacja: HTTP trigger dostepny, Timer trigger wykonywany
- [ ] Integration: Functions wywolujace InventoryApi przez wewnetrzny DNS

---

## Modul 11: Observability

> **Cel:** Opanowac pelny stack monitoringu ACA - Log Analytics, metryki, alerty, Application Insights i Dapr tracing.

### Lab 11.1 - Log Analytics i KQL dla ACA

**Scenariusz:** Twoj SRE team musi byc w stanie odpowiedziec na pytania: "Ile 5xx bleow wystapia przez ostatnie 24h?", "Ktory endpoint jest najwolniejszy?", "Kiedy ostatnio skalował sie InventoryApi?". Napisz zestaw KQL queries.

- [ ] Tabele ACA w Log Analytics: `ContainerAppConsoleLogs_CL`, `ContainerAppSystemLogs_CL`, `ContainerAppConsoleLogs`
- [ ] KQL: logi z ostatnich 24h z filtrem na poziom ERROR
- [ ] KQL: request count per endpoint per minute (z logow aplikacji)
- [ ] KQL: scale events - kiedy ile replik
- [ ] KQL: top 10 najwolniejszych requestow (z logow .NET)
- [ ] KQL: logi Dapr sidecar - service invocation trace
- [ ] KQL: porownanie dwoch rewizji - error rate v1 vs v2
- [ ] Saved queries: zapisanie zestawu queries dla zespolu
- [ ] Workbook: prosty Azure Monitor Workbook dla SampleStore

### Lab 11.2 - Azure Monitor Metryki i Alerty

**Scenariusz:** Musisz skonfigurowac alerty ktore powiadomia on-call engineera gdy: (1) liczba replik InventoryApi osiagnie max, (2) error rate > 1% przez 5 minut, (3) CPU > 80% przez 3 minuty.

- [ ] Dostepne metryki ACA: `Requests`, `RequestLatency`, `CpuUsageNanoCores`, `MemoryWorkingSetBytes`, `Replicas`
- [ ] Bicep: `infra/core/monitor/alert-rules.bicep` - metryczne reguly alertow
- [ ] Alert 1: `Replicas == maxReplicas` - skalowanie osiagnelo maksimum
- [ ] Alert 2: `Requests (HTTP 5xx) / Total Requests > 0.01` - error rate
- [ ] Alert 3: CPU percentyle - `CpuUsageNanoCores` przeliczone na %
- [ ] Action Group: email/webhook powiadomienie
- [ ] `az monitor metrics list` - sprawdzenie dostepnych metryk dla Container App
- [ ] Dashboard: Azure Portal Dashboard z kluczowymi metrykami SampleStore

### Lab 11.3 - Application Insights SDK w .NET

**Scenariusz:** Twoj team chce distributed tracing end-to-end: od requestu frontendu, przez InventoryApi, az do ProductsApi. Dodaj Application Insights SDK do obu API bez zmiany istniejacego kodu logowania.

- [ ] Bicep: `infra/core/monitor/application-insights.bicep` - Application Insights component
- [ ] Bicep: APPLICATIONINSIGHTS_CONNECTION_STRING jako sekret ACA
- [ ] .NET: dodanie `Microsoft.ApplicationInsights.AspNetCore` NuGet
- [ ] `builder.Services.AddApplicationInsightsTelemetry()` - zero-config setup
- [ ] Distributed tracing: `W3C Trace Context` - jak ACA propaguje naglowki
- [ ] Live Metrics: obserwacja requestow w czasie rzeczywistym
- [ ] Failures: analiza wyjatkow, stack trace w AI
- [ ] Performance: latencja per operacja, dependency calls (InventoryApi → ProductsApi)
- [ ] Application Map: automatyczna mapa zaleznosci mikroserwisow

### Lab 11.4 - Log Streaming i Container Console

**Scenariusz:** W produkcji wystapil incydent - InventoryApi zwraca nieoczekiwane bledy. Musisz natychmiast podejrzec logi bez czekania na indeksowanie w Log Analytics i wejsc do kontenera przez konsole.

- [ ] `az containerapp logs show --follow` - live streaming logow
- [ ] Filtrowanie: `--tail 100`, `--format json`
- [ ] Rozroznienie: `--type console` (stdout/stderr) vs `--type system` (platforma ACA)
- [ ] Wybor repliki: `--replica` - logi ze specyficznej instancji
- [ ] `az containerapp exec` - interaktywna konsola do kontenera
- [ ] Debugowanie: weryfikacja zmiennych srodowiskowych `env | grep ProductsApi`
- [ ] Weryfikacja polaczen sieciowych z kontenera: `curl http://ca-products-xxx/health`
- [ ] Bezpieczenstwo exec: kiedy wylaczac exec w produkcji

---

## Modul 12: CI/CD z GitHub Actions

> **Cel:** Zbudowac profesjonalny pipeline CI/CD dla SampleStore z GitHub Actions - multi-environment, revision labels i automated rollback.

### Lab 12.1 - Podstawowy Pipeline: Build, Push, Deploy

**Scenariusz:** Twoj zespol koduje SampleStore w GitHub. Kazdy push do `main` ma automatycznie budowac obrazy, pushowac do ACR i wdrazac do srodowiska ACA. Zbuduj pipeline z GitHub Actions.

- [ ] Prerequisite: GitHub repository, GitHub Actions enabled
- [ ] Bicep: Service Principal lub Federated Credential (workload identity) dla GitHub Actions
- [ ] GitHub Secrets: `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`
- [ ] Workflow `.github/workflows/deploy.yml`:
  - Trigger: `push: branches: [main]`
  - Job 1: Build & Push - `docker/build-push-action` do ACR
  - Job 2: Deploy - `azure/container-apps-deploy-action`
- [ ] `azure/login` z Federated Credentials (bez hasla/secret)
- [ ] Weryfikacja: push do main → automatyczne wdrozenie
- [ ] Deployment URL w output workflow run

### Lab 12.2 - Multi-Environment Pipeline: dev/staging/prod

**Scenariusz:** SampleStore wymaga trzech srodowisk: `dev` (auto-deploy na push do `main`), `staging` (auto-deploy, manual approval gate), `prod` (manual trigger, approval + changelog). Zaimplementuj pipeliny z GitHub Environments.

- [ ] GitHub Environments: `dev`, `staging`, `prod` z ochrona galeziami
- [ ] Reuse workflow: `workflow_call` dla wspolnego kroku deploy
- [ ] Environment-specific Bicep parameters: `main.dev.bicepparam`, `main.staging.bicepparam`
- [ ] Matrix strategy: rownolegly deploy do dev i staging
- [ ] Approval gate: GitHub Environment protection rule dla prod
- [ ] Semantic versioning: git tag → image tag → ACA revision suffix
- [ ] Rollback workflow: `workflow_dispatch` z parametrem `revision` do przywrocenia

### Lab 12.3 - Canary Release w GitHub Actions z Revision Labels

**Scenariusz:** Twoj pipeline produkcyjny musi implementowac canary release: nowa wersja dostaje 10% ruchu, po 15 minutach monitoring, jesli brak alertow - 100%, w przeciwnym razie automatyczny rollback.

- [ ] Kroki pipeline: deploy nowej rewizji, ustawienie label `canary`, 10% traffic split
- [ ] Monitoring wait: 15 min sleep + sprawdzenie Azure Monitor alertow przez API
- [ ] Decision: jesli alerty == 0 → 100% na nowa rewizje; jesli alerty > 0 → rollback
- [ ] `az containerapp ingress traffic set` - zmiana traffic split przez CLI
- [ ] GitHub Actions: custom action dla traffic management
- [ ] Notyfikacje: Slack/Teams webhook przy sukcesie/porazce canary

---

## Modul 13: Zaawansowane scenariusze enterprise

> **Cel:** Opanowac zaawansowane funkcjonalnosci ACA - multi-region, API Management, premium ingress i zarzadzanie kvotami.

### Lab 13.1 - Multi-Region Deployment z Azure Traffic Manager

**Scenariusz:** SampleStore musi byc dostepny w dwoch regionach: `polandcentral` (primary) i `westeurope` (secondary) dla failover. Zaimplementuj active-passive deployment z Azure Traffic Manager.

- [ ] Bicep: parametryzacja regionu - ten sam main.bicep wdrazany do dwoch regionow
- [ ] Bicep: `infra/core/network/traffic-manager.bicep` - Traffic Manager profile
- [ ] Endpoints: ACA StoreFrontend w obu regionach
- [ ] Routing: Priority (primary/secondary), health probes do `/health`
- [ ] Test failover: wylaczenie InventoryApi w primary, ruch przechodzi do secondary
- [ ] Ograniczenia: in-memory data (każdy region ma swoje dane) - dokumentacja kompromisu
- [ ] Multi-region dla stateless serwisow: ProductsApi bezpieczny (fake data z seed)

### Lab 13.2 - Azure API Management przed ACA

**Scenariusz:** Twoja firma wprowadza API Management jako centralny gateway dla wszystkich API zewnetrznych. InventoryApi i ProductsApi (przez APIM) musza byc dostepne przez APIM z rate limiting, transformacja requestow i API versioning.

- [ ] Bicep: `infra/core/apim/api-management.bicep` - APIM (Developer SKU dla testow)
- [ ] APIM Policy: Import API z OpenAPI spec (`/openapi.json`)
- [ ] Policy: Rate limiting (`rate-limit-by-key` per IP), retry do backendu
- [ ] Policy: Request transformation - dodawanie naglowka `X-API-Version`
- [ ] Backend: APIM → ACA InventoryApi (przez Private Endpoint lub wewnetrzny URL)
- [ ] Subscriptions: klucze API dla roznych konsumentow
- [ ] Weryfikacja: `curl` z `Ocp-Apim-Subscription-Key` vs bez klucza (401)

### Lab 13.3 - Premium Ingress: Idle Timeout i Workload Profile dla Ingress

**Scenariusz:** Twoje dlugotrwale WebSocket polaczenia (raporty generowane w czasie rzeczywistym) sa przerywane po 240 sekundach (domyslny timeout). Skonfiguruj premium ingress z wiekszym timeoutem.

- [ ] `ingress.idleTimeout`: konfiguracja timeoutu (do 3600s)
- [ ] Bicep: rozszerzenie `container-app.bicep` o `ingress.idleTimeout`
- [ ] Workload profile dla ingress: dedykowanie profilu do obslugi ruchu HTTP
- [ ] Response timeout vs idle timeout - rozroznienie
- [ ] WebSocket: `transport: 'http2'` vs `transport: 'http'` - obsługa WebSocket
- [ ] Weryfikacja: dlugotrwale polaczenie SSE (Server-Sent Events) ponad timeout domyslny

### Lab 13.4 - Quotas, Limity i Governance

**Scenariusz:** Twoja subskrypcja zaczyna osiagac limity ACA (liczba srodowisk, Container Apps). Musisz audytowac zuzycie, zarzadac limitami i wdrozyc Azure Policy zapobiegajaca tworzeniu zasobow bez wymaganych tagow.

- [ ] `az containerapp env list --subscription` - wszystkie srodowiska w subskrypcji
- [ ] Limity i kvoty: ile srodowisk, ile Container Apps, ile replik max
- [ ] `az quota list` - sprawdzenie aktualnych limitow
- [ ] Azure Policy: `deny` dla Container Apps bez tagu `environment` i `team`
- [ ] Bicep: `infra/core/governance/policy.bicep` - przypisanie Azure Policy
- [ ] Tagging strategy: wszystkie zasoby ACA z tagami team, env, cost-center
- [ ] Cost analysis: `az cost management` - koszt per tag, per resource group

---

## Modul 14: Cost Optimization i Best Practices

> **Cel:** Nauczyc sie optymalizowac koszty ACA i stosowac enterprise best practices.

### Lab 14.1 - Analiza kosztow i optymalizacja

**Scenariusz:** Po miesiacu dzialania SampleStore w ACA rachunek Azure jest wyzszy od oczekiwanego. Twoje zadanie: analiza kosztow, identyfikacja marnotrawstwa i wdrozenie optymalizacji.

- [ ] Azure Cost Analysis: filtrowanie po Resource Group, tagu, typie zasobu
- [ ] Rozumienie modelu platnosci: Consumption (per vCPU-second, per GiB-second), Dedicated (per node-hour)
- [ ] Identyfikacja kosztow: ACR, Log Analytics (daily ingestion), Container Apps, Storage
- [ ] Optymalizacja 1: scale-to-zero dla nieprodukcyjnych serwisow (`minReplicas: 0`)
- [ ] Optymalizacja 2: zmniejszenie zasobow (0.25 CPU zamiast 0.5) dla lekkich serwisow
- [ ] Optymalizacja 3: Log Analytics `dailyQuotaGb` - ograniczenie ingestion
- [ ] Optymalizacja 4: ACR - cleanup starych obrazow (retention policy)
- [ ] Optymalizacja 5: Dev/test - automatyczne usuwanie srodowiska po 18:00 (Job lub Logic App)
- [ ] Azure Advisor: rekomendacje dla ACA resources
- [ ] Budgety: alert gdy koszt przekroczy prog

### Lab 14.2 - Security Best Practices i Hardening

**Scenariusz:** Przed deploymentem do produkcji musisz przeprowadzic security review zgodnie z checklistą Azure Security Benchmark dla Container Apps.

- [ ] Checklist: Managed Identity zamiast kluczy i hasel - weryfikacja wszystkich serwisow
- [ ] Checklist: brak `adminUserEnabled` w ACR
- [ ] Checklist: `allowInsecure: false` w ingress (wymuszanie HTTPS)
- [ ] Checklist: private endpoints dla ACR i Key Vault
- [ ] Checklist: mTLS wewnatrz srodowiska
- [ ] Checklist: Microsoft Defender for Containers - wlaczenie i skan obrazow
- [ ] Checklist: vulnerability scanning ACR - `az acr task run`
- [ ] Checklist: `az containerapp show` - weryfikacja braku sekretow w env vars (wszystko przez secretRef)
- [ ] Security score w Microsoft Defender for Cloud

---

## Indeks labow wedlug tematu

| Temat | Laby |
|-------|------|
| Pierwsze kroki | Lab 01.1 |
| ACA Environment | Lab 02.1, 02.2, 02.3 |
| Ingress i routing | Lab 03.1, 03.2, 03.3 |
| Rewizje i deployment | Lab 03.4, 03.5 |
| Health probes | Lab 03.6 |
| Multi-container | Lab 03.7 |
| Secrets | Lab 04.1, 04.2 |
| Skalowanie | Lab 05.1, 05.2, 05.3, 05.4 |
| Networking | Lab 06.1–06.8 |
| Security / Identity | Lab 07.1, 07.2, 07.3 |
| Dapr | Lab 08.1, 08.2, 08.3, 08.4 |
| Jobs | Lab 09.1, 09.2, 09.3, 09.4 |
| Azure Functions | Lab 10.1 |
| Observability | Lab 11.1, 11.2, 11.3, 11.4 |
| CI/CD | Lab 12.1, 12.2, 12.3 |
| Zaawansowane | Lab 13.1, 13.2, 13.3, 13.4 |
| Koszty i governance | Lab 14.1, 14.2 |

---

## Referencje

- [Azure Container Apps Documentation](https://learn.microsoft.com/en-us/azure/container-apps/)
- [ACA Networking](https://learn.microsoft.com/en-us/azure/container-apps/networking)
- [ACA Revisions](https://learn.microsoft.com/en-us/azure/container-apps/revisions)
- [ACA Scale](https://learn.microsoft.com/en-us/azure/container-apps/scale-app)
- [ACA Dapr Overview](https://learn.microsoft.com/en-us/azure/container-apps/dapr-overview)
- [ACA Jobs](https://learn.microsoft.com/en-us/azure/container-apps/jobs)
- [ACA Secrets](https://learn.microsoft.com/en-us/azure/container-apps/manage-secrets)
- [ACA Authentication](https://learn.microsoft.com/en-us/azure/container-apps/authentication)
- [ACA Workload Profiles](https://learn.microsoft.com/en-us/azure/container-apps/workload-profiles-overview)
- [KEDA Scalers](https://keda.sh/docs/scalers/)
