using Toybox.Application;
using Toybox.Application.WatchFaceConfig;
using Toybox.Background;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.WatchUi;

(:background)
class VreDoWatchFaceApp extends Application.AppBase {
    // OpenWeatherMap refresh interval in seconds. Set to the 5 minute minimum the
    // system enforces for watch-face temporal events, so the place name and the
    // weather follow the GPS position as closely as Connect IQ allows.
    const OWM_REFRESH_SECONDS = 300;
    // The system refuses temporal events less than 5 minutes away (and watch
    // faces do not get the startup exception that watch-apps get).
    const OWM_FIRST_FETCH_DELAY = 300;

    var mEditMode = false;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        if (state != null && state[:launchedFromWatchFaceSettingsEditor] == true) {
            mEditMode = true;
        }
        // The system also calls onStart in the background process, where property
        // writes and UI access are forbidden, so only background-safe calls here.
        scheduleOwmRefresh(false);
    }

    function getInitialView() {
        var settings = WatchFaceConfig.getSettings(null);
        if (settings != null && settings.styleId != null) {
            VreDoPropertyStore.setDigitalTime(settings.styleId == 2);
        }
        // Data may have been produced by the service while the app was not running.
        var pending = Background.getBackgroundData();
        if (pending != null) { VreDoPropertyStore.applyOwmData(pending); }
        var view = new VreDoWatchFaceView(mEditMode);
        view.updateComplicationSettings(settings);
        return [ view, new VreDoWatchFaceDelegate(view) ];
    }

    // There is intentionally no getSettingsView() override: the watch face is
    // configured through the native Style/Data editor and by tapping a slot.
    // Returning null still made the device list an empty "Customise" entry.

    function onSettingsChanged() {
        scheduleOwmRefresh(true);
        WatchUi.requestUpdate();
    }

    (:background)
    function getServiceDelegate() {
        return [ new VreDoOwmServiceDelegate() ];
    }

    function onBackgroundData(data) {
        if (VreDoPropertyStore.applyOwmData(data)) {
            WatchUi.requestUpdate();
        }
    }

    // Registers (or cancels) the periodic OpenWeatherMap fetch. Only the active
    // watch face gets temporal events, so this is re-applied on every start.
    function scheduleOwmRefresh(immediate as Lang.Boolean) as Void {
        if (Application.Properties.getValue("weatherSource") != 1) {
            Background.deleteTemporalEvent();
            return;
        }
        // onStart() also runs in the background process, so do not overwrite the
        // event the service already queued for itself.
        if (!immediate && Background.getTemporalEventRegisteredTime() != null) { return; }
        var delay = immediate ? OWM_FIRST_FETCH_DELAY : OWM_REFRESH_SECONDS;
        try {
            Background.registerForTemporalEvent(new Time.Duration(delay));
        } catch (e) {
            // A temporal event fired recently; fall back to the regular interval.
            try {
                Background.registerForTemporalEvent(new Time.Duration(OWM_REFRESH_SECONDS));
            } catch (e2) {
                System.println("VreDo OWM: could not schedule refresh");
            }
        }
    }
}

// Property writes must not happen inside the (:background) application class: the
// VM rejects object-store writes coming from background-annotated functions, even
// when the app is running in the foreground. These helpers run un-annotated.
class VreDoPropertyStore {
    static function setDigitalTime(show as Lang.Boolean) as Void {
        Application.Properties.setValue("showDigitalTime", show);
    }

    // Copies the values returned by the background service into app properties.
    static function applyOwmData(data) as Lang.Boolean {
        if (data == null || !(data instanceof Lang.Dictionary)) { return false; }
        var keys = ["owmTemp", "owmHumidity", "owmWind", "owmPlace", "owmUpdated"];
        var changed = false;
        for (var i = 0; i < keys.size(); i += 1) {
            var value = data[keys[i]];
            if (value != null) {
                Application.Properties.setValue(keys[i], value.toString());
                changed = true;
            }
        }
        return changed;
    }
}

class VreDoWatchFaceDelegate extends WatchUi.WatchFaceDelegate {
    var mView;

    function initialize(view) {
        WatchFaceDelegate.initialize();
        mView = view;
    }

    function onWatchFaceConfigEdited(options) {
        var configId = options[:configId];
        if (configId == null) { return; }
        var settings = WatchFaceConfig.getSettings(configId);
        if (settings == null) { return; }
        mView.updateComplicationSettings(settings);
        var styleId = settings.styleId;
        if (styleId != null) {
            Application.Properties.setValue("showDigitalTime", styleId == 2);
        }
        WatchUi.requestUpdate();
    }

    function getComplicationDrawable(complication) {
        return mView.getComplicationDrawable(complication.uniqueIdentifier);
    }

    function onTap(clickEvent) {
        var coords = clickEvent.getCoordinates();
        var selected = mView.getTappedComplication(coords[0], coords[1]);
        if (selected != null) {
            // Use the watch face's own picker here. The native Garmin complication
            // picker only offers system complication IDs, so app-computed items
            // such as Active Calories cannot appear there.
            var prefix = selected <= 6 ? "complication" : "top";
            var n = selected <= 6 ? selected : selected - 6;
            WatchUi.pushView(new VreDoComplicationMenu(selected - 1, prefix, n),
                new VreDoComplicationDelegate(prefix, n), WatchUi.SLIDE_RIGHT);
            return true;
        }
        return false;
    }
}

class VreDoComplicationMenu extends WatchUi.Menu {
    var mSlot = 0;

    function initialize(slot, prefix, n) {
        Menu.initialize();
        mSlot = slot;
        var names = ["meteo stânga sus", "meteo dreapta sus", "meteo stânga jos", "meteo dreapta jos",
                     "jos rândul 1 stânga", "jos rândul 1 centru", "jos rândul 1 dreapta",
                     "jos rândul 2 stânga", "jos rândul 2 centru", "jos rândul 2 dreapta"];
        setTitle("Alege: " + names[slot]);
        var options = VreDoSettingsData.options();
        for (var i = 0; i < options.size(); i += 1) {
            addItem(options[i], VreDoSettingsData.optionIdentifier(i));
        }
    }
}

class VreDoComplicationDelegate extends WatchUi.MenuInputDelegate {
    var mPrefix = "complication";
    var mN = 1;

    function initialize(prefix, n) {
        MenuInputDelegate.initialize();
        mPrefix = prefix;
        mN = n;
    }

    function onMenuItem(item) {
        var optionIds = VreDoSettingsData.optionIdentifiers();
        for (var i = 0; i < optionIds.size(); i += 1) {
            if (item == optionIds[i]) {
                Application.Properties.setValue(mPrefix + mN.format("%d"), i);
                Application.Properties.setValue("useCustomComplications", true);
                break;
            }
        }
        WatchUi.requestUpdate();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

class VreDoSettingsData {
    static function options() {
        return ["None", "Steps", "Heart rate", "Elevation", "Active calories", "Active minutes week", "Battery", "Temperature", "Low/High", "Rain chance", "Wind", "Humidity", "Day of week", "Total calories", "Distance", "Floors climbed", "Floors goal", "Active minutes today", "Move bar", "Respiration", "Stress", "Recovery", "Feels like", "Dew point", "UV index", "Pressure", "Cloud cover", "Wind direction", "Step goal", "Floors descended", "Meters climbed", "Body Battery", "SpO2", "VO2 Max", "Precip forecast", "Week number", "Next event", "Notifications", "5K time", "10K time", "Half marathon", "Marathon", "Sleep score", "Training status", "Weekly run", "Weekly bike", "Ski distance", "Swim distance", "Low/High tomorrow"];
    }

    static function optionIdentifiers() {
        return [:option0, :option1, :option2, :option3, :option4, :option5, :option6, :option7, :option8, :option9, :option10, :option11, :option12, :option13, :option14, :option15, :option16, :option17, :option18, :option19, :option20, :option21, :option22, :option23, :option24, :option25, :option26, :option27, :option28, :option29, :option30, :option31, :option32, :option33, :option34, :option35, :option36, :option37, :option38, :option39, :option40, :option41, :option42, :option43, :option44, :option45, :option46, :option47, :option48];
    }

    static function optionIdentifier(index) { return optionIdentifiers()[index]; }
}
