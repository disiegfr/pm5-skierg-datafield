import Toybox.Application;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.WatchUi;

class Pm5FieldApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        var view = new Pm5FieldView();
        var ble = new Pm5Delegate(view);
        BluetoothLowEnergy.setDelegate(ble);
        ble.registerProfile();
        return [view];
    }
}

// Reads Concept2 PM5 data over Concept2's own BLE interface (not FTMS).
// Service CE060030 (rowing; used by all PM5 ergs, SkiErg included):
//   CE060031  General Status          distance, rowing state       (every 500 ms)
//   CE060032  Additional Status 1     speed, stroke rate           (every 500 ms)
//   CE060035  Stroke Data             drive length/time, forces, work, stroke count (once per stroke)
//   CE060036  Additional Stroke Data  stroke power                 (once per stroke)
class Pm5Delegate extends BluetoothLowEnergy.BleDelegate {

    private var _view;
    private var _svc;
    private var _gen;
    private var _add;
    private var _stroke;
    private var _strokeAdd;
    private var _chars as Array<BluetoothLowEnergy.Uuid>; // characteristics to subscribe to, in order
    private var _service = null;
    private var _next = 0;          // index of the next CCCD to enable
    private var _active = false;    // PM5 "rowing state": true while skiing

    // PM5 names look like "PM5 430012345 Ski". If several ergs are nearby,
    // use the full serial, e.g. "PM5 430012345".
    private var _nameFilter = "PM5";

    function initialize(view) {
        BleDelegate.initialize();
        _view = view;
        _svc = c2uuid("30");
        _gen = c2uuid("31");
        _add = c2uuid("32");
        _stroke = c2uuid("35");
        _strokeAdd = c2uuid("36");
        _chars = [_gen, _add, _stroke, _strokeAdd];
    }

    private function c2uuid(suffix) {
        return BluetoothLowEnergy.stringToUuid("CE0600" + suffix + "-43E5-11E4-916C-0800200C9A66");
    }

    function registerProfile() {
        var list = [];
        for (var i = 0; i < _chars.size(); i++) {
            list.add({:uuid => _chars[i], :descriptors => [BluetoothLowEnergy.cccdUuid()]});
        }
        BluetoothLowEnergy.registerProfile({:uuid => _svc, :characteristics => list});
    }

    function onProfileRegister(uuid, status) {
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        }
    }

    function onScanResults(scanResults) {
        for (var r = scanResults.next(); r != null; r = scanResults.next()) {
            if (r instanceof BluetoothLowEnergy.ScanResult && matches(r)) {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                var device = BluetoothLowEnergy.pairDevice(r);
                if (device == null) {
                    BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
                }
                return;
            }
        }
    }

    function onConnectedStateChanged(device, state) {
        if (state == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            _service = device.getService(_svc);
            if (_service == null) {
                return;
            }
            _next = 0;
            enableNext();
        } else {
            _service = null;
            _next = 0;
            _active = false;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        }
    }

    // Only one BLE operation may be outstanding, so the notifications are
    // enabled one after another: each completed write triggers the next.
    function onDescriptorWrite(descriptor, status) {
        enableNext();
    }

    private function enableNext() {
        if (_service == null || _next >= _chars.size()) {
            return;
        }
        var ch = _service.getCharacteristic(_chars[_next]);
        _next += 1;
        var cccd = (ch != null) ? ch.getDescriptor(BluetoothLowEnergy.cccdUuid()) : null;
        if (cccd != null) {
            cccd.requestWrite([0x01, 0x00]b);
        } else {
            enableNext();       // characteristic missing: skip it
        }
    }

    function onCharacteristicChanged(ch as BluetoothLowEnergy.Characteristic, value as Lang.ByteArray) {
        var id = ch.getUuid();
        if (id.equals(_gen)) {
            parseGeneral(value);
        } else if (id.equals(_add)) {
            parseAdditional(value);
        } else if (id.equals(_stroke)) {
            parseStroke(value);
        } else if (id.equals(_strokeAdd)) {
            parseStrokePower(value);
        }
    }

    private function matches(r) {
        var name = r.getDeviceName();
        return (name != null && name.find(_nameFilter) != null);
    }

    private function u16(v as Lang.ByteArray, i as Lang.Number) {
        return v[i] | (v[i + 1] << 8);
    }

    private function u24(v as Lang.ByteArray, i as Lang.Number) {
        return v[i] | (v[i + 1] << 8) | (v[i + 2] << 16);
    }

    // General Status (19 bytes, little-endian):
    //   0-2 elapsed (0.01 s), 3-5 distance (0.1 m), 9 rowing state (1 = active)
    private function parseGeneral(value as Lang.ByteArray) {
        if (value.size() < 19) { return; }
        var dist = u24(value, 3) / 10.0f;           // metres
        _active = (value[9] == 1);
        _view.onErgData(null, null, dist, value[18].toFloat());
    }

    // Additional Status 1 (17 bytes):
    //   5 stroke rate (spm), 7-8 current pace (0.01 s per 500 m)
    private function parseAdditional(value as Lang.ByteArray) {
        if (value.size() < 9) { return; }
        var spm = value[5].toFloat();
        var pace = u16(value, 7) * 0.01f;
        if (!_active) {                              // blank values while idle
            pace = 0.0f;
            spm = 0.0f;
        }
        _view.onErgData(spm, pace, null, null);
    }

    // Stroke Data (20 bytes, once per stroke):
    //   6 drive length (0.01 m), 7 drive time (0.01 s),
    //   12-13 peak drive force (0.1 lbf), 14-15 average drive force (0.1 lbf),
    //   16-17 work per stroke (0.1 J), 18-19 stroke count
    private function parseStroke(value as Lang.ByteArray) {
        if (value.size() < 20) { return; }
        var driveLen = value[6] * 0.01f;
        var driveTime = value[7] * 0.01f;
        var peakN = u16(value, 12) * 0.4448222f;     // 0.1 lbf -> N
        var avgN = u16(value, 14) * 0.4448222f;
        var workJ = u16(value, 16) * 0.1f;
        var count = u16(value, 18);
        _view.onStroke(driveLen, driveTime, peakN, avgN, workJ, count);
    }

    // Additional Stroke Data (18 bytes, once per stroke):
    //   3-4 stroke power (W)
    private function parseStrokePower(value as Lang.ByteArray) {
        if (value.size() < 5) { return; }
        _view.onStrokePower(u16(value, 3).toFloat());
    }
}
