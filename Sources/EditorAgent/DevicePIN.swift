import Foundation
import CommonCrypto
import CryptoKit
import Security

struct DevicePIN: Codable, Sendable {
    enum Failure: Error { case invalid, locked, storage }
    let account: UUID
    private let salt: Data
    private let verifier: Data
    var faceState: Data?
    var attempts = 0
    var retry = Date.distantPast
    var keys: [String:String] = [:]

    static func valid(_ value: String) -> Bool {
        value.utf8.count == 6 && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    init(_ value: String, repeatValue: String, account: UUID) throws {
        guard Self.valid(value), value == repeatValue else { throw Failure.invalid }
        self.account = account
        salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        verifier = try Self.derive(value, salt)
    }

    private static func derive(_ value: String, _ salt: Data) throws -> Data {
        var result = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), value, value.utf8.count,
                                bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &result, 32)
        }
        guard status == kCCSuccess else { throw Failure.storage }
        return Data(result)
    }

    mutating func verify(_ value: String, now: Date) throws -> Bool {
        guard now >= retry else { throw Failure.locked }
        guard Self.valid(value) else { throw Failure.invalid }
        let computed = try Self.derive(value, salt)
        if SymmetricKey(data: computed) == SymmetricKey(data: verifier) {
            attempts = 0
            retry = .distantPast
            return true
        }
        attempts = min(12, attempts + 1)
        if attempts >= 5 { retry = now.addingTimeInterval(min(3600, Double(30 << (attempts - 5)))) }
        return false
    }
}

#if os(iOS) && EDITOR_PIN_PROTOTYPE
actor DeviceVault {
    static let shared = DeviceVault()
    // A fresh install must not inherit a surviving Keychain identity.
    private let id: UUID
    private init() {
        let name = "EditorAgent.install.v1"
        id = UserDefaults.standard.string(forKey: name).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(id.uuidString, forKey: name)
    }
    private var query: [String:Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.bokki.editor.agent.device",
         kSecAttrAccount as String: id.uuidString]
    }
    func read() throws -> DevicePIN? {
        var request = query
        request[kSecReturnData as String] = true
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &raw)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = raw as? Data else { throw DevicePIN.Failure.storage }
        let record = try JSONDecoder().decode(DevicePIN.self, from: data)
        guard record.account == id else { throw DevicePIN.Failure.storage }
        return record
    }
    private func save(_ record: DevicePIN, create: Bool = false) throws {
        let data = try JSONEncoder().encode(record)
        var fields: [String:Any] = [kSecValueData as String: data]
        if create {
            fields[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            guard SecItemAdd(query.merging(fields) { _, b in b } as CFDictionary, nil) == errSecSuccess
            else { throw DevicePIN.Failure.storage }
        } else if SecItemUpdate(query as CFDictionary, fields as CFDictionary) != errSecSuccess {
            throw DevicePIN.Failure.storage
        }
    }
    func unlock(_ value: String, confirmation: String?) throws {
        if let confirmation {
            guard try read() == nil else { throw DevicePIN.Failure.invalid }
            try save(DevicePIN(value, repeatValue: confirmation, account: id), create: true)
        } else {
            guard var record = try read() else { throw DevicePIN.Failure.storage }
            let valid = try record.verify(value, now: Date())
            try save(record)
            guard valid else { throw DevicePIN.Failure.invalid }
        }
    }
    func face(_ state: Data?) throws {
        guard var record = try read() else { throw DevicePIN.Failure.storage }
        record.faceState = state
        try save(record)
    }
    func key(host: String, generate: @Sendable () async throws -> String) async throws -> String {
        if let key = try read()?.keys[host] { return key }
        let key = try await generate()
        guard var record = try read() else { throw DevicePIN.Failure.storage }
        if let current = record.keys[host] { return current }
        record.keys[host] = key
        try save(record)
        return key
    }
}
#endif
