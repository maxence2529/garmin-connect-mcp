import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

// Palette des couleurs d'accent (réglage "Couleur d'accent")
const ACCENTS = [0x00E5FF, 0xFF7A1A, 0x9BFF3D, 0xFF2D55, 0xFFD60A, 0xBF5AF2] as Array<Number>;

const COLOR_TRACK  = 0x1E1E1E;
const COLOR_LABEL  = 0x8A8A8A;
const COLOR_DIM    = 0x5A5A5A;
const COLOR_GOOD   = 0x34C759;
const COLOR_MID    = 0xFFC107;
const COLOR_LOW    = 0xFF3B30;

//! Cadran "Epix Pulse" pour Garmin Epix 2 / Epix Pro (AMOLED).
//! - Heure XXL (heures blanches, minutes en couleur d'accent) + secondes
//! - Arc gauche : progression des pas vers l'objectif
//! - Arc droit  : Body Battery
//! - Ligne de données : fréquence cardiaque, calories, température
//! - Date, notifications / connexion téléphone, batterie
//! - Mode Always-On économe et anti-marquage (< 10 % de pixels, décalage chaque minute)
class EpixFaceView extends WatchUi.WatchFace {

    private var _awake as Boolean = true;

    function initialize() {
        WatchFace.initialize();
    }

    function onLayout(dc as Dc) as Void {
    }

    function onEnterSleep() as Void {
        _awake = false;
        WatchUi.requestUpdate();
    }

    function onExitSleep() as Void {
        _awake = true;
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }

        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var cy = h / 2;
        var s = w / 416.0; // facteur d'échelle (Epix 2 = 416 px, Pro 42 = 390, Pro 51 = 454)

        var settings = System.getDeviceSettings();
        var clock = System.getClockTime();
        var accent = getAccent();

        var burnIn = (settings has :requiresBurnInProtection) && settings.requiresBurnInProtection;
        if (!_awake && burnIn) {
            drawAlwaysOn(dc, clock, settings, cx, cy, s, accent);
            return;
        }

        var actInfo = ActivityMonitor.getInfo();

        // --- Arcs extérieurs -------------------------------------------------
        var r = (w / 2) - (14 * s);
        var pen = (10 * s).toNumber();
        if (pen < 4) { pen = 4; }

        // Pas (gauche, de bas en haut)
        var steps = 0;
        var stepGoal = 10000;
        if (actInfo != null) {
            if (actInfo.steps != null) { steps = actInfo.steps; }
            if (actInfo.stepGoal != null && actInfo.stepGoal > 0) { stepGoal = actInfo.stepGoal; }
        }
        var stepPct = steps.toFloat() / stepGoal;
        drawArcGauge(dc, cx, cy, r, pen, 225, Graphics.ARC_CLOCKWISE, stepPct,
            stepPct >= 1.0 ? COLOR_GOOD : accent);

        // Body Battery (droite, de bas en haut)
        var bb = getBodyBattery();
        var bbPct = bb == null ? 0.0 : bb.toFloat() / 100.0;
        drawArcGauge(dc, cx, cy, r, pen, 315, Graphics.ARC_COUNTER_CLOCKWISE, bbPct, levelColor(bb));

        // Libellés en haut des arcs
        var lx = (0.77 * (r - 40 * s)).toNumber();
        var ly = cy - (0.66 * (r - 40 * s));
        drawLabelValue(dc, cx - lx, ly, "PAS", formatSteps(steps), Graphics.COLOR_WHITE);
        drawLabelValue(dc, cx + lx, ly, "BODY", bb == null ? "--" : bb.toString(), Graphics.COLOR_WHITE);

        // --- Statut (téléphone + notifications) ------------------------------
        var topY = cy - (172 * s);
        var dotColor = settings.phoneConnected ? accent : COLOR_DIM;
        dc.setColor(dotColor, Graphics.COLOR_TRANSPARENT);
        var notif = settings.notificationCount;
        if (notif != null && notif > 0) {
            var txt = notif.toString();
            var tw = dc.getTextWidthInPixels(txt, Graphics.FONT_XTINY);
            var startX = cx - ((tw + 14 * s) / 2);
            dc.fillCircle(startX + 4 * s, topY, 4 * s);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(startX + 14 * s, topY, Graphics.FONT_XTINY, txt,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            dc.fillCircle(cx, topY, 4 * s);
        }

        // --- Date ------------------------------------------------------------
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var dateStr = Lang.format("$1$ $2$ $3$", [
            (info.day_of_week as String).toUpper(), info.day, (info.month as String).toUpper()
        ]);
        dc.setColor(COLOR_LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy - (136 * s), Graphics.FONT_TINY, dateStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);

        // --- Heure -----------------------------------------------------------
        var showSec = getBoolProp("ShowSeconds", true) && _awake;
        drawTime(dc, clock, settings, cx, cy - (12 * s), s, accent,
            Graphics.FONT_NUMBER_THAI_HOT, Graphics.COLOR_WHITE, accent, showSec);

        // --- Ligne de données ------------------------------------------------
        var rowY = cy + (78 * s);
        var dx = (112 * s).toNumber();
        var cal = (actInfo != null && actInfo.calories != null) ? actInfo.calories.toString() : "--";
        drawField(dc, cx - dx, rowY, s, getHeartRate(), "BPM", accent);
        drawField(dc, cx, rowY, s, cal, "KCAL", accent);
        drawField(dc, cx + dx, rowY, s, getTemperature(settings), "TEMP", accent);

        // --- Batterie --------------------------------------------------------
        drawBattery(dc, cx, cy + (160 * s), s);
    }

    // ===================================================================
    // Mode Always-On (AMOLED) : minimal, gris, décalé chaque minute
    // ===================================================================
    private function drawAlwaysOn(dc as Dc, clock as System.ClockTime, settings as System.DeviceSettings,
                                  cx as Number, cy as Number, s as Float, accent as Number) as Void {
        // Décalage pseudo-aléatoire de ±12 px pour éviter le marquage
        var ox = (((clock.min * 7) % 9) - 4) * 3 * s;
        var oy = (((clock.min * 5) % 9) - 4) * 3 * s;
        drawTime(dc, clock, settings, cx + ox, cy + oy, s, accent,
            Graphics.FONT_NUMBER_MEDIUM, 0x7A7A7A, dimColor(accent), false);

        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var dateStr = Lang.format("$1$ $2$", [(info.day_of_week as String).toUpper(), info.day]);
        dc.setColor(0x4A4A4A, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx + ox, cy + oy + 60 * s, Graphics.FONT_XTINY, dateStr,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ===================================================================
    // Éléments de dessin
    // ===================================================================

    private function drawTime(dc as Dc, clock as System.ClockTime, settings as System.DeviceSettings,
                              cx as Numeric, cy as Numeric, s as Float, accent as Number,
                              font as Graphics.FontType, hourColor as Number, minColor as Number,
                              showSec as Boolean) as Void {
        var hour = clock.hour;
        var hStr;
        if (settings.is24Hour) {
            hStr = hour.format("%02d");
        } else {
            hour = hour % 12;
            if (hour == 0) { hour = 12; }
            hStr = hour.format("%d");
        }
        var mStr = clock.min.format("%02d");

        var gap = 10 * s;
        var wh = dc.getTextWidthInPixels(hStr, font);
        var wm = dc.getTextWidthInPixels(mStr, font);
        var x0 = cx - ((wh + gap + wm) / 2);
        var just = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.setColor(hourColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, cy, font, hStr, just);
        dc.setColor(minColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + wh + gap, cy, font, mStr, just);

        if (showSec) {
            dc.setColor(COLOR_LABEL, Graphics.COLOR_TRANSPARENT);
            dc.drawText(x0 + wh + gap + wm + 6 * s, cy + 38 * s, Graphics.FONT_XTINY,
                clock.sec.format("%02d"), just);
        }
    }

    private function drawArcGauge(dc as Dc, cx as Number, cy as Number, r as Numeric, pen as Number,
                                  start as Number, dir as Graphics.ArcDirection, pct as Float,
                                  color as Number) as Void {
        var sweep = 90;
        var sign = (dir == Graphics.ARC_CLOCKWISE) ? -1 : 1;
        dc.setPenWidth(pen);

        dc.setColor(COLOR_TRACK, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, dir, start, norm(start + sign * sweep));

        if (pct > 1.0) { pct = 1.0; }
        var deg = (sweep * pct).toNumber();
        if (deg >= 1) { // un arc start == end dessinerait un cercle complet
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.drawArc(cx, cy, r, dir, start, norm(start + sign * deg));
        }
        dc.setPenWidth(1);
    }

    private function drawLabelValue(dc as Dc, x as Number, y as Numeric, label as String,
                                    value as String, color as Number) as Void {
        dc.setColor(COLOR_LABEL, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - 13 * (dc.getWidth() / 416.0), Graphics.FONT_XTINY, label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 12 * (dc.getWidth() / 416.0), Graphics.FONT_TINY, value,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawField(dc as Dc, x as Number, y as Numeric, s as Float, value as String,
                               label as String, accent as Number) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, Graphics.FONT_SMALL, value,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y + 28 * s, Graphics.FONT_XTINY, label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function drawBattery(dc as Dc, cx as Number, y as Numeric, s as Float) as Void {
        var pct = System.getSystemStats().battery;
        var txt = pct.toNumber().toString() + "%";
        var bw = 26 * s;
        var bh = 13 * s;
        var tw = dc.getTextWidthInPixels(txt, Graphics.FONT_XTINY);
        var total = bw + 3 * s + 6 * s + tw;
        var x = cx - total / 2;
        var color = levelColor(pct.toNumber());

        dc.setColor(COLOR_LABEL, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.drawRoundedRectangle(x, y - bh / 2, bw, bh, 2);
        dc.fillRectangle(x + bw, y - bh / 4, 3 * s, bh / 2);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var fill = (bw - 4) * pct / 100.0;
        if (fill > 0) {
            dc.fillRectangle(x + 2, y - bh / 2 + 2, fill, bh - 4);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + bw + 9 * s, y, Graphics.FONT_XTINY, txt,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // ===================================================================
    // Données
    // ===================================================================

    private function getHeartRate() as String {
        var hr = null;
        var ai = Activity.getActivityInfo();
        if (ai != null && ai.currentHeartRate != null) {
            hr = ai.currentHeartRate;
        } else if (ActivityMonitor has :getHeartRateHistory) {
            var it = ActivityMonitor.getHeartRateHistory(1, true);
            var sample = it.next();
            if (sample != null && sample.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                hr = sample.heartRate;
            }
        }
        return hr == null ? "--" : hr.toString();
    }

    private function getBodyBattery() as Number? {
        if ((Toybox has :SensorHistory) && (Toybox.SensorHistory has :getBodyBatteryHistory)) {
            var it = Toybox.SensorHistory.getBodyBatteryHistory({ :period => 1 });
            if (it != null) {
                var sample = it.next();
                if (sample != null && sample.data != null) {
                    return sample.data.toNumber();
                }
            }
        }
        return null;
    }

    private function getTemperature(settings as System.DeviceSettings) as String {
        if (Toybox has :Weather) {
            var cond = Toybox.Weather.getCurrentConditions();
            if (cond != null && cond.temperature != null) {
                var t = cond.temperature.toFloat();
                if (settings.temperatureUnits == System.UNIT_STATUTE) {
                    t = t * 9.0 / 5.0 + 32.0;
                }
                return Math.round(t).toNumber().toString() + "°";
            }
        }
        return "--";
    }

    // ===================================================================
    // Utilitaires
    // ===================================================================

    private function formatSteps(steps as Number) as String {
        if (steps >= 10000) {
            return (steps / 1000.0).format("%.1f") + "k";
        }
        return steps.toString();
    }

    private function levelColor(v as Number?) as Number {
        if (v == null) { return COLOR_DIM; }
        if (v > 50) { return COLOR_GOOD; }
        if (v > 25) { return COLOR_MID; }
        return COLOR_LOW;
    }

    private function dimColor(c as Number) as Number {
        // Accent à ~45 % de luminosité pour l'Always-On
        var r = ((c >> 16) & 0xFF) * 45 / 100;
        var g = ((c >> 8) & 0xFF) * 45 / 100;
        var b = (c & 0xFF) * 45 / 100;
        return (r << 16) | (g << 8) | b;
    }

    private function norm(deg as Number) as Number {
        var d = deg % 360;
        return d < 0 ? d + 360 : d;
    }

    private function getAccent() as Number {
        var idx = Application.Properties.getValue("AccentColor");
        if (idx instanceof Number && idx >= 0 && idx < ACCENTS.size()) {
            return ACCENTS[idx];
        }
        return ACCENTS[0];
    }

    private function getBoolProp(key as String, def as Boolean) as Boolean {
        var v = Application.Properties.getValue(key);
        return (v instanceof Boolean) ? v : def;
    }
}
