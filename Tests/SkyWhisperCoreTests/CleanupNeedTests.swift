import XCTest
@testable import SkyWhisperCore

final class CleanupNeedTests: XCTestCase {
    func testFillersAndRepeatsNeedTheModel() {
        for t in ["Eh, mañana voy al mercado.", "Tengo que, tengo que enviar el informe.", "La reunión, o sea, es el jueves.", "Mmm no sé.", "Bueno, vamos a empezar.",
                  "Cioè, non lo so.", "I mean, it works.", "Quiero quiero ir.", "Y después… no, nada.", "Uhm, ok."] {
            XCTAssertTrue(CleanupNeed.isNeeded(t), t)
        }
    }
    func testCleanTextSkipsIt() {
        for t in ["Hola", "Revisa la propuesta y quita la parte de soporte.", "¿Qué nombre le podemos poner?", "Este informe es bueno y vale la pena.", "El lehman está cerrado.",
                  "Manda el correo a las 10.30 y el otro a las 11.", "Va bene, ci vediamo domani.", "We moved the database last night.", "Comma y como, casa y casas."] {
            XCTAssertFalse(CleanupNeed.isNeeded(t), t)
        }
    }
}
