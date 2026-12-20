#if os(iOS) && EDITOR_PIN_PROTOTYPE
import SwiftUI
import LocalAuthentication
import BOKKIBYOA

@Observable @MainActor public final class DeviceAccess {
    private(set) var unlocked = false
    public private(set) var session: EditorAgentConnection?
    private var generation = UUID()
    private let host: AgentConnection?
    // No configured authority in production rc.5. Never take this from user input.
    public init(approvedHost: AgentConnection? = nil) { host = approvedHost }
    var available: Bool { host != nil }
    public func lock() {
        generation = UUID()
        session = nil
        unlocked = false
    }
    func authorize(_ check: () async throws -> Void) async throws {
        let epoch = generation
        try await check()
        try Task.checkCancellation()
        guard generation == epoch else { throw CancellationError() }
        unlocked = true
    }
    private func valid(_ epoch: UUID) -> Bool { unlocked && generation == epoch }
    func connect() async throws {
        let epoch = generation
        guard unlocked, let host, let record = try await DeviceVault.shared.read(), valid(epoch)
        else { throw BYOAHub.Failure.blocked }
        let result = try await EditorAgentConnection.open(connection: host, account: record.account) {
            guard await self.valid(epoch) else { throw CancellationError() }
            let key = try await DeviceVault.shared.key(host: host.host.lowercased()) {
                try await BYOAHub.makeDeviceKey()
            }
            return try await BYOAHub.deviceTicket(to: host, product: "editor", keyID: key) {
                await self.valid(epoch)
            }
        }
        try Task.checkCancellation()
        guard valid(epoch) else { throw CancellationError() }
        session = result
    }
}

public struct DeviceAccessView: View {
    @Environment(DeviceAccess.self) private var access
    @Environment(\.scenePhase) private var phase
    @State private var configured: Bool?
    @State private var pin = ""
    @State private var again = ""
    @State private var face: Data?
    @State private var error = ""
    @State private var busy = false
    @State private var operation: Task<Void, Never>?
    private let korean: Bool
    public init(korean: Bool) { self.korean = korean }
    private func t(_ ko: String, _ en: String) -> String { korean ? ko : en }
    private var supportsFace: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) && context.biometryType == .faceID
    }
    public var body: some View {
        Group {
            if access.unlocked {
                if let session = access.session {
                    BYOAConnectView(hub: session.hub)
                } else if access.available {
                    Button(t("이 기기 연결", "Connect device")) { run { try await access.connect() } }
                } else {
                    Text(t("기기 잠금을 설정했어요. 익명 연결은 서버 준비 후 사용할 수 있어요.",
                           "Device lock is set. Anonymous connection is awaiting server support."))
                }
                if supportsFace {
                    Button(face == nil ? t("Face ID 켜기", "Enable Face ID") : t("Face ID 끄기", "Disable Face ID")) {
                        run {
                            let state = face == nil ? try await authenticate() : nil
                            guard access.unlocked else { throw CancellationError() }
                            try await DeviceVault.shared.face(state)
                            face = state
                        }
                    }
                }
                Button(t("지금 잠그기", "Lock now")) { access.lock() }
            } else if let configured {
                Text(t("회원가입 없이 이 기기에서만 쓰는 BYOA 전용 숫자 6자리입니다.",
                       "Use a separate six-digit BYOA PIN on this device. No sign-up required."))
                SecureField(t("BYOA PIN", "BYOA PIN"), text: $pin).keyboardType(.numberPad)
                if !configured {
                    SecureField(t("PIN 다시 입력", "Repeat PIN"), text: $again).keyboardType(.numberPad)
                }
                Button(configured ? t("잠금 해제", "Unlock") : t("PIN 설정", "Set PIN")) {
                    let first = pin, second = configured ? nil : again
                    pin = ""; again = ""
                    run {
                        try await access.authorize { try await DeviceVault.shared.unlock(first, confirmation: second) }
                        self.configured = true
                    }
                }.disabled(!DevicePIN.valid(pin) || (!configured && !DevicePIN.valid(again)))
                if let face, supportsFace {
                    Button(t("Face ID로 열기", "Unlock with Face ID")) {
                        run {
                            try await access.authorize {
                                guard try await authenticate() == face,
                                      try await DeviceVault.shared.read()?.faceState == face else { throw DevicePIN.Failure.invalid }
                            }
                        }
                    }
                }
            } else {
                Button(t("다시 확인", "Retry")) { load() }
            }
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .onAppear { load() }
        .onChange(of: phase) { _, value in if value == .background { clear() } }
        .onDisappear { clear() }
    }
    private func clear() { operation?.cancel(); pin = ""; again = ""; error = "" }
    private func load() {
        run {
            let data = try await DeviceVault.shared.read()
            configured = data != nil
            face = data?.faceState
        }
    }
    private func authenticate() async throws -> Data {
        let context = LAContext()
        defer { context.invalidate() }
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              context.biometryType == .faceID,
              try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                               localizedReason: t("BYOA 잠금 확인", "Verify BYOA access")),
              let state = context.domainState.biometry.stateHash else { throw DevicePIN.Failure.invalid }
        try Task.checkCancellation()
        return state
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = ""
        operation = Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch is CancellationError {}
            catch DevicePIN.Failure.locked { self.error = t("잠시 후 다시 시도하세요.", "Wait before trying again.") }
            catch DevicePIN.Failure.storage { self.error = t("기기 암호와 잠금을 확인하세요.", "Check your device passcode and lock.") }
            catch { self.error = t("확인하지 못했어요. 다시 시도하세요.", "Verification failed. Try again.") }
        }
    }
}
#endif
