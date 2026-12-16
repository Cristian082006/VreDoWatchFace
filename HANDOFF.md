# VreDo Watch Face — Handoff

Repo: https://github.com/Cristian082006/VreDoWatchFace (branch `master`, `gh-pages` = settings page)
Target: Garmin fenix847mm (Fenix 8 47mm; also builds for fenix7). SDK: ConnectIQ 9.3.0 (mac) at `~/Library/Application Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262`

## Build commands
```bash
export JAVA_HOME=/opt/homebrew/opt/openjdk PATH=/opt/homebrew/opt/openjdk/bin:$PATH
SDK=~/Library/Application\ Support/Garmin/ConnectIQ/Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262
# debug (simulator / sideload)
$SDK/bin/monkeyc -d fenix847mm -f monkey.jungle -o /tmp/VreDoDev.prg -y ~/.garmin-keys/vredo_key.der -w
# release for dashboard (Fenix 8 only: copy repo to /tmp/VreDoStore, delete fenix7 product line from manifest.xml)
$SDK/bin/monkeyc -r -e -f monkey.jungle -o /private/tmp/VreDo-fenix8-release.iq -y ~/.garmin-keys/vredo_key.der -w
```
Developer key (persistent): `~/.garmin-keys/vredo_key.der` (+ `.pem`). NEVER regenerate — updates to the published app require the same key. App ID: `201c0cb7-2566-4cc4-9efd-4c3b408730ee` (manifest.xml).

## Simulator
- Start: `SDK/bin/ConnectIQ.app/Contents/MacOS/simulator` (via background process, with `caffeinate` so the display doesn't sleep). Only the FIRST `monkeydo` after a simulator start runs the app — restart the simulator between runs.
- Run: `$SDK/bin/monkeydo /tmp/VreDoDev.prg fenix847mm`

## Features (all implemented & tested)
- 2 styles: Analog / Digital (`resources/configs/watchface.xml` styles; property `showDigitalTime`).
- Top slots: the right column is placed dynamically after the temperature/"upd" block (`mCenterTextRight` set in `drawWeatherCenter`) and centred in the remaining width; each column is centred in its half of the dial (`x = 340` for the right, `114` for the left), with the bands still pushing a long value inwards. Both columns shrink the font to the room they have, so long values never run into that text or off the dial.
- 10 complication slots (6 bottom + 4 top), editable on-watch (Data menu = native types from watchface.xml; tap a slot = custom 48-option menu in VreDoWatchFaceApp.mc) AND in Connect IQ phone settings (`resources/settings/settings.xml`, 10 lists, values 0–47). Lists are kept in sync (watch menu = settings.xml entries).
- 48 metrics with unique icons (kinds 0–56 in drawMetricIcon; 41 = umbrella for rain chance, 50 = partly cloudy for cloud cover, 56 = storm bolt, and the rain chance follows the announced kind): steps, HR, elevation, calories, active min, battery, temp, low/high, rain chance, wind, humidity, day of week, next event, notifications, distance, floors, etc. VO2max = text + small "vo2max" label, no icon. Ski/Swim distance slots (46/47) show **today's** distance per sport: `UserProfile.getUserActivityHistory()` is iterated once every 5 min and the distances of the activities started since local midnight are added (alpine/cross-country skiing + snowboarding; swimming). Connect IQ has no "Totals" API, so only the activities the device still keeps count; "--" when today has none.
- Rain chance: Garmin's `precipitationChance` counts every kind of precipitation, snow and sleet included, so the slot is a precipitation chance: current conditions → hourly (next entry with a value, then any entry) → daily. The icon follows the kind the same `WeatherClass.decide()` result announces (rain drop, snowflake, sleet, hail, storm bolt), falling back to the precipitation forecast's kind and only then to the slot's own icon (umbrella 41), so a snow chance never sat behind a bolt and the two weather slots can never disagree. The separate `precipChanceIsSnow()` probe is gone. For a chance-only condition without a number, `WeatherClass.decide()` takes the nearest percentage any hour or day carries; no other case invents one — a missing figure stays missing and the slot prints the sky instead ("Cloudy"), or `--%` when even that is unknown. It used to answer **100** whenever precipitation was falling, which is what turned an old observation into "Rain now · 100%": that number came from the watch, not from Garmin, and is gone.
- Stale observations: Garmin hands over the last observation its provider stored, so `WeatherClass.STALE_SECONDS` (90 min) decides how much it may still say (`observationIsStale()` passes `:stale` in the `decide()` record). An observation that contradicts itself — a condition announcing precipitation with a percentage of **0** — is degraded the same way inside `decide()`, since one of the two numbers is wrong and "Rain now · 0 %" cannot be shown side by side. A fresh one may announce "now"/"soon" and carry the percentage; a stale one may still name the **sky** ("Cloudy", "Clear", "Fog") but never a precipitation that may already be over — the hours and the days answer instead, since they carry their own `forecastTime`. Tempting bug to remember: without that guard an 11:00 shower keeps the slot at "Rain now" all afternoon.
- Thresholds (`WeatherClass`): `CHANCE_MIN` 30 (a "chance of…" condition needs it) and
  `RAIN_LIKELY` **30** as well — a plain percentage counts from 30 %, so a day the provider calls
  "cloudy, 33 %" is announced as rain, which is what the forecast app on the phone shows. It used
  to be 50, and days in the 30–49 band were silently dropped ("Cloudy" on the wrist while Garmin
  Connect showed rain). An announced hour or **day owns the percentage beside it**: the figure and
  the "in 5d" always describe the same event.
- An hour or day entry that announces precipitation **with a chance of 0** is not a forecast of
  anything either (`entryKind()` returns null for it), same contradiction as the observation: it
  used to win the window and print "0 %" under a "Rain in 1h". When nothing qualifies at all, the
  precipitation slot names the sky — from the observation, or, if that may not speak, from the
  nearest hour — instead of sitting empty with a number beside it.
- The small text next to the rain-chance percentage (`rainAtText()`) is the hour of the same forecast entry, or "now"/"soon" when the percentage belongs to this moment (neither has an hour), and is hidden in the slot / shown as `--:--` in the detail panel only when nothing is known.
- Weather: Garmin Weather (1-min cache refresh in `refreshWeather`, which also caches the hourly/daily forecasts; retried every 5 s while no data has arrived), rain chance falls back to the nearest hourly value, "upd" shows Garmin's `observationTime`, plus optional OpenWeatherMap via web settings page (https://cristian082006.github.io/VreDoWatchFace/settings.html) — phone fetches OWM, saves `owmTemp`/`owmPlace`/etc to Properties; watch uses them when `weatherSource=1`.
- Precip forecast: current → hourly 48h → daily up to 14 days; label Rain/Snow/Sleet/Hail/FrzRain + "acum"/"in Xh"/"in Xz".
- Location: OWM place → GPS + local DB (`resources/strings/locations.xml`, 3028 UATs, incremental time-budgeted scan in `nearestRomanianCity`, 150 ms/redraw) if in Romania → Garmin `observationLocationName` → coordinates. Abroad: Garmin weather name (city-level).
- "upd HH:MM" small text under current temperature = last weather update time.
- Big weather block: condition icon, then today's high and low centred one under the other (a short dash between them) right after the icon (3 px) and 2 px before the current temperature, then the temperature itself; the pair comes from `todayLowHigh()` (same source as the low/high slot, widened by the current temperature). Font mMetricFonts[5] (20 px), dim grey `0xC3C9CF` (text colour in low-power mode).
- Low/High pair: `lowHighText()` renders the two numbers, and a pair whose two numbers would look identical is printed once (`2°`), since no real day has the same minimum and maximum. `tomorrowLowHigh()` finds tomorrow's daily entry by the calendar day it covers instead of its place in the list (falling back to the second entry when the provider sends no times) and, if that pair is missing or degenerate, takes the coldest and warmest hourly entry of that same day.
- Low/High tomorrow slot: a **TMR** stands in front of the pair, one font step larger than the small text after a value (`subtitleFontFor`), so the slot reads as tomorrow's pair and not as today's.
- Battery and Body Battery icons: 14 px wide (12 px body + 2 px cap), the room a slot keeps for its icon, and 15 px tall; the battery shows a charge mark filling the body, Body Battery a bolt filling the same body, so the two read apart at icon size (v1.7.22). Icon-to-value gap is 2 px.
- Rain chance slot: the hour the precipitation is expected (`mRainAt`, the hour of the same forecast entry as the percentage) rides on the same line, right of the value, in the 16 px small font, instead of a line below. `drawPackedMetricWithFont` / `drawPackedWeatherDetail` take a `subtitlePlace` flag (0 under, 1 after for metric 8, -1 in front for metric 47) and the group is centered with that extra width; the precip-forecast slot (33) keeps its subtitle under the value.
- Bottom rows are laid out as one block: `drawBottomMetrics` measures the icon, value and small text of every slot in the row, then places them with `BOTTOM_SLOT_GAP` (12 px) between them, each icon taking the width it really paints (`iconBoxWidth`, 11-26 px) instead of a fixed 14 px box that made neighbours look glued, centred on the dial (227) and kept inside `bottomRowLimits()` — the limits imposed by the dial numerals standing at that height (4 and 8 for the lower rows), so three slots never look lopsided when one value is longer, and no value is ever read together with a numeral. No value changes font size for this. Native Data-menu complications keep their own drawable.
- Bottom rows: each slot may use the space up to the middle of the empty room towards its nearest filled neighbour minus `BOTTOM_SLOT_GAP` (9 px), or the display edge when there is none, so two long values never look like one; values stay centred in their third and only move when they would cross that line. Applies to the native Data-menu complications too.
- Version on screen (under date): `APP_VERSION` const in VreDoWatchFaceView.mc:17 — **bump manually every release** (currently v1.7.32).
- Recovery time: hours if >= 120 min (values > 5000 treated as seconds).
- Race predictors shown in minutes. Weekly run/bike in km. Sunrise/sunset, pace predictors, golf, forecast 1-3 day, current-temp removed from Data menu; single "blank" (INVALID) entry at top of each slot list.

## Unit tests (WeatherClass)

`tests/` holds a Monkey C unit-test build for the one decision both weather slots share:

- `tests/DecisionTests.mc` — a `module DecisionTests` with three `(:test)` functions (helpers must be
  module functions, not class methods, or the generated harness cannot find them):
  `testEveryCondition` runs the full matrix (every Garmin condition × percentage × stale × 5 hour
  shapes × 4 day shapes, 15 680 cases), `testRandomForecasts` fuzzes 4 000 generated observations and
  forecast lists, `testReportedOnTheWrist` keeps the two bugs seen on the wrist as regressions.
  The invariants checked: the percentage is never invented (it must exist in the inputs), a degraded
  observation (stale, or announcing precipitation with 0 %) never says "now"/"soon", the hour belongs
  to the entry the percentage came from, days are only announced when no hour qualified, `kind` and
  `whenLabel` always agree, and `decide()` is deterministic.
- `tests/monkey-test.jungle` + `tests/manifest-test.xml` — a separate test build that compiles the
  **real** `../source` (so it cannot drift from the app) plus `tests/`. Never used by the app build.
- `./tests/run-tests.sh` — builds it, restarts the simulator, runs it, prints the RESULTS block.
  `monkeydo -t` exits 1 whether the tests pass or fail, so the verdict is the RESULTS block.

The same `WeatherClass.mc` file ships in MultiData; a change here should be copied there and the
suite re-run against this copy.

## Store materials
`/private/tmp/vredo_store/`: `screenshot_analog_454.jpg` (36 KB), `screenshot_digital_454.jpg` (36 KB), `cover_1080.jpg` (111 KB) — all < 150 KB; `description.txt`; `settings.html`.
Dashboard: Add New App → upload `/private/tmp/VreDo-fenix8-release.iq`, images from vredo_store, description from description.txt, additional info link = settings page URL.

## Known limitations
- `Toybox.Networking` is NOT available in watchface app type — no HTTP from the watch; OWM only via the web settings page on the phone.
- Location DB covers Romania UAT seats only; abroad = Garmin city name.

## REGULA DE RELEASE (obligatoriu)
La fiecare release nou: incrementează `APP_VERSION` în `source/VreDoWatchFaceView.mc:17` (apare mic sub data pe ceas) și anunță utilizatorul de versiunea nouă. Apoi rebuild dev + release și commit+push (inclusiv `releases/VreDo-fenix8-release.iq`).
