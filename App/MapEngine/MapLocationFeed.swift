import UIKit
import CoreLocation
import MapLibre

/// Feeds MapLibre's user-location layer from the shared navigation state instead of letting each
/// map view run its own CLLocationManager. This is what keeps iPhone + CarPlay at ONE GPS session,
/// and it lets the puck show route-snapped (map-matched) positions. MapLibre animates the puck and
/// camera between fixes, which gives smooth motion at 1 Hz GPS.
final class MapLocationFeed: NSObject, MLNLocationManager {
    weak var delegate: MLNLocationManagerDelegate?
    var headingOrientation: CLDeviceOrientation = .portrait

    var authorizationStatus: CLAuthorizationStatus {
        // MapLibre only needs to know it may show the puck; real permission is owned by CoreLocationProvider.
        .authorizedWhenInUse
    }

    var accuracyAuthorization: CLAccuracyAuthorization { .fullAccuracy }

    func push(_ location: CLLocation) {
        delegate?.locationManager(self, didUpdate: [location])
    }

    func requestAlwaysAuthorization() {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() {}
    func stopUpdatingLocation() {}
    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}
    func dismissHeadingCalibrationDisplay() {}
}

/// Original "chevron" player marker (see design/icons/player.arrow.svg).
final class PlayerPuckView: MLNUserLocationAnnotationView {
    private let size: CGFloat = 44
    private let imageLayer = CALayer()

    override func update() {
        if frame.isNull || frame.width != size {
            frame = CGRect(x: 0, y: 0, width: size, height: size)
            imageLayer.frame = bounds
            imageLayer.contents = BlipImagesBridge.playerArrow?.cgImage
            imageLayer.contentsGravity = .resizeAspect
            imageLayer.contentsScale = UIScreen.main.scale
            if imageLayer.superlayer == nil { layer.addSublayer(imageLayer) }
            return setNeedsLayout()
        }
        guard let mapView, let location = userLocation?.location else { return }
        let course = location.course >= 0 ? location.course : 0
        let angle = CGFloat((course - mapView.direction) * .pi / 180)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        imageLayer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        CATransaction.commit()
    }
}

/// Non-isolated access to the (cached) player image for the CALayer-based puck.
enum BlipImagesBridge {
    static let playerArrow: UIImage? = {
        guard let vector = UIImage(named: "player.arrow") else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: vector.size, format: format).image { _ in vector.draw(at: .zero) }
    }()
}
