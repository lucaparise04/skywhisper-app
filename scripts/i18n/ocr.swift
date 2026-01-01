// OCR local (Vision, sin red) de uno o más PNG para `scripts/i18n/pantallas.sh`: imprime una línea por texto reconocido, con su caja.
// Uso: ocr <imagen.png>…     Salida:  #<archivo>  y luego  x0 y0 x1 y1<TAB>texto   (coordenadas normalizadas 0–1, origen abajo a la izquierda)
import AppKit
import Vision

for path in CommandLine.arguments.dropFirst() {
    guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("#\(path)\tERROR: no se lee"); continue }
    print("#\(path)")
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = false          // sin corrección: lo que se lee es lo que está pintado (las frases cortadas no se «completan»)
    req.recognitionLanguages = ["es-ES", "it-IT", "en-US"]
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    do { try handler.perform([req]) } catch { print("ERROR: \(error)"); continue }
    for o in (req.results ?? []) {
        guard let t = o.topCandidates(1).first else { continue }
        let b = o.boundingBox
        print(String(format: "%.3f %.3f %.3f %.3f\t%@", b.minX, b.minY, b.maxX, b.maxY, t.string.replacingOccurrences(of: "\n", with: " ")))
    }
}
