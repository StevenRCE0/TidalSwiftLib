//
//  CredentialStore.swift
//  TidalSwiftLib
//

import Foundation

/// The logins a session keeps, each stored as opaque data that only the library reads
public enum CredentialSlot: String, CaseIterable, Sendable {
	/// The main login
	case main = "Credentials"
	/// The second login, of the other ``LoginKind`` than the main one
	case second = "Second Credentials"
}

/// Where a session keeps its logins.
///
/// By default a session uses a ``KeychainCredentialStore``. Pass your own to ``Session/init(config:credentialStore:)``
/// to keep the logins elsewhere, e.g. several accounts in one Keychain item each.
/// A missing login reads as `nil`; throw only when the storage itself fails.
public protocol CredentialStore {
	func credentials(for slot: CredentialSlot) throws -> Data?
	func saveCredentials(_ data: Data, for slot: CredentialSlot) throws
	func deleteCredentials(for slot: CredentialSlot) throws
}

/// One generic password item per slot in the login keychain, under `service`, with the slot's raw value as account
public struct KeychainCredentialStore: CredentialStore {
	public let service: String
	
	public init(service: String) {
		self.service = service
	}
	
	public func credentials(for slot: CredentialSlot) throws -> Data? {
		try Keychain.load(service: service, account: slot.rawValue)
	}
	
	public func saveCredentials(_ data: Data, for slot: CredentialSlot) throws {
		try Keychain.save(data, service: service, account: slot.rawValue)
	}
	
	public func deleteCredentials(for slot: CredentialSlot) throws {
		try Keychain.delete(service: service, account: slot.rawValue)
	}
}
