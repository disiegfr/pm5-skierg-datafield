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

// Reads Concept2 PM5 data over Concept2's own BLE interface (not FTMS):
//   Service CE060030 (rowing; used by all PM5 ergs, SkiErg included)
//     CE060031  General Status       elapsed time, distance, states
//     CE060032  Additional Status 1  speed, stroke rate, pace, heart rate
class Pm5Delegate extends BluetoothLowEnergy.BleDelegate {

    private var _view;
    private var _svc;
    private var _general;
    private var _additional;
    private var _service = null;
    private var _step = 0;          // which CCCD we are enabling
    private var _active = false;    // PM5 "rowing state": true while skiing

    // PM5 names look like "PM5 430012345 Ski". If several ergs are nearby,
    // use the full serial, e.g. "PM5 430012345".
    private var _nameFilter = "PM5";

    function initialize(view) {
        BleDelegate.initialize();
        _view = view;
        _svc = BluetoothLowEnergy.stringToUuid("CE060030-43E5-11E4-916C-0800200C9A66");
        _general = BluetoothLowEnergy.stringToUuid("CE060031-43E5-11E4-916C-0800200C9A66");
        _additional = BluetoothLowEnergy.stringToUuid("CE060032-43E5-11E4-916C-0800200C9A66");
    }

    function registerProfile() {
        var profile = {
            :uuid => _svc,
            :characteristics => [
                {:uuid => _general, :descriptors => [BluetoothLowEnergy.cccdUuid()]},
                {:uuid => _additional, :descriptors => [BluetoothLowEnergy.cccdUuid()]}
            ]
        };
        BluetoothLowEnergy.registerProfile(profile);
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
            // Only one BLE operation may be outstanding, so enable the two
            // notifications one after the other (second is in onDescriptorWrite).
            _step = 1;
            enableNotify(_general);
        } else {
            _service = null;
            _step = 0;
            _active = false;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        }
    }

    function onDescriptorWrite(descriptor, status) {
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            return;
        }
        if (_step == 1) {
            _step = 2;
            enableNotify(_additional);
        }
    }

    function onCharacteristicChanged(ch, value) {
        var id = ch.getUuid();
        if (id.equals(_general)) {
            parseGeneral(value);
        } else if (id.equals(_additional)) {
            parseAdditional(value);
        }
    }

    private function enableNotify(charUuid) {
        if (_service == null) { return; }
        var ch = _service.getCharacteristic(charUuid);
        var cccd = (ch != null) ? ch.getDescriptor(BluetoothLowEnergy.cccdUuid()) : null;
        if (cccd != null) {
            cccd.requestWrite([0x01, 0x00]b);
        }
    }

    private function matches(r) {
        var name = r.getDeviceName();
        return (name != null && name.find(_nameFilter) != null);
    }

    private function u16(v as ByteArray, i as Number) {
        return v[i] | (v[i + 1] << 8);
    }

    private function u24(v as ByteArray, i as Number) {
        return v[i] | (v[i + 1] << 8) | (v[i + 2] << 16);
    }

    // General Status (19 bytes, little-endian):
    //   0-2  elapsed time (0.01 s)
    //   3-5  distance (0.1 m)
    //   6 workout type, 7 interval type, 8 workout state
    //   9 rowing state (0 = inactive, 1 = active), 10 stroke state, ...
    private function parseGeneral(value as ByteArray) {
        if (value.size() < 10) { return; }
        var dist = u24(value, 3) / 10.0f;           // metres
        _active = (value[9] == 1);
        _view.onErgData(null, null, dist);
    }

    // Additional Status 1 (17 bytes, little-endian):
    //   0-2  elapsed time (0.01 s)
    //   3-4  speed (0.001 m/s)
    //   5    stroke rate (strokes/min)
    //   6    heart rate (255 = none)
    //   7-8  current pace (0.01 s per 500 m), 9-10 average pace, ...
    private function parseAdditional(value as ByteArray) {
        if (value.size() < 6) { return; }
        var speedmps = u16(value, 3) / 1000.0f;  // 0.001 m/s -> m/s
        var spm = value[5].toFloat();
        if (!_active) {                              // blank values while idle
            speedmps = 0.0f;
            spm = 0.0f;
        }
        _view.onErgData(spm, speedmps, null);
    }
}
