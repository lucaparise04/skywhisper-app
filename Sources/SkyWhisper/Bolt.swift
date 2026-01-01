import SwiftUI
import AppKit
import SkyWhisperPlatform

/// El rayo de Scalas AI: cuadrilátero cruzado T-L-R-B con trazo de extremos redondos (medido sobre el logo, 98,8 % de coincidencia;
/// solo se escala, nunca se rota ni se deforma). Origen: `BOLT` de `design/d0-direcciones/direcciones.html`.
/// La geometría del rayo vive en `SkyWhisperPlatform` (la comparten el dibujo de la píldora y los iconos de la barra, que se miden en pruebas).
typealias BoltGeometry = SkyWhisperPlatform.BoltGeometry

/// El rayo como forma de SwiftUI. Ajusta su ALTO al del marco y lo centra; el grosor del trazo es `strokeWidth(forHeight:)`.
struct BoltShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.height / BoltGeometry.size.height
        let dx = rect.midX - BoltGeometry.size.width * s / 2
        let p = BoltGeometry.points.map { CGPoint(x: dx + $0.x * s, y: rect.minY + $0.y * s) }
        var path = Path()
        path.move(to: p[0]); path.addLine(to: p[1]); path.addLine(to: p[2]); path.addLine(to: p[3]); path.closeSubpath()
        return path
    }
    static func strokeWidth(forHeight h: CGFloat) -> CGFloat { BoltGeometry.strokeWidth * h / BoltGeometry.size.height }
}

/// Rayo de color de la píldora: degradado vertical; al procesar, un tramo recorre el contorno sobre el rayo atenuado.
struct MiniBolt: View {
    let height: CGFloat
    let colors: [Color]
    var processing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let style = StrokeStyle(lineWidth: BoltShape.strokeWidth(forHeight: height), lineCap: .round, lineJoin: .round)
        let grad = LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
        ZStack {
            BoltShape().stroke(grad, style: style).opacity(processing ? 0.3 : 1)
                .shadow(color: (colors.last ?? .clear).opacity(processing ? 0 : 0.42), radius: height * 0.12, y: height * 0.1)
            // Vidrio: núcleo de luz blanco al 34 % (NOTAS.md, «Rayo de vidrio»).
            BoltShape().stroke(Color.white.opacity(processing ? 0.1 : 0.34), style: StrokeStyle(lineWidth: style.lineWidth * 0.34, lineCap: .round, lineJoin: .round))
            if processing {
                if reduceMotion {
                    BoltShape().trim(from: 0, to: 0.26).stroke(grad, style: style)
                } else {
                    TimelineView(.animation) { ctx in
                        let s = ctx.date.timeIntervalSinceReferenceDate / 1.4
                        let a = s - s.rounded(.down), len = 0.26
                        ZStack {
                            BoltShape().trim(from: a, to: min(1, a + len)).stroke(grad, style: style)
                            if a + len > 1 { BoltShape().trim(from: 0, to: a + len - 1).stroke(grad, style: style) }
                        }
                    }
                }
            }
        }
        .frame(width: height * BoltGeometry.aspect, height: height)
    }
}
