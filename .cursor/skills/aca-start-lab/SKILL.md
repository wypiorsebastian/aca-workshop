---
name: aca-start-lab
description: Rozpoczyna lab z kursu Azure Container Apps. Uzyj gdy uzytkownik mowi "zaczynam lab", "start lab", "otwieramy lab XX" lub pyta o kolejny lab do wykonania. Skill wczytuje plik labu, wyswietla scenariusz i cele, tworzy plik notatek oraz aktualizuje PROGRESS.md.
---

# ACA Start Lab

## Co robi ten skill

Przygotowuje sesje pracy nad konkretnym labem: wczytuje tresc labu, wyswietla kluczowe informacje startowe, tworzy szablon notatek i aktualizuje tracker postepu.

## Kroki

### 1. Ustal numer labu

Jesli uzytkownik podal numer (np. "zaczynam lab 03.4"), uzyj go bezposrednio.
Jesli nie podal, odczytaj `aca-handson/PROGRESS.md` i znajdz pierwszy lab ze statusem `[ ]` (niezakonczony) - to bedzie nastepny lab do zrobienia.

### 2. Odczytaj plik labu

Sprawdz czy plik labu istnieje w `aca-handson/`:
- Wzorzec nazwy: `labMM-N-<nazwa>.md` (np. `lab03-4-revisions-traffic.md`)
- Jesli plik nie istnieje → powiedz uzytkownikowi, ze wygenerujesz go, a nastepnie go wygeneruj zgodnie z szablonem z `aca-handson/lab01-initial-deployment.md`. Uzyj scenariusza z `aca-handson/PLAN.md`.

### 3. Wyswietl briefing startowy

Wyswietl nastepujace sekcje z pliku labu:
- **Scenariusz** (caly blok)
- **Cel labu** (1 zdanie)
- **Co bede umial po tym labie** (lista punktow)
- **Wymagania wstepne** (lista)

Nastepnie wyswietl krotkie przypomnienie operacyjne:

```
Przed startem:
- Upewnij sie ze jestes zalogowany: az account show
- Docker uruchomiony: docker info
- Jestes w katalogu projektu: cd /home/seba/Repos/aca-workshop
- Resource group do stworzenia: rg-samplestore (lub inna jesli lab wymaga)
```

### 4. Stworz plik notatek

Stworz plik `aca-handson/notes/labMM-N-notes.md` z szablonem:

```markdown
# Notatki - Lab MM.N: <Tytul Labu>

Data rozpoczecia: YYYY-MM-DD
Status: W trakcie

## Kluczowe obserwacje

> Zapisuj tu co odkrywasz podczas wykonywania labu

-

## Polecenia ktore warto zapamietac

```bash
# tu wklejaj komendy ktore chcesz zachowac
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

- [Oficjalna dokumentacja](https://learn.microsoft.com/en-us/azure/container-apps/)
```

### 5. Zaktualizuj PROGRESS.md

W `aca-handson/PROGRESS.md` znajdz wpis dla tego labu i zmien:
- `- [ ]` → `- [~]` (w trakcie)
- Ustaw date rozpoczecia w polu "Ukonczono: —" → "Rozpoczeto: YYYY-MM-DD"
- Zaktualizuj "Ostatnia aktywnosc" i "Aktualny modul" w sekcji Podsumowanie

### 6. Powiedz uzytkownikowi co dalej

Wyswietl komunikat koncowy:

```
Lab MM.N jest gotowy do startu.
Plik notatek: aca-handson/notes/labMM-N-notes.md

Zaczynam od Kroku 1 pliku labu. Kiedy skonczysz lab, powiedz "konczę lab" lub uzyj skilla aca-end-lab.
```

Nastepnie przejdz bezposrednio do pierwszego kroku labu - nie czekaj na dodatkowy prompt uzytkownika.

## Zasady

- Zawsze odczytaj `aca-handson/PROGRESS.md` przed startem - nie startuj labu ktory jest juz ukonczony bez potwierdzenia uzytkownika
- Jesli lab wymaga wczesniejszego labu jako bazy (sprawdz sekcje "Wymagania wstepne"), poinformuj uzytkownika i zapytaj czy na pewno chce kontynuowac
- Plik labu jest autorytatywny - jesli tresc w PLAN.md rozni sie od pliku labu, uzyj pliku labu
