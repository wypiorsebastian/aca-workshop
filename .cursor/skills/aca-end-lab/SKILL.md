---
name: aca-end-lab
description: Konczy i podsumowuje lab z kursu Azure Container Apps. Uzyj gdy uzytkownik mowi "konczę lab", "end lab", "zakonczylem lab XX", "zrobilem lab". Skill aktualizuje PROGRESS.md, dodaje podsumowanie do notatek, przypomina o cleanup zasobow i pokazuje nastepny lab.
---

# ACA End Lab

## Co robi ten skill

Zamyka sesje pracy nad labem: zbiera refleksje uzytkownika, aktualizuje tracker postepu, weryfikuje cleanup zasobow Azure i pokazuje co dalej.

## Kroki

### 1. Ustal ktory lab jest konczony

Jesli uzytkownik podal numer (np. "kończę lab 03.4"), uzyj go.
Jesli nie podal, odczytaj `aca-handson/PROGRESS.md` i znajdz lab ze statusem `[~]` (w trakcie).

### 2. Sprawdz cleanup zasobow

Wyswietl obowiazkowe pytanie przed zaznaczeniem jako ukonczone:

```
CLEANUP CHECK - czy usunales zasoby Azure z tego labu?

Standardowe polecenie cleanup:
  az group delete --name rg-samplestore --yes --no-wait

Jesli lab tworzyl dodatkowe resource groups, usun je rowniez.
Zweryfikuj: az group list --query "[?starts_with(name, 'rg-')].name" -o table

Potwierdzasz cleanup? (tak/nie)
```

Jesli uzytkownik odpowiada "nie" lub "nie zdazylem" - wykonaj cleanup razem z nim przed kontynuacja (lub poprowadz przez kroki cleanup z pliku labu).

### 3. Zbierz refleksje (opcjonalne)

Zapytaj krotko:

```
Opcjonalnie - zapisze w notatkach:
1. Co bylo najtrudniejsze w tym labie?
2. Co bylo najbardziej wartosciowe?
3. Masz jakies pytania/watpliwosci do weryfikacji?
(mozesz pominac - napisz "skip")
```

### 4. Zaktualizuj plik notatek

W `aca-handson/notes/labMM-N-notes.md` dodaj na koncu:

```markdown
---

## Podsumowanie po ukonczeniu

Data ukonczenia: YYYY-MM-DD
Czas: ~XX minut

### Kluczowe wnioski

<wnioski z refleksji uzytkownika lub "Brak dodatkowych notatek">

### Status weryfikacji

- [ ] Wszystkie kroki labu wykonane
- [x] Cleanup zasobow Azure wykonany
- [ ] Notatki uzupelnione
```

### 5. Zaktualizuj PROGRESS.md

W `aca-handson/PROGRESS.md`:

1. Zmien status labu: `[~]` → `[x]`
2. Ustaw date: "Ukonczono: YYYY-MM-DD"
3. Jesli uzytkownik podal refleksje, dodaj krotka notatke (1 zdanie) w polu "Notatki"
4. Zaktualizuj licznik w sekcji Podsumowanie: "Ukonczono: X / 37"
5. Zaktualizuj "Ostatnia aktywnosc: YYYY-MM-DD"
6. Dodaj wpis do tabeli "Dziennik aktywnosci":
   `| YYYY-MM-DD | Lab MM.N | Ukonczono | ~XX min | <krotka notatka> |`

### 6. Wyswietl podsumowanie i nastepny lab

Wyswietl komunikat koncowy:

```
Swietna robota! Lab MM.N ukonczony.

Postep: X/37 labow (Y%)
[####......] Y%

Nastepny lab: MM.N+1 - <Tytul nastepnego labu>
Modul: <Nazwa modulu>
Aby zaczac: powiedz "zaczynam lab MM.N+1" lub uzyj skilla aca-start-lab

Notatki z tego labu: aca-handson/notes/labMM-N-notes.md
```

## Zasady

- Nie oznaczaj labu jako ukonczonego bez potwierdzenia cleanup zasobow
- Jesli uzytkownik konczy ostatni lab w module, dodaj w komunikacie krotkie podsumowanie calego modulu
- Jesli uzytkownik skonczyl >= 50% labow (19+), wyswietl motywacyjne podsumowanie postepu
- Notatki sa opcjonalne - nie blokuj ukonczenia labu jesli uzytkownik chce pominac refleksje
- Jesli nie ma pliku notatek (uzytkownik zapomnial go stworzyc lub lab robiony bez aca-start-lab), stworz go z dostepnych informacji
