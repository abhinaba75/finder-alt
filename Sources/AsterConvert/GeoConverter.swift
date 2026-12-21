import Foundation
import AsterCore

/// Built-in GeoJSON, KML and GPX conversion. It reads only coordinate and
/// name fields and never touches the network.
enum GeoConverter {
    enum Kind {
        case point
        case line
        case polygon
    }

    struct Feature {
        var name: String
        var kind: Kind
        var paths: [[(lon: Double, lat: Double)]]
    }

    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard ["geojson", "kml", "gpx"].contains(targetFormatID) else {
            throw EngineError(code: ConversionErrorCode.unsupported.rawValue, message: "Geospatial conversion to \(targetFormatID) is not supported.")
        }
        progress(0.1, "Reading coordinates…")
        let data = try Data(contentsOf: source)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw EngineError(code: ConversionErrorCode.unreadable.rawValue, message: "The geospatial file could not be read.")
        }
        if isCancelled() { throw EngineError.cancelled }
        let ext = source.pathExtension.lowercased()
        let features: [Feature]
        if ext == "geojson" || ext == "json" || text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            features = try parseGeoJSON(data)
        } else if ext == "gpx" || text.contains("<gpx") {
            features = parseGPX(text)
        } else {
            features = parseKML(text)
        }
        guard !features.isEmpty else {
            throw EngineError(code: ConversionErrorCode.invalid.rawValue, message: "The geospatial file has no readable features.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.5, "Writing \(targetFormatID.uppercased())…")
        let rendered: Data
        switch targetFormatID {
        case "geojson":
            rendered = try writeGeoJSON(features)
        case "kml":
            rendered = Data(writeKML(features).utf8)
        default:
            rendered = Data(writeGPX(features).utf8)
        }
        try rendered.write(to: output, options: .atomic)
        progress(0.9, "Writing output…")
    }

    // MARK: - Parsing

    private static func parseGeoJSON(_ data: Data) throws -> [Feature] {
        let root = try JSONSerialization.jsonObject(with: data)
        var features: [Feature] = []
        func addGeometry(_ geometry: [String: Any], name: String) {
            guard let type = geometry["type"] as? String, let coordinates = geometry["coordinates"] else { return }
            switch type {
            case "Point":
                if let pair = pointPair(coordinates) {
                    features.append(Feature(name: name, kind: .point, paths: [[pair]]))
                }
            case "MultiPoint":
                let points = pointList(coordinates)
                for point in points { features.append(Feature(name: name, kind: .point, paths: [[point]])) }
            case "LineString":
                let path = pointList(coordinates)
                if !path.isEmpty { features.append(Feature(name: name, kind: .line, paths: [path])) }
            case "MultiLineString":
                for line in (coordinates as? [Any] ?? []) {
                    let path = pointList(line)
                    if !path.isEmpty { features.append(Feature(name: name, kind: .line, paths: [path])) }
                }
            case "Polygon":
                for ring in (coordinates as? [Any] ?? []) {
                    let path = pointList(ring)
                    if !path.isEmpty { features.append(Feature(name: name, kind: .polygon, paths: [path])) }
                }
            case "MultiPolygon":
                for polygon in (coordinates as? [Any] ?? []) {
                    for ring in (polygon as? [Any] ?? []) {
                        let path = pointList(ring)
                        if !path.isEmpty { features.append(Feature(name: name, kind: .polygon, paths: [path])) }
                    }
                }
            case "GeometryCollection":
                for item in (geometry["geometries"] as? [[String: Any]] ?? []) {
                    addGeometry(item, name: name)
                }
            default:
                break
            }
        }
        func addFeature(_ feature: [String: Any]) {
            let properties = feature["properties"] as? [String: Any] ?? [:]
            let name = (properties["name"] as? String) ?? (properties["title"] as? String) ?? "Feature"
            if let geometry = feature["geometry"] as? [String: Any] {
                addGeometry(geometry, name: name)
            }
        }
        if let dict = root as? [String: Any] {
            if let list = dict["features"] as? [[String: Any]] {
                for feature in list { addFeature(feature) }
            } else if dict["geometry"] != nil {
                addFeature(dict)
            } else if dict["type"] as? String != nil {
                addGeometry(dict, name: "Feature")
            }
        }
        return features
    }

    private static func pointPair(_ value: Any) -> (lon: Double, lat: Double)? {
        guard let list = value as? [Any], list.count >= 2,
              let lon = (list[0] as? NSNumber)?.doubleValue,
              let lat = (list[1] as? NSNumber)?.doubleValue else { return nil }
        return (lon, lat)
    }

    private static func pointList(_ value: Any) -> [(lon: Double, lat: Double)] {
        guard let list = value as? [Any] else { return [] }
        if let pair = pointPair(list) { return [pair] }
        return list.compactMap { pointPair($0) }
    }

    private static func parseCoordinates(_ raw: String) -> [(lon: Double, lat: Double)] {
        var result: [(lon: Double, lat: Double)] = []
        for tuple in raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }) {
            let parts = tuple.split(separator: ",")
            guard parts.count >= 2, let lon = Double(parts[0]), let lat = Double(parts[1]) else { continue }
            result.append((lon, lat))
        }
        return result
    }

    private final class KMLParserDelegate: NSObject, XMLParserDelegate {
        var features: [Feature] = []
        private var inPlacemark = false
        private var currentName = ""
        private var captureName = false
        private var captureCoordinates = false
        private var coordinatesText = ""
        private var placemarkCoordinates: [String] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.lowercased()
            if name == "placemark" {
                inPlacemark = true
                currentName = ""
                placemarkCoordinates = []
            } else if inPlacemark && name == "name" {
                captureName = true
            } else if inPlacemark && name == "coordinates" {
                captureCoordinates = true
                coordinatesText = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if captureName { currentName += string }
            if captureCoordinates { coordinatesText += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            if name == "name" {
                captureName = false
            } else if name == "coordinates" {
                captureCoordinates = false
                if inPlacemark { placemarkCoordinates.append(coordinatesText) }
            } else if name == "placemark" {
                inPlacemark = false
                let title = currentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Feature" : currentName.trimmingCharacters(in: .whitespacesAndNewlines)
                for block in placemarkCoordinates {
                    let points = parseCoordinatesStatic(block)
                    guard !points.isEmpty else { continue }
                    if points.count == 1 {
                        features.append(Feature(name: title, kind: .point, paths: [points]))
                    } else {
                        features.append(Feature(name: title, kind: .line, paths: [points]))
                    }
                }
            }
        }

        private func parseCoordinatesStatic(_ raw: String) -> [(lon: Double, lat: Double)] {
            var result: [(lon: Double, lat: Double)] = []
            for tuple in raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }) {
                let parts = tuple.split(separator: ",")
                guard parts.count >= 2, let lon = Double(parts[0]), let lat = Double(parts[1]) else { continue }
                result.append((lon, lat))
            }
            return result
        }
    }

    private static func parseKML(_ text: String) -> [Feature] {
        guard let data = text.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        let delegate = KMLParserDelegate()
        parser.delegate = delegate
        parser.parse()
        return delegate.features
    }

    private final class GPXParserDelegate: NSObject, XMLParserDelegate {
        var features: [Feature] = []
        private var currentName = ""
        private var captureName = false
        private var currentTrack: [(lon: Double, lat: Double)] = []
        private var inTrack = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.lowercased()
            if name == "wpt" || name == "rtept" {
                if let lat = Double(attributeDict["lat"] ?? ""), let lon = Double(attributeDict["lon"] ?? "") {
                    currentName = ""
                    features.append(Feature(name: "Waypoint", kind: .point, paths: [[(lon: lon, lat: lat)]]))
                }
            } else if name == "trk" || name == "rte" {
                inTrack = true
                currentTrack = []
                currentName = ""
            } else if name == "name" {
                captureName = true
                currentName = ""
            } else if name == "trkpt" || name == "rtept" {
                if let lat = Double(attributeDict["lat"] ?? ""), let lon = Double(attributeDict["lon"] ?? "") {
                    currentTrack.append((lon: lon, lat: lat))
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if captureName { currentName += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            if name == "name" {
                captureName = false
                if !inTrack, let index = features.indices.last, features[index].kind == .point, currentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                    features[index].name = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if name == "trk" || name == "rte" {
                inTrack = false
                if currentTrack.count >= 2 {
                    let title = currentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Track" : currentName.trimmingCharacters(in: .whitespacesAndNewlines)
                    features.append(Feature(name: title, kind: .line, paths: [currentTrack]))
                } else if let point = currentTrack.first {
                    features.append(Feature(name: "Track point", kind: .point, paths: [[point]]))
                }
                currentTrack = []
                currentName = ""
            }
        }
    }

    private static func parseGPX(_ text: String) -> [Feature] {
        guard let data = text.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        let delegate = GPXParserDelegate()
        parser.delegate = delegate
        parser.parse()
        return delegate.features
    }

    // MARK: - Writing

    private static func writeGeoJSON(_ features: [Feature]) throws -> Data {
        var jsonFeatures: [[String: Any]] = []
        for feature in features {
            let geometry: [String: Any]
            switch feature.kind {
            case .point:
                guard let point = feature.paths.first?.first else { continue }
                geometry = ["type": "Point", "coordinates": [point.lon, point.lat]]
            case .line:
                guard let path = feature.paths.first else { continue }
                geometry = ["type": "LineString", "coordinates": path.map { [$0.lon, $0.lat] }]
            case .polygon:
                guard let ring = feature.paths.first else { continue }
                var coordinates = ring.map { [$0.lon, $0.lat] }
                if let first = coordinates.first, let last = coordinates.last, first[0] != last[0] || first[1] != last[1] {
                    coordinates.append(first)
                }
                geometry = ["type": "Polygon", "coordinates": [coordinates]]
            }
            jsonFeatures.append([
                "type": "Feature",
                "properties": ["name": feature.name],
                "geometry": geometry
            ])
        }
        let root: [String: Any] = ["type": "FeatureCollection", "features": jsonFeatures]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func xmlEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func coordText(_ point: (lon: Double, lat: Double)) -> String {
        String(format: "%.6f,%.6f,0", point.lon, point.lat)
    }

    private static func writeKML(_ features: [Feature]) -> String {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<kml xmlns=\"http://www.opengis.net/kml/2.2\">",
            "<Document>"
        ]
        for feature in features {
            lines.append("<Placemark>")
            lines.append("<name>\(xmlEscape(feature.name))</name>")
            switch feature.kind {
            case .point:
                if let point = feature.paths.first?.first {
                    lines.append("<Point><coordinates>\(coordText(point))</coordinates></Point>")
                }
            case .line:
                if let path = feature.paths.first {
                    lines.append("<LineString><coordinates>\(path.map(coordText).joined(separator: " "))</coordinates></LineString>")
                }
            case .polygon:
                if let ring = feature.paths.first {
                    var points = ring
                    if let first = ring.first, let last = ring.last, first.lon != last.lon || first.lat != last.lat {
                        points.append(first)
                    }
                    lines.append("<Polygon><outerBoundaryIs><LinearRing><coordinates>\(points.map(coordText).joined(separator: " "))</coordinates></LinearRing></outerBoundaryIs></Polygon>")
                }
            }
            lines.append("</Placemark>")
        }
        lines.append("</Document>")
        lines.append("</kml>")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func writeGPX(_ features: [Feature]) -> String {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<gpx version=\"1.1\" creator=\"Aster\" xmlns=\"http://www.topografix.com/GPX/1/1\">"
        ]
        for feature in features {
            switch feature.kind {
            case .point:
                if let point = feature.paths.first?.first {
                    lines.append("<wpt lat=\"\(point.lat)\" lon=\"\(point.lon)\"><name>\(xmlEscape(feature.name))</name></wpt>")
                }
            case .line, .polygon:
                guard let path = feature.paths.first else { continue }
                lines.append("<trk><name>\(xmlEscape(feature.name))</name><trkseg>")
                for point in path {
                    lines.append("<trkpt lat=\"\(point.lat)\" lon=\"\(point.lon)\"/>")
                }
                lines.append("</trkseg></trk>")
            }
        }
        lines.append("</gpx>")
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
