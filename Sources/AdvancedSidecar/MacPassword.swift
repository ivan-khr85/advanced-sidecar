import Foundation
import OpenDirectory
import PrivateAPI
import Security

/// The password of this Mac's user, together with the only iPad that may use it. The login keychain keeps both,
/// and macOS gives them to no other app without asking.
struct MacPassword: Codable, Equatable {
    /// The hardware ID of the iPad.
    let iPad: String
    let value: String

    /// Keychain Access shows the item under this name.
    static let service = Bundle.main.bundleIdentifier ?? "AdvancedSidecar"
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: NSUserName()]
    }

    /// Doesn't ask for the password itself, so it also finds one that another build has saved and this one can't read.
    static var isInKeychain: Bool {
        SecItemCopyMatching(item as CFDictionary, nil) != errSecItemNotFound
    }

    /// Nil also when macOS would have to ask the user first, because nobody can answer behind the lock screen.
    static var saved: MacPassword? {
        KeychainNeverAsks()
        var data: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess, let data = data as? Data else { return nil }
        return try? JSONDecoder().decode(MacPassword.self, from: data)
    }

    /// SecItemDelete refuses to delete what another build of the app has saved, and this tool of macOS doesn't.
    static func forget() {
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/bin/security")
        tool.arguments = ["delete-generic-password", "-s", service, "-a", NSUserName()]
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return }
        tool.waitUntilExit()
    }

    func save() throws {
        Self.forget()
        let data = try JSONEncoder().encode(self)
        let status = SecItemAdd(Self.item.merging([kSecValueData: data]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    /// False only when macOS says that the password is wrong, not when it can't tell.
    nonisolated func isAccepted() async -> Bool {
        do {
            let node = try ODNode(session: .default(), type: ODNodeType(kODNodeTypeAuthentication))
            try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil).verifyPassword(value)
            return true
        } catch {
            return (error as NSError).code != Int(kODErrorCredentialsInvalid.rawValue)
        }
    }
}
