import Foundation
import Combine

/// Textos de las filas de privacidad de Ajustes del catálogo de idiomas (`Privacy.strings`).
public enum PrivacyTexts {
    public static var privateTitle: String { L("privacy.private.title") }
    public static var privateHelp: String { L("privacy.private.help") }
    public static var contextTitle: String { L("privacy.context.title") }
    public static var contextHelp: String { L("privacy.context.help") }
}

/// Las dos filas de privacidad de Ajustes. Escribe solo por `SettingsAccess`; el siguiente dictado ya usa el valor nuevo.
public final class PrivacyModel: ObservableObject {
    @Published public private(set) var privateMode: Bool
    @Published public private(set) var readContext: Bool
    @Published public private(set) var saveFailed = false
    private let settings: SettingsAccess

    public init(settings: SettingsAccess) {
        self.settings = settings
        privateMode = settings.read().privateMode; readContext = settings.read().readAppContext
    }

    public func reload() { privateMode = settings.read().privateMode; readContext = settings.read().readAppContext }

    public func setPrivateMode(_ on: Bool) {
        do { try settings.update { $0.privateMode = on }; privateMode = on; saveFailed = false } catch { saveFailed = true }
    }

    public func setReadContext(_ on: Bool) {
        do { try settings.update { $0.readAppContext = on }; readContext = on; saveFailed = false } catch { saveFailed = true }
    }
}
