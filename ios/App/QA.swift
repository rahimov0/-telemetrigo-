import Foundation

/// Simülatör denetimi için açılış bayrakları (yalnızca CI'daki QA iş akışı kullanır; normal açılışta hiçbiri yoktur)
enum QA {
    static let args = ProcessInfo.processInfo.arguments
    static func has(_ a: String) -> Bool { args.contains(a) }
    /// "-qaTab 2" gibi değerli bayraklar
    static func value(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

/// JSON'a güvenli çevirme: geçersiz tür ya da NaN/sonsuz sayı varsa çökmek yerine nil döner
/// (JSONSerialization bu durumda Swift hatası değil Objective-C istisnası atar ve uygulamayı kapatır).
func safeJSON(_ o: Any) -> Data? {
    guard JSONSerialization.isValidJSONObject(o) else { return nil }
    return try? JSONSerialization.data(withJSONObject: o)
}
