import SwiftUI

/// Coordinates in a unit sphere. Keep the same particles from the first pass to the last.
enum PointCloud {
    private struct Particle {
        let x, y, z, longitude, variation: Double
        let outer: Bool
    }

    struct Dot {
        let x, y, depth, diameter, intensity: Double
    }

    private static let seeds = particles(surface: 460, halo: 72)
    private static let iconSeeds = particles(surface: 78, halo: 0)

    private static func particles(surface: Int, halo: Int) -> [Particle] {
        (0..<(surface + halo)).map { index in
            let outer = index >= surface
            let n = outer ? index - surface : index
            let y = 1 - (2 * Double(n) + 1) / Double(outer ? halo : surface)
            let longitude = 2.399963229728653 * Double(index)
            let ring = sqrt(1 - y * y)
            let variation = 0.5 + 0.5 * sin(longitude * 17.137)
            return Particle(x: cos(longitude) * ring, y: y, z: sin(longitude) * ring,
                            longitude: longitude, variation: variation, outer: outer)
        }
    }

    static func project(time: Double, compact: Bool = false, draw: (Dot) -> Void) {
        let turn = time * 0.69
        let tilt = -0.38 + 0.19 * sin(0.64 * time)
        let c = cos(turn), s = sin(turn)
        let ct = cos(tilt), st = sin(tilt)
        let roll = 0.24 * cos(time * 0.41)
        let cr = cos(roll), sr = sin(roll)
        let breath = 0.974 + 0.026 * cos(time * 2.3)
        let lightX = -0.34 + 0.28 * sin(time * 1.06)
        let lightY = -0.36 + 0.14 * cos(time * 0.72)
        for p in compact ? iconSeeds : seeds {
            // Waves travel over the surface rather than perturbing the 2D projection.
            let band = sin(2 * p.longitude + 4.7 * p.y - time * 2.18)
            let ridge = pow(0.5 + 0.5 * band, 4)
            let ripple = sin(6.2 * p.y + 2.6 * p.z + time * 1.8)
            let shell = p.outer ? (1.10 + 0.075 * ripple) : (0.94 + 0.064 * ridge + 0.031 * ripple)
            let radial = shell * breath
            let x = (c * p.x + s * p.z) * radial
            let z = (c * p.z - s * p.x) * radial
            let y = ct * p.y * radial - st * z
            let front = st * p.y * radial + ct * z
            let depth = min(1, max(0, (front + 1) / 2))
            let perspective = 4.7 / (4.9 - front)
            let focus = depth * depth
            let sparkle = p.variation * (0.5 + 0.5 * sin(time * 3.6 + p.longitude * 21.2))
            let diffusion = max(0, x * lightX + y * lightY + 0.86 * front)
            let specular = pow(min(1, diffusion), 6)
            let brightness = 0.09 + 0.52 * focus + 0.22 * ridge + 0.18 * sparkle
                + 0.28 * diffusion + 0.28 * specular
            let diameter = 0.59 + 1.07 * focus + 0.56 * ridge + 0.26 * sparkle + 0.47 * specular
            draw(Dot(x: (cr * x - sr * y) * perspective, y: (sr * x + cr * y) * perspective,
                     depth: depth, diameter: diameter * (p.outer ? 0.62 : 1),
                     intensity: min(1, brightness) * (p.outer ? 0.66 : 1)))
        }
    }
}

struct ParticleGlobe: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var origin = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduced)) { frame in
            let time = reduced ? 0 : frame.date.timeIntervalSince(origin)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) * 0.424
                let light = CGPoint(x: center.x - radius * 0.23, y: center.y - radius * 0.34)
                let aura = Path(ellipseIn: CGRect(origin: .zero, size: size))
                context.fill(aura, with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.126), .white.opacity(0)]),
                    center: light, startRadius: 0, endRadius: radius * 1.04))
                PointCloud.project(time: time) { dot in
                    let x = center.x + dot.x * radius
                    let y = center.y + dot.y * radius
                    let d = dot.diameter * radius / 31
                    if dot.intensity > 0.75 {
                        let halo = CGRect(x: x - 1.56 * d, y: y - 1.56 * d, width: 3.12 * d, height: 3.12 * d)
                        context.fill(Path(ellipseIn: halo), with: .color(.white.opacity((dot.intensity - 0.75) * 0.24)))
                    }
                    let disc = CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)
                    context.fill(Path(ellipseIn: disc), with: .color(.white.opacity(dot.intensity)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct LiveWave: View {
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var origin = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduced)) { frame in
            let time = reduced ? 0 : frame.date.timeIntervalSince(origin)
            Canvas { context, size in
                let amplitude = min(1, max(0, level)) * 13.8 + 1.65
                let phase = time * 3.64
                let center = size.height / 2
                for index in (0..<5).reversed() {
                    var path = Path()
                    let layer = Double(index) * 0.49
                    for step in 0...104 {
                        let x = Double(step) / 104
                        let taper = pow(sin(.pi * x), 1.18)
                        let angle = x * 4.8 * .pi - phase + layer
                        let secondary = 0.19 * sin(1.84 * angle + phase * 0.36)
                        let swell = sin(x * 3.4 + phase * 0.72 + layer)
                        let height = (sin(angle) + secondary) * amplitude * taper * (0.91 + 0.16 * swell)
                        let point = CGPoint(x: size.width * x, y: center + height)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    let alpha = [1.0, 0.48, 0.28, 0.16, 0.09][index]
                    if index == 0 {
                        context.stroke(path, with: .color(.white.opacity(0.09)), lineWidth: 5)
                    }
                    context.stroke(path, with: .color(.white.opacity(alpha)),
                                   style: StrokeStyle(lineWidth: index == 0 ? 1.6 : 0.95, lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
