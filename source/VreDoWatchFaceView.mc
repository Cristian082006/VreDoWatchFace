using Toybox.Activity;
using Toybox.ActivityMonitor;
using Toybox.Application;
using Toybox.Application.WatchFaceConfig;
using Toybox.Complications;
using Toybox.Graphics;
using Toybox.Math;
using Toybox.Position;
using Toybox.SensorHistory;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.UserProfile;
using Toybox.WatchUi;
using Toybox.Weather;

class VreDoWatchFaceView extends WatchUi.WatchFace {
    const APP_VERSION = "v1.7.36";

    // How far ahead the watch looks for the next precipitation; the likelihood thresholds
    // themselves live in WeatherClass, next to the classification they belong to.
    const PRECIP_WINDOW_HOURS = 12;
    var mEditMode = false;
    var mLowPower = false;
    var mValueFont = null;
    var mCompactFont = null;
    var mSmallFont = null;
    var mTempFont = null;
    var mTimeFont = null;
    var mDigitalFont = null;
    var mDateFont = null;
    var mDialFont = null;
    var mLocationFont = null;
    var mMetricFonts = null;
    var mComplicationFont = null;
    var mBaseFonts = null;
    var mBaseFontSizes = null;
    var mScaledFonts = null;
    var mCurrentScale = null;
    var mWeatherCache = null;
    var mWeatherRefreshTimer = null;
    var mHourlyForecast = null;
    var mSportTotals = null;
    var mSportTotalsTimer = null;
    var mSportTotalsDay = null;
    var mDailyForecast = null;
    var mPositionCache = null;
    var mPositionRefreshTimer = null;
    var mPositionQuality = null;
    // Last confirmed place. The label only moves after a real (>3 km) move, so a
    // noisy indoor GPS fix cannot make it jump between neighbouring villages.
    var mLocationAnchorLat = null;
    var mLocationAnchorLon = null;
    var mLocationAnchorName = null;
    var mIsSmallDevice = false;
    var mScreenScale = 1.0;
    var mConfiguredComplications = [null, null, null, null, null, null, null, null, null, null];
    var mUseConfiguredComplications = false;
    var mComplicationCallbackRegistered = false;
    var mSelectedComplicationIdentifier = null;
    // Right edge of the temperature/"upd" block, so the right-hand slots can stay clear of it.
    var mCenterTextRight = null;
    var mPrecipWhen = null;
    var mPrecipLabel = null;
    var mRainAt = null;
    // Percentage and hour of the same forecast entry, so the small hour under the rain
    // chance always belongs to the percentage next to it.
    // Kind of precipitation the rain-chance slot is talking about, so its icon can follow it.
    var mRainLabel = null;
    // The single weather decision both weather slots render.
    var mWeatherDecision = null;

    function initialize(editMode) {
        WatchFace.initialize();
        mEditMode = editMode;
        var faces = ["RobotoCondensedBold", "RobotoBold", "RobotoCondensedRegular", "RobotoRegular"];
        mValueFont = Graphics.getVectorFont({:face => faces, :size => 38});
        mComplicationFont = Graphics.getVectorFont({:face => faces, :size => 48});
        mCompactFont = mValueFont;
        mSmallFont = Graphics.getVectorFont({:face => faces, :size => 32});
        mTempFont = Graphics.getVectorFont({:face => faces, :size => 70});
        mTimeFont = Graphics.getVectorFont({:face => faces, :size => 116});
        mDigitalFont = Graphics.getVectorFont({:face => ["RobotoCondensedBold", "RobotoBold"], :size => 64});
        mDateFont = Graphics.getVectorFont({:face => faces, :size => 38});
        mDialFont = Graphics.getVectorFont({:face => faces, :size => 66});
        mLocationFont = Graphics.getVectorFont({:face => faces, :size => 38});
        mMetricFonts = [
            mValueFont,
            Graphics.getVectorFont({:face => faces, :size => 34}),
            Graphics.getVectorFont({:face => faces, :size => 30}),
            Graphics.getVectorFont({:face => faces, :size => 26}),
            Graphics.getVectorFont({:face => faces, :size => 22}),
            Graphics.getVectorFont({:face => faces, :size => 20}),
            Graphics.getVectorFont({:face => faces, :size => 18}),
            Graphics.getVectorFont({:face => faces, :size => 16})
        ];
        mBaseFonts = [mValueFont, mSmallFont, mTempFont, mTimeFont, mDigitalFont, mDateFont, mDialFont, mLocationFont,
                      mComplicationFont,
                      mMetricFonts[0], mMetricFonts[1], mMetricFonts[2], mMetricFonts[3],
                      mMetricFonts[4], mMetricFonts[5], mMetricFonts[6], mMetricFonts[7]];
        mBaseFontSizes = [38, 32, 70, 116, 64, 38, 66, 38, 48, 38, 34, 30, 26, 22, 20, 18, 16];
    }

    function onEnterSleep() { mLowPower = true; }
    function onExitSleep() { mLowPower = false; }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var side = w < h ? w : h;
        mIsSmallDevice = side <= 260;
        var scale = side / 454.0;
        mScreenScale = scale;
        var drawDc = dc;
        if (scale < 0.999) {
            if (mCurrentScale == null || mCurrentScale != scale) {
                mScaledFonts = [];
                var faces = ["RobotoCondensedBold", "RobotoBold", "RobotoCondensedRegular", "RobotoRegular"];
                for (var i = 0; i < mBaseFontSizes.size(); i += 1) {
                    var scaledSize = Math.round(mBaseFontSizes[i] * scale);
                    if (scaledSize < 1) { scaledSize = 1; }
                    mScaledFonts.add(Graphics.getVectorFont({:face => faces, :size => scaledSize}));
                }
                mCurrentScale = scale;
            }
            drawDc = new ScaledWatchFaceDc(dc, scale, mBaseFonts, mScaledFonts);
            w = 454;
            h = 454;
        }
        var cx = w / 2;
        var cy = h / 2;
        var clock = System.getClockTime();
        var weather = getWeatherSnapshot();
        // One property read pass per frame; reused by all weather/complication slots.
        refreshOwmCache();

        drawAnalogFace(drawDc, cx, cy, clock, weather, mLowPower);
    }

    // Garmin keeps the weather snapshot in its own cache; reading it is a cheap lookup,
    // not a network call. Re-read it once a minute so a fresh observation (rain chance
    // included) shows up on the next redraw instead of minutes later. When no snapshot
    // arrived yet, retry soon instead of caching the empty result for a whole minute.
    // Free space kept between the contents of two neighbouring bottom slots, so two long
    // values never look like one. Only internal edges get it; an empty neighbour gives its
    // room to the slot next to it.
    const BOTTOM_SLOT_GAP = 12;
    // Smallest gap the block layout falls back to before a row is allowed to give up font size.
    const BOTTOM_SLOT_GAP_MIN = 8;
    // Half the room a dial numeral keeps free for itself: vertically the band it paints, so a
    // row one band above still gets the full width, and horizontally a little more than half
    // its glyph, so a long value stops before the digits instead of running under them.
    const NUMERAL_CLEAR_Y = 40;
    const NUMERAL_CLEAR_X = 40;
    // The location line keeps a smaller margin: it is a quiet label, and the numerals 7 and 5
    // stand close together, so a value-sized gap would shrink the name for no reason.
    const LOCATION_NUMERAL_CLEAR_X = 16;
    const WEATHER_REFRESH_MS = 60000;
    const WEATHER_RETRY_MS = 5000;
    const POSITION_REFRESH_MS = 300000;
    var mWeatherUpdateTime = null;

    function refreshWeather() {
        var timer = System.getTimer();
        if (mWeatherRefreshTimer != null && timer >= mWeatherRefreshTimer) {
            var age = timer - mWeatherRefreshTimer;
            var interval = mWeatherCache == null ? WEATHER_RETRY_MS : WEATHER_REFRESH_MS;
            if (age < interval) { return; }
        }
        mWeatherCache = Weather.getCurrentConditions();
        mHourlyForecast = Weather.getHourlyForecast();
        mDailyForecast = Weather.getDailyForecast();
        if (mWeatherCache != null) { mWeatherUpdateTime = Time.now(); }
        if (mPositionRefreshTimer == null || timer < mPositionRefreshTimer || timer - mPositionRefreshTimer >= POSITION_REFRESH_MS) {
            var positionInfo = Position.getInfo();
            mPositionCache = positionInfo == null ? null : positionInfo.position;
            mPositionQuality = positionInfo == null ? null : positionInfo.accuracy;
            mPositionRefreshTimer = timer;
        }
        mWeatherRefreshTimer = timer;
    }

    function getWeatherSnapshot() {
        refreshWeather();
        return mWeatherCache;
    }

    function hourlyForecast() {
        refreshWeather();
        return mHourlyForecast;
    }

    function dailyForecast() {
        refreshWeather();
        return mDailyForecast;
    }

    // Connect IQ has no "totals" API and no per-sport distance field, but the watch keeps a
    // history of the activities it recorded and UserProfile hands it to any app, watch faces
    // included. Sum today's ones locally, once every five minutes, for the two slots.
    const SPORT_TOTALS_MS = 300000;

    // Midnight of the current local day: only activities started since then count.
    function startOfToday() {
        var today = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return Gregorian.moment({:year => today.year, :month => today.month, :day => today.day,
            :hour => 0, :minute => 0, :second => 0});
    }

    function sportDistanceTotals() {
        var dayStart = startOfToday().value();
        var timer = System.getTimer();
        if (mSportTotals != null && mSportTotalsTimer != null && mSportTotalsDay == dayStart &&
            timer >= mSportTotalsTimer && timer - mSportTotalsTimer < SPORT_TOTALS_MS) {
            return mSportTotals;
        }
        var ski = null;
        var swim = null;
        try {
            var activities = UserProfile.getUserActivityHistory();
            var activity = activities == null ? null : activities.next();
            var guard = 0;
            while (activity != null && guard < 500) {
                guard += 1;
                var started = activity.startTime;
                var meters = activity.distance;
                if (started != null && started.value() >= dayStart && meters != null && meters > 0) {
                    var sport = activity.type;
                    if (sport == Activity.SPORT_SWIMMING) {
                        swim = (swim == null ? 0 : swim) + meters;
                    } else if (isSkiSport(sport)) {
                        ski = (ski == null ? 0 : ski) + meters;
                    }
                }
                activity = activities.next();
            }
        } catch (e) {
        }
        mSportTotals = {:ski => ski, :swim => swim};
        mSportTotalsDay = dayStart;
        mSportTotalsTimer = timer;
        return mSportTotals;
    }

    function isSkiSport(sport) {
        return sport == Activity.SPORT_ALPINE_SKIING || sport == Activity.SPORT_CROSS_COUNTRY_SKIING ||
            sport == Activity.SPORT_SNOWBOARDING;
    }

    // Meters as "850m" or "12.3km"; "--" when the history holds nothing for that sport.
    function sportDistanceText(meters) {
        if (meters == null || meters <= 0) { return "--"; }
        if (meters < 1000) { return meters.format("%d") + "m"; }
        return (meters / 1000.0).format("%.1f") + "km";
    }

    // Rain chance for the slot. When there is no percentage at all, name the sky instead of a
    // bare "--%", but only with what the observation is still allowed to say: a stale one that
    // spoke of precipitation may describe a shower that is already over, so it names nothing.
    function rainChanceText() {
        var decision = mWeatherDecision;
        var chance = decision == null ? null : decision[:chance];
        if (chance != null) { return chance.format("%d") + "%"; }
        var label = decision == null ? null : decision[:currentLabel];
        return label == null ? "--%" : label;
    }

    function weatherUpdateText() {
        // Show when Garmin's observation was taken: that is what tells the wearer
        // whether the numbers on screen are current.
        var moment = mWeatherUpdateTime;
        if (mWeatherCache != null && mWeatherCache.observationTime != null) { moment = mWeatherCache.observationTime; }
        if (moment == null) { return null; }
        var i = Gregorian.info(moment, Time.FORMAT_SHORT);
        return "upd " + i.hour.format("%02d") + ":" + i.min.format("%02d");
    }

    function drawAnalogFace(dc, cx, cy, clock, weather, lowPower) {
        var face = lowPower ? Graphics.COLOR_BLACK : 0x07090B;
        var ink = lowPower ? 0x777D82 : 0xF2F4F5;
        var accent = lowPower ? 0x777D82 : 0xD6B641;
        var digitalTimeEnabled = settingBoolean("showDigitalTime", false);
        dc.setColor(face, face);
        dc.clear();

        drawDialNumbers(dc, cx, cy, ink, digitalTimeEnabled);
        if (settingBoolean("showDate", true)) {
            // Small framed date at the right edge of the display, in both modes.
            drawDateBox(dc, lowPower, ink, accent, dc.getWidth() - 174);
        }

        // Keep hand endpoints ready, then draw the hands over the information below.
        var minuteAngle = (clock.min * 6 - 90) * Math.PI / 180.0;
        var hourAngle = (((clock.hour % 12) + clock.min / 60.0) * 30 - 90) * Math.PI / 180.0;
        var minuteX = cx + Math.cos(minuteAngle) * 143;
        var minuteY = cy + Math.sin(minuteAngle) * 143;
        var hourX = cx + Math.cos(hourAngle) * 91;
        var hourY = cy + Math.sin(hourAngle) * 91;
        var seconds = System.getClockTime().sec;
        var secondAngle = (seconds * 6 - 90) * Math.PI / 180.0;

        var values = buildMetricValues();
        var icons = metricIcons();
        var allTexts = topComplicationTexts(values);
        var bottomTexts = bottomComplicationTexts(values, icons);
        for (var bi = 0; bi < bottomTexts.size(); bi += 1) { allTexts.add(bottomTexts[bi]); }
        // One shared font size for the top weather details and the bottom complications.
        // Same fixed size as the sunrise/sunset complication (mValueFont) for all 10
        // complications, drawn strictly equal in every slot.
        var uniformFont = mValueFont;
        drawWeatherCenter(dc, cx, 154, weather, lowPower, ink, accent);
        drawWeatherDetails(dc, weather, lowPower, ink, values, icons, uniformFont);
        drawNextSunEvent(dc, weather, lowPower, ink);
        drawBottomMetrics(dc, lowPower, ink, values, icons, uniformFont);
        drawBottomLocation(dc, weather, lowPower, ink);
        if (!digitalTimeEnabled) {
            dc.setColor(lowPower ? 0x777D82 : 0xD7D9E1, Graphics.COLOR_TRANSPARENT);
            drawThickLine(dc, cx, cy, hourX, hourY, 5);
            drawThickLine(dc, cx, cy, minuteX, minuteY, 4);
            if (!mIsSmallDevice) {
                dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
                drawThickLine(dc, cx, cy, cx + Math.cos(secondAngle) * 157, cy + Math.sin(secondAngle) * 157, 2);
            }
        }
        if (digitalTimeEnabled) {
            var digital = clock.hour.format("%02d") + ":" + clock.min.format("%02d");
            dc.setColor(lowPower ? ink : accent, Graphics.COLOR_TRANSPARENT);
            dc.drawText(6, 240, mDigitalFont, digital, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        if (!digitalTimeEnabled) {
            dc.setColor(accent, accent);
            dc.fillCircle(cx, cy, lowPower ? 2 : 4);
        }
    }


    function bodyBatteryText() {
        try {
            var it = SensorHistory.getBodyBatteryHistory({:period => 20, :order => SensorHistory.ORDER_NEWEST_FIRST});
            var sample = it.next();
            if (sample == null) { return "--"; }
            return value(sample.data, "--");
        } catch (e) {
            return "--";
        }
    }

    function notificationCountText() {
        try {
            var id = new Complications.Id(Complications.COMPLICATION_TYPE_NOTIFICATION_COUNT);
            var data = Complications.getComplication(id);
            if (data == null || data.value == null) { return "0"; }
            return data.value.toString();
        } catch (e) {
            return "--";
        }
    }

    function spo2Text() {
        try {
            var it = SensorHistory.getOxygenSaturationHistory({:period => 20, :order => SensorHistory.ORDER_NEWEST_FIRST});
            var sample = it.next();
            if (sample == null) { return "--%"; }
            return value(sample.data, "--") + "%";
        } catch (e) {
            return "--%";
        }
    }


    function vo2maxText() {
        var profile = UserProfile.getProfile();
        if (profile == null) { return "--"; }
        var v = profile.vo2maxRunning;
        if (v == null) { v = profile.vo2maxCycling; }
        return v == null ? "--" : v.format("%d");
    }

    // Every Garmin Weather condition gets a short label; the meaning itself lives in
    // WeatherClass, which all the weather slots share.
    function weatherConditionLabel(c) {
        return WeatherClass.label(c);
    }

    // Next precipitation hour shown under the rain-chance slot; hidden when there is none.
    function rainAtLabel() {
        if (mRainAt == null || mRainAt.equals("--:--")) { return null; }
        return mRainAt;
    }

    // The small text that belongs to the rain-chance percentage: the hour of the same
    // forecast entry, or the word for a percentage that is about this moment ("now") or the
    // next few hours ("soon"), since neither of those has an hour to print. "--:--" only when
    // nothing at all is known.
    function rainAtText(decision) {
        if (decision == null) { return "--:--"; }
        var hour = decision[:hour];
        if (hour != null) { return hour; }
        var when = decision[:when];
        if (when != null && (when.equals("now") || when.equals("soon"))) { return when; }
        return "--:--";
    }

    function precipForecastInfo() {
        var decision = mWeatherDecision == null ? weatherDecision() : mWeatherDecision;
        var whenLabel = decision[:whenLabel];
        return {:label => whenLabel == null ? "--" : whenLabel, :when => decision[:when]};
    }

    function precipForecastText() {
        return precipForecastInfo()[:label];
    }

    function precipIconKind(label) {
        return WeatherClass.iconFor(label);
    }

    // Icon of the rain-chance slot. Both weather slots read the same decision, so the
    // percentage and the precipitation forecast can never show different kinds, and a snow
    // or ice chance never sits behind an umbrella or a storm bolt.
    function chanceIcon(fallbackIcon) {
        if (mRainLabel != null) {
            var rainKind = precipIconKind(mRainLabel);
            if (rainKind >= 0) { return rainKind; }
        }
        if (mPrecipLabel != null && WeatherClass.isPrecipLabel(mPrecipLabel)) {
            var forecastKind = precipIconKind(mPrecipLabel);
            if (forecastKind >= 0) { return forecastKind; }
        }
        return fallbackIcon;
    }

    function complicationIcon(metricIndex, icon) {
        if (metricIndex == 32) { return -1; } // VO2max: value + small label, no icon
        if (metricIndex == 8) { return chanceIcon(icon); }
        if (metricIndex == 33 && mPrecipLabel != null) {
            var k = precipIconKind(mPrecipLabel);
            if (k >= 0) { return k; }
            return 14; // "None"/"--": plain cloud, no drops
        }
        return icon;
    }

    function complicationSubtitle(metricIndex) {
        // Only the precipitation forecast carries a secondary line ("in 5h", "in 2d", "now").
        if (metricIndex == 33 && mPrecipWhen != null) { return mPrecipWhen; }
        if (metricIndex == 8) { return rainAtLabel(); }
        if (metricIndex == 47) { return "TMR"; }
        if (metricIndex == 32) { return "vo2max"; }
        return null;
    }

    // Where a slot's secondary text goes: 0 on its own line under the value (default),
    // 1 after the value (the rain-chance hour), -1 in front of it ("tmr").
    function subtitlePlaceFor(metricIndex) {
        if (metricIndex == 8) { return 1; }
        if (metricIndex == 47) { return -1; }
        return 0;
    }

    // The text in front of a value ("TMR") is a step larger than the small text after it,
    // so it reads as part of the value instead of as a footnote.
    function subtitleFontFor(place) {
        return place < 0 ? mMetricFonts[4] : mMetricFonts[7];
    }

    function complicationText(metricIndex, text) {
        // "None"/"--" precip: show only the plain cloud icon, no text.
        if (metricIndex == 33 && (mPrecipLabel != null && (mPrecipLabel.equals("None") || mPrecipLabel.equals("--")))) { return ""; }
        return text;
    }

    // Barometric pressure -> weather tendency symbol (no history available, so level-based).
    // Watch reports pascals; show the reading in hPa. A level-based "sunny/rain" guess
    // said nothing about the actual barometer, so the slot carries the number instead.
    function pressureText() {
        var current = getWeatherSnapshot();
        var p = current == null ? null : current.pressure;
        if (p == null) { return "--hPa"; }
        if (p > 2000) { p = p / 100; } // Pa -> hPa
        return p.format("%d") + "hPa";
    }


    function weekOfYearText() {
        var info = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        var y = info.year;
        if ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0) { days[1] = 29; }
        var doy = info.day;
        for (var m = 0; m < info.month - 1; m += 1) { doy += days[m]; }
        var week = Math.floor(doy / 7.0) + 1;
        return "CW" + week.format("%02d");
    }

    function drawDialNumbers(dc, cx, cy, color, digitalMode) {
        var numbers = ["12", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11"];
        // Push the numerals to the display edge: center radius minus half the font size.
        var radius = cx - 33;
        for (var i = 0; i < numbers.size(); i += 1) {
            // 3 is replaced by the date box; in digital mode 9 is left out so the time can hug the left edge.
            if (i == 3 || (digitalMode && i == 9)) { continue; }
            var angle = (i * 30 - 90) * Math.PI / 180.0;
            var x = cx + Math.cos(angle) * radius;
            var y = cy + Math.sin(angle) * radius;
            drawText(dc, x, y, numbers[i], mDialFont, color);
        }
    }

    function drawMiniMetric(dc, x, y, icon, text, iconColor, textColor, lowPower) {
        // Keep the small metrics visually open: icons and values sit directly on the dial.
        drawMetricValue(dc, x + 3, y, 94, 46, icon, text, textColor, iconColor);
    }

    function metricIcons() {
        // câte o iconiță unică per metrică (33 = dinamic 8-12/14, 32 = fără icon)
        return [0, 1, 5, 4, 7, 6, 17, 18, 41, 19, 16, 13, 20, 21, 22, 23, 43, 25, 26, 27, 44, 29, 30, 51, 31, 50, 32, 33, 34, 35, 15, 36, -1, 14, 37, 46, 38, 52, 53, 54, 55, 45, 49, 47, 48, 39, 40, 63];
    }

    // Min/max forecast for tomorrow (second daily entry, today's is the first).
    // A pair of temperatures as one string. Two equal numbers are impossible for a real day,
    // so they would read as broken data: a single temperature says the same thing without
    // looking like a bug.
    function lowHighText(low, high) {
        if (low == null && high == null) { return "--°"; }
        if (low == null) { return value(high, "--") + "°"; }
        if (high == null) { return value(low, "--") + "°"; }
        var lowText = value(low, "--");
        if (lowText.equals(value(high, "--"))) { return lowText + "°"; }
        return lowText + "/" + value(high, "--") + "°";
    }

    // Tomorrow's low and high as [low, high]. The daily entry is matched by the calendar day
    // it covers, not by its place in the list, and when it carries no usable pair the hourly
    // forecast of that same day answers instead: its coldest and warmest hour are the day's
    // minimum and maximum.
    function tomorrowLowHigh() {
        var tomorrow = Time.now().add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
        var wanted = Gregorian.info(tomorrow, Time.FORMAT_MEDIUM);
        var low = null;
        var high = null;
        var found = false;
        var days = dailyForecast();
        if (days != null) {
            for (var i = 0; i < days.size(); i += 1) {
                var day = days[i];
                if (day == null || day.forecastTime == null) { continue; }
                var when = Gregorian.info(day.forecastTime, Time.FORMAT_MEDIUM);
                if (when.day != wanted.day || when.month != wanted.month) { continue; }
                low = day.lowTemperature;
                high = day.highTemperature;
                found = true;
                break;
            }
            // No entry carries that day (or none carries a time at all): the second entry is
            // the provider's tomorrow, which is what this slot used to assume.
            if (!found && days.size() > 1 && days[1] != null) {
                low = days[1].lowTemperature;
                high = days[1].highTemperature;
            }
        }
        var usable = low != null && high != null &&
            !value(low, "--").equals(value(high, "--"));
        if (!usable) {
            var hourLow = null;
            var hourHigh = null;
            var hours = hourlyForecast();
            if (hours != null) {
                for (var h = 0; h < hours.size(); h += 1) {
                    var hour = hours[h];
                    if (hour == null || hour.forecastTime == null || hour.temperature == null) { continue; }
                    var stamp = Gregorian.info(hour.forecastTime, Time.FORMAT_MEDIUM);
                    if (stamp.day != wanted.day || stamp.month != wanted.month) { continue; }
                    if (hourLow == null || hour.temperature < hourLow) { hourLow = hour.temperature; }
                    if (hourHigh == null || hour.temperature > hourHigh) { hourHigh = hour.temperature; }
                }
            }
            if (hourLow != null && hourHigh != null &&
                !value(hourLow, "--").equals(value(hourHigh, "--"))) {
                low = hourLow;
                high = hourHigh;
            } else if (low == null && high == null) {
                if (hourLow != null) { low = hourLow; }
                if (hourHigh != null) { high = hourHigh; }
            }
        }
        return [low, high];
    }

    function tomorrowLowHighText() {
        var pair = tomorrowLowHigh();
        return lowHighText(pair[0], pair[1]);
    }

    // Today's low [0] and high [1], from the daily forecast, widened by the current
    // temperature so a cold morning before the forecast is not left out.
    function todayLowHigh() {
        var forecast = dailyForecast();
        var low = forecast != null && forecast.size() > 0 && forecast[0] != null ? forecast[0].lowTemperature : null;
        var high = forecast != null && forecast.size() > 0 && forecast[0] != null ? forecast[0].highTemperature : null;
        var current = getWeatherSnapshot();
        if (low == null && current != null) { low = current.lowTemperature; }
        if (high == null && current != null) { high = current.highTemperature; }
        // High/low trebuie să includă și temperatura curentă (ex. frig dimineața înainte de prognoză).
        if (current != null && current.temperature != null) {
            if (low == null || current.temperature < low) { low = current.temperature; }
            if (high == null || current.temperature > high) { high = current.temperature; }
        }
        return [low, high];
    }

    function buildMetricValues() {
        mWeatherDecision = weatherDecision();
        var precipInfo = precipForecastInfo();
        mRainAt = rainAtText(mWeatherDecision);
        mRainLabel = mWeatherDecision[:kind];
        var sportTotals = sportDistanceTotals();
        mPrecipWhen = precipInfo[:when];
        mPrecipLabel = precipInfo[:label];
        var monitor = ActivityMonitor.getInfo();
        var heartRate = latestHeartRate();
        var altitude = latestElevation();
        var stats = System.getSystemStats();
        var activeMinutes = monitor.activeMinutesWeek;
        var weeklyMinutes = (activeMinutes == null || activeMinutes.total == null) ? "--m" : activeMinutes.total.format("%d") + "m";
        var lowHigh = todayLowHigh();
        var low = lowHigh[0];
        var high = lowHigh[1];
        var current = getWeatherSnapshot();
        var wind = current == null ? null : current.windSpeed;
        var owmTemp = null, owmHum = null, owmWindKmh = null;
        if (useOwm()) {
            owmTemp = owmProp("owmTemp");
            owmHum = owmProp("owmHumidity");
            owmWindKmh = owmProp("owmWind");
            var owmWind = owmWindKmh == null ? null : owmWindKmh.toNumber();
            if (owmWind != null) { wind = owmWind / 3.6; }
        }
        var solar = nextSunEvent(current);
        var pressure = current == null ? null : current.pressure;
        var uv = current == null ? null : current.uvIndex;
        var cloud = current == null ? null : current.cloudCover;
        var values = [grouped(monitor.steps), value(heartRate, "--") + "bpm", altitude == null ? "--" : altitude.format("%d") + "m", grouped(activeCalories(monitor.calories)), weeklyMinutes, (stats.battery == null ? "--" : stats.battery.format("%d")) + "%", value(useOwm() && owmTemp != null ? owmTemp.toNumber() : (current == null ? null : current.temperature), "--") + "°", lowHighText(low, high), rainChanceText(), wind == null ? "--km/h" : (wind * 3.6).format("%d") + "km/h", value(useOwm() && owmHum != null ? owmHum.toNumber() : (current == null ? null : current.relativeHumidity), "--") + "%", dayOfWeekText(), value(monitor.calories, "--") + "kcal", distanceText(monitor.distance), value(monitor.floorsClimbed, "--"), value(monitor.floorsClimbedGoal, "--"), (monitor.activeMinutesDay == null || monitor.activeMinutesDay.total == null) ? "--m" : monitor.activeMinutesDay.total.format("%d") + "m", "--", value(monitor.respirationRate, "--") + "br", value(monitor.stressScore, "--"), recoveryText(monitor.timeToRecovery), value(current == null ? null : current.feelsLikeTemperature, "--") + "°", value(current == null ? null : current.dewPoint, "--") + "°", value(uv, "--") + " UV", pressureText(), value(cloud, "--") + "%", value(current == null ? null : current.windBearing, "--") + "°", value(monitor.stepGoal, "--"), value(monitor.floorsDescended, "--"), value(monitor.metersClimbed, "--") + "m",
            bodyBatteryText(),
            spo2Text(),
            vo2maxText(),
            precipInfo[:label],
            weekOfYearText(),
            nextEventText(),
            notificationCountText(),
            racePredictorText(Complications.COMPLICATION_TYPE_RACE_PREDICTOR_5K),
            racePredictorText(Complications.COMPLICATION_TYPE_RACE_PREDICTOR_10K),
            racePredictorText(Complications.COMPLICATION_TYPE_RACE_PREDICTOR_HALF_MARATHON),
            racePredictorText(Complications.COMPLICATION_TYPE_RACE_PREDICTOR_MARATHON),
            genericComplicationText(Complications.COMPLICATION_TYPE_SLEEP_SCORE),
            genericComplicationText(Complications.COMPLICATION_TYPE_TRAINING_STATUS).toLower(),
            weeklyDistanceText(Complications.COMPLICATION_TYPE_WEEKLY_RUN_DISTANCE),
            weeklyDistanceText(Complications.COMPLICATION_TYPE_WEEKLY_BIKE_DISTANCE),
            sportDistanceText(sportTotals[:ski]),
            sportDistanceText(sportTotals[:swim]),
            tomorrowLowHighText()];
        return values;
    }

    function racePredictorText(type) {
        try {
            var data = Complications.getComplication(new Complications.Id(type));
            if (data != null && data.value != null) { return raceTimeText(data.value); }
        } catch (e) { }
        return "--";
    }

    function genericComplicationText(type) {
        try {
            var data = Complications.getComplication(new Complications.Id(type));
            if (data != null && data.value != null) { return data.value.toString(); }
        } catch (e) { }
        return "--";
    }

    function weeklyDistanceText(type) {
        try {
            var data = Complications.getComplication(new Complications.Id(type));
            if (data != null && data.value != null) { return (data.value / 1000.0).format("%.1f") + "km"; }
        } catch (e) { }
        return "--";
    }

    // ActivityMonitor.Info.distance is reported in centimeters.
    function distanceText(cm) {
        if (cm == null) { return "--km"; }
        if (cm < 100000) { return (cm / 100).format("%d") + "m"; }
        return (cm / 100000.0).format("%.1f") + "km";
    }

    function dayOfWeekText() {
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return info.day_of_week.substring(0, 3).toUpper();
    }

    function nextEventText() {
        try {
            var id = new Complications.Id(Complications.COMPLICATION_TYPE_CALENDAR_EVENTS);
            var data = Complications.getComplication(id);
            if (data != null && data.value != null) {
                var v = data.value;
                if (v instanceof Time.Moment) {
                    var i = Gregorian.info(v, Time.FORMAT_SHORT);
                    return i.hour.format("%02d") + ":" + i.min.format("%02d");
                }
                if (v instanceof Lang.Number) {
                    // seconds since midnight (or epoch) -> HH:MM
                    var secs = v;
                    if (secs > 86400) { secs = secs % 86400; }
                    var h = Math.floor(secs / 3600);
                    var m = Math.floor((secs - h * 3600) / 60);
                    return h.format("%02d") + ":" + m.format("%02d");
                }
                return v.toString();
            }
        } catch (e) { }
        return "--";
    }

    function recoveryText(mins) {
        if (mins == null) { return "--"; }
        if (mins > 5000) { mins = mins / 60; } // unii provideri trimit secunde
        else if (mins <= 48) { mins = mins * 60; } // unii provideri trimit ore
        if (mins >= 120) { return (mins / 60).format("%d") + "h"; }
        return mins.format("%d") + "m";
    }

    // Race predictions come in seconds; show them in minutes.
    function raceTimeText(v) {
        if (v == null) { return "--"; }
        var mins = Math.round(v / 60.0);
        return mins.format("%d") + "m";
    }

    function bottomSlotIndex(i) {
        var keys = ["complication1", "complication2", "complication3", "complication4", "complication5", "complication6"];
        if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
            var id = mConfiguredComplications[i];
            if (id != null && id.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                var mi = configuredMetricIndex(id.getType());
                if (mi >= 0) { return mi; }
            }
            // Slot untouched in the Data menu: fall back to the app's own setting.
        }
        var defaults = [1, 2, 4, 5, 6, 3];
        var selected = settingNumber(keys[i], defaults[i]);
        if (selected == 0) { return -1; }
        var metricIndex = selected - 1;
        if (metricIndex < 0) { metricIndex = i; }
        return metricIndex;
    }

    function bottomComplicationTexts(values, icons) {
        var texts = [];
        for (var i = 0; i < 6; i += 1) {
            var mi = bottomSlotIndex(i);
            if (mi < 0) {
                if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
                    var t = configuredComplicationText(i, values, icons);
                    if (t != null) { texts.add(t); }
                }
                continue;
            }
            if (mi < values.size()) { texts.add(values[mi]); }
        }
        return texts;
    }

    function topComplicationTexts(values) {
        var keys = ["top1", "top2", "top3", "top4"];
        var defaults = [8, 34, 10, 11];
        var texts = [];
        for (var i = 0; i < 4; i += 1) {
            var cmi = configuredTopMetricIndex(i);
            var selected = cmi >= 0 ? cmi + 1 : settingNumber(keys[i], defaults[i]);
            if (selected == 0) { continue; }
            var mi = selected - 1;
            if (mi >= 0 && mi < values.size()) { texts.add(values[mi]); }
        }
        return texts;
    }

    // Training status (42) se desenează cu font mic, ca să încapă textul lung ("productive").
    function metricFont(metricIndex, uniformFont) {
        if (metricIndex == 42) { return mMetricFonts[7]; }
        return uniformFont;
    }

    // The dial numerals sit on a ring; a row of values must not run into the numerals that
    // share its height. Returns the [left, right] limits that row has to respect.
    function bottomRowLimits(y) {
        return bottomRowLimitsFor(y, NUMERAL_CLEAR_X);
    }

    // Same, with the margin a numeral keeps for itself given explicitly: the location line is
    // allowed to sit closer to the numerals than a complication value is.
    function bottomRowLimitsFor(y, clearX) {
        var mid = 227;
        var radius = mid - 33;
        var numerals = ["12", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11"];
        var left = 4;
        var right = 450;
        for (var i = 0; i < numerals.size(); i += 1) {
            if (i == 3) { continue; } // the date box sits there instead
            var angle = (i * 30 - 90) * Math.PI / 180.0;
            var nx = mid + Math.cos(angle) * radius;
            var ny = mid + Math.sin(angle) * radius;
            // A numeral is about 42 px tall in the dial font, and a value is about 26 px: a
            // numeral only stands in the way when those two bands really touch, not when its
            // centre is merely near the row (a numeral one band above leaves the width free).
            if (nx < mid - 40) {
                if (ny < y - NUMERAL_CLEAR_Y || ny > y + NUMERAL_CLEAR_Y) { continue; }
                if (nx + clearX > left) { left = nx + clearX; }
            } else if (nx > mid + 40) {
                if (ny < y - NUMERAL_CLEAR_Y || ny > y + NUMERAL_CLEAR_Y) { continue; }
                if (nx - clearX < right) { right = nx - clearX; }
            }
        }
        return [left, right];
    }

    // Whether bottom slot `i` draws anything, decided the same way drawBottomMetrics does.
    function bottomSlotFilled(i, customComplications) {
        var cfgId = mUseConfiguredComplications && !customComplications ? mConfiguredComplications[i] : null;
        if (cfgId != null && cfgId.getType() != Complications.COMPLICATION_TYPE_INVALID) { return true; }
        return bottomSlotIndex(i) >= 0;
    }

    // Room a bottom slot may use: from the middle of the empty space towards the nearest
    // filled neighbour on each side (a gap short of it), or to the display edge when there
    // is none. Values are centred in their third, so this only bites when they grow.
    function bottomSlotBounds(i, customComplications) {
        var centers = [136, 227, 318];
        var slot = i % 3;
        var row = i < 3 ? 0 : 1;
        var left = 4;
        for (var l = slot - 1; l >= 0; l -= 1) {
            if (bottomSlotFilled(row * 3 + l, customComplications)) {
                left = (centers[l] + centers[slot]) / 2 + BOTTOM_SLOT_GAP;
                break;
            }
        }
        var right = 450;
        for (var r = slot + 1; r < 3; r += 1) {
            if (bottomSlotFilled(row * 3 + r, customComplications)) {
                right = (centers[slot] + centers[r]) / 2 - BOTTOM_SLOT_GAP;
                break;
            }
        }
        return [left, right];
    }

    // Which slots of a bottom row draw and how wide each value is, plus the whole row width
    // with `gap` px between neighbours. `rowFont` overrides the shared font when a row has to
    // give up one size to stay clear of the dial numerals.
    function measureBottomRow(dc, row, values, icons, uniformFont, gap, rowFont) {
        var customComplications = Application.Properties.getValue("useCustomComplications") == true;
        var slots = [];
        var widths = [];
        for (var c = 0; c < 3; c += 1) {
            var i = row * 3 + c;
            var cfgId = mUseConfiguredComplications && !customComplications ? mConfiguredComplications[i] : null;
            var cfgValid = cfgId != null && cfgId.getType() != Complications.COMPLICATION_TYPE_INVALID;
            if (cfgValid) { continue; } // native complications keep their own drawable
            var metricIndex = bottomSlotIndex(i);
            if (metricIndex < 0) { continue; }
            if (metricIndex >= values.size()) { metricIndex = i; }
            var icon = complicationIcon(metricIndex, icons[metricIndex]);
            var font = metricFont(metricIndex, rowFont != null ? rowFont : uniformFont);
            var text = complicationText(metricIndex, values[metricIndex]);
            var place = subtitlePlaceFor(metricIndex);
            var subtitle = complicationSubtitle(metricIndex);
            var width = iconBoxWidth(icon);
            if (width > 0) { width += 2; }
            width += dc.getTextWidthInPixels(text, font);
            if (subtitle != null && place != 0) {
                width += dc.getTextWidthInPixels(subtitle, subtitleFontFor(place)) + 3;
            }
            slots.add(i);
            widths.add(width);
        }
        var total = 0;
        for (var k = 0; k < widths.size(); k += 1) { total += widths[k]; }
        if (slots.size() > 1) { total += (slots.size() - 1) * gap; }
        return [slots, widths, total];
    }

    function drawBottomMetrics(dc, lowPower, color, values, icons, uniformFont) {
        var customComplications = Application.Properties.getValue("useCustomComplications") == true;
        for (var row = 0; row < 2; row += 1) {
            var y = (row == 0 ? 257 : 304) + 22;
            // Measure the row first, then place its values as one block with equal gaps: three
            // slots centred on their own third look lopsided as soon as one value is longer,
            // while a centred block always reads symmetric.
            var limits = bottomRowLimits(y);
            var span = limits[1] - limits[0];
            var gap = BOTTOM_SLOT_GAP;
            var rowFont = null;
            var measured = measureBottomRow(dc, row, values, icons, uniformFont, gap, rowFont);
            var slots = measured[0];
            if (slots.size() == 0) { continue; }
            // The equal gaps are the point of this layout, so they give way first (12 -> 8),
            // before the row is allowed to change anything the eye reads.
            while (measured[2] > span && gap > BOTTOM_SLOT_GAP_MIN) {
                gap -= 2;
                measured = measureBottomRow(dc, row, values, icons, uniformFont, gap, rowFont);
            }
            // Still wider than the space between the numerals: drop to the next font size that
            // fits, largest first so the change is as small as it can be, and keep the tighter
            // gap if that is what makes it fit.
            if (measured[2] > span) {
                for (var f = 1; f < mMetricFonts.size(); f += 1) {
                    var attempt = measureBottomRow(dc, row, values, icons, uniformFont, BOTTOM_SLOT_GAP, mMetricFonts[f]);
                    if (attempt[2] <= span) {
                        gap = BOTTOM_SLOT_GAP;
                        rowFont = mMetricFonts[f];
                        measured = attempt;
                        break;
                    }
                    attempt = measureBottomRow(dc, row, values, icons, uniformFont, BOTTOM_SLOT_GAP_MIN, mMetricFonts[f]);
                    if (attempt[2] <= span) {
                        gap = BOTTOM_SLOT_GAP_MIN;
                        rowFont = mMetricFonts[f];
                        measured = attempt;
                        break;
                    }
                }
            }
            slots = measured[0];
            var widths = measured[1];
            var blockWidth = measured[2];
            var left = 227 - blockWidth / 2;
            if (blockWidth <= span) {
                if (left + blockWidth > limits[1]) { left = limits[1] - blockWidth; }
                if (left < limits[0]) { left = limits[0]; }
            }
            // Nothing fits even then: stay centred on the dial, so both ends give the same
            // little room instead of one end hiding under a numeral.
            var cursor = left;
            for (var k = 0; k < slots.size(); k += 1) {
                var i = slots[k];
                var metricIndex = bottomSlotIndex(i);
                if (metricIndex >= values.size()) { metricIndex = i; }
                var icon = complicationIcon(metricIndex, icons[metricIndex]);
                // The lane is exactly the measured width, so the layout above stands as is.
                drawPackedMetricWithFont(dc, cursor + widths[k] / 2, y, widths[k], icon, complicationText(metricIndex, values[metricIndex]), color, lowPower ? color : metricAccent(icon), metricFont(metricIndex, rowFont != null ? rowFont : uniformFont), complicationSubtitle(metricIndex), [cursor, cursor + widths[k]], subtitlePlaceFor(metricIndex));
                cursor += widths[k] + gap;
            }
        }
        for (var i = 0; i < 6; i += 1) {
            var cfgId = mUseConfiguredComplications && !customComplications ? mConfiguredComplications[i] : null;
            var cfgValid = cfgId != null && cfgId.getType() != Complications.COMPLICATION_TYPE_INVALID;
            if (cfgValid) {
                drawConfiguredComplication(dc, i, lowPower, color, values, icons, uniformFont);
            }
        }
        drawSelectedComplicationOutline(dc);
    }

    // Largest font that fits every given text, so all complication values share one size.
    function uniformComplicationFont(dc, texts, maxWidth, preferredFont) {
        var candidates = [preferredFont];
        for (var i = 0; i < mMetricFonts.size(); i += 1) { candidates.add(mMetricFonts[i]); }
        for (var i = 0; i < candidates.size(); i += 1) {
            var candidate = candidates[i];
            if (candidate == null) { continue; }
            var fits = true;
            for (var t = 0; t < texts.size(); t += 1) {
                if (dc.getTextWidthInPixels(texts[t], candidate) > maxWidth) { fits = false; break; }
            }
            if (fits) { return candidate; }
        }
        return mMetricFonts[mMetricFonts.size() - 1];
    }

    // Text a configured system complication would show in slot `index`, for uniform sizing.
    function configuredComplicationText(index, values, icons) {
        var id = mConfiguredComplications[index];
        if (id == null || id.getType() == Complications.COMPLICATION_TYPE_INVALID) { return null; }
        var metricIndex = configuredMetricIndex(id.getType());
        if (metricIndex >= 0 && metricIndex < values.size()) { return values[metricIndex]; }
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return null;
        }
        if (data == null) { return null; }
        var valueText = data.value == null ? "" : data.value.toString();
        var unit = complicationUnit(data.unit);
        if (valueText.length() > 0 && unit.length() > 0) { valueText += unit; }
        if (valueText.length() == 0) { valueText = "--"; }
        return valueText;
    }

    function drawSelectedComplicationOutline(dc) {
        if (mSelectedComplicationIdentifier == null) { return; }
        var index = mSelectedComplicationIdentifier - 1;
        if (index < 0 || index >= 10) { return; }
        // Same bounds as the complication drawable, so the outline always encloses the content.
        var b = complicationBounds(index);
        var left = b[0] / mScreenScale;
        var top = b[1] / mScreenScale;
        var w = b[2] / mScreenScale;
        var h = b[3] / mScreenScale;
        dc.setColor(0xFFD34E, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(left, top, w, h, 6);
        dc.drawRoundedRectangle(left + 2, top + 2, w - 4, h - 4, 4);
    }

    function updateComplicationSettings(settings) {
        if (settings == null || settings.complicationSettings == null) {
            mUseConfiguredComplications = false;
            return;
        }
        mConfiguredComplications = [null, null, null, null, null, null, null, null, null, null];
        var rows = settings.complicationSettings;
        var setCount = 0;
        for (var i = 0; i < rows.size(); i += 1) {
            var row = rows[i];
            var identifier = row.uniqueIdentifier;
            if (identifier != null && identifier >= 1 && identifier <= 10) {
                mConfiguredComplications[identifier - 1] = row.complicationId;
                if (row.complicationId != null && row.complicationId.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                    setCount += 1;
                }
            }
        }
        // Only when every slot is untouched (Invalid) do we ignore the Data menu and
        // use the app's own per-slot settings. As soon as one slot is set in Data,
        // configured values win per slot; untouched slots still fall back to app settings.
        if (setCount == 0) {
            mUseConfiguredComplications = false;
            return;
        }
        mUseConfiguredComplications = true;
        if (!mEditMode && !mComplicationCallbackRegistered) {
            // Register before subscribing so the initial value update is not missed.
            Complications.registerComplicationChangeCallback(method(:onComplicationChange));
            mComplicationCallbackRegistered = true;
        }
        if (!mEditMode) {
            for (var i = 0; i < mConfiguredComplications.size(); i += 1) {
                var id = mConfiguredComplications[i];
                if (id != null) {
                    try {
                        Complications.subscribeToUpdates(id);
                    } catch (e) {
                        // Some system complication IDs may be unavailable on this device.
                    }
                }
            }
        }
        WatchUi.requestUpdate();
    }

    function onComplicationChange(id as Complications.Id) as Void {
        WatchUi.requestUpdate();
    }

    function drawConfiguredComplication(dc, index, lowPower, color, values, icons, uniformFont) {
        var id = mConfiguredComplications[index];
        if (id == null || id.getType() == Complications.COMPLICATION_TYPE_INVALID) { return; }
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return;
        }
        if (data == null) { return; }
        var type = id.getType();
        var metricIndex = configuredMetricIndex(type);
        if (metricIndex >= 0 && metricIndex < values.size()) {
            var centerX = [136, 227, 318][index % 3];
            var centerY = index < 3 ? 279 : 326;
            // VO2max run and bike have different values: take the complication's own value.
            var text = complicationText(metricIndex, values[metricIndex]);
            if (metricIndex == 32 && data.value != null) { text = data.value.toString(); }
            var bnds = bottomSlotBounds(index, Application.Properties.getValue("useCustomComplications") == true);
            var dialLimits = bottomRowLimits(centerY);
            if (bnds[0] < dialLimits[0]) { bnds[0] = dialLimits[0]; }
            if (bnds[1] > dialLimits[1]) { bnds[1] = dialLimits[1]; }
            drawPackedMetricWithFont(dc, centerX, centerY, 86, complicationIcon(metricIndex, icons[metricIndex]), text, color,
                lowPower ? color : metricAccent(complicationIcon(metricIndex, icons[metricIndex])), metricFont(metricIndex, uniformFont), complicationSubtitle(metricIndex), bnds, subtitlePlaceFor(metricIndex));
            return;
        }
        var value = data.value;
        var valueText = value == null ? "" : value.toString();
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_5K || type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_10K ||
            type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_HALF_MARATHON || type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_MARATHON) {
            valueText = raceTimeText(value); // seconds -> minutes
        } else if (type == Complications.COMPLICATION_TYPE_WEEKLY_RUN_DISTANCE || type == Complications.COMPLICATION_TYPE_WEEKLY_BIKE_DISTANCE) {
            valueText = value == null ? "--" : (value / 1000.0).format("%.1f") + "km";
        } else if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) {
            valueText = recoveryText(value);
        } else {
            var unit = complicationUnit(data.unit);
            if (valueText.length() > 0 && unit.length() > 0) { valueText += unit; }
        }
        if (valueText.length() == 0) { valueText = "--"; }
        var label = data.shortLabel;
        if (label == null || label.length() == 0) { label = data.longLabel; }
        var centerX = [136, 227, 318][index % 3];
        var centerY = index < 3 ? 279 : 326;
        var valueFont = fitTextFont(dc, valueText, 80, uniformFont);
        drawText(dc, centerX, centerY - 6, valueText, valueFont, lowPower ? color : Graphics.COLOR_WHITE);
        if (label != null && label.length() > 0 && label != valueText) {
            var labelFont = fitTextFont(dc, label, 80, mMetricFonts[6]);
            drawText(dc, centerX, centerY + 15, label, labelFont, lowPower ? color : Graphics.COLOR_WHITE);
        }
    }

    // Prefer values from the same device APIs used by the on-watch complication menu.
    function configuredMetricIndex(type) {
        if (type == Complications.COMPLICATION_TYPE_BATTERY) { return 5; }
        if (type == Complications.COMPLICATION_TYPE_STEPS) { return 0; }
        if (type == Complications.COMPLICATION_TYPE_HEART_RATE) { return 1; }
        if (type == Complications.COMPLICATION_TYPE_ALTITUDE) { return 2; }
        if (type == Complications.COMPLICATION_TYPE_CALORIES) { return 3; }
        if (type == Complications.COMPLICATION_TYPE_INTENSITY_MINUTES) { return 4; }
        if (type == Complications.COMPLICATION_TYPE_FLOORS_CLIMBED) { return 14; }
        if (type == Complications.COMPLICATION_TYPE_WHEELCHAIR_PUSHES) { return 14; }
        if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) { return 20; }
        if (type == Complications.COMPLICATION_TYPE_STRESS) { return 19; }
        if (type == Complications.COMPLICATION_TYPE_RESPIRATION_RATE) { return 18; }
        if (type == Complications.COMPLICATION_TYPE_SEA_LEVEL_PRESSURE) { return 24; }
        if (type == Complications.COMPLICATION_TYPE_CURRENT_TEMPERATURE) { return 6; }
        if (type == Complications.COMPLICATION_TYPE_CURRENT_WEATHER) { return 6; }
        if (type == Complications.COMPLICATION_TYPE_HIGH_LOW_TEMPERATURE) { return 7; }
        if (type == Complications.COMPLICATION_TYPE_BODY_BATTERY) { return 30; }
        if (type == Complications.COMPLICATION_TYPE_PULSE_OX) { return 31; }
        if (type == Complications.COMPLICATION_TYPE_VO2MAX_RUN) { return 32; }
        if (type == Complications.COMPLICATION_TYPE_VO2MAX_BIKE) { return 32; }
        if (type == Complications.COMPLICATION_TYPE_DATE) { return 34; }
        if (type == Complications.COMPLICATION_TYPE_WEEKDAY_MONTHDAY) { return 11; }
        if (type == Complications.COMPLICATION_TYPE_CALENDAR_EVENTS) { return 35; }
        if (type == Complications.COMPLICATION_TYPE_NOTIFICATION_COUNT) { return 36; }
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_5K) { return 37; }
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_10K) { return 38; }
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_HALF_MARATHON) { return 39; }
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_MARATHON) { return 40; }
        if (type == Complications.COMPLICATION_TYPE_SLEEP_SCORE) { return 41; }
        if (type == Complications.COMPLICATION_TYPE_TRAINING_STATUS) { return 42; }
        if (type == Complications.COMPLICATION_TYPE_WEEKLY_RUN_DISTANCE) { return 43; }
        if (type == Complications.COMPLICATION_TYPE_WEEKLY_BIKE_DISTANCE) { return 44; }
        if (type == Complications.COMPLICATION_TYPE_NOTIFICATION_COUNT) { return 36; }
        return -1;
    }

    function complicationUnit(unit) {
        if (unit == null) { return ""; }
        if (unit instanceof Lang.String) { return " " + unit; }
        if (unit == Complications.UNIT_DISTANCE) { return "m"; }
        if (unit == Complications.UNIT_ELEVATION) { return "m"; }
        if (unit == Complications.UNIT_HEIGHT) { return "m"; }
        if (unit == Complications.UNIT_SPEED) { return "m/s"; }
        if (unit == Complications.UNIT_TEMPERATURE) { return "°"; }
        if (unit == Complications.UNIT_WEIGHT) { return "g"; }
        return "";
    }

    function complicationBounds(index) {
        if (index >= 6) {
            var topCenters = [142, 312];
            var topY = index < 8 ? 166 : 200;
            var left = (topCenters[(index - 6) % 2] - 65) * mScreenScale;
            // Content is vertically centered at topY (value) with the subtitle at topY+16,
            // so start the box high enough to enclose the full digit height.
            var y = (topY - 26) * mScreenScale;
            return [left, y, 130 * mScreenScale, 64 * mScreenScale];
        }
        var centerX = [136, 227, 318][index % 3];
        var top = index < 3 ? 257 : 304;
        var left = (centerX - 50) * mScreenScale;
        var y = (top - 10) * mScreenScale;
        var width = 100 * mScreenScale;
        var height = 64 * mScreenScale;
        return [left, y, width, height];
    }

    function getComplicationDrawable(identifier) {
        if (identifier == null || identifier < 1 || identifier > 10) { return null; }
        mSelectedComplicationIdentifier = identifier;
        var bounds = complicationBounds(identifier - 1);
        var drawable = new VreDoComplicationBounds({
            :locX => bounds[0], :locY => bounds[1], :width => bounds[2], :height => bounds[3]
        });
        var box = new Graphics.BoundingBox();
        box.addRectangle(bounds[0].toNumber(), bounds[1].toNumber(), bounds[2].toNumber(), bounds[3].toNumber());
        WatchUi.requestUpdate();
        return new WatchUi.ComplicationDrawableRef({:drawable => drawable, :boundingBox => box});
    }

    function getTappedComplication(x, y) {
        var px = x / mScreenScale;
        var py = y / mScreenScale;
        // Hit-test against the exact outline/drawable bounds of each slot.
        for (var i = 0; i < 10; i += 1) {
            var b = complicationBounds(i);
            var left = b[0] / mScreenScale;
            var top = b[1] / mScreenScale;
            var w = b[2] / mScreenScale;
            var h = b[3] / mScreenScale;
            if (px >= left && px <= left + w && py >= top && py <= top + h) { return i + 1; }
        }
        return null;
    }

    function drawBottomLocation(dc, weather, lowPower, color) {
        var place = weatherLocation(weather);
        var iconColor = lowPower ? color : 0xD5DCE1;
        var y = 385;
        var iconWidth = 24;
        var gap = 5;
        // The location sits in the same band as the numerals 7 and 5, so it follows the rule of
        // the complication rows: it never runs under them and only loses a font size when the
        // name is too long to fit between them.
        var limits = bottomRowLimitsFor(y, LOCATION_NUMERAL_CLEAR_X);
        var span = limits[1] - limits[0];
        var selectedFont = fitTextFont(dc, place, span - iconWidth - gap, mLocationFont);
        var textWidth = dc.getTextWidthInPixels(place, selectedFont);
        var groupWidth = iconWidth + gap + textWidth;
        var groupLeft = 227 - groupWidth / 2;
        if (groupLeft + groupWidth > limits[1]) { groupLeft = limits[1] - groupWidth; }
        if (groupLeft < limits[0]) { groupLeft = limits[0]; }
        drawLocationIcon(dc, groupLeft + iconWidth / 2, y, iconColor);
        dc.setColor(iconColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(groupLeft + iconWidth + gap, y, selectedFont, place, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function metricAccent(icon) {
        if (icon == 0 || icon == 4) { return 0xFFB04B; }
        if (icon == 1) { return 0xFF6E73; }
        if (icon == 5) { return 0xA8DDEB; }
        if (icon == 6) { return 0x70D9A0; }
        if (icon == 9) { return 0xCFE8FF; } // snow
        if (icon == 39) { return 0x9AD5F5; }
        if (icon == 40) { return 0x5FD3C8; }
        if (icon == 41) { return 0x6FB7E8; }
        if (icon == 56 || icon == 57) { return 0xC7A2FF; }
        if (icon == 58) { return 0x9FD8FF; }
        if (icon == 59) { return 0xB9C4CC; }
        if (icon == 60) { return 0xC8B48A; }
        if (icon == 61) { return 0x8A9099; }
        if (icon == 62) { return 0x6FB7E8; }
        if (icon == 63) { return 0x74C4F0; }
        if (icon == 42) { return 0x8FB8FF; }
        if (icon == 43 || icon == 44) { return 0xF0C45A; }
        if (icon == 45) { return 0xA9A6FF; }
        if (icon == 46) { return 0xE3B0FF; }
        if (icon == 47) { return 0xFF9E6E; }
        if (icon == 48) { return 0x9BE07A; }
        if (icon == 49) { return 0xD9C46A; }
        if (icon == 50) { return 0xAFC4D4; }
        if (icon == 51) { return 0xFFCF5C; }
        if (icon >= 52 && icon <= 55) { return 0xFF8F7A; }
        if (icon == 56) { return 0xCFE8FF; }
        if (icon >= 8 && icon <= 12) { return 0x6FB7E8; }
        return 0xD6B641;
    }

    function configuredTopMetricIndex(i) {
        if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
            var id = mConfiguredComplications[6 + i];
            if (id != null && id.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                var mi = configuredMetricIndex(id.getType());
                if (mi >= 0) { return mi; }
            }
        }
        return -1;
    }

    function drawWeatherDetails(dc, weather, lowPower, color, values, icons, uniformFont) {
        var keys = ["top1", "top2", "top3", "top4"];
        var defaults = [8, 34, 10, 11];
        var positions = [[142, 166], [0, 166], [142, 200], [0, 200]];
        // The right-hand column is placed dynamically: it starts after the temperature/"upd"
        // block, whose width follows the value ("8°" vs "-15°"), and is centred in what is
        // left of the display, so a long value can never run into that text or off the dial.
        var rightLeft = 249;
        if (mCenterTextRight != null && mCenterTextRight + 6 > rightLeft) {
            rightLeft = Math.round(mCenterTextRight) + 6;
        }
        var rightLimit = 448;
        if (rightLeft > rightLimit - 96) { rightLeft = rightLimit - 96; }
        // Each column sits in the middle of its half of the dial (a quarter and three quarters
        // of the width), which keeps the two sides symmetrical. The bands below still push a
        // long value inwards, away from the temperature/"upd" text and off the display edge.
        var rightCenter = 340;
        var leftCenter = 454 - rightCenter;
        var leftLimit = 454 - rightLeft;
        if (leftLimit > 227) { leftLimit = 227; }
        for (var i = 0; i < 4; i += 1) {
            var px = positions[i][0];
            var py = positions[i][1];
            var rightColumn = px == 0;
            var center = rightColumn ? rightCenter : leftCenter;
            // Same precedence as the bottom slots: a valid Data-menu selection wins;
            // an untouched (Invalid) slot falls back to the app setting.
            var cmi = configuredTopMetricIndex(i);
            if (cmi < 0 && mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
                var cid = mConfiguredComplications[6 + i];
                if (cid != null && cid.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                    drawConfiguredTopGeneric(dc, center, py, cid, color, lowPower, uniformFont);
                    continue;
                }
            }
            var selected = cmi >= 0 ? cmi + 1 : settingNumber(keys[i], defaults[i]);
            if (selected == 0) { continue; }
            var mi = selected - 1;
            if (mi < 0 || mi >= values.size()) { continue; }
            var icon = complicationIcon(mi, icons[mi]);
            var text = complicationText(mi, values[mi]);
            var slotFont = metricFont(mi, uniformFont);
            var tb = [6, leftLimit];
            // The rain-chance hour rides on the same line, so its width comes off the room.
            var besideRoom = 0;
            var besideLabel = complicationSubtitle(mi);
            if (subtitlePlaceFor(mi) != 0 && besideLabel != null) { besideRoom = dc.getTextWidthInPixels(besideLabel, subtitleFontFor(subtitlePlaceFor(mi))) + 3; }
            if (rightColumn) {
                tb = [rightLeft, rightLimit];
                var iconWidth = icon >= 0 ? 15 : 0;
                slotFont = fitTextFont(dc, text, rightLimit - rightLeft - iconWidth - besideRoom, slotFont);
            } else {
                var leftIconWidth = icon >= 0 ? 15 : 0;
                slotFont = fitTextFont(dc, text, leftLimit - 6 - leftIconWidth - besideRoom, slotFont);
            }
            drawPackedWeatherDetail(dc, center, py, 126, icon, text, color, lowPower ? color : metricAccent(icon), slotFont, complicationSubtitle(mi), tb, subtitlePlaceFor(mi));
        }
    }

    // Generic rendering for a top slot set in the Data menu to a type without a metric mapping.
    function drawConfiguredTopGeneric(dc, cx, cy, id, color, lowPower, uniformFont) {
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return;
        }
        if (data == null) { return; }
        var valueText = data.value == null ? "--" : data.value.toString();
        var unit = complicationUnit(data.unit);
        if (valueText != "--" && unit.length() > 0) { valueText += unit; }
        var type = id.getType();
        if (type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_5K || type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_10K ||
            type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_HALF_MARATHON || type == Complications.COMPLICATION_TYPE_RACE_PREDICTOR_MARATHON) {
            valueText = raceTimeText(data.value);
        } else if (type == Complications.COMPLICATION_TYPE_WEEKLY_RUN_DISTANCE || type == Complications.COMPLICATION_TYPE_WEEKLY_BIKE_DISTANCE) {
            valueText = data.value == null ? "--" : (data.value / 1000.0).format("%.1f") + "km";
        } else if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) {
            valueText = recoveryText(data.value);
        }
        var font = fitTextFont(dc, valueText, 110, uniformFont);
        dc.setColor(lowPower ? color : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy, font, valueText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Keep an overlong complication inside its own lane: shift it right/left so it
    // does not cross into the neighbouring slot (bounds = [minLeft, maxRight]).
    // Width each metric icon really paints: they are drawn around their centre, and several
    // of them are wider than the old 14 px box, so a fixed box made two neighbouring slots look
    // glued together. The value is the drawn width in the 454 px space.
    function iconBoxWidth(icon) {
        if (icon < 0) { return 0; }
        if (icon == 4) { return 25; }   // flame
        if (icon == 5) { return 26; }   // mountain
        if (icon == 6) { return 15; }   // battery
        if (icon == 15) { return 15; }  // body battery
        if (icon == 16) { return 13; }  // drop
        if (icon == 17) { return 11; }  // thermometer
        if (icon == 19) { return 23; }  // wind
        if (icon == 21) { return 18; }  // route
        if (icon == 22) { return 19; }  // stairs
        return 21;
    }

    // Keep an overlong group inside its lane. The right edge is applied last on purpose: when a
    // lane is narrower than the value, a dial numeral on that side wins over the gap towards the
    // neighbour, because the value must never be read together with a numeral.
    function clampGroupLeft(center, groupWidth, bounds) {
        var groupLeft = center - groupWidth / 2;
        if (bounds != null) {
            if (groupLeft < bounds[0]) { groupLeft = bounds[0]; }
            if (groupLeft + groupWidth > bounds[1]) { groupLeft = bounds[1] - groupWidth; }
        }
        return groupLeft;
    }

    function drawPackedWeatherDetail(dc, center, y, slotWidth, kind, text, color, iconColor, uniformFont, subtitle, bounds, subtitlePlace) {
        var iconWidth = iconBoxWidth(kind);
        var gap = iconWidth > 0 ? 2 : 0;
        var smallGap = subtitle != null && subtitlePlace != 0 ? 3 : 0;
        var smallFont = subtitleFontFor(subtitlePlace);
        var smallWidth = smallGap > 0 ? dc.getTextWidthInPixels(subtitle, smallFont) + smallGap : 0;
        var beforeWidth = subtitlePlace < 0 ? smallWidth : 0;
        var afterWidth = subtitlePlace > 0 ? smallWidth : 0;
        var selectedFont = uniformFont;
        var textWidth = dc.getTextWidthInPixels(text, selectedFont);
        var groupWidth = iconWidth + gap + beforeWidth + textWidth + afterWidth;
        var groupLeft = clampGroupLeft(center, groupWidth, bounds);
        if (kind >= 0) { drawMetricIcon(dc, kind, groupLeft + iconWidth / 2, y, iconColor); }
        var valueLeft = groupLeft + iconWidth + gap + beforeWidth;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(valueLeft, y, selectedFont, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (subtitle != null) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            var subtitleX = valueLeft;
            var subtitleY = y + 16;
            if (subtitlePlace > 0) {
                subtitleX = valueLeft + textWidth + smallGap;
                subtitleY = y;
            } else if (subtitlePlace < 0) {
                // The room was reserved before the value: draw it there, not over the digits.
                subtitleX = groupLeft + iconWidth + gap;
                subtitleY = y;
            }
            dc.drawText(subtitleX, subtitleY, smallFont, subtitle, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    function drawNextSunEvent(dc, weather, lowPower, color) {
        var solar = nextSunEvent(weather);
        var iconColor = lowPower ? color : 0xD6B641;
        drawPackedMetricWithFont(dc, 227, 92, 256, solar[:sunrise] ? 2 : 3, solar[:time], color, iconColor, mValueFont, null, null, 0);
    }

    function drawWeatherCenter(dc, cx, cy, weather, lowPower, textColor, accent) {
        var owmT = useOwm() ? owmProp("owmTemp") : null;
        var temperature = value(owmT != null ? owmT.toNumber() : (weather == null ? null : weather.temperature), "--") + "°";
        // Today's high (top line) and low (bottom line), stacked in the gap between the
        // condition icon and the current temperature.
        var lowHigh = todayLowHigh();
        var highText = lowHigh[1] == null ? null : value(lowHigh[1], "--") + "°";
        var lowText = lowHigh[0] == null ? null : value(lowHigh[0], "--") + "°";
        var stackFont = mMetricFonts[5];
        var stackWidth = 0;
        if (highText != null) { stackWidth = dc.getTextWidthInPixels(highText, stackFont); }
        if (lowText != null) {
            var lowWidth = dc.getTextWidthInPixels(lowText, stackFont);
            if (lowWidth > stackWidth) { stackWidth = lowWidth; }
        }
        var iconWidth = 64;
        // The icon glyph is narrower than its box, so the empty space kept around it is small.
        var iconGap = 3;
        var stackGap = stackWidth > 0 ? 2 : 0;
        var textFont = fitTextFont(dc, temperature, 300 - iconWidth - iconGap - stackWidth - stackGap, mTempFont);
        var textWidth = dc.getTextWidthInPixels(temperature, textFont);
        var groupWidth = iconWidth + iconGap + stackWidth + stackGap + textWidth;
        var groupLeft = cx - groupWidth / 2;
        var iconX = groupLeft + iconWidth / 2;
        if (lowPower) { drawAodWeatherIcon(dc, iconX, cy - 5, textColor, weather); }
        else { drawWeatherIcon(dc, iconX, cy - 5, weather); }
        if (stackWidth > 0) {
            // Both values are centred on one column, high over low, with a short dash
            // between them so the pair reads as one block.
            var stackCenter = groupLeft + iconWidth + iconGap + stackWidth / 2;
            dc.setColor(lowPower ? textColor : 0xC3C9CF, Graphics.COLOR_TRANSPARENT);
            if (highText != null) {
                dc.drawText(stackCenter, cy - 28, stackFont, highText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            if (highText != null && lowText != null) {
                dc.drawLine(stackCenter - 7, cy - 11, stackCenter + 7, cy - 11);
            }
            if (lowText != null) {
                dc.drawText(stackCenter, cy + 6, stackFont, lowText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
        var textLeft = groupLeft + iconWidth + iconGap + stackWidth + stackGap;
        dc.setColor(textColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(textLeft, cy - 10, textFont, temperature, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        var textRight = textLeft + textWidth;
        var upd = weatherUpdateText();
        if (upd != null) {
            var updCenter = textLeft + textWidth / 2;
            var updRight = updCenter + dc.getTextWidthInPixels(upd, mMetricFonts[7]) / 2;
            if (updRight > textRight) { textRight = updRight; }
            dc.setColor(lowPower ? textColor : 0x8A9099, Graphics.COLOR_TRANSPARENT);
            dc.drawText(updCenter, cy + 16, mMetricFonts[7], upd, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        mCenterTextRight = textRight;
    }

    function drawCenteredFitText(dc, x, y, text, preferredFont, maxWidth, color) {
        var selectedFont = fitTextFont(dc, text, maxWidth, preferredFont);
        drawText(dc, x, y, text, selectedFont, color);
    }

    function drawDateBox(dc, lowPower, ink, accent, left) {
        var top = 223;
        var width = 170;
        var height = 34;
        var frame = lowPower ? 0x55595D : 0x858A8F;
        dc.setColor(frame, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(left, top, width, height);
        var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var weekday = dateInfo.day_of_week.substring(0, 2).toUpper();
        var dateText = weekday + " " + dateInfo.day.format("%02d") + " " + dateInfo.month.toUpper();
        drawCenteredFitText(dc, left + width / 2, top + height / 2, dateText, mValueFont, width - 6, lowPower ? ink : accent);
        dc.setColor(lowPower ? 0x55595D : 0x8A9099, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left + width - 10, top + height + 9, mMetricFonts[7], APP_VERSION, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function fitTextFont(dc, text, maxWidth, preferredFont) {
        if (preferredFont != null && dc.getTextWidthInPixels(text, preferredFont) <= maxWidth) { return preferredFont; }
        for (var i = 0; i < mMetricFonts.size(); i += 1) {
            var candidate = mMetricFonts[i];
            if (dc.getTextWidthInPixels(text, candidate) <= maxWidth) { return candidate; }
        }
        return mMetricFonts[mMetricFonts.size() - 1];
    }

    function drawDatePanel(dc, clock) {
        drawPanel(dc, 70, 67, 94, 48, 0x252B31);
        drawDateContents(dc, 0xF2F5F7);
    }

    function drawLowPowerFace(dc, cx, cy, clock, weather) {
        // Keep the same information in AMOLED always-on mode while avoiding
        // filled panels so the update remains within Garmin's pixel budget.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        var dim = 0x777D82;
        drawDateContents(dc, dim);
        var solar = nextSunEvent(weather);
        drawMetricValue(dc, 70, 121, 94, 49, solar[:sunrise] ? 2 : 3, solar[:time], dim, dim);
        drawWeatherContents(dc, weather, true, dim);
        drawTimeContents(dc, cx, cy, clock, dim);

        var monitor = ActivityMonitor.getInfo();
        var heartRate = latestHeartRate();
        var altitude = latestElevation();
        var stats = System.getSystemStats();
        var altitudeText = altitude == null ? "--" : altitude.format("%d") + "m";
        var activeMinutes = monitor.activeMinutesWeek;
        var weeklyMinutes = (activeMinutes == null || activeMinutes.total == null) ? "--m" : activeMinutes.total.format("%d") + "m";
        drawMetricValue(dc, 62, 271, 94, 50, 0, grouped(monitor.steps), dim, dim);
        drawMetricValue(dc, 180, 271, 94, 50, 1, value(heartRate, "--") + "bpm", dim, dim);
        drawMetricValue(dc, 298, 271, 94, 50, 5, altitudeText, dim, dim);
        drawMetricValue(dc, 62, 327, 94, 50, 4, grouped(activeCalories(monitor.calories)), dim, dim);
        drawMetricValue(dc, 180, 327, 94, 50, 7, weeklyMinutes, dim, dim);
        drawMetricValue(dc, 298, 327, 94, 50, 6, (stats.battery == null ? "--" : stats.battery.format("%d")) + "%", dim, dim);
    }

    function currentDateLine() {
        var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return dateInfo.day.format("%02d") + " " + dateInfo.day_of_week + " " + dateInfo.month;
    }

    function drawAodWeatherIcon(dc, x, y, color, weather) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var condition = weather == null ? Weather.CONDITION_UNKNOWN : weather.condition;
        var night = isNightAt(weather);
        var sunny = condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR;
        var storm = condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS;
        if (sunny && !night) {
            dc.drawCircle(x, y, 9);
            dc.drawLine(x, y - 15, x, y - 11);
            dc.drawLine(x, y + 11, x, y + 15);
            dc.drawLine(x - 15, y, x - 11, y);
            dc.drawLine(x + 11, y, x + 15, y);
        } else {
            if (night) {
                dc.drawCircle(x + 7, y - 9, 7);
                dc.drawLine(x + 7, y - 18, x + 7, y - 15);
                dc.drawLine(x + 14, y - 9, x + 17, y - 9);
            }
            if (!sunny || !night) {
            dc.drawCircle(x - 7, y, 7);
            dc.drawCircle(x, y - 4, 9);
            dc.drawCircle(x + 8, y + 1, 6);
            dc.drawLine(x - 13, y + 5, x + 14, y + 5);
            if (isRainCondition(condition) || storm) {
                dc.drawLine(x - 7, y + 9, x - 9, y + 14);
                dc.drawLine(x + 2, y + 9, x, y + 14);
            } else if (isSnowCondition(condition)) {
                drawSnowflake(dc, x - 6, y + 14);
                drawSnowflake(dc, x + 6, y + 14);
            } else if (condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY) {
                dc.drawLine(x - 12, y + 11, x + 12, y + 11);
                dc.drawLine(x - 9, y + 16, x + 9, y + 16);
            }
            if (storm) {
                dc.drawLine(x + 5, y + 7, x, y + 14);
                dc.drawLine(x, y + 14, x + 4, y + 14);
                dc.drawLine(x + 4, y + 14, x + 1, y + 19);
            }
            }
        }
    }

    // OpenWeatherMap data fetched by the background service and stored in properties.
    // Reading app properties is relatively slow on a real device and onUpdate()
    // evaluates this many times per frame (including always-on redraws), so the
    // values are read once per frame and reused by every complication slot.
    var mOwmLoaded = false;
    var mOwmEnabled = false;
    var mOwmValues = null;

    function refreshOwmCache() {
        mOwmLoaded = true;
        mOwmEnabled = false;
        mOwmValues = null;
        if (Application.Properties.getValue("weatherSource") != 1) { return; }
        var values = {};
        var keys = ["owmTemp", "owmHumidity", "owmWind", "owmPlace", "owmUpdated"];
        for (var i = 0; i < keys.size(); i += 1) {
            var v = Application.Properties.getValue(keys[i]);
            if (v == null) { continue; }
            v = v.toString();
            // Unset string properties come back as "" (not null), so treat blanks as missing.
            if (v.length() > 0) { values[keys[i]] = v; }
        }
        if (values["owmTemp"] == null) { return; }
        // Data older than a few hours is ignored so a failed refresh falls back to Garmin.
        var updated = values["owmUpdated"];
        var seconds = updated == null ? null : updated.toNumber();
        if (seconds != null && Time.now().value() - seconds > 3 * 60 * 60) { return; }
        mOwmValues = values;
        mOwmEnabled = true;
    }

    function useOwm() {
        if (!mOwmLoaded) { refreshOwmCache(); }
        return mOwmEnabled;
    }
    function owmProp(key) {
        if (!mOwmLoaded) { refreshOwmCache(); }
        return mOwmValues == null ? null : mOwmValues[key];
    }

    function weatherLocation(weather) {
        // OpenWeatherMap place name (synced from phone) wins when that source is selected.
        if (useOwm()) {
            var owmPlace = owmProp("owmPlace");
            if (owmPlace != null && owmPlace.length() > 0) { return owmPlace; }
        }
        // Live GPS fix first (updates continuously), weather observation position as fallback.
        var place = weather == null ? null : weather.observationLocationName;
        var hasGps = mPositionCache != null;
        var gpsGood = hasGps && (mPositionQuality == Position.QUALITY_GOOD ||
                                 mPositionQuality == Position.QUALITY_USABLE);
        var gpsTrusted = gpsGood || (hasGps && (mPositionQuality == null ||
                                                mPositionQuality == Position.QUALITY_LAST_KNOWN));

        var location = null;
        var usingWeatherFallback = false;
        if (gpsTrusted) {
            location = mPositionCache;
        } else {
            // A poor or unavailable indoor fix must not move a confirmed label.
            if (mLocationAnchorName != null) { return mLocationAnchorName; }
            location = weather == null ? null : weather.observationLocationPosition;
            usingWeatherFallback = location != null;
        }

        var degrees = location == null ? null : location.toDegrees();
        // In Romania, refine the weather position to commune level with the local UAT database.
        if (degrees != null && degrees.size() >= 2 && inRomania(degrees[0], degrees[1])) {
            // Hysteresis: jitter near the last place keeps the same label instead of
            // flipping to the next village every time the position is refreshed.
            // Use a wider radius (~6.6 km) for LAST_KNOWN (often coarse Wi-Fi/cell indoors).
            if (mLocationAnchorName != null) {
                var anchorLat = degrees[0] - mLocationAnchorLat;
                var anchorLon = (degrees[1] - mLocationAnchorLon) * 0.70;
                var threshold = gpsGood ? 0.0009 : 0.0036;
                if (anchorLat * anchorLat + anchorLon * anchorLon < threshold) {
                    return mLocationAnchorName;
                }
            }
            var city = nearestRomanianCity(degrees[0], degrees[1]);
            if (mLocDone) {
                if (city != null) {
                    // Anchor on a finished scan from a trusted GPS fix or initial weather fallback.
                    if (gpsTrusted || (usingWeatherFallback && mLocationAnchorName == null)) {
                        mLocationAnchorLat = degrees[0];
                        mLocationAnchorLon = degrees[1];
                        mLocationAnchorName = city;
                    }
                    return city;
                }
            } else if (mLocationAnchorName != null) {
                // The scan runs over several frames; keep the confirmed label
                // instead of showing the partial best (which jumps between chunks).
                return mLocationAnchorName;
            }
        }
        if (place != null && place.length() > 0) { return place; }
        if (degrees != null && degrees.size() >= 2) {
            return degrees[0].format("%.2f") + "," + degrees[1].format("%.2f");
        }
        return "NO FIX";
    }

    function inRomania(lat, lon) {
        return lat >= 43.6 && lat <= 48.3 && lon >= 20.2 && lon <= 29.8;
    }

    function positionsDisagree(first, second) {
        if (first == null || second == null) { return false; }
        var a = first.toDegrees();
        var b = second.toDegrees();
        if (a == null || b == null || a.size() < 2 || b.size() < 2) { return false; }
        var latDiff = a[0] - b[0];
        var lonDiff = a[1] - b[1];
        if (latDiff < 0) { latDiff = -latDiff; }
        if (lonDiff < 0) { lonDiff = -lonDiff; }
        return latDiff > 0.35 || lonDiff > 0.45;
    }

    // Caută cea mai apropiată localitate direct în stringurile compacte din resources.
    // Scanarea e incrementală (câte un chunk per apel) și cache-uită pe poziție,
    // ca să nu depășească watchdog-ul într-un singur onUpdate.
    var mLocKeyLat = null;
    var mLocKeyLon = null;
    var mLocName = null;
    var mLocDone = false;
    var mLocChunk = 0;
    var mLocBest = 0.08;
    var mLocClosest = null;

    function nearestRomanianCity(lat, lon) {
        // Compare integer milli-degrees: numeric comparison is reliable, while
        // comparing freshly built Strings with == is not (different objects).
        var keyLat = (lat * 1000).toNumber();
        var keyLon = (lon * 1000).toNumber();
        var samePosition = mLocKeyLat != null && mLocKeyLat == keyLat && mLocKeyLon == keyLon;
        if (mLocDone && samePosition) { return mLocName; }
        if (!samePosition) {
            mLocKeyLat = keyLat;
            mLocKeyLon = keyLon;
            mLocDone = false;
            mLocChunk = 0;
            mLocBest = 0.08;
            mLocClosest = null;
        }
        var ids = [:locdata0, :locdata1, :locdata2, :locdata3, :locdata4, :locdata5, :locdata6, :locdata7,
                   :locdata8, :locdata9, :locdata10, :locdata11, :locdata12, :locdata13, :locdata14, :locdata15,
                   :locdata16, :locdata17, :locdata18, :locdata19, :locdata20, :locdata21, :locdata22, :locdata23,
                   :locdata24, :locdata25, :locdata26, :locdata27, :locdata28, :locdata29, :locdata30, :locdata31,
                   :locdata32, :locdata33, :locdata34, :locdata35, :locdata36, :locdata37];
        // A watch face only redraws about once a minute, so scanning one chunk per
        // redraw took tens of minutes to resolve. Scan as many chunks as fit in a
        // small time budget instead; the rest continues on the next redraw.
        var deadline = System.getTimer() + 150;
        while (mLocChunk < ids.size() && System.getTimer() < deadline) {
            var chunk = WatchUi.loadResource(Rez.Strings[ids[mLocChunk]]);
            mLocChunk += 1;
            if (chunk != null) {
                var rest = chunk;
                while (rest.length() > 0) {
                    var semi = rest.find(";");
                    var entry = semi == null ? rest : rest.substring(0, semi);
                    var c1 = entry.find(",");
                    if (c1 != null) {
                        var tail = entry.substring(c1 + 1, entry.length());
                        var c2 = tail.find(",");
                        if (c2 != null) {
                            var la = tail.substring(0, c2).toFloat();
                            var lo = tail.substring(c2 + 1, tail.length()).toFloat();
                            var dlat = lat - la;
                            var dlon = (lon - lo) * 0.70;
                            var score = dlat * dlat + dlon * dlon;
                            if (score < mLocBest) {
                                mLocBest = score;
                                mLocClosest = entry.substring(0, c1);
                            }
                        }
                    }
                    if (semi == null) { break; }
                    rest = rest.substring(semi + 1, rest.length());
                }
            }
        }
        if (mLocChunk >= ids.size()) {
            mLocDone = true;
            mLocName = mLocBest < 0.08 ? mLocClosest : null;
        }
        return mLocDone ? mLocName : mLocClosest;
    }

    function settingNumber(key, fallback) {
        var value = Application.Properties.getValue(key);
        return value == null ? fallback : value;
    }

    function settingBoolean(key, fallback) {
        var value = Application.Properties.getValue(key);
        return value == null ? fallback : value;
    }

    function drawWeatherPanel(dc, weather) {
        drawPanel(dc, 171, 67, 204, 108, weatherBackground(weather));
        drawWeatherContents(dc, weather, false, Graphics.COLOR_WHITE);
    }

    function drawDateContents(dc, color) {
        drawCalendarIcon(dc, 91, 78, color);
        drawText(dc, 117, 103, currentDateLine(), mDateFont, color);
        dc.setColor(0x8A9099, Graphics.COLOR_TRANSPARENT);
        dc.drawText(168, 122, mMetricFonts[7], APP_VERSION, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawWeatherContents(dc, weather, lowPower, textColor) {
        var place = weatherLocation(weather);
        if (place.length() > 13) { place = place.substring(0, 13); }

        if (lowPower) { drawAodWeatherIcon(dc, 197, 89, textColor, weather); }
        else { drawWeatherIcon(dc, 197, 89, weather); }
        var owmT2 = useOwm() ? owmProp("owmTemp") : null;
        drawText(dc, 275, 88, value(owmT2 != null ? owmT2.toNumber() : (weather == null ? null : weather.temperature), "--") + "°C", mTempFont, textColor);
        var upd = useOwm() ? owmProp("owmUpdated") : weatherUpdateText();
        var updSeconds = upd == null ? null : upd.toNumber();
        if (updSeconds != null) {
            var t = new Time.Moment(updSeconds);
            var gi = Gregorian.info(t, Time.FORMAT_SHORT);
            upd = "upd " + gi.hour.format("%02d") + ":" + gi.min.format("%02d");
        } else {
            upd = useOwm() ? null : upd;
        }
        if (upd != null) {
            drawText(dc, 275, 112, upd, mMetricFonts[7], lowPower ? textColor : 0x8A9099);
        }
        drawLocationIcon(dc, 190, 121, textColor);
        drawText(dc, 286, 122, place, mSmallFont, textColor);

        var low = weather == null ? null : weather.lowTemperature;
        var high = weather == null ? null : weather.highTemperature;
        var days = dailyForecast();
        if (days != null && days.size() > 0 && days[0] != null) {
            if (low == null) { low = days[0].lowTemperature; }
            if (high == null) { high = days[0].highTemperature; }
        }
        var detailColor = lowPower ? textColor : 0xD5DCE1;
        drawThermometerIcon(dc, 177, 143, detailColor);
        drawText(dc, 226, 143, value(low, "--") + "°/" + value(high, "--") + "°", mSmallFont, detailColor);

        var wind = weather == null ? null : weather.windSpeed;
        var windText = wind == null ? "--" : (wind * 3.6).format("%d");
        var windColor = lowPower ? textColor : 0x72C8EF;
        drawWindIcon(dc, 277, 143, windColor);
        drawText(dc, 332, 143, windText + "km/h", mSmallFont, detailColor);

        var rain = rainChanceText();
        var decision = weatherDecision();
        var rainAt = rainAtText(decision);
        drawDropIcon(dc, 177, 162, windColor);
        drawText(dc, 226, 162, rain, mSmallFont, detailColor);
        drawDropIcon(dc, 277, 162, windColor);
        drawText(dc, 332, 162, rainAt, mSmallFont, detailColor);
    }

    function drawTimePanel(dc, cx, cy, clock) {
        drawPanel(dc, 35, 176, 384, 89, 0x070A0D);
        drawTimeContents(dc, cx, cy, clock, Graphics.COLOR_WHITE);
    }

    function drawTimeContents(dc, cx, cy, clock, color) {
        var text = clock.hour.format("%02d") + ":" + clock.min.format("%02d");
        drawText(dc, cx, cy + 1, text, mTimeFont, color);
    }

    function drawMetricCell(dc, x, y, width, height, icon, text, accent) {
        drawPanel(dc, x, y, width, height, 0x171C22);
        drawMetricValue(dc, x, y, width, height, icon, text, Graphics.COLOR_WHITE, accent);
    }

    function drawMetricValue(dc, x, y, width, height, icon, text, color, accent) {
        var iconX = x + 21;
        var iconY = y + height / 2;
        var iconColor = accent == null ? color : accent;
        drawMetricIcon(dc, icon, iconX, iconY, iconColor);
        var metricFont = width < 100 ? mCompactFont : mValueFont;
        drawText(dc, x + width * 0.70, iconY, text, metricFont, color);
    }

    function drawPackedMetric(dc, center, y, slotWidth, icon, text, color, accent) {
        drawPackedMetricWithFont(dc, center, y, slotWidth, icon, text, color, accent, mValueFont, null, null, 0);
    }

    function drawPackedMetricWithFont(dc, center, y, slotWidth, icon, text, color, accent, preferredFont, subtitle, bounds, subtitlePlace) {
        // Measure each changing value and fit it after the icon inside its own column.
        var iconWidth = iconBoxWidth(icon);
        var gap = iconWidth > 0 ? 2 : 0;
        var smallGap = subtitle != null && subtitlePlace != 0 ? 3 : 0;
        var smallFont = subtitleFontFor(subtitlePlace);
        var smallWidth = smallGap > 0 ? dc.getTextWidthInPixels(subtitle, smallFont) + smallGap : 0;
        var beforeWidth = subtitlePlace < 0 ? smallWidth : 0;
        var afterWidth = subtitlePlace > 0 ? smallWidth : 0;
        var selectedFont = preferredFont;
        var textWidth = dc.getTextWidthInPixels(text, selectedFont);
        var groupWidth = iconWidth + gap + beforeWidth + textWidth + afterWidth;
        var groupLeft = clampGroupLeft(center, groupWidth, bounds);
        var iconColor = accent == null ? color : accent;
        if (icon >= 0) { drawMetricIcon(dc, icon, groupLeft + iconWidth / 2, y, iconColor); }
        var valueLeft = groupLeft + iconWidth + gap + beforeWidth;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(valueLeft, y, selectedFont, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (subtitle != null) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            // Small text on the value's own line, in front of it ("tmr") or after it (the
            // rain-chance hour); every other subtitle keeps its own line under the value.
            var subtitleX = valueLeft;
            var subtitleY = y + 16;
            if (subtitlePlace > 0) {
                subtitleX = valueLeft + textWidth + smallGap;
                subtitleY = y;
            } else if (subtitlePlace < 0) {
                // The room was reserved before the value: draw it there, not over the digits.
                subtitleX = groupLeft + iconWidth + gap;
                subtitleY = y;
            }
            dc.drawText(subtitleX, subtitleY, smallFont, subtitle, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    function drawMetricIcon(dc, icon, iconX, iconY, iconColor) {
        if (icon == 0) { drawStepsIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 1) { drawHeartIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 2) { drawSunEventIcon(dc, iconX, iconY, true, iconColor); }
        else if (icon == 3) { drawSunEventIcon(dc, iconX, iconY, false, iconColor); }
        else if (icon == 4) { drawFlameIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 5) { drawMountainIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 6) { drawBatteryIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 7) { drawIntensityIcon(dc, iconX, iconY, iconColor); }
        else if (icon >= 8 && icon <= 12) { drawPrecipIcon(dc, iconX, iconY, icon, iconColor); }
        else if (icon == 13) { drawCalendarIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 14) { drawPrecipIcon(dc, iconX, iconY, 14, iconColor); }
        else if (icon == 15) { drawBodyBatteryIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 16) { drawDropIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 17) { drawThermoIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 18) { drawMinMaxIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 19) { drawWindIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 20) { drawCoinIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 21) { drawRouteIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 22) { drawStairsUpIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 23) { drawTargetIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 24) { drawClockIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 25) { drawMoveIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 26) { drawLungsIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 27) { drawStressIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 28) { drawMoonIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 29) { drawFeelsLikeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 30) { drawDewIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 31) { drawBarometerIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 32) { drawCompassIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 33) { drawFlagIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 34) { drawStairsDownIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 35) { drawClimbIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 36) { drawO2Icon(dc, iconX, iconY, iconColor); }
        else if (icon == 37) { drawWeekIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 38) { drawBellIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 39) { drawSkiIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 40) { drawSwimIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 41) { drawUmbrellaIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 42) { drawGlobeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 43) { drawStopwatchIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 44) { drawHourglassIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 45) { drawMoonStarIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 46) { drawEventIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 47) { drawRunnerIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 48) { drawBikeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 49) { drawTrainingStatusIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 50) { drawCloudIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 51) { drawSunRaysIcon(dc, iconX, iconY, iconColor); }
        else if (icon >= 52 && icon <= 55) { drawRaceBadgeIcon(dc, iconX, iconY, iconColor, icon); }
        else if (icon == 56) { drawLightningIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 57) { drawCycloneIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 58) { drawIceIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 59) { drawFogIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 60) { drawHazeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 61) { drawUnknownIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 62) { drawDrizzleIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 63) { drawTomorrowLowIcon(dc, iconX, iconY, iconColor); }
    }

    function drawThermoIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 3, y - 10, 6, 14, 3);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 7, 5);
        dc.fillRectangle(x - 1, y - 4, 2, 10);
    }

    function drawMinMaxIcon(dc, x, y, color) {
        drawThermoIcon(dc, x - 4, y, color);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x + 6, y + 8, x + 6, y - 8);
        dc.drawLine(x + 6, y - 8, x + 3, y - 4);
        dc.drawLine(x + 6, y - 8, x + 9, y - 4);
        dc.drawLine(x + 6, y + 8, x + 3, y + 4);
        dc.drawLine(x + 6, y + 8, x + 9, y + 4);
    }

    function drawCoinIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 1, y - 7], [x - 3, y - 1], [x - 6, y - 4], [x - 2, y + 2], [x + 2, y - 1], [x + 5, y - 6]]);
    }

    function drawRouteIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y + 8, x - 3, y + 2);
        dc.drawLine(x - 3, y + 2, x - 3, y - 4);
        dc.drawLine(x - 3, y - 4, x + 8, y - 8);
        dc.setColor(color, color);
        dc.fillCircle(x - 9, y + 8, 2.5);
        dc.fillCircle(x + 8, y - 8, 2.5);
    }

    function drawStairsUpIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 8, x - 4, y + 8);
        dc.drawLine(x - 4, y + 8, x - 4, y + 2);
        dc.drawLine(x - 4, y + 2, x + 2, y + 2);
        dc.drawLine(x + 2, y + 2, x + 2, y - 4);
        dc.drawLine(x + 2, y - 4, x + 8, y - 4);
        dc.drawLine(x + 8, y - 4, x + 8, y - 10);
        dc.drawLine(x + 8, y - 10, x + 5, y - 7);
        dc.drawLine(x + 8, y - 10, x + 11, y - 7);
    }

    function drawStairsDownIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 8, x - 4, y - 8);
        dc.drawLine(x - 4, y - 8, x - 4, y - 2);
        dc.drawLine(x - 4, y - 2, x + 2, y - 2);
        dc.drawLine(x + 2, y - 2, x + 2, y + 4);
        dc.drawLine(x + 2, y + 4, x + 8, y + 4);
        dc.drawLine(x + 8, y + 4, x + 8, y + 10);
        dc.drawLine(x + 8, y + 10, x + 5, y + 7);
        dc.drawLine(x + 8, y + 10, x + 11, y + 7);
    }

    function drawTargetIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawCircle(x, y, 6);
        dc.setColor(color, color);
        dc.fillCircle(x, y, 2.5);
    }

    function drawClockIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x, y, x, y - 6);
        dc.drawLine(x, y, x + 5, y + 2);
    }

    function drawMoveIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 2, y - 9, 2.5);
        dc.drawLine(x - 2, y - 6, x - 2, y + 1);
        dc.drawLine(x - 2, y + 1, x - 7, y + 8);
        dc.drawLine(x - 2, y + 1, x + 3, y + 8);
        dc.drawLine(x - 2, y - 4, x + 6, y - 1);
        dc.drawLine(x - 2, y - 4, x - 8, y - 7);
    }

    function drawLungsIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x, y - 4);
        dc.drawArc(x - 6, y, 7, Graphics.ARC_CLOCKWISE, 90, 270);
        dc.drawArc(x + 6, y, 7, Graphics.ARC_CLOCKWISE, 270, 90);
        dc.drawLine(x - 6, y - 3, x - 10, y + 6);
        dc.drawLine(x + 6, y - 3, x + 10, y + 6);
    }

    function drawStressIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 6, x - 4, y - 6);
        dc.drawLine(x - 4, y - 6, x, y);
        dc.drawLine(x, y, x + 4, y - 8);
        dc.drawLine(x + 4, y - 8, x + 10, y - 8);
        dc.drawLine(x - 10, y + 2, x - 4, y + 2);
        dc.drawLine(x - 4, y + 2, x, y + 8);
        dc.drawLine(x, y + 8, x + 4, y);
        dc.drawLine(x + 4, y, x + 10, y);
    }

    function drawMoonIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y, 9, Graphics.ARC_CLOCKWISE, 60, 300);
        dc.drawArc(x + 5, y, 7, Graphics.ARC_COUNTER_CLOCKWISE, 60, 300);
    }

    function drawFeelsLikeIcon(dc, x, y, color) {
        drawThermoIcon(dc, x - 5, y, color);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x + 6, y - 4, 2.5);
        dc.drawLine(x + 6, y - 1, x + 6, y + 5);
        dc.drawLine(x + 6, y + 5, x + 2, y + 9);
        dc.drawLine(x + 6, y + 5, x + 10, y + 9);
    }

    function drawDewIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x - 6, y + 2);
        dc.drawLine(x, y - 10, x + 6, y + 2);
        dc.drawArc(x, y + 2, 6, Graphics.ARC_CLOCKWISE, 0, 180);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 3, 2);
    }

    function drawBarometerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y + 6, 10, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 10, y + 6, x + 10, y + 6);
        dc.drawLine(x, y + 6, x + 5, y - 2);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 6, 2);
    }

    function drawCompassIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x, y - 7], [x + 3, y], [x, y + 7], [x - 3, y]]);
    }

    function drawFlagIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 6, y + 10, x - 6, y - 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x - 6, y - 10], [x + 8, y - 6], [x - 6, y - 2]]);
    }

    function drawClimbIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 8, x - 2, y - 2);
        dc.drawLine(x - 2, y - 2, x + 3, y - 6);
        dc.drawLine(x + 3, y - 6, x + 10, y + 8);
        dc.drawLine(x + 5, y - 10, x + 5, y - 2);
        dc.drawLine(x + 5, y - 10, x + 9, y - 7);
        dc.drawLine(x + 5, y - 10, x + 1, y - 7);
    }

    function drawO2Icon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        drawDropIcon(dc, x, y + 1, color);
    }

    function drawWeekIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 9, y - 8, 18, 16);
        dc.drawLine(x - 9, y - 3, x + 9, y - 3);
        dc.drawLine(x - 4, y - 10, x - 4, y - 6);
        dc.drawLine(x + 4, y - 10, x + 4, y - 6);
        dc.setColor(color, color);
        dc.drawText(x, y + 4, Graphics.FONT_XTINY, "7", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawBellIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y, 8, Graphics.ARC_CLOCKWISE, 200, 340);
        dc.drawLine(x - 8, y + 2, x + 8, y + 2);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 5, 2.5);
        dc.fillCircle(x, y - 9, 2);
    }

    // Globe: UTC time, distinct from the local-time clock.
    function drawGlobeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x - 10, y, x + 10, y);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x - 6, y - 7, x - 6, y + 7);
        dc.drawLine(x + 6, y - 7, x + 6, y + 7);
    }

    // Stopwatch: active minutes today, distinct from the plain clock.
    function drawStopwatchIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y + 1, 9);
        dc.drawLine(x - 4, y - 10, x + 4, y - 10);
        dc.drawLine(x, y - 10, x, y - 8);
        dc.drawLine(x, y + 1, x, y - 4);
        dc.drawLine(x, y + 1, x + 4, y + 4);
    }

    // Hourglass: time left to recover.
    function drawHourglassIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 8, y - 10, x + 8, y - 10);
        dc.drawLine(x - 8, y + 10, x + 8, y + 10);
        dc.drawLine(x - 8, y - 10, x + 8, y + 10);
        dc.drawLine(x + 8, y - 10, x - 8, y + 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x - 3, y + 3], [x + 3, y + 3], [x, y + 8]]);
    }

    // Crescent moon with a star: sleep score, while recovery keeps its own shape.
    function drawMoonStarIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x - 2, y + 1, 9, Graphics.ARC_CLOCKWISE, 60, 300);
        dc.drawArc(x + 4, y + 1, 7, Graphics.ARC_COUNTER_CLOCKWISE, 60, 300);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 7, y - 9], [x + 8, y - 6], [x + 11, y - 5], [x + 8, y - 4],
                        [x + 7, y - 1], [x + 6, y - 4], [x + 3, y - 5], [x + 6, y - 6]]);
    }

    // Calendar with a small clock: the next event, distinct from the notifications bell.
    function drawEventIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 11, y - 10, 16, 15, 3);
        dc.drawLine(x - 10, y - 5, x + 4, y - 5);
        dc.drawLine(x - 6, y - 12, x - 6, y - 8);
        dc.drawCircle(x + 6, y + 5, 5);
        dc.drawLine(x + 6, y + 5, x + 6, y + 1);
        dc.drawLine(x + 6, y + 5, x + 9, y + 7);
    }

    // Running figure: weekly run, distinct from the plain distance route.
    function drawRunnerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 2, y - 9, 2.5);
        dc.drawLine(x - 2, y - 6, x, y);
        dc.drawLine(x, y, x - 6, y + 9);
        dc.drawLine(x, y, x + 6, y + 5);
        dc.drawLine(x + 6, y + 5, x + 7, y + 10);
        dc.drawLine(x - 2, y - 4, x + 5, y - 1);
        dc.drawLine(x - 2, y - 4, x - 8, y - 6);
    }

    // Bicycle: weekly bike, distinct from the plain distance route.
    function drawBikeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 7, y + 5, 4);
        dc.drawCircle(x + 7, y + 5, 4);
        dc.drawLine(x - 7, y + 5, x - 2, y - 4);
        dc.drawLine(x - 2, y - 4, x + 4, y - 4);
        dc.drawLine(x + 4, y - 4, x + 7, y + 5);
        dc.drawLine(x - 2, y - 4, x + 1, y + 5);
        dc.drawLine(x + 1, y + 5, x - 7, y + 5);
        dc.drawLine(x + 4, y - 4, x + 7, y - 8);
        dc.drawLine(x + 5, y - 8, x + 10, y - 8);
    }

    // Three rising bars with an arrow: training status.
    function drawTrainingStatusIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 10, x - 10, y + 2);
        dc.drawLine(x - 4, y + 10, x - 4, y - 2);
        dc.drawLine(x + 2, y + 10, x + 2, y - 7);
        dc.drawLine(x - 2, y + 1, x + 8, y - 9);
        dc.drawLine(x + 8, y - 9, x + 3, y - 9);
        dc.drawLine(x + 8, y - 9, x + 8, y - 4);
    }

    // Three crossing arms with a tick on each: chance of snow, the counterpart of the umbrella

    // Cloud cover: partly cloudy. A solid sun above right and a solid cloud below left, which
    // reads as "how much of the sky is covered". Filled shapes and the gap between them keep
    // both readable at icon size, and the solid cloud stays distinct from the open cloud the
    // precipitation slots use.
    function drawCloudIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillCircle(x + 6, y - 5, 3.5);
        dc.fillCircle(x - 5, y + 3, 4);
        dc.fillCircle(x - 1, y + 2, 4.5);
        dc.fillRectangle(x - 9, y + 4, 11, 3);
        dc.fillCircle(x - 8, y + 5, 1.5);
        dc.fillCircle(x + 1, y + 5, 1.5);
    }

    // Sun with rays: UV index, distinct from the sunrise/sunset arcs.
    function drawSunRaysIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 5);
        dc.drawLine(x, y - 12, x, y - 7);
        dc.drawLine(x, y + 7, x, y + 12);
        dc.drawLine(x - 12, y, x - 7, y);
        dc.drawLine(x + 7, y, x + 12, y);
        dc.drawLine(x - 9, y - 9, x - 5, y - 5);
        dc.drawLine(x + 5, y - 5, x + 9, y - 9);
        dc.drawLine(x - 9, y + 9, x - 5, y + 5);
        dc.drawLine(x + 5, y + 5, x + 9, y + 9);
    }

    // Race distance badge: the km figure inside a rounded plate (52=5K, 53=10K, 54=21K, 55=42K).
    function drawRaceBadgeIcon(dc, x, y, color, kind) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 11, y - 9, 22, 18, 4);
        dc.setColor(color, color);
        var label = kind == 52 ? "5" : (kind == 53 ? "10" : (kind == 54 ? "21" : "42"));
        dc.drawText(x, y + 1, Graphics.FONT_XTINY, label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Thermometer with a downward arrow: tomorrow's low, next to today's min/max.
    function drawTomorrowLowIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 9, y - 10, 6, 14, 3);
        dc.setColor(color, color);
        dc.fillCircle(x - 6, y + 7, 4.5);
        dc.fillRectangle(x - 7, y - 5, 2, 10);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x + 4, y - 8, x + 4, y + 6);
        dc.drawLine(x + 4, y + 6, x + 1, y + 3);
        dc.drawLine(x + 4, y + 6, x + 7, y + 3);
    }

    // Lightning bolt: thunderstorms.
    function drawLightningIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillPolygon([[x + 5, y - 11], [x - 4, y + 1], [x + 1, y + 1], [x - 3, y + 11],
                        [x + 6, y - 2], [x + 1, y - 2]]);
    }

    // Spiral: tornado, hurricane, tropical storm, squall.
    function drawCycloneIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 2, 6, Graphics.ARC_CLOCKWISE, 200, 20);
        dc.drawArc(x, y - 9, 4, Graphics.ARC_COUNTER_CLOCKWISE, 200, 20);
        dc.drawLine(x - 1, y + 2, x - 1, y + 10);
        dc.setColor(color, color);
        dc.fillCircle(x - 1, y + 8, 1.6);
        dc.fillCircle(x - 1, y + 4, 2.2);
    }

    // Ice cube: icy surfaces.
    function drawIceIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 8, y - 8, 16, 16, 3);
        dc.drawLine(x - 8, y - 2, x + 8, y - 2);
        dc.drawLine(x - 2, y - 8, x - 2, y + 8);
        dc.drawLine(x + 3, y + 1, x + 3, y + 6);
        dc.setColor(color, color);
        dc.fillCircle(x - 5, y + 4, 1.4);
    }

    // Three stacked streaks: fog and mist.
    function drawFogIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 6, x + 8, y - 6);
        dc.drawLine(x - 8, y, x + 10, y);
        dc.drawLine(x - 10, y + 6, x + 6, y + 6);
    }

    // Wavy bands: haze, smoke, dust, ash.
    function drawHazeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        for (var row = 0; row < 3; row += 1) {
            var yy = y - 6 + row * 6;
            var x0 = x - 10;
            for (var i = 0; i < 3; i += 1) {
                dc.drawLine(x0 + i * 6.5, yy, x0 + i * 6.5 + 3, yy - 2);
                dc.drawLine(x0 + i * 6.5 + 3, yy - 2, x0 + i * 6.5 + 6.5, yy);
            }
        }
    }

    // Question mark: the watch reports no usable condition.
    function drawUnknownIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 4, 5, Graphics.ARC_CLOCKWISE, 160, 20);
        dc.drawLine(x + 1, y + 1, x + 1, y + 4);
        dc.setColor(color, color);
        dc.fillCircle(x + 1, y + 9, 2);
    }

    // Two short strokes: drizzle, lighter than rain.
    function drawDrizzleIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 4, y - 3, x - 5, y + 3);
        dc.drawLine(x + 1, y - 3, x, y + 3);
        dc.drawLine(x + 6, y - 3, x + 5, y + 3);
    }

    // Umbrella: reads as "chance of rain" next to the percentage, unlike the plain cloud the
    // slot used to share with the "no precipitation" state.
    function drawUmbrellaIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 2, 9, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 9, y - 2, x + 9, y - 2);
        dc.drawLine(x, y - 2, x, y + 7);
        dc.drawLine(x, y + 7, x - 3, y + 7);
        dc.drawLine(x - 3, y + 7, x - 3, y + 4);
    }

    // Skier on a ski with a pole, for the skiing distance slot.
    function drawSkiIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        // Ski under the feet, tip turned up at the leading end.
        dc.drawLine(x - 9, y + 8, x + 6, y + 8);
        dc.drawLine(x + 6, y + 8, x + 10, y + 5);
        // Body leaning forward, pole trailing behind.
        drawThickLine(dc, x + 1, y + 7, x - 2, y - 2, 2);
        dc.drawLine(x - 6, y + 7, x - 9, y - 2);
        dc.setColor(color, color);
        dc.fillCircle(x - 3, y - 5, 2.5);
    }

    // Swimmer with a forward arm above the water, for the swimming distance slot.
    function drawSwimIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawThickLine(dc, x - 8, y - 6, x + 1, y - 3, 2);
        dc.setColor(color, color);
        dc.fillCircle(x + 6, y - 6, 3);
        drawWaveIcon(dc, x - 9, y + 4, color);
        drawWaveIcon(dc, x - 9, y + 9, color);
    }

    // A single wave crest: four short strokes rising and falling.
    function drawWaveIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var step = 4.5;
        for (var i = 0; i < 4; i += 1) {
            var x0 = x + i * step;
            dc.drawLine(x0, y, x0 + step / 2, y - 2);
            dc.drawLine(x0 + step / 2, y - 2, x0 + step, y);
        }
    }

    function drawPrecipIcon(dc, x, y, kind, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        // cloud: top arc + flat base
        dc.drawArc(x, y - 3, 7, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 7, y + 4, x + 7, y + 4);
        if (kind == 8) { // rain: drops
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.drawLine(x, y + 7, x - 1, y + 11);
            dc.drawLine(x + 4, y + 7, x + 3, y + 11);
        } else if (kind == 9) { // snow: flakes
            dc.fillCircle(x - 4, y + 8, 1.2);
            dc.fillCircle(x, y + 10, 1.2);
            dc.fillCircle(x + 4, y + 8, 1.2);
        } else if (kind == 10) { // sleet: drop + flake
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.fillCircle(x, y + 9, 1.2);
            dc.drawLine(x + 4, y + 7, x + 3, y + 11);
        } else if (kind == 11) { // hail: pellets
            dc.fillCircle(x - 4, y + 9, 1.6);
            dc.fillCircle(x, y + 7, 1.6);
            dc.fillCircle(x + 4, y + 9, 1.6);
        } else if (kind == 14) { // plain cloud, no precipitation ("None"/"--")
        } else { // freezing rain
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.fillCircle(x + 4, y + 9, 1.4);
        }
    }

    function drawPanel(dc, x, y, width, height, fill) {
        dc.setColor(fill, fill);
        dc.fillRoundedRectangle(x, y, width, height, 10);
        dc.setColor(0x3E4952, 0x3E4952);
        dc.drawRoundedRectangle(x, y, width, height, 10);
    }

    function drawText(dc, x, y, text, font, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var selectedFont = font == null ? Graphics.FONT_SMALL : font;
        dc.drawText(x, y, selectedFont, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawThickLine(dc, x1, y1, x2, y2, thickness) {
        var dx = x2 - x1;
        var dy = y2 - y1;
        var length = Math.sqrt(dx * dx + dy * dy);
        if (length <= 0) { return; }
        var ox = -dy / length;
        var oy = dx / length;
        for (var i = -thickness; i <= thickness; i += 1) {
            dc.drawLine(x1 + ox * i, y1 + oy * i, x2 + ox * i, y2 + oy * i);
        }
    }

    function drawCalendarIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 10, y - 9, 20, 19, 4);
        dc.drawLine(x - 9, y - 3, x + 9, y - 3);
        dc.drawLine(x - 4, y - 12, x - 4, y - 6);
        dc.drawLine(x + 4, y - 12, x + 4, y - 6);
    }

    function drawLocationIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y - 2, 7);
        dc.drawLine(x - 5, y + 2, x, y + 10);
        dc.drawLine(x + 5, y + 2, x, y + 10);
        dc.setColor(color, color);
        dc.fillCircle(x, y - 2, 3);
    }

    function drawThermometerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 9, x, y + 4);
        dc.drawCircle(x, y + 7, 5);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 7, 3);
    }

    function drawWindIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y - 5, x + 7, y - 5);
        dc.drawLine(x - 11, y, x + 5, y);
        dc.drawLine(x - 6, y + 5, x + 9, y + 5);
        dc.drawCircle(x + 9, y - 5, 2);
    }

    function drawDropIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x - 6, y + 2);
        dc.drawLine(x, y - 10, x + 6, y + 2);
        dc.drawArc(x, y + 2, 6, Graphics.ARC_CLOCKWISE, 0, 180);
    }

    function drawPercentIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 5, y - 5, 2);
        dc.drawCircle(x + 5, y + 5, 2);
        dc.drawLine(x - 7, y + 8, x + 7, y - 8);
    }

    function drawStepsIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillCircle(x - 5, y - 5, 4);
        dc.fillCircle(x + 5, y + 4, 4);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y, x - 1, y + 5);
        dc.drawLine(x + 1, y + 9, x + 10, y + 1);
    }

    function drawHeartIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x - 5, y - 4, 6, Graphics.ARC_CLOCKWISE, 0, 180);
        dc.drawArc(x + 5, y - 4, 6, Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(x - 10, y - 2, x, y + 10);
        dc.drawLine(x + 10, y - 2, x, y + 10);
    }

    function drawSunEventIcon(dc, x, y, sunrise, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y + 5, 9, sunrise ? Graphics.ARC_CLOCKWISE : Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(x - 12, y + 6, x + 12, y + 6);
        if (sunrise) {
            dc.drawLine(x, y - 11, x, y - 3);
            dc.drawLine(x - 9, y - 7, x - 5, y - 3);
            dc.drawLine(x + 9, y - 7, x + 5, y - 3);
        } else {
            dc.drawLine(x, y - 3, x, y - 11);
            dc.drawLine(x - 9, y - 3, x - 5, y - 7);
            dc.drawLine(x + 9, y - 3, x + 5, y - 7);
        }
    }

    function drawFlameIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 12, x - 9, y + 1);
        dc.drawLine(x - 9, y + 1, x - 8, y + 9);
        dc.drawLine(x - 8, y + 9, x, y + 12);
        dc.drawLine(x, y + 12, x + 9, y + 5);
        dc.drawLine(x + 9, y + 5, x + 5, y - 5);
        dc.drawLine(x + 5, y - 5, x, y - 12);
        dc.drawLine(x, y - 2, x - 4, y + 6);
        dc.drawLine(x - 4, y + 6, x + 3, y + 8);
    }

    function drawMountainIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 12, y + 9, x - 3, y - 8);
        dc.drawLine(x - 3, y - 8, x + 4, y + 2);
        dc.drawLine(x + 4, y + 2, x + 8, y - 7);
        dc.drawLine(x + 8, y - 7, x + 13, y + 9);
        dc.drawLine(x - 12, y + 9, x + 13, y + 9);
    }

    function drawBatteryIcon(dc, x, y, color) {
        // 14 px wide, the room a slot keeps for its icon (12 px body + 2 px cap), and 15 px
        // tall instead of 10: at 12 x 10 the body read as a speck next to the percentage. The
        // number carries the exact level, so the inside only shows a charge mark, now
        // filling the body instead of a small square.
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 7, y - 7, 12, 15);
        dc.drawRectangle(x + 5, y - 3, 2, 7);
        dc.setColor(color, color);
        dc.fillRectangle(x - 5, y - 5, 7, 11);
    }

    function drawIntensityIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x, y - 6, x, y);
        dc.drawLine(x, y, x + 5, y + 3);
    }

    // Body Battery: battery outline with a lightning bolt inside. Same 12 x 15 body and 2 px
    // cap as the plain battery, but the bolt fills the body, so a charge mark (the watch's
    // own level) and a bolt (the energy metric) are told apart at icon size.
    function drawBodyBatteryIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 7, y - 7, 12, 15);
        dc.drawRectangle(x + 5, y - 3, 2, 7);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 1, y - 7], [x - 6, y + 1], [x - 1, y + 1],
                        [x - 3, y + 7], [x + 3, y - 1], [x, y - 1]]);
    }

    // SpO2: droplet (folosește drawDropIcon existent mai jos).

    function drawWeatherIcon(dc, x, y, weather) {
        var condition = weather == null ? Weather.CONDITION_UNKNOWN : weather.condition;
        var night = isNightAt(weather);
        var sunny = condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR;
        var partly = condition == Weather.CONDITION_PARTLY_CLOUDY || condition == Weather.CONDITION_PARTLY_CLEAR || condition == Weather.CONDITION_THIN_CLOUDS;
        var rainy = isRainCondition(condition);
        var snowy = isSnowCondition(condition);
        var storm = condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS;
        var fog = condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY;
        var windy = condition == Weather.CONDITION_WINDY || condition == Weather.CONDITION_SQUALL;
        if ((sunny || partly) && !night) {
            dc.setColor(0xFFBD59, 0xFFBD59);
            dc.fillCircle(x + 1, y - 8, 11);
            dc.setColor(0xFFBD59, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x + 1, y - 25, x + 1, y - 21);
            dc.drawLine(x - 15, y - 8, x - 11, y - 8);
            dc.drawLine(x + 13, y - 8, x + 17, y - 8);
        }
        if (!sunny) {
            if (night) {
                dc.setColor(0xD6DDF5, 0xD6DDF5);
                dc.fillCircle(x + 16, y - 17, 7);
                dc.setColor(0x07090B, 0x07090B);
                dc.fillCircle(x + 20, y - 20, 6);
            }
            dc.setColor(0xDDE8EE, 0xDDE8EE);
            dc.fillCircle(x - 12, y + 2, 8);
            dc.fillCircle(x, y - 3, 12);
            dc.fillCircle(x + 12, y + 3, 8);
            dc.fillRectangle(x - 12, y + 2, 24, 9);
        }
        if (sunny && night) {
            dc.setColor(0xD6DDF5, 0xD6DDF5);
            dc.fillCircle(x, y - 8, 11);
            dc.setColor(0x07090B, 0x07090B);
            dc.fillCircle(x + 5, y - 12, 9);
        }
        if (rainy || storm) {
            dc.setColor(0x72C8EF, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 8, y + 14, x - 10, y + 20);
            dc.drawLine(x, y + 14, x - 2, y + 20);
            dc.drawLine(x + 8, y + 14, x + 6, y + 20);
        } else if (snowy) {
            dc.setColor(0xBFE8FF, Graphics.COLOR_TRANSPARENT);
            drawSnowflake(dc, x - 7, y + 17);
            drawSnowflake(dc, x + 7, y + 17);
        }
        if (storm) {
            dc.setColor(0xFFBD59, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x + 3, y + 8, x - 2, y + 16);
            dc.drawLine(x - 2, y + 16, x + 3, y + 16);
            dc.drawLine(x + 3, y + 16, x - 1, y + 22);
        } else if (!snowy && fog) {
            dc.setColor(0xAFBBC5, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 13, y + 14, x + 13, y + 14);
            dc.drawLine(x - 10, y + 19, x + 10, y + 19);
        } else if (!snowy && !fog && windy) {
            dc.setColor(0xA8DDEB, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 15, y + 14, x + 12, y + 14);
            dc.drawLine(x - 10, y + 19, x + 8, y + 19);
        }
    }

    function isNightAt(weather) {
        var location = weather == null ? null : weather.observationLocationPosition;
        if (location == null) {
            location = mPositionCache;
        }
        if (location != null) {
            var now = Time.now();
            var sunrise = Weather.getSunrise(location, now);
            var sunset = Weather.getSunset(location, now);
            if (sunrise != null && sunset != null) {
                return now.lessThan(sunrise) || !now.lessThan(sunset);
            }
        }
        var hour = System.getClockTime().hour;
        return hour >= 19 || hour < 6;
    }

    function drawSnowflake(dc, x, y) {
        dc.drawLine(x - 3, y, x + 3, y);
        dc.drawLine(x, y - 3, x, y + 3);
        dc.drawLine(x - 2, y - 2, x + 2, y + 2);
        dc.drawLine(x - 2, y + 2, x + 2, y - 2);
    }

    function isRainCondition(condition) {
        return condition == Weather.CONDITION_RAIN || condition == Weather.CONDITION_LIGHT_RAIN || condition == Weather.CONDITION_HEAVY_RAIN || condition == Weather.CONDITION_DRIZZLE || condition == Weather.CONDITION_SCATTERED_SHOWERS || condition == Weather.CONDITION_LIGHT_SHOWERS || condition == Weather.CONDITION_SHOWERS || condition == Weather.CONDITION_HEAVY_SHOWERS || condition == Weather.CONDITION_CHANCE_OF_SHOWERS || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN || condition == Weather.CONDITION_FREEZING_RAIN || condition == Weather.CONDITION_HAIL || condition == Weather.CONDITION_TORNADO || condition == Weather.CONDITION_HURRICANE || condition == Weather.CONDITION_TROPICAL_STORM;
    }

    function isSnowCondition(condition) {
        return condition == Weather.CONDITION_SNOW || condition == Weather.CONDITION_LIGHT_SNOW || condition == Weather.CONDITION_HEAVY_SNOW || condition == Weather.CONDITION_FLURRIES || condition == Weather.CONDITION_CHANCE_OF_SNOW || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_SNOW || condition == Weather.CONDITION_WINTRY_MIX || condition == Weather.CONDITION_RAIN_SNOW || condition == Weather.CONDITION_LIGHT_RAIN_SNOW || condition == Weather.CONDITION_HEAVY_RAIN_SNOW || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN_SNOW || condition == Weather.CONDITION_CHANCE_OF_RAIN_SNOW || condition == Weather.CONDITION_ICE_SNOW || condition == Weather.CONDITION_SLEET;
    }

    function value(input, fallback) {
        return input == null ? fallback : input.format("%d");
    }

    function grouped(input) {
        if (input == null) { return "--"; }
        var raw = input.format("%d");
        var out = "";
        var count = 0;
        for (var i = raw.length() - 1; i >= 0; i -= 1) {
            out = raw.substring(i, i + 1) + out;
            count += 1;
            if (count == 3 && i > 0) { out = "." + out; count = 0; }
        }
        return out;
    }

    function activeCalories(totalCalories) {
        // Garmin's ActivityMonitor exposes total daily calories, not active calories.
        // Estimate resting calories from the profile, prorated from midnight to now.
        if (totalCalories == null) { return null; }
        var profile = UserProfile.getProfile();
        if (profile == null || profile.birthYear == null || profile.height == null || profile.weight == null || profile.gender == null) {
            return null;
        }

        var now = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var age = now.year - profile.birthYear;
        if (age < 1 || profile.height <= 0 || profile.weight <= 0) { return null; }

        var weightKg = profile.weight / 1000.0;
        var restingCaloriesPerDay = 0.0;
        if (profile.gender == UserProfile.GENDER_MALE) {
            restingCaloriesPerDay = 5.2 - 6.116 * age + 7.628 * profile.height + 12.2 * weightKg;
        } else if (profile.gender == UserProfile.GENDER_FEMALE) {
            restingCaloriesPerDay = -197.6 - 6.116 * age + 7.628 * profile.height + 12.2 * weightKg;
        } else {
            return null;
        }

        var minutesToday = now.hour * 60 + now.min;
        var restingCaloriesSoFar = Math.round(minutesToday * restingCaloriesPerDay / 1440.0).toNumber();
        var active = (totalCalories - restingCaloriesSoFar).toNumber();
        return active < 0 ? 0 : active;
    }

    function weatherBackground(weather) {
        if (weather == null || weather.condition == null) { return 0x18232C; }
        var condition = weather.condition;
        if (condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR) { return 0x392B16; }
        if (condition == Weather.CONDITION_PARTLY_CLOUDY || condition == Weather.CONDITION_PARTLY_CLEAR || condition == Weather.CONDITION_THIN_CLOUDS) { return 0x20313A; }
        if (isRainCondition(condition)) { return 0x10283A; }
        if (isSnowCondition(condition)) { return 0x273442; }
        if (condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS) { return 0x241B36; }
        if (condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY || condition == Weather.CONDITION_SMOKE) { return 0x303439; }
        if (condition == Weather.CONDITION_WINDY || condition == Weather.CONDITION_SQUALL) { return 0x1D3033; }
        if (condition == Weather.CONDITION_CLOUDY || condition == Weather.CONDITION_MOSTLY_CLOUDY) { return 0x2C3238; }
        return 0x18232C;
    }

    function nextSunEvent(weather) {
        var missing = {:sunrise => true, :time => "--:--"};
        if (weather == null || weather.observationLocationPosition == null) { return missing; }
        var location = weather.observationLocationPosition;
        var now = Time.now();
        var sunrise = Weather.getSunrise(location, now);
        var sunset = Weather.getSunset(location, now);
        if (sunrise != null && sunrise.greaterThan(now)) {
            return {:sunrise => true, :time => formatSunTime(location, sunrise)};
        }
        if (sunset != null && sunset.greaterThan(now)) {
            return {:sunrise => false, :time => formatSunTime(location, sunset)};
        }
        var tomorrow = now.add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
        sunrise = Weather.getSunrise(location, tomorrow);
        if (sunrise != null) {
            return {:sunrise => true, :time => formatSunTime(location, sunrise)};
        }
        return missing;
    }

    // Turns Garmin's weather into the plain records WeatherClass.decide works on, so the
    // percentage and hour of the rain-chance slot and the precipitation forecast all come
    // from one decision.
    // Garmin hands over the last observation its provider stored, not a live reading, so the
    // age decides how much the condition is allowed to say. An old one can still describe the
    // sky, but it cannot claim that precipitation is falling right now.
    function observationIsStale(weather) {
        if (weather == null || weather.observationTime == null) { return false; }
        var age = Time.now().value() - weather.observationTime.value();
        return age > WeatherClass.STALE_SECONDS;
    }

    function weatherDecision() {
        var weather = getWeatherSnapshot();
        var location = weather == null ? null : weather.observationLocationPosition;
        var current = null;
        if (weather != null) {
            current = {:c => weather.condition, :p => weather.precipitationChance,
                :stale => observationIsStale(weather)};
        }
        var now = Time.now();
        var hours = [];
        var list = hourlyForecast();
        if (list != null) {
            for (var i = 0; i < list.size(); i += 1) {
                var hour = list[i];
                if (hour == null) { continue; }
                var t = hour.forecastTime == null ? null : hour.forecastTime.value() - now.value();
                hours.add({:t => t, :c => hour.condition, :p => hour.precipitationChance,
                    :h => hourLabel(location, hour.forecastTime)});
            }
        }
        var days = [];
        var dayList = dailyForecast();
        if (dayList != null) {
            for (var d = 0; d < dayList.size(); d += 1) {
                var day = dayList[d];
                if (day == null) { continue; }
                var dt = day.forecastTime == null ? null : day.forecastTime.value() - now.value();
                days.add({:t => dt, :c => day.condition, :p => day.precipitationChance});
            }
        }
        return WeatherClass.decide(current, hours, days, PRECIP_WINDOW_HOURS);
    }

    function hourLabel(location, moment) {
        if (moment == null) { return null; }
        // OWM and the simulator hand over forecasts without an observation position; the
        // forecast moment is already in the wearer's local time, so it can be printed as is.
        var local = location == null ? moment : Gregorian.localMoment(location, moment);
        if (local == null) { local = moment; }
        var info = Gregorian.info(local, Time.FORMAT_SHORT);
        return info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    function formatSunTime(location, moment) {
        if (moment == null) { return "--:--"; }
        var local = Gregorian.localMoment(location, moment);
        if (local == null) { return "--:--"; }
        var info = Gregorian.info(local, Time.FORMAT_SHORT);
        return info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    function latestHeartRate() {
        var history = ActivityMonitor.getHeartRateHistory(3, true);
        if (history == null) { return null; }
        for (var i = 0; i < 3; i += 1) {
            var sample = history.next();
            if (sample == null) { return null; }
            if (sample.heartRate != null && sample.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                return sample.heartRate;
            }
        }
        return null;
    }

    function latestElevation() {
        var history = SensorHistory.getElevationHistory({:period => 2, :order => SensorHistory.ORDER_NEWEST_FIRST});
        var sample = history == null ? null : history.next();
        return sample == null ? null : sample.data;
    }
}

// Provides the 454px design coordinate space on smaller round displays.
class ScaledWatchFaceDc {
    var mTarget = null;
    var mScale = 1.0;
    var mSourceFonts = null;
    var mTargetFonts = null;

    function initialize(target, scale, sourceFonts, targetFonts) {
        mTarget = target;
        mScale = scale;
        mSourceFonts = sourceFonts;
        mTargetFonts = targetFonts;
    }

    function getWidth() { return 454; }
    function getHeight() { return 454; }
    function setColor(foreground, background) { mTarget.setColor(foreground, background); }
    function clear() { mTarget.clear(); }
    function drawCircle(x, y, radius) { mTarget.drawCircle(x * mScale, y * mScale, radius * mScale); }
    function fillCircle(x, y, radius) { mTarget.fillCircle(x * mScale, y * mScale, radius * mScale); }
    function drawLine(x1, y1, x2, y2) { mTarget.drawLine(x1 * mScale, y1 * mScale, x2 * mScale, y2 * mScale); }
    function drawArc(x, y, radius, arcType, startAngle, endAngle) {
        mTarget.drawArc(x * mScale, y * mScale, radius * mScale, arcType, startAngle, endAngle);
    }
    function drawRectangle(x, y, width, height) { mTarget.drawRectangle(x * mScale, y * mScale, width * mScale, height * mScale); }
    function fillRectangle(x, y, width, height) { mTarget.fillRectangle(x * mScale, y * mScale, width * mScale, height * mScale); }
    function drawRoundedRectangle(x, y, width, height, radius) {
        mTarget.drawRoundedRectangle(x * mScale, y * mScale, width * mScale, height * mScale, radius * mScale);
    }
    function fillRoundedRectangle(x, y, width, height, radius) {
        mTarget.fillRoundedRectangle(x * mScale, y * mScale, width * mScale, height * mScale, radius * mScale);
    }
    function getTextWidthInPixels(text, font) {
        return mTarget.getTextWidthInPixels(text, scaledFont(font)) / mScale;
    }
    function drawText(x, y, font, text, justification) {
        mTarget.drawText(x * mScale, y * mScale, scaledFont(font), text, justification);
    }

    function scaledFont(font) {
        for (var i = 0; i < mSourceFonts.size(); i += 1) {
            if (font == mSourceFonts[i]) { return mTargetFonts[i]; }
        }
        return font;
    }
}

class VreDoComplicationBounds extends WatchUi.Drawable {
    function initialize(options) {
        Drawable.initialize(options);
    }

    function draw(dc) {
        if (!isVisible) { return; }
        var x = locX.toNumber();
        var y = locY.toNumber();
        var w = width.toNumber();
        var h = height.toNumber();
        dc.setColor(0xFFD34E, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, w, h, 5);
        if (w > 4 && h > 4) {
            dc.drawRoundedRectangle(x + 2, y + 2, w - 4, h - 4, 3);
        }
    }
}

