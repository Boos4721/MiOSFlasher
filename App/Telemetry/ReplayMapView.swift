import SwiftUI
import MapKit
import MiOSFlasherCore

/// W2 路测回放地图：polyline + 移动标记，时间与模拟器回放时钟同步。
struct ReplayMapView: UIViewRepresentable {
    let track: TelemetryGPSTrack
    let time: Double

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.isUserInteractionEnabled = false
        map.pointOfInterestFilter = .excludingAll
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.update(track: track, time: time, on: map)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private var lastPointCount = 0
        private var lastTime: Double = -1
        private var marker: MKPointAnnotation?
        private var didFit = false

        func update(track: TelemetryGPSTrack, time: Double, on map: MKMapView) {
            let points = track.routePolyline
            guard !points.isEmpty else { return }
            if map.overlays.isEmpty || lastPointCount != points.count {
                map.removeOverlays(map.overlays)
                let coords = points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let polyline = MKPolyline(coordinates: coords, count: coords.count)
                map.addOverlay(polyline)
                lastPointCount = points.count
                if !didFit {
                    // Fit the whole route via its bounding rect with padding
                    // instead of only the first/last point midpoint.
                    let rect = polyline.boundingMapRect
                    if !rect.isNull, !rect.isEmpty, rect.size.width.isFinite, rect.size.height.isFinite {
                        let padded = rect.insetBy(dx: -max(rect.size.width * 0.15, 60),
                                                  dy: -max(rect.size.height * 0.15, 60))
                        map.setVisibleMapRect(padded, animated: false)
                        didFit = true
                    } else if let only = coords.first {
                        let region = MKCoordinateRegion(center: only,
                                                        span: MKCoordinateSpan(latitudeDelta: 0.002,
                                                                               longitudeDelta: 0.002))
                        map.setRegion(region, animated: false)
                        didFit = true
                    }
                }
            }
            if abs(time - lastTime) > 0.04, let position = track.position(at: time) {
                lastTime = time
                if let existing = marker {
                    existing.coordinate = CLLocationCoordinate2D(latitude: position.latitude,
                                                                 longitude: position.longitude)
                } else {
                    let annotation = MKPointAnnotation()
                    annotation.coordinate = CLLocationCoordinate2D(latitude: position.latitude,
                                                                   longitude: position.longitude)
                    map.addAnnotation(annotation)
                    marker = annotation
                }
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor(red: 1.0, green: 0.48, blue: 0.1, alpha: 1)
                renderer.lineWidth = 4
                renderer.lineCap = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard !(annotation is MKUserLocation) else { return nil }
            let identifier = "replay-marker"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.markerTintColor = UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1)
            view.glyphImage = UIImage(systemName: "location.fill")
            view.canShowCallout = false
            return view
        }
    }
}

/// 回放地图画中画浮层（画布右下角）。
struct ReplayMapOverlay: View {
    let track: TelemetryGPSTrack
    let time: Double

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            ReplayMapView(track: track, time: time)
                .frame(width: 168, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.6), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            Text("GPS 轨迹同步")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.6)))
        }
        .padding(8)
        .accessibilityLabel("GPS 路线回放地图")
    }
}
