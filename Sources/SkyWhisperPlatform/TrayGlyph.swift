import AppKit
import SkyWhisperCore

/// El rayo de Scalas AI: cuadrilátero cruzado T-L-R-B con trazo de extremos redondos (medido sobre el logo, 98,8 % de coincidencia;
/// solo se escala, nunca se rota ni se deforma). Origen: `BOLT` de `design/d0-direcciones/direcciones.html`.
/// Vive en Platform (F3b · 6.5) para que los iconos de la barra se midan en `swift test`; la app lo usa por un `typealias`.
public enum BoltGeometry {
    public static let top = CGPoint(x: 156.75, y: 18.59), left = CGPoint(x: 17.16, y: 166.0)
    public static let right = CGPoint(x: 189.06, y: 166.0), bottom = CGPoint(x: 44.53, y: 292.47)
    public static let radius: CGFloat = 17.78
    public static let origin = CGPoint(x: left.x - radius, y: top.y - radius)
    public static let size = CGSize(width: (right.x + radius) - (left.x - radius), height: (bottom.y + radius) - (top.y - radius))
    public static var strokeWidth: CGFloat { 2 * radius }
    public static var aspect: CGFloat { size.width / size.height }

    /// Los cuatro vértices en el sistema del rayo (origen arriba a la izquierda, ya con el margen del trazo).
    public static var points: [CGPoint] { [top, left, right, bottom].map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) } }
}

/// Iconos de la barra de menús: plantillas monocromas (negro sobre transparente) de 18 pt de alto. Cinco estados (F3b · 6.5):
/// listo (rayo), grabando (píldora con barras), transcribiendo (rayo con un tramo que recorre el contorno), error (rayo con un triángulo de aviso)
/// y «último dictado insertado» (rayo con un círculo con ✓). Cada uno se reconoce por la silueta, sin leer ningún texto.
public enum BarGlyph {
    public enum Kind {
        case idle, recording, processing(phase: Double), error, inserted
        /// Los cinco estados con una fase fija para el de transcribir (la que se compara en las pruebas).
        public static let all: [Kind] = [.idle, .recording, .processing(phase: 0.3), .error, .inserted]
        public var name: String {
            switch self { case .idle: return "listo"; case .recording: return "grabando"; case .processing: return "transcribiendo"
            case .error: return "error"; case .inserted: return "insertado" }
        }
    }
    public static let height: CGFloat = 18
    /// Ancho de los iconos con insignia: el rayo más el hueco de la insignia, sin pasar de los 24 pt del hueco de la barra.
    static let badgedWidth: CGFloat = 18

    public static func image(_ kind: Kind, attention: Bool = false) -> NSImage {
        let h = height
        switch kind {
        case .idle, .processing, .error, .inserted:
            let boltW = (h * BoltGeometry.aspect * 100).rounded() / 100
            var badged = false
            switch kind { case .error, .inserted: badged = true; default: break }
            let w = badged ? badgedWidth : boltW
            let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
                let path = boltPath(height: h)
                if badged { path.transform(using: AffineTransform(translationByX: (w - boltW) / 2, byY: 0)) }      // el rayo queda donde estaba en «listo»: el icono no salta
                path.lineWidth = BoltGeometry.strokeWidth * h / BoltGeometry.size.height; path.lineJoinStyle = .round; path.lineCapStyle = .round
                NSColor.black.setStroke()
                if case .processing(let phase) = kind {
                    NSColor.black.withAlphaComponent(0.32).setStroke(); path.stroke()
                    NSColor.black.setStroke()
                    let total = pathLength(), run = 0.24 * total
                    path.setLineDash([run, total - run], count: 2, phase: -phase.truncatingRemainder(dividingBy: 1) * total)
                    path.stroke()
                } else { path.stroke() }
                switch kind {
                case .error: drawBadge(in: NSRect(x: 0, y: 0, width: w, height: h), triangle: true)
                case .inserted: drawBadge(in: NSRect(x: 0, y: 0, width: w, height: h), triangle: false)
                default: if attention { drawAttention(in: NSRect(x: 0, y: 0, width: w, height: h)) }
                }
                return true
            }
            img.isTemplate = true
            img.accessibilityDescription = description(kind)
            return img
        case .recording:
            // Mini píldora sólida con el rayo y tres barras de nivel caladas (transparentes).
            // 22 pt de ancho como máximo: el hueco de la barra mide 24 (StatusController.barLength).
            let W: CGFloat = 22, H: CGFloat = 16, bh: CGFloat = 10.2, bs = bh / BoltGeometry.size.height
            let img = NSImage(size: NSSize(width: W, height: H), flipped: true) { _ in
                NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: W, height: H), xRadius: H / 2, yRadius: H / 2).fill()
                NSGraphicsContext.current?.compositingOperation = .clear
                let path = boltPath(height: bh)
                path.transform(using: AffineTransform(translationByX: 3.6, byY: (H - bh) / 2))
                path.lineWidth = BoltGeometry.strokeWidth * bs; path.lineJoinStyle = .round
                path.stroke()
                for (x, b) in [(12.2, 4.4), (15.2, 8.2), (18.2, 5.6)] as [(CGFloat, CGFloat)] {
                    NSBezierPath(roundedRect: NSRect(x: x, y: (H - b) / 2, width: 1.8, height: b), xRadius: 0.9, yRadius: 0.9).fill()
                }
                return true
            }
            img.isTemplate = true; img.accessibilityDescription = description(kind)
            return img
        }
    }

    /// Lo que lee VoiceOver y el tooltip del botón de la barra.
    public static func description(_ kind: Kind) -> String {
        switch kind {
        case .idle: return "SkyWhisper"
        case .recording: return L("platform.tray.recording")
        case .processing: return L("platform.tray.processing")
        case .error: return L("platform.tray.error")
        case .inserted: return L("platform.tray.inserted")
        }
    }

    /// Contorno del rayo en un sistema con y hacia abajo, ajustado al alto `height`.
    private static func boltPath(height: CGFloat) -> NSBezierPath {
        let s = height / BoltGeometry.size.height, p = BoltGeometry.points.map { CGPoint(x: $0.x * s, y: $0.y * s) }
        let path = NSBezierPath()
        path.move(to: p[0]); path.line(to: p[1]); path.line(to: p[2]); path.line(to: p[3]); path.close()
        return path
    }
    private static func pathLength() -> CGFloat {
        let k = height / BoltGeometry.size.height, p = BoltGeometry.points
        return (0..<p.count).reduce(0) { acc, i in
            let q = p[(i + 1) % p.count]; return acc + hypot(q.x - p[i].x, q.y - p[i].y) * k
        }
    }
    /// Falta un permiso: punto de aviso arriba a la izquierda, donde el rayo no tiene trazo (abajo a la derecha mordía la punta), con un
    /// anillo calado para que se lea. El dibujo va con el eje y hacia abajo (`flipped: true`): arriba es `minY`.
    private static func drawAttention(in r: NSRect) {
        let c = NSPoint(x: r.minX + 2.2, y: r.minY + 2.2)
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(ovalIn: NSRect(x: c.x - 3.2, y: c.y - 3.2, width: 6.4, height: 6.4)).fill()
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 2.0, y: c.y - 2.0, width: 4.0, height: 4.0)).fill()
    }

    /// Insignia abajo a la derecha (donde el rayo no tiene trazo): un triángulo con «!» calado (error) o un círculo con ✓ calado (insertado).
    /// Va rodeada de un anillo calado para separarse del rayo. Eje y hacia abajo.
    private static func drawBadge(in r: NSRect, triangle: Bool) {
        let c = NSPoint(x: r.maxX - 4.9, y: r.maxY - 4.9), rad: CGFloat = 4.4
        let shape: () -> NSBezierPath = {
            if triangle {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: c.x, y: c.y - rad)); p.line(to: NSPoint(x: c.x + rad * 0.98, y: c.y + rad * 0.85))
                p.line(to: NSPoint(x: c.x - rad * 0.98, y: c.y + rad * 0.85)); p.close()
                p.lineJoinStyle = .round; return p
            }
            return NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
        }
        // anillo calado alrededor
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        let ring = shape(); ring.lineWidth = 3.0; ring.stroke(); ring.fill()
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor.black.setFill(); NSColor.black.setStroke()
        let body = shape(); body.fill(); body.lineWidth = 0.8; body.stroke()
        // símbolo calado dentro
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        let mark = NSBezierPath(); mark.lineCapStyle = .round; mark.lineJoinStyle = .round
        if triangle {
            mark.lineWidth = 1.3
            mark.move(to: NSPoint(x: c.x, y: c.y - 1.7)); mark.line(to: NSPoint(x: c.x, y: c.y + 0.9)); mark.stroke()
            NSBezierPath(ovalIn: NSRect(x: c.x - 0.7, y: c.y + 1.7, width: 1.4, height: 1.4)).fill()
        } else {
            mark.lineWidth = 1.5
            mark.move(to: NSPoint(x: c.x - 2.0, y: c.y + 0.1)); mark.line(to: NSPoint(x: c.x - 0.5, y: c.y + 1.7)); mark.line(to: NSPoint(x: c.x + 2.2, y: c.y - 1.6)); mark.stroke()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}

/// Mide en píxeles cuánto se distinguen dos iconos de la barra (F3b · 6.5): los dibuja como los pinta la barra (plantilla teñida de negro sobre
/// claro y de blanco sobre oscuro) en el hueco real de 24 × 24 pt y cuenta los píxeles cuyo brillo cambia.
public enum TrayGlyphCompare {
    /// El mínimo que se pide por par, en píxeles a 4× (16 px = 1 pt²; 200 px ≈ 12 pt², medido el mínimo real en 831).
    public static let minDifferingPixels = 200
    public static let scale = 4

    /// Brillo (0…1) de cada píxel de `image` sobre su fondo, en el hueco de la barra, claro u oscuro.
    public static func luminance(of image: NSImage, dark: Bool, scale: Int = TrayGlyphCompare.scale) -> [Float] {
        let w = 24 * scale, h = 24 * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return [] }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        let bg = dark ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1) : NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1)
        bg.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        let k = CGFloat(scale)
        let r = NSRect(x: (24 - image.size.width) / 2 * k, y: (24 - image.size.height) / 2 * k, width: image.size.width * k, height: image.size.height * k)
        let tint = dark ? NSColor.white : NSColor.black
        let tinted = NSImage(size: r.size, flipped: false) { rect in image.draw(in: rect); tint.setFill(); rect.fill(using: .sourceIn); return true }
        tinted.draw(in: r)
        NSGraphicsContext.restoreGraphicsState()
        var out = [Float](repeating: 0, count: w * h)
        guard let data = rep.bitmapData else { return out }
        for y in 0..<h { for x in 0..<w {
            let o = y * rep.bytesPerRow + x * 4
            out[y * w + x] = (0.299 * Float(data[o]) + 0.587 * Float(data[o + 1]) + 0.114 * Float(data[o + 2])) / 255
        } }
        return out
    }

    /// Píxeles cuyo brillo difiere en más de `0,25` entre los dos iconos.
    public static func differingPixels(_ a: NSImage, _ b: NSImage, dark: Bool) -> Int {
        let la = luminance(of: a, dark: dark), lb = luminance(of: b, dark: dark)
        guard la.count == lb.count, !la.isEmpty else { return 0 }
        var n = 0
        for i in 0..<la.count where abs(la[i] - lb[i]) > 0.25 { n += 1 }
        return n
    }
}
