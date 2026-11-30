using Toybox.Application;
using Toybox.Application.WatchFaceConfig;
using Toybox.WatchUi;

class VreDoWatchFaceApp extends Application.AppBase {
    var mEditMode = false;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        if (state != null && state[:launchedFromWatchFaceSettingsEditor] == true) {
            mEditMode = true;
        }
        var settings = WatchFaceConfig.getSettings(null);
        if (settings != null && settings.styleId != null) {
            Application.Properties.setValue("showDigitalTime", settings.styleId == 2);
        }
    }

    function getInitialView() {
        var view = new VreDoWatchFaceView(mEditMode);
        view.updateComplicationSettings(WatchFaceConfig.getSettings(null));
        return [ view, new VreDoWatchFaceDelegate(view) ];
    }

    function getSettingsView() {
        // Settings (style, date, all 10 complications) are configured through the
        // on-watch Data menu (watchface-config) or by tapping a complication.
        // NOTE: reverse-geocoding from the phone is not possible here: the Networking
        // module is not available to the 'watchface' app type.
        return null;
    }

    function onSettingsChanged() {
        WatchUi.requestUpdate();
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
        return ["None", "Steps", "Heart rate", "Elevation", "Active calories", "Active minutes week", "Battery", "Temperature", "Low/High", "Rain chance", "Wind", "Humidity", "Day of week", "Total calories", "Distance", "Floors climbed", "Floors goal", "Active minutes today", "Move bar", "Respiration", "Stress", "Recovery", "Feels like", "Dew point", "UV index", "Pressure", "Cloud cover", "Wind direction", "Step goal", "Floors descended", "Meters climbed", "Body Battery", "SpO2", "VO2 Max", "Precip forecast", "Week number", "Next event"];
    }

    static function optionIdentifiers() {
        return [:option0, :option1, :option2, :option3, :option4, :option5, :option6, :option7, :option8, :option9, :option10, :option11, :option12, :option13, :option14, :option15, :option16, :option17, :option18, :option19, :option20, :option21, :option22, :option23, :option24, :option25, :option26, :option27, :option28, :option29, :option30, :option31, :option32, :option33, :option34, :option35, :option36];
    }

    static function optionIdentifier(index) { return optionIdentifiers()[index]; }
}
