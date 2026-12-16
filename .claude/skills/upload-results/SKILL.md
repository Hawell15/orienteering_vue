---
name: upload-results
description: Import a results file (JSON or SportOrg HTML) from ~/Downloads as a competition on localhost, the same way the /parser/file_results upload form does. First syncs the local database from Railway production, then imports via bin/rails runner, walks the runner checks (file vs DB, new-runner merges, genders, ECN), and finally exports the checked competition as a database-structured JSON (CompetitionJsonExporter) for the manual upload on production; the original results file is never modified.
argument-hint: <file-name-in-Downloads> [info-file]
---

# Upload results from ~/Downloads

Arguments: `$ARGUMENTS` — name of the results file inside `~/Downloads` (a bare name like `results.json`, or a full path; a URL is also accepted and resolved to the file with the same name in `~/Downloads`). Optional.

Optional second argument: the competition info / regulation document in `~/Downloads` (PDF, Word, image), used for the competition details (Step 4) and ECN coefficients (Step 7).

Work through the steps in order. Do not skip the interactive steps. The whole flow runs on **localhost**: production is never written to by this command. Production gets the result at the end as a database-structured JSON export of the checked competition (Step 8) that the user uploads by hand on `https://www.baza-orientare.md/parser/file_results`. The original results file is never modified.

## Step 0 — Sync the local database from production (interactive, destructive for local data)

Everything after this step matches runners against the local DB, so it must be a fresh copy of production.

1. `railway whoami`. If it says `Unauthorized`, ask the user to run `! railway login` (interactive, opens the browser) and wait; never run it yourself.
2. Pull the dump:
   ```bash
   .claude/skills/upload-results/sync_db_from_prod.sh dump
   ```
   It writes `db_backups/prod_railway_<ts>.sql.gz` via `railway ssh -s Postgres` (`pg_dump` piped through gzip + base64) and verifies the gzip. Print the file and size.
3. Show the local counts (`bin/rails runner 'puts "competitions=#{Competition.count} results=#{Result.count} runners=#{Runner.count}"'`) and ask with one `AskUserQuestion`: **Replace the local DB with this prod dump?** — options `Replace` / `Skip (keep local)`. Mention that the current local DB is kept as `orienteering_vue_development_old_<ts>` and a gzip backup lands in `db_backups/`.
4. On `Replace`:
   ```bash
   .claude/skills/upload-results/sync_db_from_prod.sh restore db_backups/prod_railway_<ts>.sql.gz
   ```
   It backs up the local DB, restores the dump into `orienteering_vue_development_new`, prints the row counts, then swaps the databases by renaming (the dev server reconnects by itself). Print `local before` / `restored` / `local now` and the rollback command it ends with. If the restore errors, stop and show the error; the current local DB is untouched until the swap.
5. Dumps older than a week in `db_backups/` are the user's to clean; do not delete anything.

## Step 1 — Locate the file

The file is always in `~/Downloads`.

1. Resolve the file:
   - Bare name → `~/Downloads/<name>`.
   - Full path → use as is.
   - URL → take the last path segment as the name and look for it in `~/Downloads`.
   - No argument → pick the newest `.json` / `.html` file in `~/Downloads`:
     ```bash
     ls -t ~/Downloads/*.json ~/Downloads/*.html 2>/dev/null | head -1
     ```
     and confirm the pick with the user in the Step 2 question (show the file name in the question text).
2. **The extension must be `.json` or `.html`**: the parsers are chosen by matching the path against `json$` / `html$`. If the file has another extension (`.htm`, `.txt`, none), copy it into the scratchpad with the correct extension, sniffing the content when needed (starts with `{` or `[` → `.json`, contains `<html` / `<table` → `.html`). Otherwise use the file in place; do not copy it.
3. Print a short preview (file size, first lines) and, for JSON, the `title` / `date` keys. Stop if the file is missing, empty, or neither JSON nor HTML.

## Step 2 — Ask the course type (interactive, mandatory)

Ask in two rounds, the second only when needed:

1. `AskUserQuestion` with a single question, **Course type** — options: `Individual` / `Relay`. Put the competition title, date and result count in the question text.
2. Only if the answer is `Relay`, a second `AskUserQuestion` for **Relay type** — options: `Classic (3 legs)` / `Sprint (4 legs, 2M+2F)`. Never ask this for `Individual`.

Mapping to the app (this is exactly what `ParserController#file_results` / `#file_relay_results` do):
- Individual → `JsonParser` / `HtmlParser`.
- Relay → `RelayJsonParser` / `RelayHtmlParser` with `relay_type:` = `classic` | `sprint`.

## Step 3 — Import directly (rails runner)

Run from the project root. The parser bypasses HTTP and admin auth and writes to the local development database.

```bash
# Individual
bin/rails runner 'c = (ARGV[0] =~ /json$/ ? JsonParser : HtmlParser).new(ARGV[0]).convert; puts "competition_id=#{c.id} name=#{c.competition_name} date=#{c.date}"' -- "<file>"

# Relay
bin/rails runner 'c = (ARGV[0] =~ /json$/ ? RelayJsonParser : RelayHtmlParser).new(ARGV[0], relay_type: ARGV[1]).convert; puts "competition_id=#{c.id} name=#{c.competition_name} date=#{c.date}"' -- "<file>" <classic|sprint>
```

If the runner raises, report the exception class, message and the first few backtrace lines that point into `app/`. Do not retry blindly.

## Step 4 — Report and competition details (interactive, ask before editing)

One short message: what file, which course type / relay type, and the resulting competition link `http://localhost:3000/competitions/<id>` (or the error). Remember the resolved file path; Step 5 reuses it.

Then fix the competition fields the parser fills poorly (it stores the raw SportOrg description as `distance_type` and leaves `location` / `country` empty):

1. Read the current values: `bin/rails runner 'c = Competition.find(ARGV[0]); puts c.attributes.slice("competition_name", "date", "location", "country", "distance_type", "wre_id", "ecn").to_json' -- <id>`.
2. Read the info file if one was given (PDF: `Read` tool or `pypdf`; Word: `textutil -convert txt -stdout`; image: `Read`). Without one, propose from the results file alone and say so.
3. Propose, source in order: info file, results file, current value. `competition_name` = the official name; `date` = `YYYY-MM-DD`; `location` = locality, `country` = `Moldova` unless stated otherwise; `distance_type` = one of `Competition::DISTANCE_TYPES` (`Sprint`, `Medie`, `Lungă`, `Alegere`, `Knock-out Sprint`, `Labirint`, relays `Ștafetă clasică` / `Ștafetă sprint`, `Alta`), mapped from the file description (`короткая` → `Medie`, `Proba Sprint` → `Sprint`, `KO Sprint` → `Knock-out Sprint`, ...). `wre_id` only when the document gives one. `ecn` is decided in Step 7.
4. **Ask before editing**: one `AskUserQuestion` with a table `field | current | proposed | source`, options `Apply` / `Change something`. On `Change something` ask what to change (plain question) and show the table again.
5. Apply with `bin/rails runner 'Competition.find(ARGV[0]).update!(JSON.parse(ARGV[1]))' -- <id> '<json>'`, re-read the values and print `field | before | after`. Keep the applied values for the Step 8 checklist.

Also report two things the HTML parser silently drops, read straight from the `var race` JSON:
- **Disqualified / unranked entries** (`place` ≤ 0, `status_comment` = `descalificat`): the parser skips them. The user may want them added with place 0 and time 3599 (00:59:59), attached to the existing runner by id (look the runner up ignoring gender), through `ResultProcessor.new(runner_id:, group_id:, membership: <club>, place:, time:, category_id: Category::NO_CATEGORY_ID).add_result`.
- **Persons with more than one result** (e.g. a disqualified heat plus a timed final): the parser takes the *first* result per person, so a timed final can be lost when the disqualified one comes first. List such persons with both results and ask which to keep.
Groups whose name does not start with M/W (`~Open`, `~Kids`, `ZAZA`, ...) give every entrant gender nil and therefore a duplicate runner; see Step 6. If the user wants them in a separate competition, create it with the same `created_at` as the main one and move the groups (`Group#update!(competition_id:, group_name:)`), so the new-runners page of both shows the same window.

## Step 5 — Compare attached runners with the file (interactive)

The parser matches file entries to existing runners fuzzily (`RunnerMatching`: soundex, then Levenshtein ≥ 0.8, yob ±1), so an entry may land on a runner whose name/surname/yob differ from the file. Surface every such case and let the user confirm it.

1. Run the bundled script (individual competitions only; relay is not supported yet):
   ```bash
   bin/rails runner .claude/skills/upload-results/compare_runners.rb "<file>" <competition_id> > "<scratchpad>/compare_<competition_id>.json"
   ```
   It pairs each file result with the DB result by group + place, applies the same transliteration as `Runner.add_runner` (`RussianConversion` + titlecase), and reports per entry `status`: `exact`, `diff` (with `diffs` = subset of `runner_name`, `surname`, `yob`) or `missing` (no DB result found for that group/place).
   Column naming in this app: `runner_name` holds the **family name** and `surname` holds the **given name**.
2. Print the summary line (total / exact / diff / missing). `missing` entries are a parser problem; list them and continue.
3. If there are no `diff` entries, say so and skip to Step 6.
4. For every `diff` entry ask the user to confirm, using `AskUserQuestion` with **up to 4 runners per call** (one question each) until all are covered. Question text must show, on separate lines: group + place, the file entry (raw text and transliterated form, with yob), and the DB runner (id, name, yob, club, number of results). Highlight which fields differ. Options:
   - `Same person` — the DB runner is correct; keep the result as is.
   - `Different person` — the file entry should not be attached to this runner.
5. Save the decisions to `<scratchpad>/decisions_<competition_id>.json` as a list of `{ result_id, runner_id, group, place, file: {...}, decision }` and print a short table: how many confirmed, how many flagged as different, and the flagged ones with their names.

Do not change any data in this step. Entries flagged `Different person` are fixed by the user in the web UI (reattach the result to the right runner, or create one) before the export in Step 8, which carries the final attachment.

## Step 6 — New runners: suggest existing duplicates (report only, no questions)

`competitions/<id>/new_runners` lists runners created within 10 minutes of the competition's `created_at`. Each one may duplicate an existing runner the fuzzy matcher missed (different transliteration, missing yob, whitespace padding in the file, ...). The user merges them **in the web UI** on that page, because the merge modal lets them pick which attributes to keep. This step only prepares suggestions; do not ask questions and do not merge.

1. Run the bundled script:
   ```bash
   bin/rails runner .claude/skills/upload-results/find_new_runners.rb <competition_id> > "<scratchpad>/new_runners_<competition_id>.json"
   ```
   For every new runner it returns up to 3 candidates from the rest of the table (gender is ignored on purpose, since runners created from gender-less groups have no gender): Levenshtein similarity on name+surname ≥ 0.55 (also tried with name/surname swapped), with a penalty when the yob gap is more than 2 years. Names are squished before comparing; `padded_name: true` marks a new runner whose stored name contains padding whitespace from the file.
2. If there are no new runners, say so and skip to Step 7.
3. Print a suggestion table for the user to work through at `http://localhost:3000/competitions/<competition_id>/new_runners`, one row per new runner:
   - new runner: id, name, yob, club, note when the name is padded;
   - suggested target: the best candidate as `#<id> name yob, club, N results, similarity`, labelled **likely** when similarity ≥ 0.8 and yob gap ≤ 1, **possible** when similarity ≥ 0.65, otherwise **no good candidate** (still list the top candidate for reference);
   - in the UI the target is chosen in the row's select, so give the target's full name exactly as stored.
4. **Print this table in the chat before moving to Step 7.** The user reads it while merging in the UI; do not fold it into a later message or skip it. End the step by linking the page. No decisions file is needed.

## Step 6b — Gender for new runners created without one (interactive)

Runners created from groups whose name does not start with M/W (`PC`, `Open`, `Kids`, mixed `MW` relay legs...) have `gender` nil. Fix that here, in the chat, instead of leaving it to the UI.

1. List the new runners of this competition with `gender: nil` (ids come from the Step 6 output).
2. Guess the gender from the given name (`surname` column): Romanian/Russian conventions — names ending in `-a`/`-ia` are usually W (Ecaterina, Polina, Xenia, Mira, Leia, Andreea), the rest M (Nicolai, Alexandr, Kirill, Veaceslav, Nichita, Alexsei). Ambiguous or unisex forms (e.g. `Nicoli`) are flagged as a guess.
3. Ask with one `AskUserQuestion`: show two lines, `M:` and `W:`, each with `#id Name Surname (yob)`, options `Apply all` / `Apply with corrections`. On `Apply with corrections`, ask a second multi-select question listing the entries to flip (M↔W), 4 per call when there are many.
4. Apply with one `bin/rails runner` update in a transaction and print the per-runner outcome plus the count still nil (should be 0).

## Step 7 — ECN? (interactive)

Ask with `AskUserQuestion`, one question, **Is this an ECN competition?** — options: `Yes, ECN` / `No`. Show the competition name and date in the question text.

### `No`
Do nothing. Leave `ecn` false, do not touch groups, and continue to the next step.

### `Yes, ECN`
The user then provides the competition regulation document (a file name in `~/Downloads`, PDF or Word, with no fixed structure). If they have not named it yet, ask for it with one plain question.

1. **Extract text** from the document:
   - PDF: use the `Read` tool on the file (it renders PDF pages), or `python3 -c 'import pypdf,sys; print("\n".join(p.extract_text() for p in pypdf.PdfReader(sys.argv[1]).pages))' "<file>"`.
   - Word (`.docx` / `.doc`): `textutil -convert txt -stdout "<file>"`.
   - If the coefficient table does not survive text extraction (empty or scrambled columns), fall back to reading the PDF visually with `Read` and transcribe the table.
2. **Find the ECN coefficients.** Look for a table or list that pairs group names (`M21`, `W-16`, `Ж-12`, `МА`, `M35`, `M/W Elite`...) with a coefficient (a number, typically 0.5–2.5, under a heading mentioning ECN, coeficient, points, punctaj, коэффициент). The document may give one coefficient for several groups on one line (`M/W14` = both `M14` and `W14`), or per gender/age ranges; expand those to one value per group. A multi-event regulation (e.g. Sprint, Knock-Out Sprint, Sprint-Ștafeta) has one table per event under `Proba <name>`; pick the table of the event that was imported and say which one you picked.
   **National Championship rule.** When the competition is a National Championship (Campionatul Republicii Moldova / CRM), the groups listed under the `Campionat` section get the document coefficient **× 1.5**. Groups under `Complementar` (and any other non-championship section) keep the document value as is. For any other competition no multiplier is applied. Decide from the competition name and the regulation title; when unsure whether it is a championship, ask in the confirmation question of point 4 rather than guessing. A header note such as `(2xECN)` is not a multiplier: it means the event has that many ECN distances (e.g. Sprint and Knock-Out Sprint), each with its own coefficient table and each imported as its own competition. Use it only as a hint for how many `Proba` tables to expect. Always show the document value and the applied value side by side.
3. **Map document groups to DB groups.** Get the stored names with
   ```bash
   bin/rails runner 'puts Competition.find(ARGV[0]).groups.order(:group_name).pluck(:group_name, :id).map { |n, i| "#{n} (#{i})" }' -- <competition_id>
   ```
   and normalise document names the way `Group.normalize_group_name` does: upper-case, strip spaces, `М`→`M`, `Ж`→`W`. Match case-insensitively and ignoring `-`. A DB group with no coefficient in the document gets none (stays 0, no points). A document group with no DB group is reported, not invented.
4. **Confirm the mapping** with one `AskUserQuestion`: show the full table `DB group → coefficient (document label)` plus unmatched entries on both sides, options `Apply` / `Something is wrong`. On `Something is wrong`, ask the user what to correct, fix the mapping and show it again.
5. **Apply** by writing the mapping to `<scratchpad>/ecn_<competition_id>.json` as `{ "<DB group_name>": <coefficient>, ... }` and running the bundled script for the event type:
   - **Normal race (time-based points)** — sets `ecn: true`, updates each group's `ecn_coeficient` and computes points with `EcnProcessor` (`coef × winner_time / time × 100`) in one transaction:
     ```bash
     bin/rails runner .claude/skills/upload-results/set_ecn.rb <competition_id> "<scratchpad>/ecn_<competition_id>.json"
     ```
   - **Knock-Out Sprint — first fix the distance type.** The HTML parser stores the raw SportOrg description (e.g. `Campionatul Republicii Moldova<br>\nProba KO Sprint<br>`). Set it to the canonical value so `Competition#knockout?` is true and the app picks `KnockoutGroupCategoriesProcessor` (sports categories by final place, "Tabelul 3") instead of the time-based one:
     ```bash
     bin/rails runner 'Competition.find(ARGV[0]).update!(distance_type: "Knock-out Sprint")' -- <competition_id>
     ```
   - **Knock-Out Sprint (fixed points per final place)** — the ECN regulation gives KO finalists fixed points: place 1 = X, 2 = X-20, 3 = X-40, 4 = X-50, 5 = X-60, 6 = X-70, anyone eliminated in quarters/semis = 0, where X = coefficient × 100 (the coefficient already carrying the championship × 1.5). Tied places get the same points. Do **not** run `EcnProcessor` for a KO competition. Dry-run first, show the table, then apply:
     ```bash
     bin/rails runner .claude/skills/upload-results/set_ecn_ko.rb <competition_id> "<scratchpad>/ecn_<competition_id>.json"           # dry run
     bin/rails runner .claude/skills/upload-results/set_ecn_ko.rb <competition_id> "<scratchpad>/ecn_<competition_id>.json" --apply
     ```
     Warning to pass on to the user: saving coefficients for that competition in the web UI re-runs `EcnProcessor` over all its groups and would overwrite the fixed KO points with time-based ones.
   Both scripts refuse unknown group names and print the per-group outcome.
6. Report the per-group table and link `http://localhost:3000/competitions/<competition_id>`.

**ECN regulation summary** (from the federation rules, for reference when a document is unclear): each category gets a coefficient 0.1–2.0; M/W21E (or A if no E) = 2.0, M/W20 = 1.9, M/W18 = 1.8 (1.9 when there is no M/W20); without M/W21, M/WA = 2.0. National Championship final-stage categories and categories with a WRE course get the 1.5 championship bonus (applied as × 1.5 per the user's decision; the text literally says "se adaugă", add). Groups the user names as non-ECN (e.g. a KO "Final B" group) get no coefficient.

## Step 8 — Export the competition as JSON for the manual production upload

Everything done above lives in the local DB. Production gets the same state by uploading a JSON export of the local competition, written by `CompetitionJsonExporter` and imported by `CompetitionJsonParser` on `parser/file_results` (the controller detects the format by its `"format": "baza-orientare/competition"` marker). The export mirrors the database: competition fields (name, date, location, country, distance type, wre_id, `ecn`), groups with `ecn_coeficient` / `rang` / `clasa`, every result with place, time, `category_id`, `status`, `ecn_points`, `wre_points` and club, and the runner each result is attached to (`id`, `wre_id`, names, yob, gender, club). The original results file is not touched.

On production the parser attaches each result by the runner **id** when that id still names the same person (same names, compatible yob), otherwise by `wre_id` / name checksum / fuzzy match through `Runner.add_runner`, and creates the runner from the exported attributes when nothing matches. Since the local DB is a fresh copy of production (Step 0), ids of existing runners are the same on both sides; runners created by this import are the ones production will create.

1. Ask the user whether they finished merging on `http://localhost:3000/competitions/<id>/new_runners` and fixing any `Different person` entries from Step 5 (one `AskUserQuestion`: `Done, export` / `Not yet`). Do not export before that, since the file carries the final runner of each result.
2. Run:
   ```bash
   bin/rails runner .claude/skills/upload-results/export_competition_json.rb <competition_id> ~/Downloads/competition_<competition_id>.json
   ```
   It writes the file and prints a summary (competition fields, per-group coefficient and result count, totals of results with ECN points / with a category) plus the **new runners** (created within 10 minutes of the competition) that production will create or match.
3. Print the summary and the new-runners list in the chat, and the upload instruction: `https://www.baza-orientare.md/parser/file_results`, course type **Individual**, file `competition_<id>.json`. Re-uploading the same file is safe (existing results are found by membership + group, not duplicated).
4. Print the short **production checklist** of what the export does *not* carry:
   - groups moved to a separate competition (Step 4) need their own export (`export_competition_json.rb <other_id> ...`);
   - after the upload, open the production new-runners page of the competition and check the runners it created against the list from point 3 (the fuzzy matcher there may attach one of them to an existing runner the local merge did not pick);
   - the competition's categories / rang, if they were computed locally through the UI, are carried as `rang` and `category_id`; if they were not computed locally, run them on production as usual.
   Fields, ECN flag, coefficients, points, genders (Step 6b), disqualified results added by hand and merges (Step 6) are all in the file and need no manual work.
5. The export refuses relay competitions (`CompetitionJsonExporter` raises for relay distance types); see the relay section below.

## Relay files (Ștafetă) — what differs

- **Mixed files.** A relay export often also carries individual complementary groups (`~Kids`, `Open`, `Open Tehnic`). Split it into two HTML copies in the scratchpad before importing: keep the `var race = ` JSON but filter `groups` / `persons` / `results` per file, and import the relay copy with `RelayHtmlParser` and the complementary copy with `HtmlParser`. Rename groups while filtering: `~Kids` → `Kids`, `MW Elite` → `MWElite` (the relay parser keeps only the first word of a group name, so `MW Elite` would become `MW`). Make sure the JSON contains no `;` (the parser splits on it).
- **Missing title/date.** SportOrg relay exports may leave `data.title` / `data.start_datetime` empty, which crashes the parser. Patch them in the copies (title from the page `<h2>`, date from the file name) and set `data.description` to the distance type you want stored for the individual copy.
- **Leg structure.** Bibs are `LTTT` (leg, team). The parser now takes each group's own leg count (3-leg elite, 4-leg youth can coexist) and orders legs by bib when the export has no `order` key. Legs count when their status is 1 or 16 (16 = marked by the organiser but still ranked) and they have a place and a time; teams with a disqualified / missing-punch leg (status 4) are skipped entirely (user decision 2026-10-15); list them in the report.
- **Mixed `MW` groups** give legs no gender; matching then ignores gender, so women are attached to their existing runners. New runners created from such groups have `gender` nil — say so, they need it set in the UI.
- Step 5 (`compare_runners.rb`) does not support relays; skip it and rely on Step 6.
- Step 8 (`export_competition_json.rb`) does not support relays either: relay results live in `relay_results`, which the exporter does not read. Upload the relay copy of the HTML on production as before and apply the competition fields / ECN by hand there; export only the complementary individual competition.
- Relay categories rang: 12 runners from the best teams of the group (best 4 teams of a 3-leg group, best 3 of a 4-leg group).
- So far no relay has been ECN; still ask.

<!-- Next steps will be added here. -->
