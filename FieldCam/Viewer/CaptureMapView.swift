import SwiftUI
import MapKit

struct CaptureMapView: View {
    let samples: [LocationSample]
    /// A still photo has one location, not a start-to-end track.
    var singlePoint: Bool = false

    var body: some View {
        Map(initialPosition: .region(Self.region(for: samples)), interactionModes: [.pan, .zoom]) {
            if singlePoint, let point = samples.first {
                Annotation("Photo location", coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude), anchor: .center) {
                    MapPhotoBadge()
                }
            } else if samples.count >= 2 {
                MapPolyline(coordinates: samples.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if !singlePoint, let first = samples.first, let last = samples.last {
                Annotation("Start", coordinate: CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude), anchor: .center) {
                    MapEndpointBadge(text: "A", tint: Theme.teal)
                }
                if samples.count > 1 {
                    Annotation("End", coordinate: CLLocationCoordinate2D(latitude: last.latitude, longitude: last.longitude), anchor: .center) {
                        MapEndpointBadge(text: "B", tint: Theme.accent)
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
    }

    static func region(for samples: [LocationSample]) -> MKCoordinateRegion {
        guard let first = samples.first else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1)
            )
        }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for sample in samples {
            minLat = min(minLat, sample.latitude)
            maxLat = max(maxLat, sample.latitude)
            minLon = min(minLon, sample.longitude)
            maxLon = max(maxLon, sample.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let latDelta = max(0.0018, (maxLat - minLat) * 1.7)
        let lonDelta = max(0.0018, (maxLon - minLon) * 1.7)
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta))
    }
}

struct MapEndpointBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        ZStack {
            Circle().fill(tint).frame(width: 24, height: 24)
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 2).frame(width: 24, height: 24)
            Text(text)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.onAccent)
        }
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
    }
}

struct MapPhotoBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.accent).frame(width: 28, height: 28)
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 2).frame(width: 28, height: 28)
            Image(systemName: "mappin")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Theme.onAccent)
        }
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
    }
}
