import SwiftUI
import AppKit
import SkyWhisperCore
import SkyWhisperPlatform

/// Estado visible de la píldora.
final class PillModel: ObservableObject {
    @Published var state: DictationState = .idle
    @Published var levels: [Float] = Array(repeating: 0, count: Theme.barCount)
    @Published var missingPermissions: String?
    /// Instante en que empezó la escucha (para el reloj) y palabras del último dictado (para «Pegado · N palabras»).
    @Published var listeningSince = Date()
    @Published var words: Int?
    /// F3b (5.7): palabras por minuto del último dictado (`nil` si no hay cifra fiable).
    @Published var wpm: Int?
    /// «Aprendí «…»»: un aviso corto con la píldora en reposo. Nunca mientras se dicta.
    /// Una nota junto al estado (queda un minuto, reiniciando el motor, se perdió el micrófono…).
    @Published var notice: String?

    func push(level: Float) {
        var l = levels; l.removeFirst(); l.append(level); levels = l
    }
}

/// Icono de trazo de 24×24 del prototipo (Lucide, ISC): círculo con ✓ o con «!».
private struct RingGlyph: Shape {
    let check: Bool
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.addEllipse(in: CGRect(x: rect.minX + 2.5 * s, y: rect.minY + 2.5 * s, width: 19 * s, height: 19 * s))
        if check {
            path.move(to: p(7.8, 12.3)); path.addLine(to: p(10.6, 15.1)); path.addLine(to: p(16.2, 9.3))
        } else {
            path.move(to: p(12, 7.5)); path.addLine(to: p(12, 12.7))
            path.move(to: p(12, 16.4)); path.addLine(to: p(12, 16.41))
        }
        return path
    }
}

struct PillView: View {
    @ObservedObject var model: PillModel
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }

    var body: some View {
        HStack(spacing: 12) { content }
            .font(.system(size: Theme.textSize, weight: .semibold))
            .foregroundStyle(Theme.text(dark))
            .padding(.leading, 15).padding(.trailing, 18)
            .frame(height: Theme.pillHeight)
            .background(Capsule().fill(.ultraThinMaterial))
            .background(Capsule().fill(Theme.glass(dark)))
            .overlay(Capsule().strokeBorder(Theme.pillLine(dark), lineWidth: 1))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [Theme.pillHighlight(dark), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
            .overlay(Capsule().stroke(Theme.pillHairline(dark), lineWidth: 0.5).padding(-0.25))
            .fixedSize()
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .idle:
            if let n = model.notice {
                ring(check: true, color: Theme.ok(dark))
                Text(L("pill.learned")).fixedSize()
                secondary(n)
            }
        case .listening(let handsFree):
            MiniBolt(height: 18, colors: Theme.miniBoltStops(dark))
            wave
            clock
            if let n = model.notice { secondary(n) }
            else if handsFree { secondary(L("pill.handsFree")) }
        case .processing:
            MiniBolt(height: 18, colors: Theme.miniBoltStops(dark), processing: true)
            Text(L("pill.transcribing"))
            if let n = model.notice { secondary(n) }
        case .pasted:
            ring(check: true, color: Theme.ok(dark))
            Text(L("pill.pastedWord"))
            if let n = model.words { secondary(PillTexts.pasted(words: n, wpm: model.wpm)) }
        case .clipboardChanged:
            ring(check: true, color: Theme.ok(dark))
            Text(L("pill.pastedWord"))
            secondary(L("pill.clipboardChanged"))
        case .noSpeech:
            ring(check: false, color: Theme.error(dark))
            Text(L("pill.noSpeech"))
            secondary(L("pill.checkMic"))
        case .secureInput:
            ring(check: false, color: Theme.error(dark))
            Text(L("pill.secureField"))
            secondary(L("pill.notPasted"))
        case .error(let m):
            ring(check: false, color: Theme.error(dark))
            Text(m)
        }
    }

    private func secondary(_ t: String) -> some View {
        Text(t).fontWeight(.regular).foregroundStyle(Theme.secondary(dark))
    }
    private func ring(check: Bool, color: Color) -> some View {
        RingGlyph(check: check).stroke(color, style: StrokeStyle(lineWidth: 2.2 * 20 / 24, lineCap: .round, lineJoin: .round)).frame(width: 20, height: 20)
    }

    /// Reloj `m:ss` desde que empezó la escucha.
    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(model.listeningSince)))
            Text(String(format: "%d:%02d", s / 60, s % 60))
                .fontWeight(.medium).monospacedDigit().foregroundStyle(Theme.secondary(dark))
                .frame(minWidth: 30, alignment: .trailing)
        }
    }

    private var wave: some View {
        HStack(spacing: Theme.barGap) {
            ForEach(0..<Theme.barCount, id: \.self) { i in
                Capsule().fill(Theme.waveColor(dark, index: i, of: Theme.barCount))
                    .frame(width: Theme.barWidth, height: barHeight(i))
            }
        }
        .frame(height: 30)
    }

    /// Altura de la barra `i`: nivel de audio con forma de campana (más alto en el centro), como el prototipo.
    private func barHeight(_ i: Int) -> CGFloat {
        CGFloat(WaveShape.barHeight(level: model.levels[i], index: i, count: Theme.barCount))      // F3b (5.7): la cuenta vive en Core para medirla
    }
}

/// Ventana de la píldora: un `NSPanel` que NO activa la app ni roba el foco (si no, el pegado iría a otro sitio).
final class PillController {
    private let model: PillModel
    private var panel: NSPanel
    private(set) var rebuilds = 0
    private var rebuildsThisShow = 0
    private var watch: Timer?
    /// Avisa de cada recolocación (dx, dy): va al registro.
    var onMisplaced: ((Int, Int) -> Void)?
    /// Dónde está la ventana **según macOS** (no según AppKit); sustituible en las pruebas.
    var realOrigin: (Int) -> CGPoint? = PillController.serverOrigin
    private var hideWork: DispatchWorkItem?
    private(set) var isVisible = false
    var frame: NSRect { panel.frame }
    var contentView: NSView? { panel.contentView }

    init(model: PillModel) {
        self.model = model
        panel = PillController.makePanel(model)
        DispatchQueue.main.async { [weak self] in self?.prewarm() }
    }

    private static func makePanel(_ model: PillModel) -> NSPanel {
        let host = NSHostingView(rootView: PillView(model: model))
        let panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 70),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        PillWindowPolicy.current.apply(to: panel)
        panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        return panel
    }

    /// Posición real de la ventana (coordenadas de CoreGraphics: origen arriba a la izquierda de la pantalla principal).
    static func serverOrigin(_ number: Int) -> CGPoint? {
        guard number > 0, let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]],
              let b = l.first?[kCGWindowBounds as String] as? [String: Any], let x = b["X"] as? Double, let y = b["Y"] as? Double else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// 16-dic: macOS dejó la píldora en x = 4136 (pantalla de 1920) mientras AppKit decía 860, y el usuario no la veía. `setFrameOrigin` no la mueve,
    /// porque AppKit cree que ya está ahí. Si la posición real no es la pedida, se tira la ventana y se hace otra.
    private func fixIfMisplaced() {
        guard isVisible, rebuildsThisShow < 6, let real = realOrigin(panel.windowNumber), let main = NSScreen.screens.first else { return }
        let want = CGPoint(x: panel.frame.minX, y: main.frame.maxY - panel.frame.maxY)
        guard abs(real.x - want.x) > 2 || abs(real.y - want.y) > 2 else { return }
        if PillWindowPolicy.current.reshowWhenMisplaced && rebuildsThisShow == 0 {
            let frame = panel.frame; panel.orderOut(nil); panel.setFrame(frame, display: true); panel.orderFrontRegardless()
            rebuilds += 1; rebuildsThisShow += 1; onMisplaced?(Int(real.x - want.x), Int(real.y - want.y)); return
        }
        let old = panel, frame = panel.frame
        panel = PillController.makePanel(model); rebuilds += 1; rebuildsThisShow += 1
        panel.setFrame(frame, display: true); panel.orderFrontRegardless(); old.orderOut(nil)
        onMisplaced?(Int(real.x - want.x), Int(real.y - want.y))
    }

    /// El primer `orderFront` paga la creación de la ventana, el diseño de SwiftUI y el material de vidrio (medido: 230 ms frente a ~50 ms).
    /// Se paga aquí, una vez, con la ventana transparente y fuera de pantalla de cara al usuario.
    private func prewarm() {
        guard !isVisible else { return }
        panel.alphaValue = 0; show(); panel.displayIfNeeded()
        if !isVisible { return }
        hide(); panel.alphaValue = 1
    }

    /// «Aprendí «palabra»» unos segundos, sin robar el foco. Si se está dictando (o transcribiendo) no sale: ni se guarda para después.
    func showNotice(words: [String], seconds: TimeInterval = 4) {
        switch model.state {
        case .listening, .processing: return
        default: break
        }
        guard let first = words.first else { return }
        hideWork?.cancel()
        let shown = first.count > 26 ? String(first.prefix(25)) + "…" : first
        model.notice = words.count > 1 ? L("pill.more", shown, words.count - 1) : "«\(shown)»"
        model.state = .idle
        show(); scheduleHide(seconds)
    }

    func update(_ state: DictationState) {
        hideWork?.cancel()
        if case .listening = state {
            if case .listening = model.state {} else { model.listeningSince = Date(); model.words = nil; model.wpm = nil; model.notice = nil }
        }
        switch state {
        case .listening, .processing: break
        default: model.notice = nil               // una nota (límite, reinicio del motor) vale mientras dura la grabación o el proceso
        }
        model.state = state
        switch state {
        case .idle: hide()
        case .listening, .processing: show()
        case .pasted, .clipboardChanged: show(); scheduleHide(1.2)
        case .noSpeech: show(); scheduleHide(2.0)
        case .secureInput, .error: show(); scheduleHide(3.5)
        }
    }

    private func scheduleHide(_ s: TimeInterval) {
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// Tamaño y sitio: abajo, centrada. SwiftUI da su ancho final un instante después de cambiar de estado, así que se repite mientras se ve.
    private func place() {
        guard let host = panel.contentView as? NSHostingView<PillView>, let screen = NSScreen.main else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let want = NSRect(x: (screen.frame.midX - size.width / 2).rounded(), y: screen.visibleFrame.minY + 48, width: size.width, height: size.height)
        if abs(panel.frame.minX - want.minX) > 1 || abs(panel.frame.width - want.width) > 1 || abs(panel.frame.minY - want.minY) > 1 { panel.setFrame(want, display: true) }
    }

    private func show() {
        if PillWindowPolicy.current.freshPanelOnShow && !isVisible {
            let old = panel; panel = PillController.makePanel(model); old.orderOut(nil)
        }
        place()
        panel.orderFrontRegardless()      // sin activar la app
        isVisible = true
        rebuildsThisShow = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.place(); self?.fixIfMisplaced() }     // antes, macOS aún no la ha colocado
        // Un cambio de escritorio mientras se ve también la mueve: se mira cada 0,3 s hasta que se oculta.
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.place(); self?.fixIfMisplaced() }
    }

    private func hide() { watch?.invalidate(); watch = nil; panel.orderOut(nil); isVisible = false }
}

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
