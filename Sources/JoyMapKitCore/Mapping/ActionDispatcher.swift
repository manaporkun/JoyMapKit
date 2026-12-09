import Foundation
import Logging
import CoreGraphics

/// Protocol for dispatching output actions, enabling testability.
public protocol ActionDispatching {
    func dispatch(_ action: ActionConfig, pressed: Bool) throws
    var onMacro: ((_ macro: ActionConfig.MacroAction, _ key: String, _ pressed: Bool) -> Void)? { get set }
    var onProfileSwitch: ((_ profileName: String) -> Void)? { get set }
    var onLayerToggle: ((_ layerName: String) -> Void)? { get set }
}

/// Executes output actions by delegating to appropriate simulators.
public final class ActionDispatcher: ActionDispatching {
    private let keySimulator: KeySimulating
    private let mouseSimulator: MouseSimulating
    private let logger = Logger(label: "com.joymapkit.dispatcher")

    /// Number of active bare modifier bindings for each virtual key.
    private var heldModifierCounts: [UInt16: Int] = [:]

    /// Flags shared by key actions dispatched while bare modifier bindings are held.
    private var heldModifierFlags: CGEventFlags {
        Self.modifierFlags(for: heldModifierCounts)
    }

    private static let modifierKeyFlags: [UInt16: CGEventFlags] = [
        55: .maskCommand, 54: .maskCommand,
        56: .maskShift, 60: .maskShift,
        58: .maskAlternate, 61: .maskAlternate,
        59: .maskControl, 62: .maskControl,
        63: .maskSecondaryFn,
    ]

    /// Called when a macro action is dispatched (pressed=true starts, pressed=false cancels).
    public var onMacro: ((_ macro: ActionConfig.MacroAction, _ key: String, _ pressed: Bool) -> Void)?

    /// Called when a profile switch action is dispatched.
    public var onProfileSwitch: ((_ profileName: String) -> Void)?

    /// Called when a layer toggle action is dispatched.
    public var onLayerToggle: ((_ layerName: String) -> Void)?

    public init(keySimulator: KeySimulating, mouseSimulator: MouseSimulating) {
        self.keySimulator = keySimulator
        self.mouseSimulator = mouseSimulator
    }

    public func dispatch(_ action: ActionConfig, pressed: Bool) throws {
        switch action {
        case .keyPress(let keyAction):
            if keyAction.modifiers.isEmpty, Self.modifierKeyFlags[keyAction.keyCode] != nil {
                try dispatchModifier(code: keyAction.keyCode, pressed: pressed)
                return
            }
            let flags = keyAction.eventFlags.union(heldModifierFlags)
            if pressed {
                try keySimulator.pressKey(code: keyAction.keyCode, flags: flags)
            } else {
                try keySimulator.releaseKey(code: keyAction.keyCode, flags: flags)
            }

        case .mouseClick(let clickAction):
            try mouseSimulator.click(button: clickAction.button, down: pressed)

        case .mouseMove(let moveAction):
            if pressed {
                try mouseSimulator.moveMouse(dx: moveAction.dx, dy: moveAction.dy)
            }

        case .scroll(let scrollAction):
            if pressed {
                try mouseSimulator.scroll(dx: scrollAction.dx, dy: scrollAction.dy)
            }

        case .shell(let shellAction):
            if pressed {
                executeShell(shellAction)
            }

        case .macro(let macroAction):
            onMacro?(macroAction, macroAction.name ?? UUID().uuidString, pressed)

        case .profileSwitch(let name):
            if pressed {
                onProfileSwitch?(name)
            }

        case .layerToggle(let name):
            if pressed {
                onLayerToggle?(name)
            }

        case .none:
            break
        }
    }

    private static func modifierFlags(for counts: [UInt16: Int]) -> CGEventFlags {
        counts.keys.reduce(into: CGEventFlags()) { flags, code in
            if let flag = modifierKeyFlags[code] {
                flags.formUnion(flag)
            }
        }
    }

    private func dispatchModifier(code: UInt16, pressed: Bool) throws {
        let count = heldModifierCounts[code, default: 0]
        guard pressed || count > 0 else { return }

        var updatedCounts = heldModifierCounts
        let updatedCount = pressed ? count + 1 : count - 1
        updatedCounts[code] = updatedCount > 0 ? updatedCount : nil

        // Multiple bindings for one virtual key share its first press and final release.
        if count == 0 || updatedCount == 0 {
            try keySimulator.modifierChanged(code: code, flags: Self.modifierFlags(for: updatedCounts))
        }
        heldModifierCounts = updatedCounts
        mouseSimulator.modifierFlags = heldModifierFlags
    }

    private func executeShell(_ action: ActionConfig.ShellAction) {
        let command = action.command
        guard command.hasPrefix("/") else {
            logger.error("Shell action rejected: command must be an absolute path, got '\(command)'")
            return
        }
        guard !command.contains("..") else {
            logger.error("Shell action rejected: command path contains '..': '\(command)'")
            return
        }
        guard FileManager.default.fileExists(atPath: command) else {
            logger.error("Shell action rejected: executable not found at '\(command)'")
            return
        }

        logger.warning("Executing shell action: \(command) \(action.arguments)")

        DispatchQueue.global(qos: .utility).async { [logger] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = action.arguments
            do {
                try process.run()
            } catch {
                logger.error("Shell action failed: \(error)")
            }
        }
    }
}
