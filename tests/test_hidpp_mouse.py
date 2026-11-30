#!/usr/bin/env python3
"""Compile and run the real HIDPPMouse class with CoreBluetooth mocks.

The class is extracted from the current source tree. The harness exercises a successful MX Anywhere 3S-style D7 raw-XY
setup, an empty feature reply, and restore while a request is still pending.
"""
from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path


REPO = Path(__file__).resolve().parent.parent
SOURCE = (REPO / "ios/Henge/MouseBluetooth.swift").read_text()
CLASS = SOURCE[SOURCE.index("final class HIDPPMouse {"):]

STUB = r'''
import Foundation
import Dispatch

enum CBPeripheralState { case disconnected, connected }
enum CBCharacteristicWriteType { case withResponse, withoutResponse }
class CBCharacteristic {}

final class CBPeripheral {
    let identifier = UUID()
    var name: String? = "MX Anywhere 3S mock"
    var state: CBPeripheralState = .connected
    var writes: [Data] = []
    var autoAck = true
    var pendingAcks = 0
    var onWrite: ((Data) -> Void)?

    func maximumWriteValueLength(for type: CBCharacteristicWriteType) -> Int { 20 }
    func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: CBCharacteristicWriteType) {
        writes.append(data)
        onWrite?(data)
    }
}

final class HengeLog {
    static func log(_ category: String, _ message: String) {}
}

final class HardwareMouse {
    static let shared = HardwareMouse()
    private(set) var openChannels = Set<UUID>()
    private(set) var moves: [(Int32, Int32)] = []
    private(set) var buttons: [(UInt32, Bool)] = []
    private(set) var scrolls: [(Int32, Int32)] = []

    func vendorChannel(_ id: UUID, open: Bool) {
        if open { openChannels.insert(id) } else { openChannels.remove(id) }
    }
    func vendorMoved(_ dx: Int32, _ dy: Int32) { moves.append((dx, dy)) }
    func vendorButton(_ button: UInt32, _ pressed: Bool) { buttons.append((button, pressed)) }
    func vendorScrolled(wheel: Int32, pan: Int32) { scrolls.append((wheel, pan)) }
}

enum ReplyMode { case setupD7, noMotion, empty, pending }

func reply(_ feature: UInt8, _ function: UInt8, _ params: [UInt8] = []) -> Data {
    var frame = [feature, function << 4 | 0x0A] + params
    frame += Array(repeating: UInt8(0), count: max(0, 18 - frame.count))
    return Data(frame)
}

func responder(_ peripheral: CBPeripheral, _ driver: HIDPPMouse, _ mode: ReplyMode) {
    peripheral.onWrite = { data in
        defer {
            if peripheral.autoAck { driver.wrote() }
            else { peripheral.pendingAcks += 1 }
        }
        guard mode != .pending else { return }
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return }
        let feature = bytes[0], function = bytes[1] >> 4
        let params = Array(bytes.dropFirst(2))
        if mode == .empty {
            driver.received(Data())
            return
        }
        if feature == 0 && function == 0 && params.count >= 2 {
            let id = UInt16(params[0]) << 8 | UInt16(params[1])
            let index: UInt8
            switch id {
            case 0x1D4B: index = 1
            case 0x1B04: index = 2
            case 0x2121: index = 3
            case 0x2150: index = 4
            default: index = 0
            }
            driver.received(reply(0, 0, [index]))
        } else if feature == 2 && function == 0 {
            driver.received(reply(2, 0, [1]))
        } else if feature == 2 && function == 1 {
            // MX Anywhere 3S-style table: no C3 gesture control, D7 is the
            // virtual control that advertises forced raw XY.
            let control: [UInt8] = mode == .noMotion
                ? [0x00, 0xC4, 0, 0, 0x20, 0, 0, 0, 0x00]
                : [0x00, 0xD7, 0, 0, 0x20, 0, 0, 0, 0x02]
            driver.received(reply(2, 1, control))
        } else if feature == 2 && function == 3 {
            driver.received(reply(2, 3))
        } else if feature == 3 && function == 2 {
            driver.received(reply(3, 2))
        } else if feature == 4 && function == 0 {
            driver.received(reply(4, 0, [0, 0, 0, 24]))
        } else if feature == 4 && function == 2 {
            driver.received(reply(4, 2))
        }
    }
}

@main
struct TestMain {
    static func check(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }

    static func main() {
        let queue = DispatchQueue(label: "hidpp.mock")
        let peripheral = CBPeripheral()
        let report = CBCharacteristic()
        let driver = HIDPPMouse(peripheral: peripheral, report: report, queue: queue)
        responder(peripheral, driver, .setupD7)
        driver.begin()
        check(HardwareMouse.shared.openChannels.contains(peripheral.identifier), "D7 raw-XY fallback did not open")
        func event(_ feature: UInt8, _ kind: UInt8, _ params: [UInt8]) -> Data {
            var bytes = [feature, kind << 4] + params
            bytes += Array(repeating: UInt8(0), count: max(0, 18 - bytes.count))
            return Data(bytes)
        }
        driver.received(event(2, 1, [0, 5, 0xFF, 0xFE]))
        check(HardwareMouse.shared.moves.last?.0 == 5 && HardwareMouse.shared.moves.last?.1 == -2,
              "signed raw motion decoding")
        driver.received(event(2, 0, [0, 0x53]))
        check(HardwareMouse.shared.buttons.last?.0 == 3 && HardwareMouse.shared.buttons.last?.1 == true,
              "back button mapping")
        driver.received(event(2, 0, []))
        check(HardwareMouse.shared.buttons.last?.0 == 3 && HardwareMouse.shared.buttons.last?.1 == false,
              "back button release")
        driver.received(event(3, 0, [0, 0xFF, 0xFF]))
        check(HardwareMouse.shared.scrolls.last?.0 == -1, "signed wheel decoding")
        driver.received(event(4, 0, [0, 2]))
        check(HardwareMouse.shared.scrolls.last?.1 == 2, "horizontal wheel decoding")
        peripheral.autoAck = false
        var restoreDone = false
        driver.restore { restoreDone = true }
        check(!restoreDone && peripheral.pendingAcks > 0, "restore did not wait for write acknowledgements")
        while peripheral.pendingAcks > 0 {
            peripheral.pendingAcks -= 1
            driver.wrote()
        }
        check(restoreDone, "restore completion did not run after write acknowledgements")
        check(!HardwareMouse.shared.openChannels.contains(peripheral.identifier), "restore left vendor channel open")

        let noMotionPeripheral = CBPeripheral()
        let noMotionDriver = HIDPPMouse(peripheral: noMotionPeripheral, report: report, queue: queue)
        responder(noMotionPeripheral, noMotionDriver, .noMotion)
        noMotionDriver.begin()
        check(!HardwareMouse.shared.openChannels.contains(noMotionPeripheral.identifier), "no-motion device was taken over")

        let emptyPeripheral = CBPeripheral()
        let emptyDriver = HIDPPMouse(peripheral: emptyPeripheral, report: report, queue: queue)
        responder(emptyPeripheral, emptyDriver, .empty)
        emptyDriver.begin()
        check(!HardwareMouse.shared.openChannels.contains(emptyPeripheral.identifier), "empty feature reply opened channel")

        let pendingPeripheral = CBPeripheral()
        let pendingDriver = HIDPPMouse(peripheral: pendingPeripheral, report: report, queue: queue)
        responder(pendingPeripheral, pendingDriver, .pending)
        pendingDriver.begin()
        pendingDriver.restore()
        // A late response is ignored after restore cancellation.
        pendingDriver.received(reply(0, 0, [1]))
        check(!HardwareMouse.shared.openChannels.contains(pendingPeripheral.identifier), "late reply reopened channel")

        print("HIDPP real-class mock: D7 setup, motion/buttons/wheels and acknowledged restore passed")
    }
}
'''


with tempfile.TemporaryDirectory(prefix="henge-hidpp-swift-") as tmp:
    root = Path(tmp)
    (root / "HIDPPMouse.swift").write_text(STUB + "\n" + CLASS)
    binary = root / "test-hidpp"
    subprocess.run(["swiftc", "-parse-as-library", str(root / "HIDPPMouse.swift"), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
