# Faseela – offene Schritte, Schritt für Schritt (Stand 04.12.2026)

Reihenfolge einhalten: **A → B → C** gehören zusammen (Datenbank vor Web-App). D–I sind unabhängig.

| # | Schritt | Wer | Dauer |
|---|---|---|---|
| A | ✅ Supabase-Auto-Deploy für `main` abschalten (erledigt 04.12.2026) | Sie | 5 min |
| B | ✅ 14 Live-Migrationen (erledigt 04.12.2026, 01:57 UTC) | Claude | – |
| C | Firebase-Zugang + Live-Deploy | Sie | 20 min |
| D | Impressum: PLZ + Ort | Sie nennen die Daten, Claude ändert | 2 min |
| E | Supabase-Redirect-URLs | Sie | 5 min |
| F | Alten Firebase-API-Key einschränken | Sie | 10 min |
| G | GitHub Actions prüfen | Sie | 5 min |
| H | Android auf echtem Gerät testen | Sie | 30 min |
| I | iOS-Projekt auf einem Mac neu erzeugen | Sie (Mac nötig) | 1 h |

---

## A · Supabase-GitHub-Integration: Auto-Deploy für `main` abschalten

Warum: Sobald die Migrationshistorie in B repariert ist, würde die Integration bei jedem Push auf `main` Migrationen **automatisch live** anwenden. Das soll nur kontrolliert passieren.

1. https://supabase.com/dashboard öffnen und anmelden.
2. Projekt **riyvlhlhzxxerlwqoxsy** (Faseela) wählen.
3. Links unten **Project Settings** (Zahnrad) → **Integrations**.
4. Abschnitt **GitHub Integration** → beim verbundenen Repo `The-Falcon51/Faseela` die Konfiguration öffnen.
5. Option **„Deploy to production“** ausschalten → **Save**.
   - Alternative, wenn Sie die Integration gar nicht brauchen: **Disconnect** bzw. **Remove**.
6. Kontrolle: Beim nächsten Push auf `main` erscheint der Check „Supabase Preview“ nicht mehr oder ohne Production-Deploy.
7. Mir schreiben: **„Supabase-Integration ist aus“**.

Hinweis: Die genaue Beschriftung kann im Dashboard leicht abweichen (Quelle: Supabase-Doku „GitHub integration“, abgerufen 04.12.2026).

---

## B · Die 14 Live-Migrationen

Ich kann das über den Supabase-Zugang selbst ausführen. Ihr Teil:

1. Ein ruhiges Zeitfenster wählen (ca. 1 Stunde, wenig Nutzer). In dieser Zeit **keine Bäume einblenden** und im Admin-Panel nichts ändern.
2. **Backup**: Dashboard → **Database** → **Backups** → prüfen, dass ein aktuelles Backup existiert (auf dem Free-Plan gibt es keine Point-in-Time-Recovery; dann vorher einen Dump ziehen lassen – sagen Sie mir Bescheid, ich gebe Ihnen den Befehl).
3. Mir schreiben: **„Live-Migration frei“** (am besten mit Uhrzeit des Fensters).

Was ich dann mache (zu Ihrer Information):
1. Live-Migrationsliste abgleichen, die 7 bereits angewendeten Repo-Versionen als „applied“ markieren (keine Schemaänderung).
2. Vorab-Prüfung für Schritt 12 (doppelte Ernten) – muss leer sein, sonst Abbruch.
3. Die 14 Dateien einzeln in der festen Reihenfolge aus `docs/SUPABASE_MIGRATION.md` anwenden, nach jeder Datei Fehler prüfen; bei Fehler sofort Stopp.
4. Kontrollabfragen (Consent-Version `2026-11-22`, Länder, Reservierung) und Sicherheits-Advisor.
5. Danach direkt **C** (Web-App) – sonst passen alte Web-App und neue Datenbank nicht zusammen.

Rückweg: Backup wiederherstellen. Das Rollback-Skript im Repo löscht alle Daten und ist **nicht** für live gedacht.

---

## C · Firebase-Zugang hinterlegen und Live-Deploy starten

### C1 · Service-Account anlegen (einmalig)
1. https://console.cloud.google.com öffnen, oben das Projekt **gen-lang-client-0319369264** wählen.
2. Menü → **IAM & Admin** → **Service Accounts** → **+ Create service account**.
   - Name: `github-hosting-deploy` → **Create and continue**.
3. Rollen hinzufügen:
   - **Firebase Hosting Admin**
   - **API Keys Viewer**
   - → **Continue** → **Done**.
4. Den neuen Account anklicken → Reiter **Keys** → **Add key** → **Create new key** → **JSON** → **Create**. Eine `.json`-Datei wird heruntergeladen.
   - Diese Datei ist ein Passwort: nicht per Mail/Chat verschicken, nicht ins Repo legen.

### C2 · Als GitHub-Secret speichern
1. https://github.com/The-Falcon51/Faseela/settings/secrets/actions öffnen.
2. **New repository secret**.
   - Name: `FIREBASE_SERVICE_ACCOUNT`
   - Secret: den **kompletten Inhalt** der JSON-Datei einfügen (mit Texteditor öffnen, alles kopieren).
3. **Add secret**. Danach die JSON-Datei vom Rechner löschen.

### C3 · Deploy starten (erst nach B!)
1. https://github.com/The-Falcon51/Faseela/actions/workflows/ci.yml öffnen.
2. Rechts **Run workflow** → Branch **main** → Feld „confirm“: `DEPLOY` (Großbuchstaben) → **Run workflow**.
3. Warten bis `verify` und `deploy` grün sind (ca. 5 min).
4. https://gen-lang-client-0319369264.web.app öffnen, hart neu laden (Strg+Shift+R), Testphasen-Banner sichtbar, Anmelden und einen Baum öffnen.

Rückweg: Firebase Console → **Hosting** → Release-Liste → vorherige Version → **Rollback**.

Ohne `DEPLOY` oder auf einem anderen Branch wird nie veröffentlicht.

---

## D · Impressum: Postleitzahl und Ort

Im Impressum steht nur „Dirksenstr. 3, Deutschland“. Nach § 5 DDG gehört eine vollständige ladungsfähige Anschrift dazu.

1. Schreiben Sie mir: **PLZ und Ort** (z. B. „10178 Berlin“).
2. Ich trage es in alle drei Stellen ein (DE + AR), teste und lege es nach Ihrer Freigabe nach `main`.

Hinweis: Keine Rechtsberatung; bei Unsicherheit Impressum-Generator oder Anwalt.

---

## E · Supabase: Site-URL und Redirect-URLs

Ohne diese Einträge landen Bestätigungs- und Passwort-Links nach dem Klick auf einer falschen Seite.

1. Supabase-Dashboard → Projekt → **Authentication** → **URL Configuration**.
2. **Site URL**: `https://gen-lang-client-0319369264.web.app` (oder Ihre eigene Domain, falls vorhanden) → **Save**.
3. **Redirect URLs** → **Add URL**, nacheinander:
   - `https://gen-lang-client-0319369264.web.app/**`
   - `https://gen-lang-client-0319369264.firebaseapp.com/**`
   - `faseela://app/**` (für die Apps)
   - nur wenn Sie lokal testen: `http://localhost:8099/**`
   - eigene Domain zusätzlich: `https://<ihre-domain>/**`
4. **Save**.
5. Test: Neues Konto mit Test-Mail registrieren → Bestätigungslink anklicken → muss auf der Faseela-Seite landen.

---

## F · Alten Firebase-API-Key einschränken

Der Key steht in alten Git-Commits (öffentlich lesbar). Web-API-Keys sind keine Passwörter, sollten aber eingeschränkt sein.

1. https://console.cloud.google.com → Projekt **gen-lang-client-0319369264** → **APIs & Services** → **Credentials**.
2. Unter **API Keys** den Key anklicken, der mit `AIza…` beginnt (Browser key / auto created by Firebase).
3. **Application restrictions** → **Websites (HTTP referrers)** → **Add**:
   - `https://gen-lang-client-0319369264.web.app/*`
   - `https://gen-lang-client-0319369264.firebaseapp.com/*`
   - ggf. `https://<ihre-domain>/*`
4. **API restrictions** → **Restrict key** → nur APIs anhaken, die Sie nutzen. Die App nutzt Firebase heute **nur für Hosting** (Login und Daten laufen über Supabase), daher: alle Häkchen entfernen bis auf das Minimum, das Firebase vorschlägt, oder – einfacher und sicherer –:
   - Wenn Sie den Key gar nicht mehr nutzen: oben **Delete** bzw. **Disable**. Die aktuelle Web-App braucht ihn nicht mehr (`firebase-client.mjs` ist entfernt).
5. **Save**. Danach die Web-App kurz testen (Seite lädt, Anmelden geht).

Wenn der Key gelöscht ist, sage ich Ihnen, ob die zwei alten Funde in den Ausnahmen des Secret-Scans erfasst werden sollen.

---

## G · GitHub Actions prüfen

Beobachtung: Für Pull-Requests im Entwurfsstatus ist die CI zweimal nicht von selbst gestartet; ein Push auf `main` und „Ready for review“ haben sie dagegen gestartet.

1. https://github.com/The-Falcon51/Faseela/settings/actions öffnen.
2. **Actions permissions**: „Allow all actions and reusable workflows“ oder mindestens erlaubt für `actions/*`, `gitleaks/*`, `FirebaseExtended/*`.
3. **Workflow permissions**: „Read and write permissions“ ist **nicht** nötig; „Read repository contents“ reicht (die Datei setzt eigene Rechte).
4. Unter https://github.com/The-Falcon51/Faseela/actions links prüfen, dass Workflow **ci** nicht „disabled“ ist.
5. **Billing**: https://github.com/settings/billing → Actions-Minuten nicht aufgebraucht.

Bleibt es dabei, starte ich bei PRs die CI weiter von Hand; das ist unkritisch.

---

## H · Android auf echtem Gerät testen

Voraussetzung: Android Studio (aktuelle Version), Node 22, USB-Kabel.

1. Auf dem Handy: **Einstellungen** → **Über das Telefon** → 7× auf **Build-Nummer** tippen → zurück → **Entwickleroptionen** → **USB-Debugging** an.
2. Am Rechner im Projektordner:
   ```bash
   git pull
   npm ci
   npm run build:web && npm run sync
   npx cap sync android
   npx cap open android
   ```
3. In Android Studio oben das Handy auswählen → grüner **Run**-Pfeil.
4. Prüfen: App startet, Splash, Sprache AR/EN/DE wechseln, Anmelden, Baum öffnen, Zurück-Taste, Bilder (Dattelpalme zeigt Palmen).
5. Fehler? Screenshot + in Android Studio **Logcat** kopieren und mir schicken.

---

## I · iOS-Projekt auf einem Mac neu erzeugen

Im Repo liegt nur ein Platzhalter der Xcode-Projektdatei. Voraussetzung: Mac mit aktuellem Xcode, Node 22, Apple-Developer-Konto für echte Geräte/App Store.

```bash
git pull
npm ci
npm run build:web && npm run sync
mv ios ios.alt          # Sicherung der angepassten Dateien
npx cap add ios
npx cap sync ios
npx cap open ios
```

Danach:
1. Aus `ios.alt/App/App/` die angepassten Dateien zurückkopieren: `Info.plist`-Einträge (URL-Scheme `faseela`), `AppDelegate.swift`/`SceneDelegate.swift`, App-Icons/Splash. Bei Unsicherheit: Ordner `ios.alt` zippen und mir die Liste der Unterschiede (`diff -r ios.alt ios`) schicken – ich sage, was übernommen wird.
2. Xcode → Target **App** → **Signing & Capabilities** → Team wählen, Bundle-ID prüfen.
3. Simulator wählen → **Run**. Gleiche Prüfungen wie bei H.
4. Ordner `ios/` committen (ohne `ios.alt`) und pushen bzw. mir Bescheid geben.

---

## Was ich von Ihnen als Nächstes brauche

1. „Supabase-Integration ist aus“ (A)
2. „Live-Migration frei“ + Zeitfenster (B)
3. PLZ + Ort (D)

Quellen (abgerufen 04.12.2026): [Supabase GitHub integration](https://supabase.com/docs/guides/deployment/branching/github-integration), [action-hosting-deploy: Service Account](https://github.com/FirebaseExtended/action-hosting-deploy/blob/master/./docs/service-account.md), [Google Cloud: API-Key-Einschränkungen](https://docs.cloud.google.com/api-keys/docs/add-restrictions-api-keys), [Firebase: API keys](https://firebase.google.com/docs/projects/api-keys?hl=en).
