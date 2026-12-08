import BOKKICore
import SwiftUI
import UIKit

/// What the editor on screen lets the hardware keyboard do (iPad Magic Keyboard, or any keyboard on iPhone). `EditorView`
/// publishes it as a focused scene value; `EditorCommands` turns it into menu commands, so holding ⌘ lists them. Every
/// action is one the editor's buttons already call: the keyboard adds no editing of its own.
struct EditorKeyActions {
    var canPlay = false
    var canStep = false
    var canEdit = false
    var canUndo = false
    var canRedo = false
    var canDuplicate = false
    var canExport = false
    var canEscape = false
    var togglePlay: () -> Void = {}
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    var split: () -> Void = {}
    var delete: () -> Void = {}
    var stepFrames: (Int) -> Void = { _ in }
    var stepSeconds: (Int) -> Void = { _ in }
    var duplicate: () -> Void = {}
    var export: () -> Void = {}
    var escape: () -> Void = {}
}

extension FocusedValues {
    @Entry var editorKeys: EditorKeyActions?
}

/// The keyboard shortcuts with ⌘ (owner, 2026-12-06): ⌘Z / ⇧⌘Z undo/redo, ⌘B split at the playhead, ⌘D duplicate,
/// ⌘E export, and ⌘⌫ as a second way to Delete. The keys without ⌘ (Space, ← / →, ⇧← / ⇧→, Delete, Esc) are
/// `EditorKeyCatcher`'s: as menu commands the system kept them for itself (Delete and Esc never arrived, 2026-12-06).
struct EditorCommands: Commands {
    @FocusedValue(\.editorKeys) private var keys

    var body: some Commands {
        // Undo and redo replace the system pair: while a text is typed they hand ⌘Z to the text's own undo.
        CommandGroup(replacing: .undoRedo) {
            Button(tr("Undo", "되돌리기")) { keys?.undo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!(keys?.canUndo ?? false))
            Button(tr("Redo", "다시 실행")) { keys?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!(keys?.canRedo ?? false))
        }
        CommandMenu(tr("Cut", "컷")) {
            Button(tr("Split at playhead", "재생 위치에서 분할")) { keys?.split() }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!(keys?.canEdit ?? false))
            Button(tr("Delete", "삭제")) { keys?.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!(keys?.canEdit ?? false))
            Button(tr("Duplicate", "복제")) { keys?.duplicate() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!(keys?.canDuplicate ?? false))
            Divider()
            Button(tr("Export…", "내보내기…")) { keys?.export() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!(keys?.canExport ?? false))
        }
    }
}

/// The keys without ⌘ — Space play/pause, ← / → one frame, ⇧← / ⇧→ one second, Delete the selected piece, Esc deselect /
/// close the panel. A menu command or SwiftUI `onKeyPress` does not get Delete and Esc on iPadOS (the system's own use of
/// them comes first), so a hidden view holds the first responder while nothing is typed and answers them as
/// `UIKeyCommand`s that ask for priority over the system. They are listed, by name, when ⌘ is held. While a subtitle or a
/// name is typed the text field is the first responder and every key is the text's; afterwards the view takes it back.
struct EditorKeyCatcher: UIViewRepresentable {
    var active: Bool
    var actions: EditorKeyActions

    func makeUIView(context: Context) -> KeyCatcherView { KeyCatcherView() }

    func updateUIView(_ view: KeyCatcherView, context: Context) {
        view.actions = actions
        view.active = active
        view.claimIfNeeded()
    }

    final class KeyCatcherView: UIView {
        var actions = EditorKeyActions()
        var active = false

        override var canBecomeFirstResponder: Bool { active }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            claimIfNeeded()
        }

        /// Takes the first responder when the editor is free and no one else (a text field) holds it.
        func claimIfNeeded() {
            guard active, window != nil, !isFirstResponder else {
                if !active, isFirstResponder { resignFirstResponder() }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active, self.window != nil, !self.isFirstResponder else { return }
                // a text field that is being typed into keeps the keyboard
                if let current = self.window?.findFirstResponder(), current is UITextInput { return }
                self.becomeFirstResponder()
            }
        }

        override var keyCommands: [UIKeyCommand]? {
            func command(_ input: String, _ flags: UIKeyModifierFlags = [], _ title: String, _ action: Selector) -> UIKeyCommand {
                let c = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
                c.wantsPriorityOverSystemBehavior = true
                return c
            }
            return [
                command(" ", [], tr("Play / Pause", "재생 / 정지"), #selector(playPause)),
                command(UIKeyCommand.inputLeftArrow, [], tr("Back one frame", "한 프레임 뒤로"), #selector(frameBack)),
                command(UIKeyCommand.inputRightArrow, [], tr("Forward one frame", "한 프레임 앞으로"), #selector(frameForward)),
                command(UIKeyCommand.inputLeftArrow, .shift, tr("Back one second", "1초 뒤로"), #selector(secondBack)),
                command(UIKeyCommand.inputRightArrow, .shift, tr("Forward one second", "1초 앞으로"), #selector(secondForward)),
                command(UIKeyCommand.inputDelete, [], tr("Delete", "삭제"), #selector(deletePiece)),
                command(UIKeyCommand.inputEscape, [], tr("Deselect / Close panel", "선택 해제 / 패널 닫기"), #selector(escape)),
            ]
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(playPause): actions.canPlay
            case #selector(frameBack), #selector(frameForward), #selector(secondBack), #selector(secondForward): actions.canStep
            case #selector(deletePiece): actions.canEdit
            case #selector(escape): actions.canEscape
            default: super.canPerformAction(action, withSender: sender)
            }
        }

        @objc func playPause() { actions.togglePlay() }
        @objc func frameBack() { actions.stepFrames(-1) }
        @objc func frameForward() { actions.stepFrames(1) }
        @objc func secondBack() { actions.stepSeconds(-1) }
        @objc func secondForward() { actions.stepSeconds(1) }
        @objc func deletePiece() { actions.delete() }
        @objc func escape() { actions.escape() }
    }
}

private extension UIView {
    func findFirstResponder() -> UIResponder? {
        if isFirstResponder { return self }
        for view in subviews { if let r = view.findFirstResponder() { return r } }
        return nil
    }
}
