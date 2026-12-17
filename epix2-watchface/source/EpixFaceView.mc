import Toybox.Activity;
import Toybox.ActivityMonitor;
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.UserProfile;
import Toybox.WatchUi;

// ---------------------------------------------------------------------------
// Dégradés de couleurs pastel : [valeur, couleur, valeur, couleur, ...]
// La couleur affichée est interpolée entre les deux paliers qui encadrent la
// valeur. Modifie librement ces tableaux pour changer les teintes.
// ---------------------------------------------------------------------------

// Fréquence cardiaque (bpm) : rouge clair au repos -> rouge foncé vif quand elle monte
const GRAD_HR = [50, 0xFFC4C4, 90, 0xFF8A8A, 130, 0xF0384A, 170, 0xC40018] as Array<Number>;
// Body Battery (%) : vert plein -> jaune -> orange -> rouge vide
const GRAD_BB = [0, 0xFF7B7B, 30, 0xFFB27A, 60, 0xFFE58F, 100, 0x8FE3A3] as Array<Number>;
// Pas (% de l'objectif) : blanc à 0 pas -> bleu à l'objectif
const GRAD_STEPS = [0, 0xFFFFFF, 50, 0xBCD8FF, 100, 0x5E9BFF] as Array<Number>;
// Calories actives (% de l'objectif) : pêche pâle -> orange vif
const GRAD_CAL = [0, 0xFFEBD1, 50, 0xFFC58A, 100, 0xFF9640] as Array<Number>;
// Batterie montre (%) : vert -> jaune -> orange -> rouge
const GRAD_BATT = [10, 0xFF6B6B, 30, 0xFFA868, 55, 0xFFE07A, 85, 0x8FE3A3] as Array<Number>;

const HR_MIN = 40;    // bas de l'arc FC
const HR_MAX = 180;   // arc FC plein

const COLOR_TIME  = 0xFFF4E3; // crème
const COLOR_DATE  = 0xE8E2D8;
const COLOR_INK   = 0x1B1B1B; // texte dans les pastilles
const COLOR_DOTS  = 0x9A9A9A;
const COLOR_CAL   = 0xC9B8FF; // bandeau du calendrier (lavande pastel)

const ARC_SWEEP = 72;          // longueur angulaire de chaque arc
const TIME_LINE_SPACING = 1.14; // écart vertical heures/minutes (x hauteur des chiffres)

//! Cadran "Epix Pastel" — 4 arcs en quadrants dont la couleur suit la donnée.
//!   haut-gauche : fréquence cardiaque   haut-droite : Body Battery
//!   bas-gauche  : calories actives      bas-droite  : pas
//!   centre : heure (empilée ou horizontale), batterie et date — voir réglage « Disposition »
class EpixFaceView extends WatchUi.WatchFace {

    private var _awake as Boolean = true;
    private var _iconHeart as WatchUi.BitmapResource?;
    private var _iconBolt as WatchUi.BitmapResource?;
    private var _iconFlame as WatchUi.BitmapResource?;
    private var _iconSteps as WatchUi.BitmapResource?;

    // Polices Nunito (bitmap, générées par tools/make_fonts.py).
    // Les polices système servent de secours si le chargement échoue.
    private var _fTime as Graphics.FontType = Graphics.FONT_NUMBER_THAI_HOT;
    private var _fTimeH as Graphics.FontType = Graphics.FONT_NUMBER_HOT;
    private var _fAod  as Graphics.FontType = Graphics.FONT_NUMBER_MEDIUM;
    private var _fDate as Graphics.FontType = Graphics.FONT_SMALL;
    private var _fPill as Graphics.FontType = Graphics.FONT_XTINY;

    function initialize() {
        WatchFace.initialize();
    }

    function onLayout(dc as Dc) as Void {
        _iconHeart = WatchUi.loadResource(Rez.Drawables.IconHeart) as WatchUi.BitmapResource;
        _iconBolt  = WatchUi.loadResource(Rez.Drawables.IconBolt) as WatchUi.BitmapResource;
        _iconFlame = WatchUi.loadResource(Rez.Drawables.IconFlame) as WatchUi.BitmapResource;
        _iconSteps = WatchUi.loadResource(Rez.Drawables.IconSteps) as WatchUi.BitmapResource;
        _fTime = WatchUi.loadResource(Rez.Fonts.TimeFont) as WatchUi.FontResource;
        _fTimeH = WatchUi.loadResource(Rez.Fonts.TimeHFont) as WatchUi.FontResource;
        _fAod  = WatchUi.loadResource(Rez.Fonts.AodFont) as WatchUi.FontResource;
        _fDate = WatchUi.loadResource(Rez.Fonts.DateFont) as WatchUi.FontResource;
        _fPill = WatchUi.loadResource(Rez.Fonts.PillFont) as WatchUi.FontResource;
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
        var cx = w / 2;
        var cy = dc.getHeight() / 2;
        var s = w / 416.0; // Epix 2 = 416 px ; Pro 42 = 390 ; Pro 51 = 454

        var settings = System.getDeviceSettings();
        var clock = System.getClockTime();

        var burnIn = (settings has :requiresBurnInProtection) && settings.requiresBurnInProtection;
        if (!_awake && burnIn) {
            drawAlwaysOn(dc, clock, settings, cx, cy, s);
            return;
        }

        var r = (w / 2) - (24 * s);
        var pen = (17 * s).toNumber();

        // ---- Fréquence cardiaque (haut-gauche) ----------------------------
        var hr = getHeartRate();
        var hrPct = hr == null ? 0.0 : (hr - HR_MIN).toFloat() / (HR_MAX - HR_MIN);
        var hrColor = hr == null ? 0xFFC4C4 : gradient(GRAD_HR, hr.toFloat());
        drawQuadrant(dc, cx, cy, r, pen, s, 100, 1, hrPct, hrColor,
            _iconHeart, hr == null ? "--" : hr.toString());

        // ---- Body Battery (haut-droite) -----------------------------------
        var bb = getBodyBattery();
        var bbPct = bb == null ? 0.0 : bb / 100.0;
        var bbColor = bb == null ? 0x8FE3A3 : gradient(GRAD_BB, bb.toFloat());
        drawQuadrant(dc, cx, cy, r, pen, s, 80, -1, bbPct, bbColor,
            _iconBolt, bb == null ? "--" : bb.toString());

        // ---- Calories actives (bas-gauche) ---------------------------------
        var actInfo = ActivityMonitor.getInfo();
        var cal = getActiveCalories(actInfo, clock);
        var calGoal = getNumberProp("ActiveCalGoal", 500);
        var calPct = cal == null ? 0.0 : cal.toFloat() / calGoal;
        var calColor = gradient(GRAD_CAL, calPct * 100.0);
        drawQuadrant(dc, cx, cy, r, pen, s, 260, -1, calPct, calColor,
            _iconFlame, cal == null ? "--" : cal.toString());

        // ---- Pas (bas-droite) ---------------------------------------------
        var steps = 0;
        var stepGoal = 10000;
        if (actInfo != null) {
            if (actInfo.steps != null) { steps = actInfo.steps; }
            if (actInfo.stepGoal != null && actInfo.stepGoal > 0) { stepGoal = actInfo.stepGoal; }
        }
        var stepPct = steps.toFloat() / stepGoal;
        drawQuadrant(dc, cx, cy, r, pen, s, 280, 1, stepPct, gradient(GRAD_STEPS, stepPct * 100.0),
            _iconSteps, formatThousands(steps));

        // ---- Heure, batterie, date selon la disposition choisie ----------
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var dayName = (info.day_of_week as String).toUpper();
        var month = (info.month as String).toUpper();
        var batt = System.getSystemStats().battery;
        var battColor = gradient(GRAD_BATT, batt);
        var battStr = batt.toNumber().toString() + "%";
        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        if (getNumberProp("Layout", 0) == 1) {
            // Disposition 2 : heure horizontale, batterie au-dessus, date en dessous
            drawHorizontalTime(dc, clock, settings, cx, cy, s);

            var bw = 24 * s;
            var tw = dc.getTextWidthInPixels(battStr, _fDate);
            var bx = cx - (bw + 3 * s + 8 * s + tw) / 2;
            var by = cy - (90 * s);
            drawBatteryIcon(dc, bx + bw / 2, by, s, 1.0, batt, battColor);
            dc.setColor(battColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(bx + bw + 11 * s, by, _fDate, battStr,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);

            var dateStr = Lang.format("$1$ $2$ $3$", [dayName, info.day, month]);
            var iw = 22 * s;
            var dw = dc.getTextWidthInPixels(dateStr, _fDate);
            var dx = cx - (iw + 9 * s + dw) / 2;
            var dy = cy + (92 * s);
            drawCalendarIcon(dc, dx + iw / 2, dy, s, 0.55, null);
            dc.setColor(COLOR_DATE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(dx + iw + 9 * s, dy, _fDate, dateStr,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        } else {
            // Disposition 1 : heure empilée, batterie à gauche, date à droite
            drawStackedTime(dc, clock, settings, cx, cy + (2 * s), s, _fTime, COLOR_TIME, false);

            var lx = cx - (126 * s);
            drawBatteryIcon(dc, lx, cy - (24 * s), s, 1.5, batt, battColor);
            dc.setColor(battColor, Graphics.COLOR_TRANSPARENT);
            dc.drawText(lx, cy + (18 * s), _fDate, battStr, just);

            var rx = cx + (126 * s);
            drawCalendarIcon(dc, rx, cy - (24 * s), s, 1.0, info.day as Number);
            dc.setColor(COLOR_DATE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(rx, cy + (18 * s), _fDate, dayName, just);
            dc.drawText(rx, cy + (44 * s), _fDate, month, just);
        }
    }

    // =======================================================================
    // Always-On : heure seule, grisée et décalée chaque minute (anti-marquage)
    // =======================================================================
    private function drawAlwaysOn(dc as Dc, clock as System.ClockTime, settings as System.DeviceSettings,
                                  cx as Number, cy as Number, s as Float) as Void {
        var ox = (((clock.min * 7) % 9) - 4) * 3 * s;
        var oy = (((clock.min * 5) % 9) - 4) * 3 * s;
        drawStackedTime(dc, clock, settings, cx + ox, cy + oy, s, _fAod,
            0x6E6A64, false);
    }

    // =======================================================================
    // Dessin
    // =======================================================================

    //! Un arc de quadrant : piste atténuée + remplissage coloré + pastille.
    //! start = angle (degrés, 0 = 3 h, sens trigo) du côté de l'axe vertical,
    //! dir = +1 (sens trigo) ou -1 (sens horaire) vers le côté de la montre.
    private function drawQuadrant(dc as Dc, cx as Number, cy as Number, r as Numeric, pen as Number,
                                  s as Float, start as Number, dir as Number, pct as Float,
                                  color as Number, icon as WatchUi.BitmapResource?, value as String) as Void {
        if (pct < 0.0) { pct = 0.0; }
        if (pct > 1.0) { pct = 1.0; }
        var arcDir = dir > 0 ? Graphics.ARC_COUNTER_CLOCKWISE : Graphics.ARC_CLOCKWISE;
        dc.setPenWidth(pen);

        // Piste : même teinte, très assombrie
        var track = scaleColor(color, 26);
        dc.setColor(track, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, arcDir, start, norm(start + dir * ARC_SWEEP));
        roundCap(dc, cx, cy, r, start, pen);
        roundCap(dc, cx, cy, r, start + dir * ARC_SWEEP, pen);

        // Remplissage
        var deg = (ARC_SWEEP * pct).toNumber();
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        if (deg >= 1) {
            dc.drawArc(cx, cy, r, arcDir, start, norm(start + dir * deg));
            roundCap(dc, cx, cy, r, start + dir * deg, pen);
        }
        roundCap(dc, cx, cy, r, start, pen);
        dc.setPenWidth(1);

        // Pastille posée sur le début de l'arc
        var a = Math.toRadians(start + dir * 16);
        var px = cx + r * Math.cos(a);
        var py = cy - r * Math.sin(a);
        var font = _fPill;
        var iconW = icon == null ? 0 : icon.getWidth();
        var tw = dc.getTextWidthInPixels(value, font);
        var gap = 4 * s;
        var padX = 9 * s;
        var pw = padX * 2 + iconW + gap + tw;
        var ph = 30 * s;
        var x0 = px - pw / 2;
        // Garde la pastille entièrement à l'intérieur de l'écran rond
        var screenR = cx.toFloat();
        var dy = (py - cy).abs() + ph / 4; // coins arrondis : marge réduite
        if (dy < screenR) {
            var halfW = Math.sqrt(screenR * screenR - dy * dy) - 6 * s;
            if (x0 + pw > cx + halfW) { x0 = cx + halfW - pw; }
            if (x0 < cx - halfW) { x0 = cx - halfW; }
        }

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x0, py - ph / 2, pw, ph, ph / 2);
        if (icon != null) {
            dc.drawBitmap(x0 + padX, py - icon.getHeight() / 2, icon);
        }
        dc.setColor(COLOR_INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0 + padX + iconW + gap, py, font, value,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function roundCap(dc as Dc, cx as Number, cy as Number, r as Numeric, deg as Number, pen as Number) as Void {
        var a = Math.toRadians(deg);
        dc.fillCircle(cx + r * Math.cos(a), cy - r * Math.sin(a), pen / 2.0);
    }

    private function drawStackedTime(dc as Dc, clock as System.ClockTime, settings as System.DeviceSettings,
                                     cx as Numeric, cy as Numeric, s as Float, font as Graphics.FontType,
                                     color as Number, dots as Boolean) as Void {
        var hm = timeStrings(clock, settings);
        var hStr = hm[0];
        var mStr = hm[1];
        var step = dc.getFontHeight(font) * TIME_LINE_SPACING / 2;
        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy - step, font, hStr, just);
        dc.drawText(cx, cy + step, font, mStr, just);

        if (dots) {
            // Les deux points façon "deux-points", à droite des chiffres
            var wMax = dc.getTextWidthInPixels(hStr, font);
            var wm = dc.getTextWidthInPixels(mStr, font);
            if (wm > wMax) { wMax = wm; }
            var dx = cx + wMax / 2 + 18 * s;
            dc.setColor(COLOR_DOTS, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(dx, cy - 16 * s, 8 * s);
            dc.fillCircle(dx, cy + 16 * s, 8 * s);
        }
    }

    //! Heure sur une ligne : HH • MM (deux points ronds au centre)
    private function drawHorizontalTime(dc as Dc, clock as System.ClockTime, settings as System.DeviceSettings,
                                        cx as Number, cy as Number, s as Float) as Void {
        var hm = timeStrings(clock, settings);
        var gap = 28 * s;
        var wh = dc.getTextWidthInPixels(hm[0], _fTimeH);
        var wm = dc.getTextWidthInPixels(hm[1], _fTimeH);
        var x0 = cx - (wh + gap + wm) / 2;
        var just = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(COLOR_TIME, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x0, cy, _fTimeH, hm[0], just);
        dc.drawText(x0 + wh + gap, cy, _fTimeH, hm[1], just);
        dc.setColor(COLOR_DOTS, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x0 + wh + gap / 2, cy - 15 * s, 6 * s);
        dc.fillCircle(x0 + wh + gap / 2, cy + 15 * s, 6 * s);
    }

    //! Pile dessinée, centrée sur (x, y). k = facteur de taille (1.0 = 24 x 12 px).
    private function drawBatteryIcon(dc as Dc, x as Numeric, y as Numeric, s as Float, k as Float,
                                     pct as Float, color as Number) as Void {
        var bw = 24 * s * k;
        var bh = 12 * s * k;
        var nub = 3 * s * k;
        var x0 = x - (bw + nub) / 2;
        var inset = 3 * s * k;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth((2 * s * k).toNumber());
        dc.drawRoundedRectangle(x0, y - bh / 2, bw, bh, 3 * s * k);
        dc.setPenWidth(1);
        dc.fillRoundedRectangle(x0 + bw, y - bh / 4, nub, bh / 2, 1);
        var fill = (bw - 2 * inset) * pct / 100.0;
        if (fill >= 1) {
            dc.fillRoundedRectangle(x0 + inset, y - bh / 2 + inset, fill, bh - 2 * inset, 1.5 * s * k);
        }
    }

    //! Calendrier dessiné, centré sur (x, y). k = facteur de taille (1.0 = 40 x 38 px).
    //! Si day n'est pas null, le numéro du jour est écrit dans la page.
    private function drawCalendarIcon(dc as Dc, x as Numeric, y as Numeric, s as Float, k as Float,
                                      day as Number?) as Void {
        var w = 40 * s * k;
        var h = 38 * s * k;
        var x0 = x - w / 2;
        var y0 = y - h / 2;
        var rad = 7 * s * k;
        var band = 11 * s * k;
        // Page
        dc.setColor(COLOR_DATE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth((2.5 * s * k + 0.5).toNumber());
        dc.drawRoundedRectangle(x0, y0, w, h, rad);
        // Bandeau du haut, pastel lavande
        dc.setColor(COLOR_CAL, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(x0, y0, w, band + rad, rad);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(x0 + 2 * s * k, y0 + band, w - 4 * s * k, rad + 1);
        // Anneaux
        dc.setColor(COLOR_DATE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(1);
        dc.fillRoundedRectangle(x0 + w * 0.28 - 2 * s * k, y0 - 5 * s * k, 4 * s * k, 9 * s * k, 2 * s * k);
        dc.fillRoundedRectangle(x0 + w * 0.72 - 2 * s * k, y0 - 5 * s * k, 4 * s * k, 9 * s * k, 2 * s * k);
        if (day != null) {
            dc.drawText(x, y0 + band + (h - band) / 2, _fPill, day.toString(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    private function timeStrings(clock as System.ClockTime, settings as System.DeviceSettings) as Array<String> {
        var hour = clock.hour;
        if (!settings.is24Hour) {
            hour = hour % 12;
            if (hour == 0) { hour = 12; }
        }
        return [hour.format("%02d"), clock.min.format("%02d")];
    }

    // =======================================================================
    // Données
    // =======================================================================

    private function getHeartRate() as Number? {
        var ai = Activity.getActivityInfo();
        if (ai != null && ai.currentHeartRate != null) {
            return ai.currentHeartRate;
        }
        if (ActivityMonitor has :getHeartRateHistory) {
            var sample = ActivityMonitor.getHeartRateHistory(1, true).next();
            if (sample != null && sample.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                return sample.heartRate;
            }
        }
        return null;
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

    //! Calories actives = calories totales du jour - métabolisme de base écoulé
    //! (formule Mifflin-St Jeor, comme Garmin). Connect IQ ne fournit que le total.
    private function getActiveCalories(info as ActivityMonitor.Info?, clock as System.ClockTime) as Number? {
        if (info == null || info.calories == null) { return null; }
        var p = UserProfile.getProfile();
        if (p == null || p.weight == null || p.height == null || p.birthYear == null) {
            return null;
        }
        var age = Gregorian.info(Time.now(), Time.FORMAT_SHORT).year - p.birthYear;
        var bmr = 10.0 * (p.weight / 1000.0) + 6.25 * p.height - 5.0 * age
            + (p.gender == UserProfile.GENDER_MALE ? 5.0 : -161.0);
        var minutes = clock.hour * 60 + clock.min;
        var active = info.calories - bmr * minutes / 1440.0;
        return active > 0 ? active.toNumber() : 0;
    }

    // =======================================================================
    // Utilitaires
    // =======================================================================

    //! Interpole une couleur dans un dégradé [v0, c0, v1, c1, ...]
    private function gradient(stops as Array<Number>, v as Float) as Number {
        var n = stops.size();
        if (v <= stops[0]) { return stops[1]; }
        if (v >= stops[n - 2]) { return stops[n - 1]; }
        for (var i = 0; i < n - 2; i += 2) {
            var v0 = stops[i];
            var v1 = stops[i + 2];
            if (v >= v0 && v <= v1) {
                var t = (v - v0) / (v1 - v0).toFloat();
                return mix(stops[i + 1], stops[i + 3], t);
            }
        }
        return stops[n - 1];
    }

    private function mix(a as Number, b as Number, t as Float) as Number {
        var r = (((a >> 16) & 0xFF) + (((b >> 16) & 0xFF) - ((a >> 16) & 0xFF)) * t).toNumber();
        var g = (((a >> 8) & 0xFF) + (((b >> 8) & 0xFF) - ((a >> 8) & 0xFF)) * t).toNumber();
        var bl = ((a & 0xFF) + ((b & 0xFF) - (a & 0xFF)) * t).toNumber();
        return (r << 16) | (g << 8) | bl;
    }

    private function scaleColor(c as Number, percent as Number) as Number {
        var r = ((c >> 16) & 0xFF) * percent / 100;
        var g = ((c >> 8) & 0xFF) * percent / 100;
        var b = (c & 0xFF) * percent / 100;
        return (r << 16) | (g << 8) | b;
    }

    private function formatThousands(n as Number) as String {
        if (n < 1000) { return n.toString(); }
        return (n / 1000).toString() + "," + (n % 1000).format("%03d");
    }

    private function norm(deg as Number) as Number {
        var d = deg % 360;
        return d < 0 ? d + 360 : d;
    }

    private function getNumberProp(key as String, def as Number) as Number {
        var v = Application.Properties.getValue(key);
        return (v instanceof Number && v > 0) ? v : def;
    }
}
