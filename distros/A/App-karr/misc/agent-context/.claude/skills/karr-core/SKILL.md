---
name: karr-core
description: Use when working on App::karr itself — the refs-first board storage under refs/karr/*, the Task and Config model, the command layer, the Git transport, the encoding boundary and the karr-foundation subsystem.
---

# karr — Kern

`App::karr` ist die Perl-Neuschreibung von [kanban-md](https://github.com/antopolskiy/kanban-md):
ein dateibasiertes Kanban-Board für Multi-Agent-Arbeit. Diese Skill ist die Landkarte der
**Distribution selbst** — wie das Board auf der Platte liegt, welche Schicht wen ruft, welche
Datei wofür zuständig ist und wo es erfahrungsgemäß klemmt. Sie ist **nicht** die Bedienungs-
anleitung: das Board *benutzen* (Karten anlegen, aufnehmen, abgeben) steht in
`kanban-issues-karr-coordination`, eine zugewiesene Karte abarbeiten in
`kanban-issues-karr-ticket`, karr-foundation in `karr-foundation-cli`.

## Der Zustand liegt in Git-Refs

Das Board ist der Namensraum `refs/karr/*` im Repository. Nichts davon landet im Arbeitsbaum.

| Ref | Inhalt |
|---|---|
| `refs/karr/config` | die *sparse* Overrides der Board-Konfiguration — nur, was vom Default abweicht |
| `refs/karr/tasks/<ID>/data` | eine Karte: YAML-Frontmatter plus Markdown-Body |
| `refs/karr/meta/next-id` | der Zähler, aus dem die Karten-IDs vergeben werden |
| `refs/karr/meta/board-id` | die Identität des Boards — der Schutz gegen einen vertauschten Remote |
| `refs/karr/meta/encoding` | Marker, dass die Payloads der Encoding-Regel folgen (alte Boards) |
| `refs/karr/log/<role>/<email>` | das Activity-Log, rollenqualifizierte Identität |
| `refs/karr-local/deleted/` | Tombstones gelöschter Refs, die noch nicht veröffentlicht sind |
| `refs/karr-foundation/*` | Chain, Run-Logs und Question-Mailbox von karr-foundation — **eigener** Namensraum |

Der Ref zeigt auf einen Commit mit der Datei `data`: `git show refs/karr/tasks/12/data:data`
liest den rohen Karteninhalt; ohne `:data` zeigt `git show` den Commit und Patch. `tasks/` mit
seiner `config.yml` ist die **materialisierte Sicht** — von `karr materialize DIR` geschrieben, von
`karr import DIR --yes` zurückgelesen, eine Brücke für kanban-md-Interop und fürs Greppen. `DIR`
ist Pflicht; `.gitignore` fasst karr nicht an. Die Sicht ist nie die Quelle der Wahrheit.

## Die Karte

Frontmatter (YAML::XS) plus Markdown-Body, 100 % kompatibel zu kanban-md. Modelliert sind
`id`, `title`, `status`, `priority`, `class`, `assignee`, `tags`, `due`, `estimate`,
`depends_on`, `blocked`, `block_reason`, `claimed_by`, `claimed_at`, `created`, `updated`,
`started`, `completed`, `body`. Was karr nicht modelliert, wandert nach `extra` und übersteht
einen Schreibvorgang unverändert — kanban-md verwirft unbekannte Felder, karr nicht, weil das
verworfene Feld genauso gut eine handgeschriebene Notiz sein kann.

Zwei Fallen im Frontmatter:

- **`needs:` ist kein Feld, sondern ein Tag.** Der Quer-Board-Verweis auf eine Karte eines
  anderen Repos steht als Tag `needs:<board>#<id>` auf der wartenden Karte
  (`App::karr::CrossBoard`). `karr needs --resolve` trägt ihn ab, wenn die ferne Karte terminal
  ist — terminal heißt *geschlossen*, nicht *erfolgreich*.
- **`parent` ist bewusst kein Konzept.** Das Feld round-trippt durch `karr import`, aber kein
  karr-Kommando setzt, filtert, rendert oder sortiert es. Hierarchie bleibt bei kanban-md.

`claimed_by` ist eine **aktive Lease**, keine Autorschaft: sie verfällt (`claim_timeout`), und
auf einer terminalen Karte (`done`, `archived`) bewacht sie nichts mehr — bleibt aber als
Provenienz in `karr show` und in jedem `--json`-Payload sichtbar.

## Die Konfiguration

`App::karr::Config->default_config` ist der Startpunkt jedes Boards: die Spalten `backlog`,
`todo`, `in-progress` und `review` (die beiden letzten mit `require_claim`), `done`, `archived`;
die Prioritäten `low`, `medium`, `high`, `critical`; die Klassen `expedite`, `fixed-date`,
`standard`, `intangible`; `claim_timeout` 1 h, `lock_timeout` 5 min; `foundation.enabled`; und
die Neukarte-Vorgaben `backlog` / `medium` / `standard`.

`effective_config` legt die Overrides aus `refs/karr/config` über die Defaults, und
`save_config` schreibt **nur** die Differenz zurück — ein Board, das `lock_timeout` nie
angefasst hat, trägt keine eingefrorene Kopie davon. Der Zähler `next_id` gehört **nicht** in
die Config, sondern in `refs/karr/meta/next-id`; `materialize` kopiert ihn in die Datei-Sicht
(kanban-md verlangt `next_id >= 1`). `import` übernimmt `next_id` nicht als Config-Override,
nutzt den Dateiwert aber neben bestehenden und importierten IDs als Untergrenze für den Zähler.

## Die Schichten

```
bin/karr  →  App::karr (MooX::Cmd-Wurzel)  →  Cmd/*.pm  →  Role/BoardAccess
                                        →  Role/BoardDiscovery + Role/SyncLifecycle
                                        →  BoardStore  →  Git  →  Git::Native (libgit2)
```

- **`Cmd/*.pm`** — je ein Unterkommando; `MooX::Cmd` löst den Namensraum auf, `MooX::Options` die
  Optionen. Kein `namespace::clean` in den Kommandoklassen — inkompatibel mit MooX::Options.
- **`Role/BoardAccess`** — die Tür, durch die jedes Kommando geht: Discovery (Git-Repo, Store,
  Config), Sync-Lifecycle und der Task-Zugriff. `t/90-activity-log-coverage.t` hält fest,
  welche Kommandos durch diese Tür schreiben dürfen.
- **`Role/SyncLifecycle`** — der Schreibweg: pull, dann push, mit bis zu drei Versuchen (der
  erste still, die Wiederholungen ab dem zweiten angesagt). Ein Ref, den die Gegenseite
  zurückwies, wird **nicht** wiederholt — die Gegenseite hat geantwortet; nur eine Kontention
  (zwei Pushes auf dieselbe Ref) gewinnt der nächste Versuch. Ebenso wenig wird ein Push
  wiederholt, dem die Gegenseite das Schreiben verweigert (`denied`: keine Zugangsdaten, ein
  Read-only-Key; nicht `denied` sind Rate-Limit (`other`), eine pro Ref verweigerte Aktualisierung
  wie Hook/geschützte Ref (`rejected`) und Rechtefehler im eigenen Clone-Repository (`other`);
  Userinfo fliegt über `Error::strip_userinfo` aus jedem Grund — `Git->push_failure` sortiert jeden Fehlschlag in `denied` / `unreachable` /
  `rejected` / `stale` / `other`); nur `unreachable` behält die drei Versuche, und seine
  Änderung bleibt im Clone („Saved in this clone, not on the remote“).
- **`CloneState` und die Read-only-Tür** — was dieser Clone über sein eigenes Schreibrecht
  weiß, in `.git/config` (`karr.readonly` = `denied`|`on`, `karr.readonlyPushUrl`, …), nie auf
  dem Board: die Board-Config gehört allen Clones zugleich. Der erste `denied`-Push nimmt die
  Schreibvorgänge des Kommandos zurück (`take_back_journal`, `next-id` eingeschlossen; es liefert
  `{back, left}` — was nicht zurückging, nennt die Meldung statt „Nothing was changed“ und bleibt
  im Clone, bis `karr sync` es publiziert) und setzt den Zustand; danach lehnt `sync_before` jedes schreibende Kommando **nach dem Pull und vor dem
  ersten Ref-Write** ab, `--local-only` eingeschlossen — Lesen und Pull gehen weiter. Der Zustand
  gilt nur für die Push-URL, für die er notiert wurde; er endet bei neuer Push-URL, mit einem
  `karr sync`, dessen Push landet (oder dessen Dry-Run-Probe durchgeht), oder mit `karr readonly
  off`. `karr readonly on` setzt ihn von Hand für einen reinen Lese-Clone — Entscheidung des
  Clone-Maintainers, nie eines Agenten. Aus der URL erraten wird er nicht (https-Fetch plus
  SSH-`pushurl` schreibt problemlos). `Dispatch::lasting_warnings` druckt auf STDERR die
  Dauerwarnung (Zustand `denied`; Änderungen, die noch nicht auf der Remote sind) nach jedem
  Kommando, das ein Repository gefunden hat — STDOUT bleibt unberührt. ADR 0009.
- **`SyncGuard`** (`lib/App/karr/SyncGuard.pm`) — die Versicherung: endet ein Schreibkommando
  mit einem Fehler, versucht sie den Board-Push. Der normale Board-Push nutzt Erwartungen aus
  `refs/karr-remote/<remote>/*` (ADR 0008). CLI-Pushes sind nur bei Server-Unterstützung
  atomar; der native Fallback und CLI-Pushes ohne diese Unterstützung sind es nicht.
  `refs/karr-foundation/*` ist ein eigener Fleet-Namensraum mit eigenem Mirror
  `refs/karr-local/foundation-remote/<remote>/*`; auch sein Push prüft diesen
  Mirror als Erwartung und meldet veraltete Refs statt sie zu überschreiben.
- **`BoardStore`** — die Ref-Persistenz: `load_tasks`, `save_task`, `effective_config`,
  `allocate_next_id`, `materialize_to`, `serialize_from`.
- **`Git`** — der Transport. Lokal nativ über `Git::Native` (libgit2), beim Fetch mit
  git-CLI-Fallback für `~/.ssh/config`; bewachte Board- und Fleet-Pushes nutzen zuerst die CLI.
  Beim Board-Pull werden nachweisbare Activity-Log-Appends ab dem Mirror zusammengeführt:
  Remote-Inhalt zuerst, lokale neue Zeilen danach, Wiederholungen bleiben erhalten. Fehlende
  Basis, Umschreiben, ungültige Einträge oder gleiche erste neue Zeilen sind nicht sicher
  zusammenführbar: eine vorhandene lokale Version wird geparkt und der Konflikt gemeldet.
- **`Task`** — eine Karte: YAML-Frontmatter plus Markdown-Body, lesen und schreiben.
- **`Encoding`** — die Zeichen/Oktett-Grenze: argv, Std-Handles, Ref-Blobs, YAML, JSON. Nichts
  außerhalb dieser Datei darf `Encode::encode`/`decode`, `YAML::XS::Dump`/`Load` oder
  `encode_json`/`decode_json` direkt benutzen — innen sind es Zeichen, nur an den Rändern Oktett.
- **`App::karr::Error`** — macht aus internen Fehlern eine einzige saubere Zeile für den Nutzer.

## Die Kommandos

`init`, `create`, `list`, `show`, `board`, `dashboard`, `move`, `edit`, `delete`, `pick`,
`unlock`, `archive`, `handoff`, `needs`, `destroy`, `config`, `disable`, `enable`, `context`,
`log`, `metrics`, `backup`, `restore`, `materialize`, `import`, `repair`, `sync`, `agent-name`,
`skill`, `readonly`, `set-refs`, `get-refs`, `completion`.

Jedes mutierende Kommando zieht vorher und schiebt danach. `create` landet in `backlog`,
unbeansprucht; `backlog` wird weder von `pick` noch von karr-foundation herausgegeben, und die
Beförderung dorthin ist Sache der Maintainer. Der vollständige Aufrufsrahmen steht in
`kanban-issues-karr-coordination` — hier zählt, **welche** Kommandos es gibt.

Der Exit-Code-Vertrag (ADR 0002): `0` Erfolg, `1` Laufzeitfehler, `2` Aufruffehler. Bei einem
Aufruffehler steht die Antwort **hinten**, nach dem Usage-Block — die Diagnose wird von `tail -n`
abgeschnitten, und karrs Hauptleser sind Agenten.

## Die Fallstricke

- **Ein Board braucht ein Git-Repo.** `karr` in einem Verzeichnis ohne Repository bricht mit
  `Not a git repository. karr requires Git.` ab.
- **ID-Vergabe und Import unterscheiden.** Früher konnte ein veralteter `next-id` bei `create`
  eine Karte überschreiben. Heute hebt die Vergabe den Zähler über die höchste vorhandene ID und
  aktualisiert ihn per CAS; `create_task` verlangt zusätzlich eine noch nicht vorhandene Karten-Ref.
  `import` ist ein eigener, schreibender Vorgang: Er ersetzt vorhandene Karten-Refs und entfernt
  Karten, die in der Sicht fehlen. Er lehnt ungültige oder doppelte Karten-IDs vor dem ersten
  Ref-Write ab; IDs müssen kanonische positive Dezimalzahlen sein.
  Reproduktionen und Experimente laufen nur in einem eigenen Scratch-Repository mit
  `TestSandbox` und `--dir`, nie gegen dieses Board oder einen Worktree davon.
- **`sync --push` braucht Zugangsdaten.** libgit2 zieht den SSH-Key aus dem Agenten oder
  `~/.ssh/id_ed25519`/`id_rsa`, ein HTTPS-Board aus einem Token; ein `~/.ssh/config` mit
  `Host`-Alias oder `ProxyCommand` erreicht libgit2 nicht, dafür gibt es den CLI-Fallback.
  `BatchMode=yes` heißt: keine interaktive Passphrase — ein Agent ohne Key bekommt einen Fehler,
  keine Nachfrage.
- **Ein verweigerter Push hinterlässt keine Karte.** Er nimmt die Änderung zurück (was sich nicht zurücknehmen lässt, nennt die Meldung und bleibt
  nur im Clone) und macht den Clone read-only; wer danach „Local refs are intact“ sucht, findet es nicht mehr. `karr
  readonly` zeigt den Zustand; ihn ohne Auftrag des Clone-Maintainers auf `on` zu setzen, ist ein
  Fehler.
- **Der Push prunt nicht.** Eine Remote-Ref, die der Clone nie gesehen hat, ist die Karte eines
  anderen Agenten; sie zu löschen, verliert sie ganz.
- **Board-Mutationen bei Fächer-Ausgabe serialisieren.** Jedes schreibende Kommando zieht und
  schiebt; N davon gleichzeitig sind ein Ressourcenereignis. Karten einzeln übergeben, eigene
  Züge nacheinander.
- **`pick` ist der einzige exklusive Pfad.** Der Lock-Ref serialisiert Agenten, kann sie aber
  nicht binden — sein Inhaber ist die `user.email` des Clones, die auf einer Maschine alle
  teilen. Der Compare-and-swap sitzt deshalb auf der Karte selbst (`save_task_cas`), nicht auf
  dem Lock.
- **`Role::ExitCodes`** sortiert Aufruffehler auf Code 2 und hängt die Diagnose hinter den
  Usage-Block.

## karr-foundation

Der zweite Einstiegspunkt: `bin/karr-foundation` fährt Agenten-Läufe über mehrere Boards in
Unterverzeichnissen. `App::karr::Foundation` ist der Single-Shot-Daemon, daneben `Overview`
(read-only), `Picker`, `Runner`, `Agents`, `State` (Lock, JSON-State, Cooldown), `Limits`,
`ChainStore` (`refs/karr-foundation/*`), `Executor`, `Questions` (Mailbox) und `Coordinator` —
die Urteilsschicht, ein Agent wie die anderen, aber nie im heißen Pfad: er läuft nur bei
Abweichung (ADR 0002). Die drei Schichten der Flotte: **Koordination** ist geteilt (Karten,
Abhängigkeiten, Chain, Fragen liegen in Git-Refs), **Ausführung** ist lokal (welche
Agenten-Kommandos es hier gibt, ob sie funktionieren, wie viele laufen dürfen), **Urteil** ist
ein Agent. Ein **Disabled board** hat `foundation.enabled = 0` in `refs/karr/config` —
Board-Zustand, kein Maschinenzustand, er synct mit und schlägt jedes `--command` und
`claude: true`; `--force` hebt ihn nicht auf. Bedienung und Agenten-Verträge: Skill
`karr-foundation-cli`.

## Tests

```bash
prove -l t/01-task.t        # eine Datei
prove -lr t/                # die ganze Suite (nur Reviewer)
dzil test                   # Dist::Zilla, ganze Suite (nur Reviewer)
dzil build                  # Bauen
```

Implementer und Test-Writer lassen nur die kleinsten relevanten Testdateien laufen. Die ganze
Suite läuft einmal am Ende beim Reviewer, nie in zwei Läufen gleichzeitig.

Die Suite läuft offline gegen die Helfer unter `t/lib/` (`TestGit`, `MockStore`, `TestEnv`,
`TestKarr`, `TestShell`) — kein Netzzugriff, kein Live-Board. `t/` ist nummeriert; eine Datei
bündelt die Regressionen eines Themas, die Köpfe ihrer Blöcke nennen die Herkunft.

## Grenzen

- karr verwaltet ein Board; **Arbeit ausführen** ist nicht seine Sache — das ist karr-foundation.
- Die Feature-Parität zu kanban-md gilt für das Board. Refs-first-Speicherung, Quer-Board-
  Abhängigkeiten und karr-foundation haben dort **kein** Gegenstück und keine Paritätspflicht.
- `parent`/Subtask bleibt bewusst außen vor.
