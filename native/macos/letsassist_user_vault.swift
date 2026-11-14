// User-session storage only. This is deliberately independent of any future
// machine/service store. New stores use the Secure Enclave when available;
// otherwise a user Keychain item protects the private key. Existing hardware
// stores never downgrade after a decryption or permission error. The opaque blob is
// usable only by the creating Secure Enclave; it is NOT an app access-control ACL.
import Foundation
import CryptoKit
import Security
import LocalAuthentication
import Darwin

enum VaultError: Error { case invalid, io, protection, unavailable }
private let domain = Data("LetsAssist user vault v1".utf8)
private let sectionName = "macosUserSecrets"
private let maximumFile = 1024 * 1024
private let processLock = NSLock()
private var keychainInteractionAllowed = true
private var keychainKeys: [String: P256.KeyAgreement.PrivateKey] = [:]
#if LETSASSIST_TEST_ACCESS
private var forceKeychain = false
#endif
private var hasSecureEnclave: Bool {
    #if LETSASSIST_TEST_ACCESS
    if forceKeychain { return false }
    #endif
    return SecureEnclave.isAvailable
}
@_cdecl("la_user_vault_hardware_available")
public func hardwareAvailable() -> Int32 { hasSecureEnclave ? 1 : 0 }

private struct Envelope: Codable {
    var version: Int
    var scope: String
    var enclave: Data
    var peer: Data
    var salt: Data
    var master: Data
    var records: [String: Data]
    var authentication: Data
}

private func context() -> LAContext {
    let result = LAContext()
    // A locked/unavailable user store fails closed. Never display authentication
    // UI from background rendezvous or make process-global Keychain UI changes.
    result.interactionNotAllowed = true
    return result
}
private func appendPart(_ value: Data, to output: inout Data) {
    var count = UInt64(value.count).bigEndian
    withUnsafeBytes(of: &count) { output.append(contentsOf: $0) }
    output.append(value)
}
private func header(_ envelope: Envelope) -> Data {
    var data = domain
    for value in [Data(String(envelope.version).utf8), Data(envelope.scope.utf8),
                  envelope.enclave, envelope.peer, envelope.salt] {
        appendPart(value, to: &data)
    }
    return data
}
private func manifest(_ envelope: Envelope) -> Data {
    var data = header(envelope)
    appendPart(envelope.master, to: &data)
    for name in envelope.records.keys.sorted() {
        appendPart(Data(name.utf8), to: &data)
        appendPart(envelope.records[name]!, to: &data)
    }
    return data
}
private func subkey(_ master: SymmetricKey, _ label: String) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: domain,
                          info: Data(label.utf8), outputByteCount: 32)
}
private func authenticate(_ envelope: inout Envelope, _ master: SymmetricKey) {
    envelope.authentication = Data(HMAC<SHA256>.authenticationCode(
        for: manifest(envelope), using: subkey(master, "manifest")))
}
#if LETSASSIST_TEST_ACCESS
private func newEnvelope() throws -> (Envelope, SymmetricKey) {
    guard SecureEnclave.isAvailable else { throw VaultError.unavailable }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(nil,
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage], &error)
        else { throw VaultError.protection }
    let hardware = try SecureEnclave.P256.KeyAgreement.PrivateKey(
        accessControl: access, authenticationContext: context())
    let ephemeral = P256.KeyAgreement.PrivateKey()
    let master = SymmetricKey(size: .bits256)
    var salt = Data(count: 32)
    let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
    guard status == errSecSuccess else { throw VaultError.protection }
    var envelope = Envelope(version: 1, scope: "user", enclave: hardware.dataRepresentation,
        peer: ephemeral.publicKey.x963Representation, salt: salt, master: Data(),
        records: [:], authentication: Data())
    let wrapping = try hardware.sharedSecretFromKeyAgreement(with: ephemeral.publicKey)
        .hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                sharedInfo: domain, outputByteCount: 32)
    envelope.master = try master.withUnsafeBytes {
        try AES.GCM.seal($0, using: wrapping, authenticating: header(envelope)).combined!
    }
    authenticate(&envelope, master)
    return (envelope, master)
}
#endif
private func unlock(_ envelope: Envelope) throws -> SymmetricKey {
    guard envelope.version == 1, envelope.scope == "user", envelope.salt.count == 32,
          envelope.peer.count == 65, (1...8192).contains(envelope.enclave.count),
          envelope.master.count == 60, envelope.authentication.count == 32,
          envelope.records.count <= 256,
          envelope.records.allSatisfy({ validName($0.key) && (28...16412).contains($0.value.count) })
        else { throw VaultError.invalid }
    guard SecureEnclave.isAvailable else { throw VaultError.unavailable }
    let hardware = try SecureEnclave.P256.KeyAgreement.PrivateKey(
        dataRepresentation: envelope.enclave, authenticationContext: context())
    let peer = try P256.KeyAgreement.PublicKey(x963Representation: envelope.peer)
    let wrapping = try hardware.sharedSecretFromKeyAgreement(with: peer)
        .hkdfDerivedSymmetricKey(using: SHA256.self, salt: envelope.salt,
                                sharedInfo: domain, outputByteCount: 32)
    var plain = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.master),
                                using: wrapping, authenticating: header(envelope))
    defer { plain.resetBytes(in: 0..<plain.count) }
    guard plain.count == 32 else { throw VaultError.invalid }
    let master = SymmetricKey(data: plain)
    guard HMAC<SHA256>.isValidAuthenticationCode(envelope.authentication,
        authenticating: manifest(envelope), using: subkey(master, "manifest"))
        else { throw VaultError.protection }
    return master
}
private func validName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 160 && name.utf8.allSatisfy {
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
        $0 == 45 || $0 == 46 || $0 == 95
    }
}

// Directory descriptors, O_NOFOLLOW and atomic rename keep readers away from
// partial writes and reject symlinks, special files and inherited extended ACLs.
private func check(_ fd: Int32, directory: Bool, privateMode: Bool = true) throws {
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_uid == geteuid(), (!privateMode || st.st_mode & 0o077 == 0),
          st.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
          directory || st.st_nlink == 1 else { throw VaultError.io }
    guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
        if errno == ENOENT { return } // no extended ACL attached
        throw VaultError.io
    }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t?
    guard acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry) == -1 else { throw VaultError.io }
}
private final class Files {
    let directory: Int32
    let lock: Int32
    let fileName: String
    init(_ path: String, create: Bool, legacy: Bool = false) throws {
        fileName = legacy ? "credentials.vault" : "settings.json"
        if create && mkdir(path, 0o700) != 0 && errno != EEXIST { throw VaultError.io }
        let d = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard d >= 0 else { throw VaultError.io }
        do {
            try check(d, directory: true, privateMode: legacy)
            if !legacy { guard fchmod(d, 0o700) == 0 else { throw VaultError.io } }
        } catch { close(d); throw error }
        let l = openat(d, legacy ? "vault.lock" : ".settings.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard l >= 0 else { close(d); throw VaultError.io }
        do {
            try check(l, directory: false)
            guard flock(l, LOCK_EX) == 0 else { throw VaultError.io }
        } catch { close(l); close(d); throw error }
        directory = d; lock = l
    }
    deinit { flock(lock, LOCK_UN); close(lock); close(directory) }
    func read(privateMode: Bool = true) throws -> Data? {
        let fd = openat(directory, fileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 { if errno == ENOENT { return nil }; throw VaultError.io }
        defer { close(fd) }
        try check(fd, directory: false, privateMode: privateMode)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 0, st.st_size <= maximumFile else { throw VaultError.invalid }
        var data = Data(count: Int(st.st_size))
        try data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.read(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw VaultError.io }
                offset += n
            }
            var tail: UInt8 = 0
            guard Darwin.read(fd, &tail, 1) == 0 else { throw VaultError.io }
        }
        return data
    }
    func write(_ data: Data) throws {
        guard data.count <= maximumFile else { throw VaultError.invalid }
        let temporary = ".settings-" + UUID().uuidString
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw VaultError.io }
        defer { close(fd); unlinkat(directory, temporary, 0) }
        try check(fd, directory: false)
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw VaultError.io }
                offset += n
            }
        }
        guard fsync(fd) == 0, renameat(directory, temporary, directory, fileName) == 0,
              fsync(directory) == 0 else { throw VaultError.io }
    }
}

private func root(_ pointer: UnsafePointer<CChar>?) throws -> String {
    if let pointer {
        guard strnlen(pointer, 4096) < 4096 else { throw VaultError.invalid }
        let path = String(cString: pointer)
        guard path.hasPrefix("/"), !path.contains("/../"), !path.hasSuffix("/..") else { throw VaultError.invalid }
        return path
    }
    // Production location is not selected by an environment variable. Service
    // code must use a separate backend; never reinterpret this as machine scope.
    return NSHomeDirectory() + "/Library/Application Support/LetsAssist"
}
private func recordName(_ pointer: UnsafePointer<CChar>?) throws -> String {
    guard let pointer, strnlen(pointer, 161) <= 160 else { throw VaultError.invalid }
    let value = String(cString: pointer)
    guard validName(value) else { throw VaultError.invalid }
    return value
}
private func status(_ interactive: Bool = true, _ body: () throws -> Int32) -> Int32 {
    processLock.lock(); keychainInteractionAllowed = interactive
    defer { keychainKeys.removeAll(); processLock.unlock() }
    do { return try body() }
    catch VaultError.invalid { return -70001 }
    catch VaultError.io { return -70002 }
    catch VaultError.unavailable { return -70004 }
    catch let error as KeychainError { return error.code }
    catch { return -70003 }
}
private func plaintext(_ sealed: Data, _ name: String, _ key: SymmetricKey) throws -> Data {
    try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: subkey(key, "records"),
                     authenticating: domain + Data(name.utf8))
}

// Version 2: each value is protected directly by ECDH/HKDF/AES-GCM. There is
// no persistent intermediate AES master key. Settings.json holds the opaque
// hardware protector, authenticated index and individual ciphertexts.
private let currentDomain = Data("LetsAssist user secrets v2".utf8)
private let proxyPrefix = "mac-se-v2:"
private let oldProxyPrefix = "mac-keychain-v1:"
private struct ProtectedValue: Codable {
    var peer: Data
    var salt: Data
    var sealed: Data
}
private struct UserSecrets: Codable {
    var version = 2
    var scope = "user"
    var enclave: Data
    var records: [String: ProtectedValue] = [:]
    var proxyAliases: [String: String] = [:]
    var legacyDigest: Data = Data()
    var integrity: ProtectedValue?
}
private func encoded<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}
private func randomSalt() throws -> Data {
    var result = Data(count: 32)
    guard result.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == 0
        else { throw VaultError.protection }
    return result
}
private struct KeychainError: Error { let code: OSStatus }
private func keychainQuery(_ account: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "org.letsassist.LetsAssist.user-protector",
     kSecAttrAccount as String: account,
     kSecUseDataProtectionKeychain as String: false]
}
private enum Protector {
    case hardware(SecureEnclave.P256.KeyAgreement.PrivateKey)
    case keychain(P256.KeyAgreement.PrivateKey)
    var publicKey: P256.KeyAgreement.PublicKey {
        switch self { case .hardware(let key): return key.publicKey
                      case .keychain(let key): return key.publicKey }
    }
    func sharedSecret(_ peer: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
        switch self { case .hardware(let key): return try key.sharedSecretFromKeyAgreement(with: peer)
                      case .keychain(let key): return try key.sharedSecretFromKeyAgreement(with: peer) }
    }
}
private let keychainPrefix = Data("keychain-p256-v1:".utf8)
private func hardware(_ secrets: UserSecrets) throws -> Protector {
    guard secrets.version == 2, secrets.scope == "user", (1...8192).contains(secrets.enclave.count),
          secrets.records.count <= 256, secrets.proxyAliases.count <= 256,
          secrets.records.keys.allSatisfy(validName) else { throw VaultError.invalid }
    if secrets.enclave.starts(with: keychainPrefix) {
        guard let account = String(data: secrets.enclave.dropFirst(keychainPrefix.count), encoding: .utf8),
              UUID(uuidString: account) != nil else { throw VaultError.invalid }
        if let key = keychainKeys[account] { return .keychain(key) }
        var query = keychainQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let auth = LAContext(); auth.interactionNotAllowed = !keychainInteractionAllowed
        query[kSecUseAuthenticationContext as String] = auth
        var result: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &result)
        guard code == errSecSuccess else { throw KeychainError(code: code) }
        guard var data = result as? Data, data.count == 32 else { throw VaultError.protection }
        defer { data.resetBytes(in: 0..<data.count) }
        let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: data)
        keychainKeys[account] = key
        return .keychain(key)
    }
    guard hasSecureEnclave else { throw VaultError.unavailable }
    return .hardware(try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: secrets.enclave,
                                                         authenticationContext: context()))
}
private func associated(_ secrets: UserSecrets, _ name: String) -> Data {
    var result = currentDomain
    appendPart(Data(SHA256.hash(data: secrets.enclave)), to: &result)
    appendPart(Data(name.utf8), to: &result)
    return result
}
private func protect(_ data: Data, _ name: String, _ secrets: UserSecrets) throws -> ProtectedValue {
    let key = try hardware(secrets)
    let ephemeral = P256.KeyAgreement.PrivateKey(), salt = try randomSalt()
    let aad = associated(secrets, name)
    let aes = try ephemeral.sharedSecretFromKeyAgreement(with: key.publicKey)
        .hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: aad, outputByteCount: 32)
    let sealed = try AES.GCM.seal(data, using: aes, authenticating: aad).combined!
    let result = ProtectedValue(peer: ephemeral.publicKey.x963Representation, salt: salt, sealed: sealed)
    // Verify with the selected private operation, including for new stores.
    var check = try unprotect(result, name, secrets)
    defer { check.resetBytes(in: 0..<check.count) }
    guard check == data else { throw VaultError.protection }
    return result
}
private func unprotect(_ value: ProtectedValue, _ name: String, _ secrets: UserSecrets) throws -> Data {
    guard value.peer.count == 65, value.salt.count == 32, (28...16412).contains(value.sealed.count)
        else { throw VaultError.invalid }
    let aad = associated(secrets, name)
    let key = try hardware(secrets)
    let aes = try key.sharedSecret(P256.KeyAgreement.PublicKey(x963Representation: value.peer))
        .hkdfDerivedSymmetricKey(using: SHA256.self, salt: value.salt, sharedInfo: aad, outputByteCount: 32)
    return try AES.GCM.open(AES.GCM.SealedBox(combined: value.sealed), using: aes, authenticating: aad)
}
private func indexDigest(_ secrets: UserSecrets) throws -> Data {
    var copy = secrets; copy.integrity = nil
    return Data(SHA256.hash(data: try encoded(copy)))
}
private func verify(_ secrets: UserSecrets) throws {
    guard let integrity = secrets.integrity else { throw VaultError.invalid }
    guard try unprotect(integrity, "index", secrets) == indexDigest(secrets) else { throw VaultError.protection }
}
private func newSecrets() throws -> UserSecrets {
    if !hasSecureEnclave {
        let account = UUID().uuidString, key = P256.KeyAgreement.PrivateKey()
        var query = keychainQuery(account), raw = key.rawRepresentation
        defer { raw.resetBytes(in: 0..<raw.count) }
        query[kSecValueData as String] = raw
        query[kSecAttrLabel as String] = "LetsAssist user credentials"
        let code = SecItemAdd(query as CFDictionary, nil)
        guard code == errSecSuccess else { throw KeychainError(code: code) }
        keychainKeys[account] = key
        return UserSecrets(enclave: keychainPrefix + Data(account.utf8))
    }
    guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       [.privateKeyUsage], nil) else { throw VaultError.protection }
    let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access, authenticationContext: context())
    return UserSecrets(enclave: key.dataRepresentation)
}
private func json(_ data: Data) throws -> [String: Any] {
    guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw VaultError.invalid }
    return result
}
private func jsonData(_ value: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}
private func putRecord(_ name: String, _ data: Data, _ secrets: inout UserSecrets) throws {
    // Keep the validated Pascal NetBird configuration interface. Only persistence
    // splits the two credentials, each with its own authenticated record name.
    if name.hasPrefix("netbird.") && !name.hasSuffix(".secret") && !name.hasSuffix(".otherSecret") {
        secrets.records.removeValue(forKey: name + ".secret")
        secrets.records.removeValue(forKey: name + ".otherSecret")
        if !data.isEmpty {
            var config = try json(data)
            guard let version = config["version"] as? Int, [1,2].contains(version),
                  let secret = config.removeValue(forKey: "secret") as? String,
                  let kind = config["kind"] as? Int, [0,1].contains(kind),
                  config["server"] is String else { throw VaultError.invalid }
            secrets.records[name + ".secret"] = try protect(Data(secret.utf8), name + ".secret", secrets)
            if version == 2 {
                guard let other = config.removeValue(forKey: "otherSecret") as? String else { throw VaultError.invalid }
                secrets.records[name + ".otherSecret"] = try protect(Data(other.utf8), name + ".otherSecret", secrets)
            }
            secrets.records[name] = try protect(jsonData(config), name, secrets)
            return
        }
    }
    secrets.records[name] = try protect(data, name, secrets)
}
private func getRecord(_ name: String, _ secrets: UserSecrets) throws -> Data? {
    guard let value = secrets.records[name] else { return nil }
    var data = try unprotect(value, name, secrets)
    if name.hasPrefix("netbird.") && !name.hasSuffix(".secret") && !name.hasSuffix(".otherSecret") && !data.isEmpty {
        var config = try json(data)
        defer { data.resetBytes(in: 0..<data.count) }
        guard let value = secrets.records[name + ".secret"] else { throw VaultError.invalid }
        var plain = try unprotect(value, name + ".secret", secrets)
        defer { plain.resetBytes(in: 0..<plain.count) }
        guard let secret = String(data: plain, encoding: .utf8) else { throw VaultError.invalid }
        config["secret"] = secret
        if config["version"] as? Int == 2 {
            guard let value = secrets.records[name + ".otherSecret"] else { throw VaultError.invalid }
            var other = try unprotect(value, name + ".otherSecret", secrets)
            defer { other.resetBytes(in: 0..<other.count) }
            guard let string = String(data: other, encoding: .utf8) else { throw VaultError.invalid }
            config["otherSecret"] = string
        }
        return try jsonData(config)
    }
    return data
}
private func aliasName(_ old: String) -> String {
    SHA256.hash(data: Data(old.utf8)).map { String(format: "%02x", $0) }.joined()
}
private func proxyValue(_ data: Data, _ secrets: UserSecrets) throws -> String {
    proxyPrefix + (try encoded(protect(data, "proxy-password", secrets))).base64EncodedString()
}
private func convertProxy(_ document: inout [String: Any], _ secrets: inout UserSecrets, _ key: Data) throws {
    guard key.count == 32 else { throw VaultError.invalid }
    func convert(_ value: Any?) throws -> Any? {
        guard let value else { return nil }
        guard let old = value as? String else { throw VaultError.invalid }
        guard old.hasPrefix(oldProxyPrefix) else { return old }
        let hash = aliasName(old)
        if let migrated = secrets.proxyAliases[hash] { return migrated }
        guard old.utf8.count <= 11000,
              let data = Data(base64Encoded: String(old.dropFirst(oldProxyPrefix.count))) else { throw VaultError.invalid }
        var plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key),
                                     authenticating: Data("LetsAssist proxy password v1".utf8))
        defer { plain.resetBytes(in: 0..<plain.count) }
        guard plain.count <= 4096 else { throw VaultError.invalid }
        let migrated = try proxyValue(plain, secrets)
        secrets.proxyAliases[hash] = migrated
        return migrated
    }
    guard let existing = document["proxy"] else { return }
    guard var proxy = existing as? [String: Any] else { throw VaultError.invalid }
    for field in ["passwordProtected", "systemPasswordProtected"] {
        if let value = try convert(proxy[field]) { proxy[field] = value }
    }
    if let existingProfiles = proxy["manualProfiles"] {
        guard var profiles = existingProfiles as? [String: Any] else { throw VaultError.invalid }
        for name in profiles.keys {
            guard var profile = profiles[name] as? [String: Any] else { throw VaultError.invalid }
            if let value = try convert(profile["passwordProtected"]) { profile["passwordProtected"] = value }
            profiles[name] = profile
        }
        proxy["manualProfiles"] = profiles
    }
    document["proxy"] = proxy
}

private final class UserStore {
    let files: Files
    let path: String
    var document: [String: Any]
    var secrets: UserSecrets?
    init(_ path: String) throws {
        self.path = path
        files = try Files(path, create: true)
        document = try files.read(privateMode: false).map(json) ?? ["schemaVersion": 1]
        guard document["schemaVersion"] as? Int == 1 else { throw VaultError.invalid }
        if let value = document[sectionName] {
            _ = try files.read() // the new protected document must have private permissions
            secrets = try JSONDecoder().decode(UserSecrets.self, from: JSONSerialization.data(withJSONObject: value))
            try verify(secrets!)
        }
        try migrateLegacy()
    }
    func ensureSecrets() throws -> UserSecrets { try secrets ?? newSecrets() }
    func commit(_ value: UserSecrets) throws {
        var value = value
        value.integrity = try protect(indexDigest(value), "index", value)
        try verify(value)
        document[sectionName] = try json(encoded(value))
        // Match the readable settings document written by the shared Pascal store.
        // Keep encoded(UserSecrets) unchanged: it defines the integrity digest.
        var data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .prettyPrinted])
        data.append(0x0A)
        try files.write(data)
        guard try files.read() == data else { throw VaultError.io }
        secrets = value
    }
    func migrateLegacy() throws {
        let legacyPath = path + "/user-secrets"
        var st = stat()
        if lstat(legacyPath + "/credentials.vault", &st) != 0 {
            if errno == ENOENT { return }; throw VaultError.io
        }
        let legacy = try Files(legacyPath, create: false, legacy: true)
        guard let raw = try legacy.read() else { return }
        let digest = Data(SHA256.hash(data: raw))
        if let existing = secrets {
            // Recover only a proven interrupted cleanup; don't merge divergent stores.
            guard existing.legacyDigest == digest else { throw VaultError.protection }
        } else {
            let old = try JSONDecoder().decode(Envelope.self, from: raw), master = try unlock(old)
            var migrated = UserSecrets(enclave: old.enclave)
            for name in old.records.keys.sorted() where name != "proxy-encryption" {
                var plain = try plaintext(old.records[name]!, name, master)
                defer { plain.resetBytes(in: 0..<plain.count) }
                try putRecord(name, plain, &migrated)
                guard let reread = try getRecord(name, migrated) else { throw VaultError.protection }
                if name.hasPrefix("netbird.") && !plain.isEmpty {
                    guard try jsonData(json(reread)) == jsonData(json(plain)) else { throw VaultError.protection }
                } else if reread != plain { throw VaultError.protection }
            }
            if let record = old.records["proxy-encryption"] {
                var key = try plaintext(record, "proxy-encryption", master)
                defer { key.resetBytes(in: 0..<key.count) }
                try convertProxy(&document, &migrated, key)
            }
            migrated.legacyDigest = digest
            try commit(migrated)
        }
        // Settings was durably written and verified before deleting the old store.
        guard try legacy.read() == raw, unlinkat(legacy.directory, "credentials.vault", 0) == 0,
              fsync(legacy.directory) == 0 else { throw VaultError.io }
    }
}

@_cdecl("la_user_vault_read")
public func vaultRead(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ output: UnsafeMutableRawPointer?, _ capacity: UInt32, _ length: UnsafeMutablePointer<UInt32>?) -> Int32 {
    vaultReadInteractive(path, name, output, capacity, length, 1)
}
@_cdecl("la_user_vault_read_interactive")
public func vaultReadInteractive(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ output: UnsafeMutableRawPointer?, _ capacity: UInt32, _ length: UnsafeMutablePointer<UInt32>?, _ interactive: Int32) -> Int32 {
    length?.pointee = 0
    return status(interactive != 0) {
        guard interactive == 0 || interactive == 1 else { throw VaultError.invalid }
        guard let length, capacity <= 16384, capacity == 0 || output != nil else { throw VaultError.invalid }
        let name = try recordName(name), store = try UserStore(root(path))
        guard let secrets = store.secrets, var plain = try getRecord(name, secrets) else { return 1 }
        defer { plain.resetBytes(in: 0..<plain.count) }
        guard plain.count <= capacity else { throw VaultError.invalid }
        if !plain.isEmpty { plain.withUnsafeBytes { output!.copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        length.pointee = UInt32(plain.count); return 0
    }
}
@_cdecl("la_user_vault_write")
public func vaultWrite(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ input: UnsafeRawPointer?, _ length: UInt32, _ replace: Int32) -> Int32 {
    status {
        guard length <= 16384, length == 0 || input != nil, replace == 0 || replace == 1 else { throw VaultError.invalid }
        let name = try recordName(name), store = try UserStore(root(path))
        var secrets = try store.ensureSecrets()
        if replace == 0 && secrets.records[name] != nil { return 0 }
        var data = length == 0 ? Data() : Data(bytes: input!, count: Int(length))
        defer { data.resetBytes(in: 0..<data.count) }
        if name == "proxy-encryption" {
            // Import the legacy AES key only long enough to upgrade JSON values;
            // do not persist an intermediate key in the new format.
            try convertProxy(&store.document, &secrets, data)
        } else { try putRecord(name, data, &secrets) }
        try store.commit(secrets)
        return 0
    }
}

// Proxy ciphertext stays in the original shared Settings fields. Only the
// platform protection format changes. 1 on unprotect means legacy not migrated.
@_cdecl("la_user_secret_transform")
public func secretTransform(_ path: UnsafePointer<CChar>?, _ encrypt: Int32,
    _ input: UnsafeRawPointer?, _ length: UInt32, _ output: UnsafeMutableRawPointer?,
    _ capacity: UInt32, _ actual: UnsafeMutablePointer<UInt32>?) -> Int32 {
    secretTransformInteractive(path, encrypt, input, length, output, capacity, actual, 1)
}
@_cdecl("la_user_secret_transform_interactive")
public func secretTransformInteractive(_ path: UnsafePointer<CChar>?, _ encrypt: Int32,
    _ input: UnsafeRawPointer?, _ length: UInt32, _ output: UnsafeMutableRawPointer?,
    _ capacity: UInt32, _ actual: UnsafeMutablePointer<UInt32>?, _ interactive: Int32) -> Int32 {
    actual?.pointee = 0
    return status(interactive != 0) {
        guard interactive == 0 || interactive == 1 else { throw VaultError.invalid }
        guard let actual, let input, let output, length <= 11000, capacity <= 16384,
              encrypt == 0 || encrypt == 1 else { throw VaultError.invalid }
        let store = try UserStore(root(path))
        var result: Data
        if encrypt == 1 {
            guard length <= 4096 else { throw VaultError.invalid }
            let secrets = try store.ensureSecrets()
            var data = Data(bytes: input, count: Int(length))
            defer { data.resetBytes(in: 0..<data.count) }
            result = Data(try proxyValue(data, secrets).utf8)
            if store.secrets == nil { try store.commit(secrets) }
        } else {
            guard var value = String(data: Data(bytes: input, count: Int(length)), encoding: .utf8) else { throw VaultError.invalid }
            guard let secrets = store.secrets else { return value.hasPrefix(oldProxyPrefix) ? 1 : -70003 }
            if value.hasPrefix(oldProxyPrefix) {
                guard let alias = secrets.proxyAliases[aliasName(value)] else { return 1 }
                value = alias
            }
            guard value.hasPrefix(proxyPrefix),
                  let data = Data(base64Encoded: String(value.dropFirst(proxyPrefix.count))) else { throw VaultError.invalid }
            let envelope = try JSONDecoder().decode(ProtectedValue.self, from: data)
            result = try unprotect(envelope, "proxy-password", secrets)
        }
        defer { result.resetBytes(in: 0..<result.count) }
        guard result.count <= capacity else { throw VaultError.invalid }
        if !result.isEmpty { result.withUnsafeBytes { output.copyMemory(from: $0.baseAddress!, byteCount: $0.count) } }
        actual.pointee = UInt32(result.count); return 0
    }
}

#if LETSASSIST_TEST_ACCESS
@_cdecl("la_test_use_keychain")
public func useKeychainFixture() { forceKeychain = true }
// Delete only the protector referenced by an explicitly supplied fixture path.
@_cdecl("la_test_delete_keychain")
public func deleteKeychainFixture(_ pointer: UnsafePointer<CChar>?) -> Int32 {
    guard pointer != nil else { return -70001 }
    return status {
        let store = try UserStore(root(pointer))
        guard let blob = store.secrets?.enclave, blob.starts(with: keychainPrefix),
              let account = String(data: blob.dropFirst(keychainPrefix.count), encoding: .utf8),
              UUID(uuidString: account) != nil else { throw VaultError.invalid }
        return SecItemDelete(keychainQuery(account) as CFDictionary)
    }
}
// Synthetic predecessor only, excluded from the application library.
@_cdecl("la_test_legacy_create")
public func legacyFixture(_ pointer: UnsafePointer<CChar>?) -> Int32 {
    status {
        let path = try root(pointer)
        let files = try Files(path, create: true)
        let oldFiles = try Files(path + "/user-secrets", create: true, legacy: true)
        var (old, master) = try newEnvelope()
        let key = Data((1...32).map { UInt8($0) })
        let config = Data("{\"version\":2,\"server\":\"https://fixture.invalid\",\"kind\":0,\"secret\":\"synthetic-PAT\",\"otherSecret\":\"synthetic-setup-key\"}".utf8)
        for (name, data) in ["device-signing": Data((0..<32).map { UInt8($0) }),
                             "netbird.configuration-v1": config, "proxy-encryption": key] {
            old.records[name] = try AES.GCM.seal(data, using: subkey(master,"records"),
                authenticating: domain + Data(name.utf8)).combined!
        }
        authenticate(&old, master)
        try oldFiles.write(encoded(old))
        let encrypted = try AES.GCM.seal(Data("synthetic-proxy-password".utf8),using: SymmetricKey(data:key),
                                         authenticating: Data("LetsAssist proxy password v1".utf8)).combined!
        let value = oldProxyPrefix + encrypted.base64EncodedString()
        try files.write(jsonData(["schemaVersion":1,"theme":["mode":"dark"],"recentTargets":["fixture-peer"],
            "proxy":["passwordProtected":value,"systemPasswordProtected":value,
                     "manualProfiles":["http":["passwordProtected":value],"https":["passwordProtected":value],"socks5":["passwordProtected":value]]]]))
        return 0
    }
}
#endif
