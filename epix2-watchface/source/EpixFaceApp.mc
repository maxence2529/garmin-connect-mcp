import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class EpixFaceApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
    }

    function getInitialView() {
        return [ new EpixFaceView() ];
    }

    // Appelé quand l'utilisateur change les réglages depuis Garmin Connect / Connect IQ
    function onSettingsChanged() as Void {
        WatchUi.requestUpdate();
    }
}
