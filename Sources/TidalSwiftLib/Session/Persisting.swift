//
//  Persisting.swift
//  TidalSwiftLib
//
//  Created by Melvin Gundlach on 01.08.20.
//  Copyright © 2020 Melvin Gundlach. All rights reserved.
//

import Foundation
import OSLog

private let logger = Logger(category: "Persisting")

extension Session {
	public func loadSession() -> Bool {
		// Without credentials, e.g. after a failed Keychain read, every request would fail while appearing logged in
		guard !config.refreshToken.isEmpty else {
			displayError(title: "Couldn't load Session", content: "Login credentials don't exist")
			return false
		}
		
		if (countryCode == nil || userId == nil) && migratesLegacyDefaults {
			_ = moveLegacySessionInformation()
		}
		guard let userId, countryCode != nil else {
			displayError(title: "Couldn't load Session", content: "Persistent Session Information doesn't exist")
			return false
		}
		
		favorites = Favorites(session: self, userId: userId)
		return true
	}
	
	/// Older versions stored the country and user ID in UserDefaults
	private func moveLegacySessionInformation() -> Bool {
		guard let information = UserDefaults.standard.dictionary(forKey: legacySessionKey) as? [String: String],
			  let countryCode = information["countryCode"],
			  let userId = information["userId"].flatMap(Int.init)
		else {
			return false
		}
		
		self.countryCode = countryCode
		self.userId = userId
		saveConfig()
		if savedCredentials?.userId == userId {
			UserDefaults.standard.removeObject(forKey: legacySessionKey)
		}
		return true
	}
	
	/// Saves both logins: tokens, country and user ID
	public func saveConfig() {
		let credentials = Credentials(config: config, countryCode: countryCode, userId: userId)
		// Never write empty credentials, which would replace a login that just couldn't be read
		if credentials != savedCredentials && !credentials.refreshToken.isEmpty {
			do {
				try credentialStore.saveCredentials(JSONEncoder().encode(credentials), for: .main)
				savedCredentials = credentials
			} catch {
				displayError(title: "Couldn't save Login", content: "Couldn't write the credentials: \(error)")
			}
		}
		
		if let secondConfig {
			let secondCredentials = Credentials(config: secondConfig, countryCode: countryCode, userId: userId)
			if secondCredentials != savedSecondCredentials && !secondCredentials.refreshToken.isEmpty {
				do {
					try credentialStore.saveCredentials(JSONEncoder().encode(secondCredentials), for: .second)
					savedSecondCredentials = secondCredentials
				} catch {
					displayError(title: "Couldn't save Second Login", content: "Couldn't write the credentials: \(error)")
				}
			}
		}
	}
	
	/// Only removes what the library stores, the app clears its own state
	public func deletePersistentInformation() {
		do {
			try credentialStore.deleteCredentials(for: .main)
		} catch {
			displayError(title: "Couldn't delete Login", content: "Couldn't remove the credentials: \(error)")
		}
		savedCredentials = nil
		deleteSecondCredentials()
		
		if migratesLegacyDefaults {
			UserDefaults.standard.removeObject(forKey: legacySessionKey)
			UserDefaults.standard.removeObject(forKey: legacyConfigKey)
		}
	}
	
	/// Logins older versions stored in UserDefaults belong to the default Keychain store, not to one the caller supplies
	var migratesLegacyDefaults: Bool {
		credentialStore is KeychainCredentialStore
	}
	
	func deleteSecondCredentials() {
		do {
			try credentialStore.deleteCredentials(for: .second)
		} catch {
			displayError(title: "Couldn't delete Second Login", content: "Couldn't remove the credentials: \(error)")
		}
		savedSecondCredentials = nil
	}
}

/// The login, as the ``CredentialStore`` holds it
struct Credentials: Codable, Equatable {
	var accessToken: String
	var refreshToken: String
	var clientID: String
	var tokenExpirationDate: Date?
	/// Missing in items written before they moved here from UserDefaults
	var countryCode: String?
	var userId: Int?
}

extension Credentials {
	init(config: Config, countryCode: String?, userId: Int?) {
		self.init(
			accessToken: config.accessToken,
			refreshToken: config.refreshToken,
			clientID: config.clientID,
			tokenExpirationDate: config.tokenExpirationDate,
			countryCode: countryCode,
			userId: userId
		)
	}
}

let credentialsAccount = CredentialSlot.main.rawValue
/// The second login, of the other kind than the main one
let secondCredentialsAccount = CredentialSlot.second.rawValue

/// UserDefaults key older versions stored the country and user ID under
private let legacySessionKey = "Session Information"

/// UserDefaults key older versions stored the credentials and other settings under
private let legacyConfigKey = "Config Information"
private let legacyCredentialKeys = ["accessToken", "refreshToken", "clientID", "tokenExpirationDate"]

extension Config {
	/// The second login, which only lives in the store
	static func loadSecond(from store: any CredentialStore) -> (config: Config, credentials: Credentials)? {
		do {
			guard let data = try store.credentials(for: .second) else { return nil }
			let credentials = try JSONDecoder().decode(Credentials.self, from: data)
			let config = Config(
				accessToken: credentials.accessToken,
				refreshToken: credentials.refreshToken,
				clientID: credentials.clientID,
				tokenExpirationDate: credentials.tokenExpirationDate
			)
			return (config, credentials)
		} catch {
			displayError(title: "Couldn't load Second Login", content: "Couldn't read the credentials: \(error)")
			return nil
		}
	}
	
	/// The main login. `migratingLegacyDefaults` also moves one older versions stored in UserDefaults to `store`.
	/// `savedCredentials` is nil if the credentials couldn't be moved to the store.
	static func load(from store: any CredentialStore, migratingLegacyDefaults: Bool) -> (config: Config, savedCredentials: Credentials?)? {
		let persistentInformation = migratingLegacyDefaults ? UserDefaults.standard.dictionary(forKey: legacyConfigKey) as? [String: String] ?? [:] : [:]
		guard let loaded = loadCredentials(from: store, persistentInformation: persistentInformation, reportsMissing: migratingLegacyDefaults) else {
			return nil
		}
		let credentials = loaded.credentials
		
		let config = Config(
			accessToken: credentials.accessToken,
			refreshToken: credentials.refreshToken,
			clientID: credentials.clientID,
			tokenExpirationDate: credentials.tokenExpirationDate
		)
		return (config, loaded.isInKeychain ? credentials : nil)
	}
	
	/// `reportsMissing` logs a missing login, which a store the caller supplies may well not hold yet
	private static func loadCredentials(from store: any CredentialStore, persistentInformation: [String: String], reportsMissing: Bool) -> (credentials: Credentials, isInKeychain: Bool)? {
		do {
			if let data = try store.credentials(for: .main) {
				return (try JSONDecoder().decode(Credentials.self, from: data), true)
			}
		} catch {
			displayError(title: "Couldn't load Login", content: "Couldn't read the credentials: \(error)")
			return nil
		}
		
		guard let credentials = legacyCredentials(from: persistentInformation) else {
			if reportsMissing {
				displayError(title: "Couldn't load Login", content: "Login doesn't exist in Keychain")
			}
			return nil
		}
		
		// Move the credentials over from UserDefaults, but keep them there if that fails
		do {
			try store.saveCredentials(JSONEncoder().encode(credentials), for: .main)
			var remainingInformation = persistentInformation
			for key in legacyCredentialKeys {
				remainingInformation[key] = nil
			}
			UserDefaults.standard.set(remainingInformation, forKey: legacyConfigKey)
			return (credentials, true)
		} catch {
			logger.error("Couldn't move login to Keychain: \(String(describing: error))")
			return (credentials, false)
		}
	}
	
	private static func legacyCredentials(from persistentInformation: [String: String]) -> Credentials? {
		guard let accessToken = persistentInformation["accessToken"],
			  let refreshToken = persistentInformation["refreshToken"]
		else {
			return nil
		}
		
		var tokenExpirationDate: Date?
		if let expirationString = persistentInformation["tokenExpirationDate"],
		   let expirationInterval = Double(expirationString) {
			tokenExpirationDate = Date(timeIntervalSince1970: expirationInterval)
		}
		
		return Credentials(
			accessToken: accessToken,
			refreshToken: refreshToken,
			clientID: persistentInformation["clientID"] ?? AuthInformation.OAuthClientID,
			tokenExpirationDate: tokenExpirationDate
		)
	}
}
