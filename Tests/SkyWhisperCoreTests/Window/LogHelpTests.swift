import XCTest
@testable import SkyWhisperCore

/// La ayuda emergente de la frase de Registros debe estar en la VISTA, no solo en el modelo. `LogRowsTests` comprueba que
/// `messageHelp(e) == e.message`, pero si `LogView` dejara de llamar a `.help(model.messageHelp(e))` nada avisaría. Esta prueba lee el código de la vista.
final class LogHelpTests: XCTestCase {
    private func logViewSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/SkyWhisper/LogView.swift"), encoding: .utf8)
    }

    func testTheMessageTextInTheLogViewCarriesItsFullPhraseHelp() throws {
        let src = try logViewSource()
        let start = try XCTUnwrap(src.range(of: "Text(e.message)"), "LogView ya no pinta la frase con Text(e.message): actualiza esta prueba")
        // Lo que sigue al texto hasta el siguiente `Text(` (la columna de datos) debe llevar su ayuda con la frase entera.
        let rest = src[start.upperBound...]
        let end = rest.range(of: "Text(")?.lowerBound ?? rest.endIndex
        XCTAssertTrue(rest[..<end].contains(".help(model.messageHelp(e))"), "la frase de Registros perdió su .help(model.messageHelp(e)): cortada en la columna, no se podría leer entera")
    }
}
