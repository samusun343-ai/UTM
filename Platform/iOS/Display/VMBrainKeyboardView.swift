//
// Copyright © 2026 samusun343-ai. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import UIKit

/// In-app keyboard for the SHARP Brain SH6 platform (pw-sh6), used in place of the
/// system software keyboard, which cannot send the Brain's dedicated keys.
///
/// Three choices can be switched from the bar at the top and the choice is kept in
/// `UserDefaults` (Brain by default):
/// - Brain: the layout of the real device (function row, QWERTY with digit subscripts,
///   記号/シフト/音声/戻る/決定 and friends).
/// - PC: a conventional PC keyboard (Esc, F1-F12, Tab, Ctrl/Alt/Shift, arrows, symbols).
/// - UTM: UTM's original keyboard (system keyboard plus the accessory row), restored
///   by the display controller; its accessory row carries a Brain button to come back.
///
/// Keys are sent as PS/2 scan codes through the same path as the existing keyboard
/// accessory row (`VMDisplayMetalViewController.sendExtendedKey`), so they reach the
/// guest through CocoaSpice/SPICE and the Brain matrix keyboard model, whose host-key
/// mapping (F1-F10/F12 and Ctrl combinations for the dedicated keys, digits as the
/// 記号 layer of Q-P, PageUp/PageDown for the volume keys) decides what each code does.
///
/// Modifiers (シフト, 記号, Ctrl, Alt, ...) work both ways: tap to latch them until the
/// next key, or hold them with one finger while pressing another key, like the real
/// keyboard. Holding a repeatable key repeats it.
@objc final class VMBrainKeyboardView: UIInputView {
    enum Style: String {
        case brain
        case pc
        case utm
    }

    private enum KeyKind {
        case normal
        case modifier
        /// No scan code exists for the Brain power key (it is the PSWITCH pin, outside
        /// the key matrix); the target turns it into a pause/resume request instead.
        case power
    }

    private struct KeySpec {
        let title: String
        var subtitle: String? = nil
        /// PS/2 scan code, prefixed with 0xE0 for extended keys. Zero for the power key.
        var scanCode: Int32 = 0
        /// Position and size in key units on the layout grid.
        let x: Double
        let y: Double
        var width: Double = 1
        var height: Double = 1
        var kind: KeyKind = .normal
        var repeats: Bool = false
    }

    private final class KeyButton: UIButton {
        let spec: KeySpec
        private var lastUnit: CGFloat = 40
        var isToggleOn = false {
            didSet { updateColors() }
        }

        override var isHighlighted: Bool {
            didSet { updateColors() }
        }

        init(spec: KeySpec) {
            self.spec = spec
            super.init(frame: .zero)
            layer.cornerRadius = 6
            layer.shadowOffset = CGSize(width: 0, height: 1)
            layer.shadowOpacity = 0.25
            layer.shadowRadius = 0
            titleLabel?.numberOfLines = 2
            titleLabel?.textAlignment = .center
            titleLabel?.adjustsFontSizeToFitWidth = true
            titleLabel?.minimumScaleFactor = 0.45
            titleLabel?.lineBreakMode = .byCharWrapping
            accessibilityTraits.insert(.keyboardKey)
            if spec.kind == .modifier, #available(iOS 17, *) {
                accessibilityTraits.insert(.toggleButton)
            }
            accessibilityLabel = spec.subtitle.map { "\(spec.title) \($0)" } ?? spec.title
            updateColors()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var accessibilityValue: String? {
            get { spec.kind == .modifier ? (isToggleOn ? "1" : "0") : nil }
            set { }
        }

        func updateColors() {
            if isToggleOn {
                backgroundColor = .systemBlue
                setTitleColor(.white, for: .normal)
            } else if isHighlighted {
                backgroundColor = UIColor { traits in
                    traits.userInterfaceStyle == .dark ? UIColor(white: 0.45, alpha: 1) : UIColor(white: 0.78, alpha: 1)
                }
                setTitleColor(.label, for: .normal)
            } else {
                let isSpecial = spec.kind != .normal || spec.title.count > 1
                backgroundColor = UIColor { traits in
                    if traits.userInterfaceStyle == .dark {
                        return UIColor(white: isSpecial ? 0.28 : 0.38, alpha: 1)
                    }
                    return isSpecial ? UIColor(white: 0.82, alpha: 1) : .white
                }
                setTitleColor(.label, for: .normal)
            }
            if currentAttributedTitle != nil {
                updateTitle(unit: lastUnit)
            }
        }

        /// (Re)builds the two-part label at a size matching the current key unit.
        func updateTitle(unit: CGFloat) {
            lastUnit = unit
            let title = spec.title
            let color: UIColor = isToggleOn ? .white : .label
            let isSingleCharacter = title.count == 1 && spec.subtitle == nil
            let mainSize: CGFloat
            if isSingleCharacter {
                mainSize = min(max(unit * 0.44, 12), 27)
            } else if title.count <= 2 {
                mainSize = min(max(unit * 0.34, 11), 20)
            } else {
                mainSize = min(max(unit * 0.27, 10), 17)
            }
            let text = NSMutableAttributedString(
                string: title,
                attributes: [.font: UIFont.systemFont(ofSize: mainSize), .foregroundColor: color]
            )
            if let subtitle = spec.subtitle {
                if subtitle.count == 1, title.count == 1 {
                    // digit subscript of the Brain Q row, e.g. Q with a small 1
                    text.append(NSAttributedString(
                        string: subtitle,
                        attributes: [
                            .font: UIFont.systemFont(ofSize: mainSize * 0.55),
                            .foregroundColor: color,
                            .baselineOffset: -mainSize * 0.18,
                        ]
                    ))
                } else {
                    text.append(NSAttributedString(
                        string: "\n" + subtitle,
                        attributes: [.font: UIFont.systemFont(ofSize: mainSize * 0.78), .foregroundColor: color]
                    ))
                }
            }
            setAttributedTitle(text, for: .normal)
        }
    }

    private static let styleDefaultsKey = "BrainKeyboardStyle"
    private static let topBarHeight: CGFloat = 38
    private static let padding: CGFloat = 6
    private static let keySpacing: CGFloat = 5

    private weak var target: VMDisplayMetalViewController?
    private let segmentedControl: UISegmentedControl
    private var style: Style
    private var keyButtons: [KeyButton] = []
    private var heightConstraint: NSLayoutConstraint?
    private var lastUnit: CGFloat = 0

    // Modifier state, keyed by button identity. A modifier whose press has been sent is
    // either physically held, latched by a tap, or held again after being latched.
    private enum ModifierState {
        case held(usedInChord: Bool)
        case latched
        case heldWhileLatched(usedInChord: Bool)
    }
    private var modifierStates: [ObjectIdentifier: ModifierState] = [:]
    private var pressedNormalKeys: Set<ObjectIdentifier> = []
    private var repeatTimer: Timer?
    private var repeatingButton: KeyButton?

    @objc init(target: VMDisplayMetalViewController) {
        self.target = target
        let saved = UserDefaults.standard.string(forKey: Self.styleDefaultsKey)
        style = Style(rawValue: saved ?? "") ?? .brain
        segmentedControl = UISegmentedControl(items: ["Brain", "PC", "UTM"])
        super.init(frame: .zero, inputViewStyle: .keyboard)
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false

        segmentedControl.selectedSegmentIndex = style == .brain ? 0 : (style == .pc ? 1 : 2)
        segmentedControl.accessibilityLabel = "Keyboard Style"
        segmentedControl.addTarget(self, action: #selector(styleChanged(_:)), for: .valueChanged)
        addSubview(segmentedControl)

        let pasteButton = UIButton(type: .system)
        pasteButton.setImage(UIImage(systemName: "doc.on.clipboard"), for: .normal)
        pasteButton.accessibilityLabel = NSLocalizedString("Paste", comment: "VMBrainKeyboardView")
        pasteButton.addTarget(target, action: #selector(VMDisplayMetalViewController.keyboardPastePressed(_:)), for: .touchUpInside)
        pasteButton.tag = 1
        addSubview(pasteButton)

        let hideButton = UIButton(type: .system)
        hideButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        hideButton.accessibilityLabel = NSLocalizedString("Hide Keyboard", comment: "VMBrainKeyboardView")
        hideButton.addTarget(target, action: #selector(VMDisplayMetalViewController.keyboardDonePressed(_:)), for: .touchUpInside)
        hideButton.tag = 2
        addSubview(hideButton)

        let height = heightAnchor.constraint(equalToConstant: 260)
        height.priority = .defaultHigh
        height.isActive = true
        heightConstraint = height

        rebuildKeys()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        repeatTimer?.invalidate()
    }

    // MARK: - Layout

    private var gridSize: (width: Double, height: Double) {
        style == .brain ? (10, 5.6) : (15, 6)
    }

    /// Key unit for a given keyboard width. Capped so the keyboard does not swallow the
    /// guest display on iPad or in landscape, where the grid is then centered.
    private func unit(forWidth width: CGFloat) -> CGFloat {
        let grid = gridSize
        let isLarge = traitCollection.horizontalSizeClass == .regular
            && traitCollection.verticalSizeClass == .regular
        var unit = min((width - Self.padding * 2) / CGFloat(grid.width), isLarge ? 62 : 46)
        if let windowHeight = window?.bounds.height, windowHeight > 0 {
            let maxKeysHeight = windowHeight * 0.62 - Self.topBarHeight
            unit = min(unit, maxKeysHeight / CGFloat(grid.height))
        }
        return max(unit, 18)
    }

    override var intrinsicContentSize: CGSize {
        let width = bounds.width > 0 ? bounds.width : (window?.bounds.width ?? 390)
        let unit = unit(forWidth: width)
        return CGSize(width: UIView.noIntrinsicMetric,
                      height: Self.topBarHeight + CGFloat(gridSize.height) * unit + Self.padding)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        guard width > 0 else { return }
        let unit = unit(forWidth: width)
        let grid = gridSize
        let keysHeight = CGFloat(grid.height) * unit
        let totalHeight = Self.topBarHeight + keysHeight + Self.padding
        if let heightConstraint, abs(heightConstraint.constant - totalHeight) > 0.5 {
            heightConstraint.constant = totalHeight
        }

        let segmentWidth: CGFloat = 210
        segmentedControl.frame = CGRect(x: Self.padding, y: 4, width: segmentWidth, height: Self.topBarHeight - 8)
        for tag in [1, 2] {
            guard let button = viewWithTag(tag) else { continue }
            let x = width - Self.padding - CGFloat(3 - tag) * 44
            button.frame = CGRect(x: x, y: 2, width: 44, height: Self.topBarHeight - 4)
        }

        let gridWidth = CGFloat(grid.width) * unit
        let originX = (width - gridWidth) / 2
        let originY = Self.topBarHeight
        for button in keyButtons {
            let spec = button.spec
            button.frame = CGRect(
                x: originX + CGFloat(spec.x) * unit + Self.keySpacing / 2,
                y: originY + CGFloat(spec.y) * unit + Self.keySpacing / 2,
                width: CGFloat(spec.width) * unit - Self.keySpacing,
                height: CGFloat(spec.height) * unit - Self.keySpacing
            )
            if abs(unit - lastUnit) > 1 {
                button.updateTitle(unit: unit)
            }
        }
        if abs(unit - lastUnit) > 1 {
            lastUnit = unit
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        lastUnit = 0
        for button in keyButtons {
            button.updateColors()
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            releaseAllKeys()
        }
    }

    // MARK: - Style switching

    @objc private func styleChanged(_ sender: UISegmentedControl) {
        releaseAllKeys()
        style = sender.selectedSegmentIndex == 0 ? .brain : (sender.selectedSegmentIndex == 1 ? .pc : .utm)
        UserDefaults.standard.set(style.rawValue, forKey: Self.styleDefaultsKey)
        if style == .utm {
            // Hand back to UTM's original keyboard; the display controller
            // restores the system keyboard and accessory row.
            target?.brainKeyboardDidSelectUTMStyle()
            return
        }
        lastUnit = 0
        rebuildKeys()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func rebuildKeys() {
        for button in keyButtons {
            button.removeFromSuperview()
        }
        keyButtons = (style == .brain ? Self.brainKeys : Self.pcKeys).map { spec in
            let button = KeyButton(spec: spec)
            if spec.kind == .power {
                button.addTarget(self, action: #selector(powerKeyPressed(_:)), for: .touchUpInside)
            } else {
                button.addTarget(self, action: #selector(keyTouchDown(_:)), for: .touchDown)
                button.addTarget(self, action: #selector(keyTouchUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
            }
            addSubview(button)
            return button
        }
    }

    // MARK: - Key sending

    private func send(_ scanCode: Int32, pressed: Bool) {
        target?.sendExtendedKey(pressed ? .press : .release, code: scanCode)
    }

    @objc private func powerKeyPressed(_ sender: KeyButton) {
        target?.brainPowerKeyPressed()
    }

    @objc private func keyTouchDown(_ sender: KeyButton) {
        let id = ObjectIdentifier(sender)
        if sender.spec.kind == .modifier {
            switch modifierStates[id] {
            case .none:
                send(sender.spec.scanCode, pressed: true)
                modifierStates[id] = .held(usedInChord: false)
            case .latched:
                modifierStates[id] = .heldWhileLatched(usedInChord: false)
            case .held, .heldWhileLatched:
                break
            }
            sender.isToggleOn = true
            return
        }
        // a normal key pressed while a modifier finger is down makes it a chord, so the
        // modifier is released with the finger instead of latching
        for button in keyButtons where button.spec.kind == .modifier {
            let modifierId = ObjectIdentifier(button)
            switch modifierStates[modifierId] {
            case .held:
                modifierStates[modifierId] = .held(usedInChord: true)
            case .heldWhileLatched:
                modifierStates[modifierId] = .heldWhileLatched(usedInChord: true)
            case .latched, .none:
                break
            }
        }
        pressedNormalKeys.insert(id)
        send(sender.spec.scanCode, pressed: true)
        if sender.spec.repeats {
            startRepeat(for: sender)
        }
    }

    @objc private func keyTouchUp(_ sender: KeyButton) {
        let id = ObjectIdentifier(sender)
        if sender.spec.kind == .modifier {
            switch modifierStates[id] {
            case .held(usedInChord: true):
                send(sender.spec.scanCode, pressed: false)
                modifierStates[id] = nil
                sender.isToggleOn = false
            case .held(usedInChord: false):
                modifierStates[id] = .latched
            case .heldWhileLatched(usedInChord: true):
                modifierStates[id] = .latched
            case .heldWhileLatched(usedInChord: false):
                send(sender.spec.scanCode, pressed: false)
                modifierStates[id] = nil
                sender.isToggleOn = false
            case .latched, .none:
                break
            }
            return
        }
        if repeatingButton === sender {
            stopRepeat()
        }
        if pressedNormalKeys.remove(id) != nil {
            send(sender.spec.scanCode, pressed: false)
        }
        if pressedNormalKeys.isEmpty {
            releaseLatchedModifiers()
        }
    }

    private func releaseLatchedModifiers() {
        for button in keyButtons where button.spec.kind == .modifier {
            let id = ObjectIdentifier(button)
            if case .latched = modifierStates[id] {
                send(button.spec.scanCode, pressed: false)
                modifierStates[id] = nil
                button.isToggleOn = false
            }
        }
    }

    /// Releases every key this view may have left down in the guest. Called when the
    /// keyboard is hidden, switched or removed, so no contact stays closed.
    @objc func releaseAllKeys() {
        stopRepeat()
        for button in keyButtons {
            let id = ObjectIdentifier(button)
            if pressedNormalKeys.remove(id) != nil {
                send(button.spec.scanCode, pressed: false)
            }
            if modifierStates[id] != nil {
                send(button.spec.scanCode, pressed: false)
                modifierStates[id] = nil
                button.isToggleOn = false
            }
        }
        pressedNormalKeys.removeAll()
    }

    // MARK: - Repeat

    /// The guest's own typematic repeat is unverified, so a held key is re-sent as
    /// release+press cycles, which the Brain matrix model treats as fresh presses.
    private func startRepeat(for button: KeyButton) {
        stopRepeat()
        repeatingButton = button
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            guard let self, let button = self.repeatingButton else { return }
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.send(button.spec.scanCode, pressed: false)
                self.send(button.spec.scanCode, pressed: true)
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatingButton = nil
    }

    // MARK: - Layouts

    /// Brain layout, following the real device: function row (with the speaker grille
    /// gap), QWERTY rows with digit subscripts, and the tall bottom row.
    /// Scan codes follow the Brain matrix model's host mapping: dedicated keys on
    /// F1-F10/F12, volume keys on PageUp/PageDown, the rest 1:1.
    private static let brainKeys: [KeySpec] = {
        var keys: [KeySpec] = []
        // function row; the gap between 英和 and My辞書 is the speaker grille
        keys.append(KeySpec(title: "⌂ホーム", scanCode: 0x3D, x: 0, y: 0, width: 1.6, height: 0.9)) // F3
        keys.append(KeySpec(title: "国語", subtitle: "漢字", scanCode: 0x3F, x: 1.6, y: 0, height: 0.9)) // F5
        keys.append(KeySpec(title: "英和", subtitle: "和英", scanCode: 0x40, x: 2.6, y: 0, height: 0.9)) // F6
        keys.append(KeySpec(title: "My", subtitle: "辞書", scanCode: 0x3E, x: 5.5, y: 0, width: 1.1, height: 0.9)) // F4
        keys.append(KeySpec(title: "履歴", scanCode: 0x3C, x: 6.6, y: 0, width: 1.1, height: 0.9)) // F2
        keys.append(KeySpec(title: "一覧から", subtitle: "選ぶ", scanCode: 0x41, x: 7.7, y: 0, width: 1.1, height: 0.9)) // F7
        keys.append(KeySpec(title: "⏻", x: 8.8, y: 0, width: 1.2, height: 0.9, kind: .power))
        // Q row with digit subscripts (digits are the 記号 layer of these keys)
        let qRow: [(String, String, Int32)] = [
            ("Q", "1", 0x10), ("W", "2", 0x11), ("E", "3", 0x12), ("R", "4", 0x13),
            ("T", "5", 0x14), ("Y", "6", 0x15), ("U", "7", 0x16), ("I", "8", 0x17),
            ("O", "9", 0x18), ("P", "0", 0x19),
        ]
        for (index, key) in qRow.enumerated() {
            keys.append(KeySpec(title: key.0, subtitle: key.1, scanCode: key.2,
                                x: Double(index), y: 0.9, repeats: true))
        }
        // A row, offset by half a key like the real device
        let aRow: [(String, Int32)] = [
            ("A", 0x1E), ("S", 0x1F), ("D", 0x20), ("F", 0x21), ("G", 0x22),
            ("H", 0x23), ("J", 0x24), ("K", 0x25), ("L", 0x26),
        ]
        for (index, key) in aRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1,
                                x: 0.5 + Double(index), y: 1.9, repeats: true))
        }
        // Z row
        keys.append(KeySpec(title: "シフト", scanCode: 0x2A, x: 0, y: 2.9, kind: .modifier))
        let zRow: [(String, Int32)] = [
            ("Z", 0x2C), ("X", 0x2D), ("C", 0x2E), ("V", 0x2F),
            ("B", 0x30), ("N", 0x31), ("M", 0x32),
        ]
        for (index, key) in zRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1,
                                x: 1 + Double(index), y: 2.9, repeats: true))
        }
        keys.append(KeySpec(title: "ー", scanCode: 0x0C, x: 8, y: 2.9, repeats: true)) // Minus
        keys.append(KeySpec(title: "削除", subtitle: "クリア", scanCode: 0x0E, x: 9, y: 2.9, repeats: true))
        // bottom row: stacked pairs on the left and in the middle, tall keys elsewhere
        keys.append(KeySpec(title: "音量+", subtitle: "≫", scanCode: 0xE049, x: 0, y: 3.9, width: 1.3, height: 0.85, repeats: true)) // PageUp
        keys.append(KeySpec(title: "音量-", subtitle: "≪", scanCode: 0xE051, x: 0, y: 4.75, width: 1.3, height: 0.85, repeats: true)) // PageDown
        keys.append(KeySpec(title: "音声", scanCode: 0x44, x: 1.3, y: 3.9, height: 1.7)) // F10
        keys.append(KeySpec(title: "記号", scanCode: 0x58, x: 2.3, y: 3.9, width: 1.4, height: 0.85, kind: .modifier)) // F12
        keys.append(KeySpec(title: "スペース", subtitle: "変換", scanCode: 0x39, x: 2.3, y: 4.75, width: 1.4, height: 0.85, repeats: true))
        keys.append(KeySpec(title: "戻る", scanCode: 0x3B, x: 3.7, y: 3.9, height: 1.7)) // F1
        keys.append(KeySpec(title: "◀", subtitle: "文字小", scanCode: 0xE04B, x: 4.7, y: 3.9, width: 1.3, height: 1.7, repeats: true))
        keys.append(KeySpec(title: "▲", scanCode: 0xE048, x: 6, y: 3.9, width: 1.3, height: 0.85, repeats: true))
        keys.append(KeySpec(title: "▼", scanCode: 0xE050, x: 6, y: 4.75, width: 1.3, height: 0.85, repeats: true))
        keys.append(KeySpec(title: "▶", subtitle: "文字大", scanCode: 0xE04D, x: 7.3, y: 3.9, width: 1.3, height: 1.7, repeats: true))
        keys.append(KeySpec(title: "決定", subtitle: "↵", scanCode: 0x1C, x: 8.6, y: 3.9, width: 1.4, height: 1.7))
        return keys
    }()

    /// PC layout on a 15-unit grid. F11 has no Brain function and Tab/Caps/Alt/Win are
    /// unassigned in the Brain matrix model, but they are kept so the layout is a
    /// complete PC keyboard; the guest simply ignores them.
    private static let pcKeys: [KeySpec] = {
        var keys: [KeySpec] = []
        // function row
        keys.append(KeySpec(title: "Esc", scanCode: 0x01, x: 0, y: 0))
        let fCodes: [Int32] = [0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40, 0x41, 0x42, 0x43, 0x44, 0x57, 0x58]
        for (index, code) in fCodes.enumerated() {
            keys.append(KeySpec(title: "F\(index + 1)", scanCode: code, x: 1 + Double(index), y: 0))
        }
        keys.append(KeySpec(title: "Home", scanCode: 0xE047, x: 13, y: 0))
        keys.append(KeySpec(title: "Del", scanCode: 0xE053, x: 14, y: 0, repeats: true))
        // number row
        let numberRow: [(String, Int32)] = [
            ("`", 0x29), ("1", 0x02), ("2", 0x03), ("3", 0x04), ("4", 0x05),
            ("5", 0x06), ("6", 0x07), ("7", 0x08), ("8", 0x09), ("9", 0x0A),
            ("0", 0x0B), ("-", 0x0C), ("=", 0x0D),
        ]
        for (index, key) in numberRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1, x: Double(index), y: 1, repeats: true))
        }
        keys.append(KeySpec(title: "⌫", scanCode: 0x0E, x: 13, y: 1, width: 2, repeats: true))
        // Q row
        keys.append(KeySpec(title: "Tab", scanCode: 0x0F, x: 0, y: 2, width: 1.5))
        let qRow: [(String, Int32)] = [
            ("Q", 0x10), ("W", 0x11), ("E", 0x12), ("R", 0x13), ("T", 0x14),
            ("Y", 0x15), ("U", 0x16), ("I", 0x17), ("O", 0x18), ("P", 0x19),
            ("[", 0x1A), ("]", 0x1B),
        ]
        for (index, key) in qRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1, x: 1.5 + Double(index), y: 2, repeats: true))
        }
        keys.append(KeySpec(title: "\\", scanCode: 0x2B, x: 13.5, y: 2, width: 1.5, repeats: true))
        // A row
        keys.append(KeySpec(title: "Caps", scanCode: 0x3A, x: 0, y: 3, width: 1.75))
        let aRow: [(String, Int32)] = [
            ("A", 0x1E), ("S", 0x1F), ("D", 0x20), ("F", 0x21), ("G", 0x22),
            ("H", 0x23), ("J", 0x24), ("K", 0x25), ("L", 0x26),
            (";", 0x27), ("'", 0x28),
        ]
        for (index, key) in aRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1, x: 1.75 + Double(index), y: 3, repeats: true))
        }
        keys.append(KeySpec(title: "Enter", scanCode: 0x1C, x: 12.75, y: 3, width: 2.25))
        // Z row
        keys.append(KeySpec(title: "Shift", scanCode: 0x2A, x: 0, y: 4, width: 2.25, kind: .modifier))
        let zRow: [(String, Int32)] = [
            ("Z", 0x2C), ("X", 0x2D), ("C", 0x2E), ("V", 0x2F), ("B", 0x30),
            ("N", 0x31), ("M", 0x32), (",", 0x33), (".", 0x34), ("/", 0x35),
        ]
        for (index, key) in zRow.enumerated() {
            keys.append(KeySpec(title: key.0, scanCode: key.1, x: 2.25 + Double(index), y: 4, repeats: true))
        }
        keys.append(KeySpec(title: "Shift", scanCode: 0x36, x: 12.25, y: 4, width: 1.75, kind: .modifier))
        keys.append(KeySpec(title: "↑", scanCode: 0xE048, x: 14, y: 4, repeats: true))
        // bottom row
        keys.append(KeySpec(title: "Ctrl", scanCode: 0x1D, x: 0, y: 5, width: 1.5, kind: .modifier))
        keys.append(KeySpec(title: "Win", scanCode: 0xE05B, x: 1.5, y: 5, width: 1.25, kind: .modifier))
        keys.append(KeySpec(title: "Alt", scanCode: 0x38, x: 2.75, y: 5, width: 1.25, kind: .modifier))
        keys.append(KeySpec(title: "Space", scanCode: 0x39, x: 4, y: 5, width: 5.75, repeats: true))
        keys.append(KeySpec(title: "Alt", scanCode: 0xE038, x: 9.75, y: 5, width: 1.25, kind: .modifier))
        keys.append(KeySpec(title: "Ctrl", scanCode: 0xE01D, x: 11, y: 5, width: 1, kind: .modifier))
        keys.append(KeySpec(title: "←", scanCode: 0xE04B, x: 12, y: 5, repeats: true))
        keys.append(KeySpec(title: "↓", scanCode: 0xE050, x: 13, y: 5, repeats: true))
        keys.append(KeySpec(title: "→", scanCode: 0xE04D, x: 14, y: 5, repeats: true))
        return keys
    }()
}
