import AVFoundation
import BOKKICore
import Foundation
import Security

#if DEBUG
// UI tests use no device credentials. All requests stop here before a session is created.
private enum SpeechFixture {
    static let active = CommandLine.arguments.contains("-ui-test")
    static func response(_ path: String, body: Data?) throws -> Data {
        guard CommandLine.arguments.contains("-speech-fixture") else { throw URLError(.notConnectedToInternet) }
        if path.hasPrefix("v2/voices") {
            return Data(#"{"voices":[{"name":"Demo","voice_id":"demo"}]}"#.utf8)
        }
        if path.hasPrefix("v1/text-to-speech/demo?"), let url = BuiltInSound.all.first?.url {
            return try Data(contentsOf: url)
        }
        if path == "v1/speech-to-text", let body,
           body.range(of: Data("audio.m4a".utf8)) != nil, body.range(of: Data("ftyp".utf8)) != nil {
            return Data(#"{"words":[{"type":"word","text":"Welcome!","start":0.5,"end":1.25}]}"#.utf8)
        }
        throw URLError(.badServerResponse)
    }
}
#endif

enum SpeechKey {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "BOKKI.Editor.ElevenLabs",
        kSecAttrAccount as String: "personal"
    ]

    static func read() -> String {
        #if DEBUG
        if SpeechFixture.active { return CommandLine.arguments.contains("-speech-fixture") ? "demo" : "" }
        #endif
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String) throws {
        #if DEBUG
        if SpeechFixture.active { return }
        #endif
        let status: OSStatus
        if key.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let fields = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String: Any]
            let update = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
            status = update == errSecItemNotFound ? SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil) : update
        }
        guard status == errSecSuccess else { throw PhotoError.unsupported(tr("Keychain unavailable.", "키체인에 접근할 수 없어요.")) }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct ElevenLabs {
    let key: String
    struct Voice: Decodable, Identifiable {
        let name, voice_id: String
        var id: String { voice_id }
    }
    private struct Catalog: Decodable { let voices: [Voice] }
    private func send(_ path: String, content: String = "application/json", body: Data? = nil,
                      upload: URL? = nil) async throws -> Data {
        guard let url = URL(string: "https://api.elevenlabs.io/" + path), !key.isEmpty else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 150)
        request.httpMethod = body == nil && upload == nil ? "GET" : "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue(content, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        try Task.checkCancellation()
        #if DEBUG
        if SpeechFixture.active {
            if let upload {
                let file = try FileHandle(forReadingFrom: upload)
                defer { try? file.close() }
                return try SpeechFixture.response(path, body: file.read(upToCount: 4096))
            }
            return try SpeechFixture.response(path, body: body)
        }
        #endif
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response): (Data, URLResponse)
        if let upload {
            (data, response) = try await session.upload(for: request, fromFile: upload)
        } else {
            (data, response) = try await session.data(for: request)
        }
        try Task.checkCancellation()
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 403: throw PhotoError.unsupported(tr("Check the key, permissions and available credits.", "키와 사용 권한, 잔여 크레딧을 확인하세요."))
        case 429: throw PhotoError.unsupported(tr("Usage limit reached. Try later.", "사용 한도에 도달했어요. 잠시 후 다시 시도하세요."))
        default: throw PhotoError.unsupported(tr("ElevenLabs could not finish. Check credits and file size.", "요청을 완료하지 못했어요. 크레딧과 파일 크기를 확인하세요."))
        }
    }
    func voices() async throws -> [Voice] {
        let data = try await send("v2/voices?page_size=50")
        let list = try JSONDecoder().decode(Catalog.self, from: data).voices
        guard !list.isEmpty else { throw PhotoError.unsupported(tr("Add a voice first.", "먼저 ElevenLabs에서 목소리를 추가하세요.")) }
        return list
    }
    var narrationExtension: String {
        #if DEBUG
        if SpeechFixture.active { return "m4a" }
        #endif
        return "mp3"
    }
    func speak(_ text: String, voice: Voice) async throws -> Data {
        guard voice.id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { throw URLError(.badURL) }
        let body = try JSONEncoder().encode(["text": text, "model_id": "eleven_multilingual_v2"])
        return try await send("v1/text-to-speech/\(voice.id)?output_format=mp3_44100_128", body: body)
    }
    func captions(audio: URL) async throws -> Data {
        let boundary = UUID().uuidString
        var data = Data()
        func append(_ string: String) { data.append(contentsOf: string.utf8) }
        for (field, value) in [("model_id", "scribe_v2"), ("timestamps_granularity", "word"), ("tag_audio_events", "false")] {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"\r\n\r\n\(value)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n")
        let size = try audio.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0 && size <= 64 * 1024 * 1024 else { throw PhotoError.unsupported(tr("Use a shorter edit.", "자동 자막을 만들 영상의 길이를 줄여 주세요.")) }
        let footer = Data("\r\n--\(boundary)--\r\n".utf8)
        return try await CaptionAudio.withUploadBody(audio: audio, byteCount: size, header: data, footer: footer) { file in
            try await send("v1/speech-to-text", content: "multipart/form-data; boundary=\(boundary)", upload: file)
        }
    }
}
