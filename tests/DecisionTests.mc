using Toybox.Application;
using Toybox.System;
using Toybox.Math;
using Toybox.Lang;
using Toybox.Test;
using Toybox.WatchUi;
using Toybox.Weather as Weather;

// Minimal app shell: the unit-test runner needs an entry class, it never shows the view.
class TestApp extends Application.AppBase {
    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        return [new TestView()];
    }
}

class TestView extends WatchUi.View {
    function initialize() {
        View.initialize();
    }

    function onUpdate(dc) {
        dc.setColor(0x000000, 0x000000);
        dc.clear();
    }
}

// Randomized and exhaustive checks of WeatherClass.decide(): every invariant the two weather
// slots rely on, over thousands of generated observations, hour and day lists.
module DecisionTests {

    const WINDOW = 12;

    function fallingConditions() {
        return [Weather.CONDITION_RAIN, Weather.CONDITION_LIGHT_RAIN, Weather.CONDITION_HEAVY_RAIN,
                Weather.CONDITION_SHOWERS, Weather.CONDITION_LIGHT_SHOWERS, Weather.CONDITION_HEAVY_SHOWERS,
                Weather.CONDITION_SCATTERED_SHOWERS, Weather.CONDITION_DRIZZLE,
                Weather.CONDITION_UNKNOWN_PRECIPITATION, Weather.CONDITION_THUNDERSTORMS,
                Weather.CONDITION_SCATTERED_THUNDERSTORMS, Weather.CONDITION_SNOW,
                Weather.CONDITION_LIGHT_SNOW, Weather.CONDITION_HEAVY_SNOW, Weather.CONDITION_FLURRIES,
                Weather.CONDITION_RAIN_SNOW, Weather.CONDITION_LIGHT_RAIN_SNOW, Weather.CONDITION_HEAVY_RAIN_SNOW,
                Weather.CONDITION_WINTRY_MIX, Weather.CONDITION_FREEZING_RAIN, Weather.CONDITION_SLEET,
                Weather.CONDITION_ICE, Weather.CONDITION_ICE_SNOW, Weather.CONDITION_HAIL,
                Weather.CONDITION_TORNADO, Weather.CONDITION_HURRICANE, Weather.CONDITION_TROPICAL_STORM];
    }

    function chanceConditions() {
        return [Weather.CONDITION_CHANCE_OF_SHOWERS, Weather.CONDITION_CHANCE_OF_THUNDERSTORMS,
                Weather.CONDITION_CHANCE_OF_SNOW, Weather.CONDITION_CHANCE_OF_RAIN_SNOW,
                Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN, Weather.CONDITION_CLOUDY_CHANCE_OF_SNOW,
                Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN_SNOW];
    }

    function dryConditions() {
        return [Weather.CONDITION_CLEAR, Weather.CONDITION_FAIR, Weather.CONDITION_MOSTLY_CLEAR,
                Weather.CONDITION_PARTLY_CLEAR, Weather.CONDITION_PARTLY_CLOUDY, Weather.CONDITION_CLOUDY,
                Weather.CONDITION_MOSTLY_CLOUDY, Weather.CONDITION_THIN_CLOUDS, Weather.CONDITION_FOG,
                Weather.CONDITION_MIST, Weather.CONDITION_HAZE, Weather.CONDITION_WINDY,
                Weather.CONDITION_SQUALL, Weather.CONDITION_DUST];
    }

    function allConditions() {
        var all = [];
        all.addAll(fallingConditions());
        all.addAll(chanceConditions());
        all.addAll(dryConditions());
        all.add(null);
        return all;
    }

    // The observation is "degraded" (may not speak about this minute) exactly when decide()
    // treats it that way: flagged stale, or announcing precipitation together with 0 %.
    function degraded(condition, chance, stale) {
        if (stale) { return true; }
        if (chance == null || chance > 0) { return false; }
        return WeatherClass.falling(condition) || WeatherClass.chanceOnly(condition);
    }

    // One place that reports a failed invariant with the case that produced it.
    function check(condition, message) {
        if (condition) { return true; }
        System.println("FAILED " + message);
        Test.assert(false);
        return false;
    }

    function startsWith(s, prefix) {
        return s.length() >= prefix.length() && s.substring(0, prefix.length()).equals(prefix);
    }

    function endsWith(s, suffix) {
        if (s.length() < suffix.length()) { return false; }
        return s.substring(s.length() - suffix.length(), s.length()).equals(suffix);
    }

    function hasValue(values, needle) {
        for (var i = 0; i < values.size(); i += 1) {
            if (values[i] != null && values[i].equals(needle)) { return true; }
        }
        return false;
    }

    // Every invariant of one decision, checked against the inputs it came from.
    function checkDecision(tag, current, hours, days, r) {
        var condition = current == null ? null : current[:c];
        var chanceNow = current == null ? null : current[:p];
        var stale = current != null && current[:stale] == true;
        var off = degraded(condition, chanceNow, stale);

        var chance = r[:chance];
        var hour = r[:hour];
        var kind = r[:kind];
        var whenLabel = r[:whenLabel];
        var when = r[:when];

        // ---- the shape of every field
        check(chance == null || (chance >= 0 && chance <= 100), tag + ": chance out of range " + chance);
        check(when == null || when.equals("now") || when.equals("soon") ||
                    startsWith(when, "in ") && (endsWith(when, "h") || endsWith(when, "d")), tag + ": bad when '" + when + "'");
        check(kind == null || WeatherClass.isPrecipLabel(kind), tag + ": kind is not precipitation '" + kind + "'");
        if (kind != null) {
            check(whenLabel != null && whenLabel.equals(kind), tag + ": kind and whenLabel disagree");
            check(when != null, tag + ": a kind was announced without any moment");
        }

        // ---- "soon" only ever comes from the observation, so a degraded one may not say it
        if (when != null && when.equals("soon")) {
            check(!off, tag + ": degraded observation said soon");
        }
        // ---- "now" with no hour can only come from the observation, or from an hour entry
        //      closer than an hour that carries no percentage of its own
        if (when != null && when.equals("now") && hour == null) {
            var fromHour = false;
            for (var a = 0; a < hours.size(); a += 1) {
                var ta = hours[a][:t];
                if (ta == null || ta <= 0 || ta >= 3600) { continue; }
                if (WeatherClass.entryKind(hours[a][:c], hours[a][:p]) != null) { fromHour = true; }
            }
            check(!off || fromHour, tag + ": degraded observation announced 'now'");
        }

        // ---- the percentage is never invented: it must exist in the inputs
        if (chance != null) {
            var known = false;
            if (!off && chanceNow != null && chance == chanceNow) { known = true; }
            for (var i = 0; i < hours.size(); i += 1) {
                if (hours[i][:p] != null && chance == hours[i][:p]) { known = true; }
            }
            for (var j = 0; j < days.size(); j += 1) {
                if (days[j][:p] != null && chance == days[j][:p]) { known = true; }
            }
            check(known, tag + ": chance " + chance + " was not in the inputs");
        }

        // ---- a fresh, usable observation that is falling now owns the answer
        if (!off && WeatherClass.falling(condition)) {
            check(kind != null && whenLabel != null && whenLabel.equals(WeatherClass.label(condition)), tag + ": falling now did not label the slot");
            check(when != null && when.equals("now"), tag + ": falling now is not 'now'");
            check(chance == null || chance == chanceNow, tag + ": falling now changed the percentage");
        }

        // ---- the hour, when there is one, belongs to the entry and the percentage beside it
        if (hour != null) {
            var found = -1;
            for (var k = 0; k < hours.size(); k += 1) {
                if (hours[k][:h] != null && hours[k][:h].equals(hour)) { found = k; break; }
            }
            check(found >= 0, tag + ": hour '" + hour + "' is not an input hour");
            var e = hours[found];
            check(e[:t] != null && e[:t] > 0 && e[:t] <= WINDOW * 3600, tag + ": hour outside the window");
            check(e[:p] != null && chance == e[:p], tag + ": percentage and hour come from different entries");
            check(WeatherClass.entryKind(e[:c], e[:p]) != null, tag + ": hour without a qualifying entry");
            for (var m = 0; m < found; m += 1) {
                if (hours[m][:t] == null || hours[m][:t] <= 0 || hours[m][:t] > WINDOW * 3600) { continue; }
                check(WeatherClass.entryKind(hours[m][:c], hours[m][:p]) == null, tag + ": a later hour was chosen over an earlier qualifying one");
            }
        }

        // ---- a day is only announced when no hour in the window qualified
        if (when != null && endsWith(when, "d")) {
            var anyHour = false;
            for (var n = 0; n < hours.size(); n += 1) {
                if (hours[n][:t] == null || hours[n][:t] <= 0 || hours[n][:t] > WINDOW * 3600) { continue; }
                if (WeatherClass.entryKind(hours[n][:c], hours[n][:p]) != null) { anyHour = true; }
            }
            check(!anyHour, tag + ": announced a day although an hour qualified");
            check(!off || kind == null, tag + ": degraded observation announced a day for itself");
        }

        // ---- a dry, unannounced observation still describes the sky
        if (!off && when == null && whenLabel != null) {
            check(WeatherClass.label(condition) == null || whenLabel.equals(WeatherClass.label(condition)), tag + ": sky label changed");
        }

        // ---- decide() is a pure function of its inputs
        var again = WeatherClass.decide(current, hours, days, WINDOW);
        check(again[:chance] == chance || (again[:chance] != null && chance != null && again[:chance] == chance), tag + ": not deterministic (chance)");
        check((again[:when] == null && when == null) ||
                    (again[:when] != null && when != null && again[:when].equals(when)), tag + ": not deterministic (when)");
        return true;
    }

    // ---- 1. the whole matrix: every condition x percentage x staleness x forecast shapes
    (:test)
    function testEveryCondition(logger as Test.Logger) {
        var conditions = allConditions();
        var chances = [null, 0, 10, 30, 49, 50, 70, 100];
        var stales = [false, true];
        var checked = 0;

        var hourSets = [
            [],
            [{:t => 3600, :c => Weather.CONDITION_CLOUDY, :p => 0, :h => "01:00"},
             {:t => 7200, :c => Weather.CONDITION_CLOUDY, :p => 10, :h => "02:00"}],
            [{:t => 10800, :c => Weather.CONDITION_RAIN, :p => 70, :h => "03:00"},
             {:t => 14400, :c => Weather.CONDITION_CLOUDY, :p => 20, :h => "04:00"}],
            [{:t => 72000, :c => Weather.CONDITION_RAIN, :p => 90, :h => "20:00"}],
            [{:t => -3600, :c => Weather.CONDITION_RAIN, :p => 90, :h => "-1:00"},
             {:t => 1800, :c => Weather.CONDITION_CHANCE_OF_SHOWERS, :p => 20, :h => "00:30"},
             {:t => 5400, :c => Weather.CONDITION_DRIZZLE, :p => null, :h => "01:30"}]
        ];

        var daySets = [
            [],
            [{:t => -43200, :c => Weather.CONDITION_RAIN, :p => 80}],
            [{:t => -43200, :c => Weather.CONDITION_CLOUDY, :p => 5},
             {:t => 43200, :c => Weather.CONDITION_RAIN, :p => 15}],
            [{:t => 43200, :c => Weather.CONDITION_CHANCE_OF_SNOW, :p => 20},
             {:t => 129600, :c => Weather.CONDITION_SNOW, :p => 60}]
        ];

        for (var c = 0; c < conditions.size(); c += 1) {
            for (var p = 0; p < chances.size(); p += 1) {
                for (var s = 0; s < stales.size(); s += 1) {
                    for (var h = 0; h < hourSets.size(); h += 1) {
                        for (var d = 0; d < daySets.size(); d += 1) {
                            var current = null;
                            if (conditions[c] != null || chances[p] != null) {
                                current = {:c => conditions[c], :p => chances[p], :stale => stales[s]};
                            }
                            var hours = hourSets[h];
                            var days = daySets[d];
                            var tag = "cond=" + conditions[c] + " p=" + chances[p] +
                                      " stale=" + stales[s] + " hours=" + h + " days=" + d;
                            checkDecision(tag, current, hours, days,
                                          WeatherClass.decide(current, hours, days, WINDOW));
                            checked += 1;
                        }
                    }
                }
            }
        }
        logger.debug("matrix checked: " + checked);
        return true;
    }

    // ---- 2. fuzz: random observations, hour lists and day lists
    (:test)
    function testRandomForecasts(logger as Test.Logger) {
        var conditions = allConditions();
        var checked = 0;
        for (var n = 0; n < 4000; n += 1) {
            var condition = conditions[Math.rand() % conditions.size()];
            var chance = null;
            var roll = Math.rand() % 7;
            if (roll != 0) { chance = Math.rand() % 101; }
            if (roll == 1) { chance = 0; }
            if (roll == 2) { chance = 100; }
            var stale = (Math.rand() % 3) == 0;
            var current = null;
            if ((Math.rand() % 10) != 0) {
                current = {:c => condition, :p => chance, :stale => stale};
            }

            var hours = [];
            var hourCount = Math.rand() % 14;
            var t = -1800;
            for (var i = 0; i < hourCount; i += 1) {
                t += 1800 + (Math.rand() % 4) * 1800;
                var hp = null;
                if ((Math.rand() % 5) != 0) { hp = Math.rand() % 101; }
                var hc = conditions[Math.rand() % conditions.size()];
                hours.add({:t => t, :c => hc, :p => hp, :h => "h" + i.format("%02d")});
            }

            var days = [];
            var dayCount = Math.rand() % 6;
            var dt = -86400;
            for (var j = 0; j < dayCount; j += 1) {
                dt += 86400 - (Math.rand() % 7200);
                var dp = null;
                if ((Math.rand() % 4) != 0) { dp = Math.rand() % 101; }
                days.add({:t => dt, :c => conditions[Math.rand() % conditions.size()], :p => dp});
            }

            var tag = "fuzz#" + n + " cond=" + condition + " p=" + chance + " stale=" + stale;
            checkDecision(tag, current, hours, days, WeatherClass.decide(current, hours, days, WINDOW));
            checked += 1;
        }
        logger.debug("fuzz cases: " + checked);
        return true;
    }

    // ---- 3. the two cases that were wrong on the wrist, kept as regressions
    (:test)
    function testReportedOnTheWrist(logger as Test.Logger) {
        var hours = [{:t => 10800, :c => Weather.CONDITION_RAIN, :p => 13, :h => "07:00"}];
        var days = [{:t => 43200, :c => Weather.CONDITION_RAIN, :p => 15}];

        // Garmin said "rain" with 0 % and a fresh observation: must not become "Rain now".
        var zero = {:c => Weather.CONDITION_RAIN, :p => 0, :stale => false};
        var rZero = WeatherClass.decide(zero, hours, days, WINDOW);
        check(rZero[:when] == null || !rZero[:when].equals("now"), "0 % + rain claimed 'now'");
        checkDecision("0%+rain", zero, hours, days, rZero);

        // A shower reported hours ago is history, not "now".
        var old = {:c => Weather.CONDITION_FREEZING_RAIN, :p => null, :stale => true};
        var rOld = WeatherClass.decide(old, [], days, WINDOW);
        check(rOld[:when] == null || !rOld[:when].equals("now"), "stale shower claimed 'now'");
        checkDecision("stale", old, [], days, rOld);

        // No percentage is never turned into 100.
        var noNumber = {:c => Weather.CONDITION_LIGHT_RAIN, :p => null, :stale => false};
        var rNo = WeatherClass.decide(noNumber, [], [], WINDOW);
        check(rNo[:chance] == null, "missing percentage became " + rNo[:chance]);
        check(rNo[:when] != null && rNo[:when].equals("now"), "real rain is not 'now'");
        checkDecision("no number", noNumber, [], [], rNo);

        // A percentage nobody sent is never invented for a chance-only condition either.
        var soon = {:c => Weather.CONDITION_CHANCE_OF_SHOWERS, :p => null, :stale => false};
        var rSoon = WeatherClass.decide(soon, [], [], WINDOW);
        check(rSoon[:chance] == null, "chance-only condition invented a percentage");
        check(rSoon[:when] != null && rSoon[:when].equals("soon"), "chance-only condition is not 'soon'");

        // An hour that announces rain with 0 % contradicts itself and is not a forecast of
        // anything: the next hour that does carry a percentage answers instead.
        var zeroHour = {:t => 3600, :c => Weather.CONDITION_RAIN, :p => 0, :h => "22:00"};
        var realHour = {:t => 9 * 3600, :c => Weather.CONDITION_RAIN, :p => 15, :h => "06:00"};
        var cloudy = {:c => Weather.CONDITION_CLOUDY, :p => 0, :stale => false};
        var rHours = WeatherClass.decide(cloudy, [zeroHour, realHour], days, WINDOW);
        check(rHours[:hour] != null && rHours[:hour].equals("06:00"),
                "a 0 % rain hour was announced instead of the next real one");
        check(rHours[:chance] != null && rHours[:chance] == 15,
                "the 0 % rain hour set the percentage");
        check(rHours[:when] != null && rHours[:when].equals("in 9h"), "wrong hour countdown");
        checkDecision("zero% hour", cloudy, [zeroHour, realHour], days, rHours);

        // With nothing at all to announce, the slot still names a sky rather than going empty.
        var dryHours = [{:t => 3600, :c => Weather.CONDITION_CLOUDY, :p => 0, :h => "22:00"}];
        var oldWet = {:c => Weather.CONDITION_RAIN, :p => 0, :stale => true};
        var rSky = WeatherClass.decide(oldWet, dryHours, [], WINDOW);
        check(rSky[:whenLabel] != null, "the slot was left with nothing to say");
        check(rSky[:whenLabel].equals("Cloudy"), "the sky was not taken from the nearest hour");
        checkDecision("sky fallback", oldWet, dryHours, [], rSky);

        // A day the provider calls "cloudy, 33 %" is a day of rain: the wearer expects on the
        // wrist what the forecast app shows. The percentage shown is the announced day's own.
        var days30 = [{:t => 5 * 86400, :c => Weather.CONDITION_CLOUDY, :p => 33}];
        var flatHours = [{:t => 3600, :c => Weather.CONDITION_CLOUDY, :p => 0, :h => "22:00"}];
        var rDay = WeatherClass.decide(cloudy, flatHours, days30, WINDOW);
        check(rDay[:when] != null && rDay[:when].equals("in 5d"), "a 33 % day was not announced");
        check(rDay[:whenLabel] != null && rDay[:whenLabel].equals("Rain"), "the day is not labelled rain");
        check(rDay[:chance] != null && rDay[:chance] == 33, "the percentage does not belong to the day");
        checkDecision("33% day", cloudy, flatHours, days30, rDay);

        // Below the threshold the day still says nothing.
        var daysQuiet = [{:t => 5 * 86400, :c => Weather.CONDITION_CLOUDY, :p => 20}];
        var rQuiet = WeatherClass.decide(cloudy, flatHours, daysQuiet, WINDOW);
        check(rQuiet[:when] == null, "a 20 % day was announced as rain");
        checkDecision("20% day", cloudy, flatHours, daysQuiet, rQuiet);

        logger.debug("regressions checked");
        return true;
    }
}
