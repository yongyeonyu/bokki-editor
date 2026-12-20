import AVFoundation
import BOKKICore
import CoreLocation
import Photos
import SwiftUI

/// Only the tiles intersecting the visible card are requested, after a preview tap.
private enum MapArtwork {
    static let credit = "© OpenStreetMap contributors · openstreetmap.org/copyright"
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = ["User-Agent": "BOKKIEditor/2.0 (+https://bokkiyaw.com/)"]
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 64 << 20, directory: nil)
        config.requestCachePolicy = .useProtocolCachePolicy
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()

    @MainActor static func load(_ map: PlaceMap) async throws -> UIImage {
        var pictures: [(PlaceMap.Tile, UIImage)] = []
        for tile in map.tiles {
            try Task.checkCancellation()
            let url = URL(string: "https://tile.openstreetmap.org/\(map.zoom)/\(tile.x)/\(tile.y).png")!
            let (bytes, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "image/png",
                  let image = UIImage(data: bytes), image.size == CGSize(width: 256, height: 256) else {
                throw URLError(.cannotDecodeContentData)
            }
            pictures.append((tile, image))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: PlaceMap.width, height: PlaceMap.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            for (tile, image) in pictures { image.draw(at: CGPoint(x: tile.left.rounded(), y: tile.top.rounded())) }
        }
    }

    @MainActor static func compose(_ map: UIImage, title: String, aspect: Double, preview: Bool = false) -> UIImage {
        let w: CGFloat = aspect > 1 ? 1080 * aspect : 1080
        let h: CGFloat = aspect < 1 ? 1080 / aspect : 1080
        let size = CGSize(width: (w / 2).rounded() * 2, height: (h / 2).rounded() * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = preview ? 0.5 : 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let bounds = CGRect(origin: .zero, size: size)
            UIColor(red: 0.045, green: 0.067, blue: 0.11, alpha: 1).setFill()
            context.fill(bounds)
            let width = min(size.width - 100, (size.height - 288) * PlaceMap.width / PlaceMap.height)
            let height = width * PlaceMap.height / PlaceMap.width
            let rect = CGRect(x: (size.width-width)/2, y: (size.height-height)/2 + 16, width: width, height: height)
            context.cgContext.saveGState()
            UIBezierPath(roundedRect: rect, cornerRadius: 44).addClip()
            map.draw(in: rect)
            context.cgContext.restoreGState()
            let pin = CGPoint(x: rect.midX, y: rect.midY)
            let circle = UIBezierPath(arcCenter: pin, radius: 24, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
            UIColor.systemBlue.setFill()
            circle.fill()
            UIColor.white.setStroke()
            circle.lineWidth = 8
            circle.stroke()
            let label = UILabel()
            label.textColor = .white
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.45
            label.textAlignment = .center
            func line(_ text: String, y: CGFloat, font: UIFont) {
                label.text = text
                label.font = font
                label.bounds = CGRect(x: 0, y: 0, width: rect.width, height: font.lineHeight + 10)
                context.cgContext.saveGState()
                context.cgContext.translateBy(x: rect.minX, y: y)
                label.layer.render(in: context.cgContext)
                context.cgContext.restoreGState()
            }
            line(title, y: rect.minY - 118, font: .systemFont(ofSize: 72, weight: .bold))
            line(credit, y: rect.maxY + 18, font: .systemFont(ofSize: 31, weight: .medium))
        }
    }
}

struct PlaceCardSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var approximate = true
    @State private var zoom = 10
    @State private var seconds = 3
    @State private var map: UIImage?
    @State private var message = ""
    @State private var work: Task<Void, Never>?
    @State private var saving = false

    private var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? tr("Our trip", "우리의 여행") : String(trimmed.prefix(24))
    }

    private var layout: PlaceMap? {
        func number(_ s: String) -> Double? {
            Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
        }
        guard let lat = number(latitude), let lon = number(longitude) else { return nil }
        return PlaceMap(latitude: lat, longitude: lon, zoom: zoom, approximate: approximate)
    }
    private var aspect: Double {
        if let size = model.outputSpec?.size ?? model.referenceSize, size.height > 0 {
            return min(2.4, max(0.42, size.width / size.height))
        }
        if let cut = model.cutAtPlayhead, let clip = model.project.clip(cut.clipID), clip.pixelHeight > 0 {
            return min(2.4, max(0.42, Double(clip.pixelWidth) / Double(clip.pixelHeight)))
        }
        return 16.0 / 9
    }

    var body: some View {
        NavigationStack {
            Form {
                location
                Section {
                    TextField(tr("Place name", "장소 이름"), text: $name)
                        .onChange(of: name) { _, new in name = String(new.prefix(24)) }
                    Picker(tr("Duration", "표시 시간"), selection: $seconds) {
                        ForEach([2,3,5], id: \.self) { n in Text(tr("\(n)s", "\(n)초")).tag(n) }
                    }.pickerStyle(.segmented)
                    if let map {
                        let card = MapArtwork.compose(map, title: title, aspect: aspect, preview: true)
                        Image(uiImage: card).resizable().scaledToFit().frame(maxHeight: 290)
                            .frame(maxWidth: .infinity).accessibilityLabel(title)
                        Button(tr("Insert at playhead", "현재 위치에 지도 넣기")) {
                            insert(MapArtwork.compose(map, title: title, aspect: aspect))
                        }
                            .accessibilityIdentifier("confirmPlaceCard")
                            .disabled(work != nil)
                    }
                    if work != nil { ProgressView() }
                    if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                } footer: {
                    Text(tr("A map is saved as a separate video scene and requires encoding. Keep the map credit visible.",
                            "지도는 별도 영상 장면으로 들어가며 인코딩이 필요해요. 지도 출처가 잘리지 않게 해 주세요."))
                }
                Link(MapArtwork.credit, destination: URL(string: "https://www.openstreetmap.org/copyright")!).font(.caption)
            }
            .disabled(saving)
            .navigationTitle(tr("Map card", "지도 카드")).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Close", "닫기")) { dismiss() }.disabled(saving) }
            .interactiveDismissDisabled(saving)
            .onDisappear { work?.cancel() }
        }
        .preferredColorScheme(.dark)
    }

    private var location: some View {
        Section {
            Button { useLocation() } label: {
                Label(tr("Use this shot’s location", "지금 보는 영상의 촬영지 사용"), systemImage: "mappin.and.ellipse")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Choose a sample city", "예시 도시 고르기")).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(tr("Seoul", "서울")) { select(37.5665, 126.9780, tr("Seoul", "서울")) }
                    Button(tr("Busan", "부산")) { select(35.1796, 129.0756, tr("Busan", "부산")) }
                    Button(tr("Jeju City", "제주시")) { select(33.4996, 126.5312, tr("Jeju City", "제주시")) }
                        .accessibilityIdentifier("placeJeju")
                }.buttonStyle(.bordered)
            }
            DisclosureGroup(tr("Enter coordinates", "좌표 직접 입력")) {
                TextField(tr("Latitude", "위도"), text: $latitude).keyboardType(.numbersAndPunctuation)
                TextField(tr("Longitude", "경도"), text: $longitude).keyboardType(.numbersAndPunctuation)
            }
            Toggle(tr("Approximate location", "대략적인 위치 표시"), isOn: $approximate)
            Picker(tr("Area", "지도 범위"), selection: $zoom) {
                Text(tr("Region", "지역")).tag(8)
                Text(tr("City", "도시")).tag(10)
                Text(tr("Neighborhood", "동네")).tag(12)
            }
            Button(tr("Preview map", "지도 미리보기")) { preview() }
                .accessibilityIdentifier("loadPlaceMap").disabled(layout == nil)
        } footer: {
            Text(tr("Preview requests the visible map area from OpenStreetMap. The video and title stay on this device. Approximate mode rounds the pin to 0.05°.",
                    "미리보기를 누르면 OpenStreetMap에 지도 영역을 요청해요. 영상과 제목은 보내지 않아요. 대략적인 위치는 0.05도 단위로 반올림해요."))
        }
        .disabled(work != nil)
        .onChange(of: [latitude, longitude, String(zoom), String(approximate)]) { _, _ in map = nil }
    }

    private func useLocation() {
        guard let cut = model.cutAtPlayhead, !cut.isDeleted, let clip = model.project.clip(cut.clipID),
              let point = model.library.asset(id: clip.assetIdentifier)?.location?.coordinate, abs(point.latitude) <= 85 else {
            name = ""
            latitude = ""
            longitude = ""
            map = nil
            message = tr("No usable location. Choose a city or enter coordinates.", "촬영 위치가 없어요. 예시 도시를 고르거나 좌표를 입력하세요.")
            return
        }
        select(point.latitude, point.longitude, "")
    }
    private func select(_ lat: Double, _ lon: Double, _ title: String) {
        latitude = String(lat)
        longitude = String(lon)
        name = title
        message = ""
    }
    private func preview() {
        guard let layout, work == nil else { return }
        message = ""
        map = nil
        work = Task {
            defer { work = nil }
            do { map = try await MapArtwork.load(layout) }
            catch { message = tr("Could not load this map. Check the network and try again.", "지도를 불러오지 못했어요. 인터넷 연결을 확인하고 다시 시도해 주세요.") }
        }
    }
    private func insert(_ card: UIImage) {
        guard work == nil, let image = card.cgImage else { return }
        saving = true
        message = ""
        let duration = seconds
        work = Task {
            defer { work = nil; saving = false }
            do {
                let file = try await StillMovie.makeScene(from: image, seconds: duration)
                let url = StillMovie.folder.appendingPathComponent(file)
                var inserted = false
                defer { if !inserted { try? FileManager.default.removeItem(at: url) } }
                let clip = ClipRef(assetIdentifier: ClipRef.imagePrefix + file, filename: tr("Map", "지도"),
                                   creationDate: nil, pixelWidth: image.width, pixelHeight: image.height,
                                   duration: RationalTime(value: Int64(duration), timescale: 1))
                inserted = try await model.insertPrepared([(clip, AVURLAsset(url: url))], atEnd: false)
                if inserted { dismiss() }
                else { message = tr("Choose another point on the timeline.", "타임라인에서 다른 위치를 골라 주세요.") }
            } catch { message = error.localizedDescription }
        }
    }
}
