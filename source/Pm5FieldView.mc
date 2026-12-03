import Toybox.Activity;
import Toybox.FitContributor;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class Pm5FieldView extends WatchUi.DataField {

    // Record-level developer fields
    private var _rateField;
    private var _paceField;
    private var _distField;
    private var _dragFactorField;
    private var _lenField;
    private var _timeField;
    private var _peakField;
    private var _avgForceField;
    private var _workField;
    private var _powerField;
    private var _estimatedPowerField;
    private var _countField;

    // Session-level developer fields (per-stroke averages)
    private var _sAvgPeak;
    private var _sAvgWork;
    private var _sAvgLen;
    private var _sAvgPower;
    private var _sTotalStrokes;

    // Latest status values (updated about twice per second)
    private var _spm = 0.0f;
    private var _pace = 0.0f;
    private var _estimatedPower = 0.0f;
    private var _distM = 0.0f;
    private var _dragFactor = 0.0f;
    private var _lastRx = 0;

    // Latest stroke values (updated once per stroke, held between strokes)
    private var _driveLen = 0.0f;
    private var _driveTime = 0.0f;
    private var _peakN = 0.0f;
    private var _avgN = 0.0f;
    private var _workJ = 0.0f;
    private var _count = 0;
    private var _lastStrokeRx = 0;
    private var _power = 0.0f;
    private var _lastPowerRx = 0;
    private var _pageStartedAt = 0;

    // Running sums for session averages (only while the activity timer runs)
    private var _running = false;
    private var _lastCount = -1;
    private var _nStrokes = 0;
    private var _nStrokeSamples = 0;
    private var _sumPeak = 0.0f;
    private var _sumWork = 0.0f;
    private var _sumLen = 0.0f;
    private var _nPower = 0;
    private var _sumPower = 0.0f;

    function initialize() {
        DataField.initialize();
        _pageStartedAt = System.getTimer();

        var rec = FitContributor.MESG_TYPE_RECORD;
        var ses = FitContributor.MESG_TYPE_SESSION;
        var f = FitContributor.DATA_TYPE_FLOAT;

        _rateField = createField("ski_stroke_rate", 0, f, {:mesgType => rec, :units => "spm"});
        _paceField = createField("ski_pace", 1, f, {:mesgType => rec, :units => "s/500m"});
        _distField = createField("ski_distance", 2, f, {:mesgType => rec, :units => "m"});
        _dragFactorField = createField("ski_drag_factor", 16, f, {:mesgType => rec, :units => "factor"});
        _lenField = createField("ski_drive_length", 3, f, {:mesgType => rec, :units => "m"});
        _timeField = createField("ski_drive_time", 4, f, {:mesgType => rec, :units => "s"});
        _peakField = createField("ski_peak_force", 5, f, {:mesgType => rec, :units => "N"});
        _avgForceField = createField("ski_avg_force", 6, f, {:mesgType => rec, :units => "N"});
        _workField = createField("ski_work_per_stroke", 7, f, {:mesgType => rec, :units => "J"});
        _powerField = createField("ski_stroke_power", 8, f, {:mesgType => rec, :units => "W"});
        _estimatedPowerField = createField("ski_estimated_power", 14, f, {:mesgType => rec, :units => "W"});
        _countField = createField("ski_stroke_count", 9, FitContributor.DATA_TYPE_UINT32,
            {:mesgType => rec, :units => "strokes"});

        _sAvgPeak = createField("ski_avg_peak_force", 10, f, {:mesgType => ses, :units => "N"});
        _sAvgWork = createField("ski_avg_work_per_stroke", 11, f, {:mesgType => ses, :units => "J"});
        _sAvgLen = createField("ski_avg_drive_length", 12, f, {:mesgType => ses, :units => "m"});
        _sAvgPower = createField("ski_avg_stroke_power", 13, f, {:mesgType => ses, :units => "W"});
        _sTotalStrokes = createField("ski_total_strokes", 15, FitContributor.DATA_TYPE_UINT32,
            {:mesgType => ses, :units => "strokes"});
    }

    // ---- Called from the BLE delegate -------------------------------------

    // Status packets (about twice per second). Any value may be null.
    function onErgData(spm, pace, distM, dragFactor) {
        if (spm != null)      { _spm = spm; }
        if (pace != null) {
            _pace = pace;
            if (pace > 0.0f) {
                var speedMps = 500.0f / pace;
                _estimatedPower = 2.8f * speedMps * speedMps * speedMps;
            } else {
                _estimatedPower = 0.0f;
            }
        }
        if (distM != null)    { _distM = distM; }
        if (dragFactor != null) { _dragFactor = dragFactor; }
        _lastRx = System.getTimer();
    }

    // Stroke Data packet: once per stroke.
    function onStroke(driveLen, driveTime, peakN, avgN, workJ, count) {
        _driveLen = driveLen;
        _driveTime = driveTime;
        _peakN = peakN;
        _avgN = avgN;
        _workJ = workJ;
        _lastStrokeRx = System.getTimer();

        // Use the PM5 counter delta for totals; averages use received samples.
        if (_running && count != _lastCount) {
            var addedStrokes = count - _lastCount;
            if (addedStrokes < 0) {
                addedStrokes = count;
            }
            _nStrokes += addedStrokes;
            _nStrokeSamples += 1;
            _sumPeak += peakN;
            _sumWork += workJ;
            _sumLen += driveLen;
        }
        _lastCount = count;
        _count = count;
    }

    // Additional Stroke Data packet: once per stroke.
    function onStrokePower(power) {
        _power = power;
        _lastPowerRx = System.getTimer();
        if (_running) {
            _nPower += 1;
            _sumPower += power;
        }
    }

    // ---- Data field callbacks ---------------------------------------------

    private function fresh(stamp, maxMs) {
        return (System.getTimer() - stamp) < maxMs;
    }

    // Runs about once per second during an activity.
    function compute(info) {
        var running = (info != null && info.timerState == Activity.TIMER_STATE_ON);
        if (running && !_running) {
            _nStrokes = 0;
            _nStrokeSamples = 0;
            _lastCount = _count;
            _sumPeak = 0.0f;
            _sumWork = 0.0f;
            _sumLen = 0.0f;
            _nPower = 0;
            _sumPower = 0.0f;
        }
        _running = running;

        // Status values: hold the latest value; skip if the erg went quiet.
        if (fresh(_lastRx, 3000)) {
            _rateField.setData(_spm);
            _paceField.setData(_pace);
            _distField.setData(_distM);
            _estimatedPowerField.setData(_estimatedPower);
            _dragFactorField.setData(_dragFactor);
        }

        // Stroke values: one packet per stroke, so the latest stroke is written
        // into every record until the next one arrives (up to 5 s of silence).
        if (fresh(_lastStrokeRx, 5000)) {
            _lenField.setData(_driveLen);
            _timeField.setData(_driveTime);
            _peakField.setData(_peakN);
            _avgForceField.setData(_avgN);
            _workField.setData(_workJ);
            _countField.setData(_count);
        }
        if (fresh(_lastPowerRx, 5000)) {
            _powerField.setData(_power);
        }

        // Session averages over all strokes seen while the timer was running.
        if (_nStrokeSamples > 0) {
            _sAvgPeak.setData(_sumPeak / _nStrokeSamples);
            _sAvgWork.setData(_sumWork / _nStrokeSamples);
            _sAvgLen.setData(_sumLen / _nStrokeSamples);
        }
        if (_nPower > 0) {
            _sAvgPower.setData(_sumPower / _nPower);
        }
        _sTotalStrokes.setData(_nStrokes);
    }

    function onUpdate(dc) {
        var bg = getBackgroundColor();
        var fg = (bg == Graphics.COLOR_BLACK) ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK;
        dc.setColor(fg, bg);
        dc.clear();

        var w = dc.getWidth();
        var h = dc.getHeight();
        var line1 = "-- no erg --";
        var line2 = "";
        if (fresh(_lastRx, 3000)) {
            var page = (((System.getTimer() - _pageStartedAt) / 5000).toNumber()) % 6;
            if (page == 0) {
                line1 = "RATE " + _spm.format("%.0f") + " spm";
                line2 = "PACE " + _pace.format("%.1f") + " s/500m";
            } else if (page == 1) {
                line1 = "DIST " + _distM.format("%.0f") + " m";
                line2 = "DRAG " + _dragFactor.format("%.0f");
            } else if (page == 2) {
                line1 = fresh(_lastPowerRx, 5000) ? "POWER " + _power.format("%.0f") + " W" : "POWER --";
                line2 = "EST. POWER " + _estimatedPower.format("%.0f") + " W";
            } else if (page == 3) {
                line1 = fresh(_lastStrokeRx, 5000) ? "DRIVE " + _driveLen.format("%.2f") + " m" : "DRIVE --";
                line2 = fresh(_lastStrokeRx, 5000) ? "TIME " + _driveTime.format("%.2f") + " s" : "TIME --";
            } else if (page == 4) {
                line1 = fresh(_lastStrokeRx, 5000) ? "PEAK " + _peakN.format("%.0f") + " N" : "PEAK --";
                line2 = fresh(_lastStrokeRx, 5000) ? "AVG " + _avgN.format("%.0f") + " N" : "AVG --";
            } else {
                line1 = fresh(_lastStrokeRx, 5000) ? "WORK " + _workJ.format("%.1f") + " J" : "WORK --";
                line2 = fresh(_lastStrokeRx, 5000) ? "STROKES " + _count.format("%.0f") : "STROKES --";
            }
        }

        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.drawText(w / 2, h * 0.30, Graphics.FONT_SMALL, line1, just);
        dc.drawText(w / 2, h * 0.70, Graphics.FONT_MEDIUM, line2, just);
    }
}
