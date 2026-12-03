import Foundation

// The native half of the page's passkey calls (public/ui/webauthn.js, public/login.js, public/ui/passkeys.js). `origin` is the address's own origin,
// which the server checks against the clientDataJSON the system signs.

private struct OriginBody: Encodable, Sendable { var origin: String }
private struct SignInReply: Decodable, Sendable {
    var options: Options?
    var why: String?
    var error: String?
    struct Options: Decodable, Sendable { var challenge: String; var rpId: String }
}
private struct AddOptions: Decodable, Sendable {
    var challenge: String
    var rp: Relying
    var user: Handle
    var excludeCredentials: [Excluded]?
    struct Excluded: Decodable, Sendable { var id: String }
    struct Relying: Decodable, Sendable { var id: String }
    struct Handle: Decodable, Sendable { var id: String; var name: String }
}

/// The AutoFill request could not start because the server gave no passkey options. The sign-in screen stays quiet and asks again later.
public struct PasskeyAutoFillNotReady: Error {}

extension GhostShellClient {
    /// Whether the server has a passkey to sign in with at this address, and the words it gave when it has none. Asked before sign-in, so it
    /// carries no token, and not at all where this build may not use passkeys.
    public func offersPasskey(using support: PasskeySupport) async -> PasskeyOffer {
        guard support.allows(address) else { return PasskeyOffer(options: false, why: passkeyBuildWords) }
        do {
            let reply = try await signInReply()
            return PasskeyOffer(options: reply.options != nil, why: reply.why ?? "")
        } catch GhostShellError.refused(_, let message, _, _) {
            return PasskeyOffer(options: false, why: message)
        } catch {
            return PasskeyOffer(options: false, why: "")
        }
    }

    /// Asks for a challenge, signs it with the system sheet and trades the answer for a token. `fromAutoFill` waits for a passkey picked from the keyboard's suggestions instead of showing the sheet.
    public func signIn(passkeyUsing support: PasskeySupport, fromAutoFill: Bool = false) async throws {
        // Vetted before anything goes out, so a typed address this build may not use gets no request.
        try support.check(address: address)
        let reply: SignInReply.Options?
        do { reply = try await signInOptions() } catch where fromAutoFill { throw PasskeyAutoFillNotReady() }
        guard let options = reply else {
            throw fromAutoFill ? PasskeyAutoFillNotReady() : GhostShellError.refused(status: 404, message: "No passkeys are added for this address.")
        }
        try support.check(rpId: options.rpId, address: address)
        guard let challenge = Base64URL.decode(options.challenge) else { throw GhostShellError.server(status: 0) }
        let assertion: PasskeyAssertion
        if fromAutoFill { assertion = try await support.ceremony.assertFromAutoFill(challenge: challenge, rpId: options.rpId) }
        else { assertion = try await support.ceremony.assert(challenge: challenge, rpId: options.rpId) }
        try await signIn(passkey: assertion)
    }

    /// Makes a passkey on this device for the signed-in address, and answers with the server's list.
    public func addPasskey(using support: PasskeySupport) async throws -> [Passkey] {
        let options: AddOptions = try await post("api/passkeys/options", json: OriginBody(origin: address.origin))
        try support.check(rpId: options.rp.id, address: address)
        guard let challenge = Base64URL.decode(options.challenge), let userID = Base64URL.decode(options.user.id) else { throw GhostShellError.server(status: 0) }
        let made = try await support.ceremony.register(challenge: challenge, rpId: options.rp.id, name: options.user.name, userID: userID,
                                                excluding: (options.excludeCredentials ?? []).compactMap { Base64URL.decode($0.id) })
        let reply: PasskeyList = try await post("api/passkeys", json: made)
        return reply.passkeys
    }

    private func signInOptions() async throws -> SignInReply.Options? { try await signInReply().options }

    // The page shows the server's own words when it refuses (public/login.js `ask`), so a refusal carries them out.
    private func signInReply() async throws -> SignInReply {
        let (data, response) = try await openPost("passkey-options", json: OriginBody(origin: address.origin))
        guard response.statusCode == 200 else {
            throw GhostShellError.refused(status: response.statusCode, message: (try? decode(data) as SignInReply)?.error ?? "Passkeys are not available right now.")
        }
        return try decode(data)
    }
}

/// The server's answer to "may this address sign in with a passkey": whether it gave options, and the words it gave when it did not.
public struct PasskeyOffer: Equatable, Sendable {
    public var options: Bool
    public var why: String
    public init(options: Bool, why: String) { (self.options, self.why) = (options, why) }
}
