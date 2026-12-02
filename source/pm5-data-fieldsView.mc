import Toybox.Activity;
import Toybox.FitContributor;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class Pm5FieldView extends WatchUi.DataField {

    private var _rateField;
    private var _speedField;
    private var _distField;

    private var _spm = 0.0f;
    private var _speedmps = 0.0f;
    private var _distM = 0.0f;

    private var _lastRx = 0;     // System.getTimer() of last BLE packet

    function initialize() {
        DataField.initialize();

        _rateField = createField("ski_stroke_rate", 0, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "spm"});
        _speedField = createField("ski_speed", 1, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "m/s"});
        _distField = createField("ski_distance", 2, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "m"});
    }

    // Called from the BLE delegate. Any value may be null if it wasn't in the packet.
    function onErgData(spm, speedmps, distM) {
        if (spm != null)      { _spm = spm; }
        if (speedmps != null) { _speedmps = speedmps; }
        if (distM != null)    { _distM = distM; }
        _lastRx = System.getTimer();
    }

    private function isFresh() {
        return (System.getTimer() - _lastRx) < 3000;
    }

    // Runs about once per second during an activity.
    function compute(info) {
        if (isFresh()) {
            _rateField.setData(_spm);
            _speedField.setData(_speedmps);
            _distField.setData(_distM);
        }
    }

    function onUpdate(dc) {
        var bg = getBackgroundColor();
        var fg = (bg == Graphics.COLOR_BLACK) ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK;
        dc.setColor(fg, bg);
        dc.clear();

        var w = dc.getWidth();
        var h = dc.getHeight();
        var line1;
        var line2;
        if (isFresh()) {
            line1 = _spm.format("%.0f") + " spm   " + _speedmps.format("%.1f") + " m/s";
            line2 = _distM.format("%.0f") + " m";
        } else {
            line1 = "-- no erg --";
            line2 = "";
        }

        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.drawText(w / 2, h * 0.30, Graphics.FONT_SMALL, line1, just);
        dc.drawText(w / 2, h * 0.70, Graphics.FONT_MEDIUM, line2, just);
    }
}
