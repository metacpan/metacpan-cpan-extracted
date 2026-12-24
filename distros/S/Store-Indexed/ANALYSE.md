# Code-Analyse

## Aufbau
- `tree_index.c/.h`, `XS.xs`, `typemap`: Baum als fünf int-Arrays, Knoten = ID, Wurzel = 1
- `lib/Tree/Indexed/{PP,XS,Vec}.pm`: Backends
- `lib/Tree.pm`, `lib/Tree/Node.pm`: Fassade und Node-Handle
- `lib/Tree/Adapter/Simple.pm`: Tree::Simple-kompatible API
- `experiments/`: frühere Architekturvarianten (nur überflogen, nicht geprüft). `ppport.h`, `LICENSE`, `bench/` ebenfalls nicht geprüft.

## Stand
`Store::Indexed` 0.2 liegt jetzt vollständig vor. Es baut ohne Warnungen, alle 166 Tests bestehen.
Die Tree-Ergebnisse unten stammen aus Läufen mit diesem echten Modul. Am Store wurde nichts geändert.

## Behoben
| Schwere | Problem | Fix |
|---|---|---|
| kritisch | XS: ungültige IDs führen zu Segfault (lesen und schreiben außerhalb der Arrays) | Prüfung in C und XS, `croak` |
| kritisch | PP: Knoten unter eigenen Nachfahren hängen erzeugt Zyklus, `depth` läuft endlos | Zyklusprüfung |
| hoch | Wurzel konnte (C, PP) unter abgetrennte Knoten gehängt werden | abgelehnt |
| hoch | `Tree->new` verlangt `xs`, bekam aber PP (Argument ignoriert) | Argument wird beachtet |
| hoch | `use Tree::Indexed;` ohne Tag löschte ein zuvor gewähltes Backend | Zeile entfernt |
| hoch | XS ohne `traverse` und `root` | in `XS.pm` ergänzt |
| hoch | `Node == Node` rief fehlendes `equals` auf | implementiert |
| hoch | `clone`/`cloneShallow` riefen fehlendes `uid` auf | `getUID` |
| hoch | Adapter `==`: Wurzeln verschiedener Bäume galten als gleich | Vergleich inkl. Baum |
| hoch | `getDepth`: Kind der Wurzel = 1 statt 0 | korrigiert (Wurzel -1, Kind 0) |
| mittel | Zwei Wrapper desselben Knotens stringifizierten verschieden | Identität aus Baum und ID |
| mittel | `Tree->depth/is_leaf/is_root` gaben Node-Objekte zurück | normale Werte |
| mittel | XS `next_index` gab sein Argument (die Objektadresse) zurück | liefert den Zähler |
| mittel | Speicherleck in `get_width`, ungeprüfte `malloc`/`realloc` | behoben |
| hoch | `Tree->new` ohne eigene Felder brach ab (Store verlangt mindestens eine Spalte) | Store wird erst bei Bedarf angelegt |
| klein | doppelter `if (first == 0)`-Block | entfernt |

## Verhaltensänderungen
- `Tree->new` nutzt jetzt wirklich XS, die Extension muss also gebaut sein.
- Ungültige Operationen brechen mit Fehler ab, statt still nichts zu tun oder abzustürzen.
- `getDepth` liefert für Nicht-Wurzeln einen um 1 kleineren Wert.

## Offen
1. **Widersprüchliche Tiefen-Konventionen in den Tests.** `cmp-impl.t` erwartet für den Enkel 2,
   `tree-indexed.t` 1, der Kern liefert 3 bzw. 2 (Wurzel = 1). `profile-tree.pl` erwartet über den Adapter 6,
   wo Tree::Simple 4 ergäbe (vorher 5). `Vec.pm` rechnet nochmals anders. Bitte eine Konvention festlegen.
2. **Tree::Simple-Kompatibilität unvollständig:** fehlende Argumentprüfungen, `getChild` außerhalb des
   Bereichs stirbt (`wron pos`, Tippfehler), `getParent` der Wurzel liefert `undef` statt `"root"`,
   `clone` kopiert Werte nicht tief, `isFirstChild` u. a. fehlen, `getSiblingCount` weicht von den Tests ab.
3. **Veraltete Handles:** `addChild` über Baumgrenzen kopiert den Teilbaum. Vorhandene Wrapper auf
   Nachfahren zeigen weiter auf den alten Baum.
4. **Performance:** Jedes `Tree::Adapter::Simple->new` ohne Parent legt einen kompletten Baum an
   (C-Arrays für 1024 Knoten). Bottom-up-Aufbau und `clone` kopieren Teilbäume mehrfach.
5. Entfernte Knoten werden nie wiederverwendet (IDs wachsen nur).
6. Die rohen XS-Setter erlauben weiterhin inkonsistente Verkettungen (auch Zyklen).
7. Threads: ohne `CLONE_SKIP` droht bei XS-Objekten ein Double-Free.
8. `t/SimpleTree/00.versions.t` hat einen Syntaxfehler (`Tree::Simple:XS`). Der Leak-Test führt ohne
   `Test::Memory::Cycle` nichts aus.
9. Aufräumen: `Makefile.old`, `.includepath` mit lokalen Pfaden, ungenutztes `ppport.h`.

## Store::Indexed (geprüft, nicht geändert)
1. **PP und große IDs:** PP legt ein durchgehendes Array an. Ein einziges `set` auf ID 10.000.000 (2 Spalten)
   erhöhte den Speicher von 6 auf 159 MB, bei XS um weniger als 1 MB. IDs nahe 2^31 sind mit PP praktisch
   nicht nutzbar, obwohl die Doku denselben ID-Bereich für beide nennt.
2. **Dualvars:** XS speichert nur den String. `dualvar(5, "five")` liefert als Zahl 0, PP liefert 5.
3. `new(backend => 'pp')` ohne `fields` legt still die Spalten `backend` und `pp` an.
4. `set_*` ohne Argumente schreibt in Zeile 0, statt einen Fehler zu melden.
5. `typemap` definiert `IndexedStore *`, den `XS.xs` nicht verwendet.
6. **Man-Page veraltet:** `debian/man/…1` beschreibt `set($id, $name, $value)`, `uthash` und `khashl`.
   `build-docs.sh` sollte neu laufen.
7. **Paketierung:** `debian/control` verlangt `libicu-dev`, das `XS.xs` nicht einbindet. `debian/copyright`
   nennt `libdatetime-hash-perl` und eine Platzhalter-URL. Die Lizenz ist dort GPL-3+, in `dist.ini` und
   README dagegen wie Perl.

## Testergebnisse (ok / not ok, `TREE_BACKEND=PP`, echtes Store::Indexed)
Für die Tests unter `t/SimpleTree` wurde außerdem `Tree::Simple` auf den Adapter umgeleitet.

| Test | vorher | nachher |
|---|---|---|
| tree.t | 28 / 0 | 28 / 0 |
| tree-isolation.t | 6 / 0 | 6 / 0 |
| cmp-impl.t | 3 / 1 | 3 / 1 (Punkt 1) |
| tree-indexed.t | 9 / 1 | 9 / 1 (Punkt 1) |
| 10_Tree_Simple_test.t | 138 / 78, Abbruch | 216 / 0, Abbruch bei `getChild` (von 284) |
| 12_exceptions | 13 / 39 | 14 / 38 |
| 13_clone | 1 / 0, Abbruch | 39 / 9 |
| 15_height, 16_width, 22_generate_child | alle ok | alle ok |
| 24_sibling | 2 / 5, Abbruch | 2 / 5, Abbruch |
| regression.t (neu) | – | 23 / 0 |
| tree-store.t (neu) | – | 5 / 0 |

Die C-Datei lief zusätzlich fehlerfrei durch einen Test mit AddressSanitizer und UBSan.

## Anwenden
Im Projektverzeichnis entweder `tar -xf changes.tar` (überschreibt die geänderten Dateien)
oder `patch -p1 < changes.patch`. Danach `perl Makefile.PL && make`.
