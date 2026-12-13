import Foundation
import AppKit
import simd

// The app glyph is four staggered note stems. Distances are evaluated in 1024 pt space.
typealias RGB = SIMD3<Double>
typealias V2 = SIMD2<Double>
let white = RGB(repeating: 1)
let black = RGB(repeating: 0)
func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
func blend(_ a: RGB, _ b: RGB, _ s: Double) -> RGB { a + (b - a) * clamp(s) }
func power(_ t: Double, _ p: Double) -> Double { pow(abs(t), p) }
func bell(_ x: Double, _ sigma: Double) -> Double { exp(-x * x / (2 * sigma * sigma)) }
func distance(_ p: V2, _ a: V2, _ b: V2) -> Double {
    let line = b - a
    return simd_length(p - a - line * clamp(simd_dot(p - a, line) / simd_dot(line, line)))
}
struct Stem {
    let a: V2, b: V2, light: RGB, deep: RGB
}
let stems = [
    Stem(a: V2(218, 369), b: V2(309, 571), light: RGB(1, 0.78, 0.87), deep: RGB(1, 0.34, 0.66)),
    Stem(a: V2(419, 491), b: V2(521, 716), light: RGB(0.99, 0.77, 1), deep: RGB(0.65, 0.34, 1)),
    Stem(a: V2(538, 373), b: V2(640, 598), light: RGB(0.81, 0.83, 1), deep: RGB(0.38, 0.41, 1)),
    Stem(a: V2(655, 255), b: V2(757, 480), light: RGB(0.64, 1, 1), deep: RGB(0.10, 0.62, 1)),
]
func pixel(_ x: Double, _ y: Double) -> (RGB, Double) {
    let p = V2(x, y)
    let u = (x - 512) / 420, v = (y - 512) / 420
    let d = pow(power(u, 4.55) + power(v, 4.55), 1 / 4.55)
    let edge = (1 - d) * 420
    let ds = pow(power(u, 4.55) + power(v - 0.048, 4.55), 1 / 4.55)
    let shadow = 0.42 * clamp((1.08 - ds) * 8) * bell(max(0, ds - 1), 0.035)
    if edge < -1 { return (black, shadow) }
    var c = RGB(0.050, 0.060, 0.127)
    c += RGB(0.31, 0.072, 0.41) * bell(u + 0.7, 0.55) * bell(v + 0.75, 0.64)
    c += RGB(0.068, 0.32, 0.51) * bell(u - 0.9, 0.46) * bell(v + 0.45, 0.67)
    c += RGB(0.20, 0.06, 0.46) * bell(u + 0.02, 0.65) * bell(v - 1.04, 0.30)
    c += RGB(0.48, 0.17, 0.23) * bell(u + 1, 0.28) * bell(v - 0.42, 0.42)
    let wave = v - 0.14 + 0.42 * sin(2.8 * u + 0.41)
    c += RGB(0.14, 0.13, 0.34) * bell(wave, 0.29)
    c += white * (0.055 * bell(v + 0.91, 0.3))
    c *= 1 - bell(edge - 7, 11) * 0.23
    c += white * bell(edge - 1.8, 1.5) * (0.28 - 0.13 * v)
    c += RGB(0.21, 0.24, 0.55) * bell(edge - 5, 4) * (0.58 - 0.38 * v)
    for (i, stem) in stems.enumerated() {
        let radius = 52.0
        let dist = distance(p, stem.a, stem.b)
        let s = dist - radius
        let reflection = distance(p - V2(0, 22), stem.a, stem.b)
        c += stem.deep * 0.22 * bell(max(0, s), 64)
        c = blend(c, black, 0.54 * bell(max(0, reflection - radius), 12))
        if s > 1 { continue }
        let vec = simd_normalize(stem.b - stem.a)
        let dif = p - stem.a
        let k = (simd_dot(dif, vec) + radius) / (simd_length(stem.b - stem.a) + radius * 2)
        let side = (dif.x * vec.y - dif.y * vec.x) / radius
        let normal =
            (p - stem.a - (stem.b - stem.a) * clamp(simd_dot(dif, vec) / simd_length(stem.b - stem.a))) / radius
        let nz = sqrt(clamp(1 - simd_dot(normal, normal)))
        var glass = blend(stem.light, stem.deep, 0.04 + 0.85 * k - 0.14 * side)
        let light = clamp(-normal.x * 0.33 - normal.y * 0.80 + nz * 0.6)
        glass = glass * (0.82 + light * 0.39)
        glass += stem.light * (0.2 * bell(k - 0.87, 0.13))
        glass += white * (0.2 * bell(side + 0.7, 0.13) * clamp(1 - k))
        glass += white * 0.48 * bell(s + 2, 1.6) * (0.66 + 0.38 * light)
        glass += white * 0.29 * bell(s + 5, 4.1) * light
        glass = blend(glass, white, 0.17 * clamp((0.34 - k + 0.10 * side + Double(i) * 0.037) * 80))
        c = blend(c, glass, 0.5 - s)
    }
    let a = clamp(edge + 0.5)
    return (c * a, a + (1 - a) * shadow)
}
let target = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
let n = 1024
let profile = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: profile,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let dst = ctx.data!.assumingMemoryBound(to: UInt8.self)
for j in 0..<n {
    for i in 0..<n {
        let (color, alpha) = pixel(Double(i) + 0.5, Double(j) + 0.5)
        let k = (j * n + i) * 4
        for index in 0..<3 { dst[k + index] = UInt8(255 * clamp(min(alpha, color[index]))) }
        dst[k + 3] = UInt8(255 * clamp(alpha))
    }
}
let original = ctx.makeImage()!
for base in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let side = scale * base
        let resized = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: profile,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        resized.interpolationQuality = .high
        resized.draw(original, in: CGRect(x: 0, y: 0, width: side, height: side))
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(base)x\(base)\(suffix).png"
        let rep = NSBitmapImageRep(cgImage: resized.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: target.appending(path: name))
    }
}
