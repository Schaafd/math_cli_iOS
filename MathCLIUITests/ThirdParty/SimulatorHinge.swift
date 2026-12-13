//
//  SimulatorHinge.swift
//  Copyright © 2026 apptects UG
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//
//  The hinge event is adapted from DefaultHingeAngleSetter in auto-mobile
//  (https://github.com/kaeawc/auto-mobile), licensed under the Apache License 2.0.
//  Modified for MathCLI to send the simulator's orientation control as well.
//  Event fields documented at https://skarol.dev/posts/scripting-the-iphone-duo-simulator/
//

import Foundation

/// Sets the iPhone Duo simulator's hinge angle, which is what picks its pose:
/// 0° is Closed (the outer display), 180° is Open.
///
/// Apple offers no command for this — `simctl` has no pose subcommand, Device
/// Hub only has on-screen buttons, and Device Hub keeps whatever pose it was
/// last left in. So this sends the event Device Hub's hinge slider sends: a
/// vendor-defined HID event (usage page 0xFF61, usage 0x5B) from a virtual HID
/// service, which the simulator's locationd turns into the hinge angle.
///
/// Undocumented IOKit SPI, looked up at runtime so a missing symbol throws
/// instead of failing to link. Keep it in a UI test target that never ships;
/// an Xcode update can still break it, so callers verify the pose took rather
/// than trusting the call.
@MainActor
enum SimulatorHinge {
    enum Failure: Error, CustomStringConvertible {
        case unsupported
        case symbolUnavailable(String)
        case serviceCreationFailed
        case dispatchFailed

        var description: String {
            switch self {
                case .unsupported: "Setting the hinge angle needs an iOS simulator."
                case let .symbolUnavailable(name): "Simulator hinge support is unavailable: \(name)."
                case .serviceCreationFailed: "Could not create the virtual hinge service."
                case .dispatchFailed: "The simulator rejected the display control."
            }
        }
    }

    enum Orientation: String {
        case portrait
        case landscapeLeft = "landscape-left"
    }

    static func setOrientation(_ orientation: Orientation) throws {
        try send(source: "orientation-picker-control", type: "enum", value: orientation.rawValue as NSString)
    }

    static func setAngle(_ degrees: Double) throws {
        try send(source: "hinge-slider-control", type: "range", value: NSNumber(value: degrees))
    }

    private static func send(source: String, type: String, value: AnyObject) throws {
        #if targetEnvironment(simulator)
            if service == nil {
                try startService()
                // The event system matches a newly registered service asynchronously.
                Thread.sleep(forTimeInterval: 0.5)
            }
            try dispatchControl([
                "provider": "com.apple.Virtualization",
                "source": source,
                "type": type,
                "value": value
            ] as NSDictionary)
        #else
            throw Failure.unsupported
        #endif
    }

    #if targetEnvironment(simulator)

        // MARK: - Virtual HID service

        private nonisolated static let usagePage = 0xFF61
        private nonisolated static let usage = 0x5B
        private nonisolated static let propertyNames = [
            "PrimaryUsagePage", "PrimaryUsage", "DeviceUsagePairs", "Product", "Transport"
        ]

        /// The virtual device's properties. Built fresh on each call rather than
        /// shared: the event system asks for them on its own queue, from a C
        /// callback that can't hop to the main actor.
        private nonisolated static func property(named name: String) -> AnyObject? {
            switch name {
                case "PrimaryUsagePage": NSNumber(value: usagePage)
                case "PrimaryUsage": NSNumber(value: usage)
                case "DeviceUsagePairs": [["DeviceUsagePage": usagePage, "DeviceUsage": usage]] as NSArray
                case "Product": "UI Test Hinge" as NSString
                case "Transport": "Virtual" as NSString
                default: nil
            }
        }

        /// The `copyProperty` callback's answer: the property named by `key`, retained
        /// for IOKit, which releases it. Nonisolated and closure-free on purpose: the
        /// callback runs on the hinge's dispatch queue, and a closure inside it is
        /// inferred main-actor, so Swift 6's runtime isolation check traps there.
        private nonisolated static func retainedProperty(forKey key: UnsafeRawPointer?) -> UnsafeMutableRawPointer? {
            guard let key else { return nil }
            let name = Unmanaged<CFString>.fromOpaque(key).takeUnretainedValue() as String
            guard let value = property(named: name) else { return nil }
            return Unmanaged.passRetained(value).toOpaque()
        }

        // Kept for the whole test run: the event system needs a moment to match a
        // new service, so it's made once and reused.
        private static var iokit: UnsafeMutableRawPointer?
        private static var client: UnsafeMutableRawPointer?
        private static var service: UnsafeMutableRawPointer?
        private static var queue: DispatchQueue?
        private static var callbacks: UnsafeMutablePointer<ServiceCallbacks>?

        private typealias NotifyCallback = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32, UnsafeRawPointer?
        ) -> Void
        private typealias SetPropertyCallback = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeRawPointer?,
            UnsafeRawPointer?
        ) -> Bool
        private typealias CopyPropertyCallback = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeRawPointer?
        ) -> UnsafeMutableRawPointer?
        private typealias CopyEventCallback = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt32,
            UnsafeMutableRawPointer?, UInt32
        ) -> UnsafeMutableRawPointer?
        private typealias SetOutputEventCallback = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?
        ) -> Int32

        /// The virtual service's callback table, laid out as IOKit reads it. The
        /// event system only asks for the device's properties; every other
        /// callback answers "nothing to do".
        private struct ServiceCallbacks {
            let notify: NotifyCallback
            let setProperty: SetPropertyCallback
            let copyProperty: CopyPropertyCallback
            let copyEvent: CopyEventCallback
            let setOutputEvent: SetOutputEventCallback
        }

        private typealias CreateClient = @convention(c) (UnsafeRawPointer?, Int32, UnsafeRawPointer?)
            -> UnsafeMutableRawPointer?
        private typealias SetDispatchQueue = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?)
            -> Void
        private typealias Activate = @convention(c) (UnsafeMutableRawPointer?) -> Void
        private typealias CreateService = @convention(c) (
            UnsafeMutableRawPointer?, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?
        ) -> UnsafeMutableRawPointer?
        private typealias DispatchEvent = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Bool
        private typealias CreateVendorEvent = @convention(c) (
            UnsafeRawPointer?, UInt64, UInt32, UInt32, UInt32, UnsafePointer<UInt8>?, CFIndex, UInt32
        ) -> UnsafeMutableRawPointer?
        private typealias Serialize = @convention(c) (UnsafeRawPointer?, CFOptionFlags) -> UnsafeMutableRawPointer?

        private static func startService() throws {
            if iokit == nil {
                guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else {
                    throw Failure.symbolUnavailable("IOKit.framework")
                }
                iokit = handle
            }
            let createClient = try symbol("IOHIDEventSystemClientCreateWithType", as: CreateClient.self)
            let setDispatchQueue = try symbol("IOHIDEventSystemClientSetDispatchQueue", as: SetDispatchQueue.self)
            let activate = try symbol("IOHIDEventSystemClientActivate", as: Activate.self)
            let createService = try symbol("IOHIDVirtualServiceClientCreate", as: CreateService.self)

            if client == nil {
                // Type 2: a passive client, enough to host a virtual service.
                guard let created = createClient(nil, 2, nil) else {
                    throw Failure.serviceCreationFailed
                }
                let dispatchQueue = DispatchQueue(label: "simulator-hinge")
                setDispatchQueue(created, Unmanaged.passUnretained(dispatchQueue).toOpaque())
                activate(created)
                client = created
                queue = dispatchQueue
            }

            if callbacks == nil {
                let pointer = UnsafeMutablePointer<ServiceCallbacks>.allocate(capacity: 1)
                pointer.initialize(to: ServiceCallbacks(
                    notify: { _, _, _, _, _ in },
                    setProperty: { _, _, _, _, _ in false },
                    copyProperty: { _, _, _, key in SimulatorHinge.retainedProperty(forKey: key) },
                    copyEvent: { _, _, _, _, _, _ in nil },
                    // kIOReturnUnsupported
                    setOutputEvent: { _, _, _, _ in Int32(bitPattern: 0xE000_02C7) }
                ))
                callbacks = pointer
            }

            let propertyDictionary = NSMutableDictionary()
            for name in propertyNames {
                propertyDictionary[name] = property(named: name)
            }
            service = withExtendedLifetime(propertyDictionary) {
                createService(
                    client, Unmanaged.passUnretained(propertyDictionary).toOpaque(),
                    callbacks.map(UnsafeRawPointer.init), nil, nil
                )
            }
            guard service != nil else {
                throw Failure.serviceCreationFailed
            }
        }

        private static func dispatchControl(_ payload: NSDictionary) throws {
            let serialize = try symbol("IOCFSerialize", as: Serialize.self)
            guard let serialized = withExtendedLifetime(payload, {
                serialize(Unmanaged.passUnretained(payload).toOpaque(), 0)
            }) else {
                throw Failure.dispatchFailed
            }
            let data = Unmanaged<CFData>.fromOpaque(serialized).takeRetainedValue()

            let createEvent = try symbol("IOHIDEventCreateVendorDefinedEvent", as: CreateVendorEvent.self)
            guard let event = withExtendedLifetime(data, {
                createEvent(
                    nil, mach_absolute_time(), UInt32(usagePage), UInt32(usage), 0,
                    CFDataGetBytePtr(data), CFDataGetLength(data), 0
                )
            }) else {
                throw Failure.dispatchFailed
            }
            defer { Unmanaged<CFTypeRef>.fromOpaque(event).release() }

            let dispatch = try symbol("IOHIDVirtualServiceClientDispatchEvent", as: DispatchEvent.self)
            guard dispatch(service, event) else {
                throw Failure.dispatchFailed
            }
        }

        private static func symbol<T>(_ name: String, as _: T.Type) throws -> T {
            guard let iokit, let address = dlsym(iokit, name) else {
                throw Failure.symbolUnavailable(name)
            }
            return unsafeBitCast(address, to: T.self)
        }
    #endif
}
