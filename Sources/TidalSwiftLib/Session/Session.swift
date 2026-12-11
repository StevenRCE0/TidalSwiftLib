//
//  Session.swift
//  TidalSwiftLib
//
//  Created by Melvin Gundlach on 01.08.20.
//  Copyright © 2020 Melvin Gundlach. All rights reserved.
//

import Foundation

public class Session {
	/// The main login, which all requests use apart from streams the second login is better at
	public var config: Config
	/// A login of the other ``LoginKind`` for the same account, so both Hi-Res and Dolby Atmos are available
	var secondConfig: Config?
	/// Where the logins are stored
	let credentialStore: any CredentialStore
	/// What the store holds, to skip unchanged writes
	var savedCredentials: Credentials?
	var savedSecondCredentials: Credentials?
	
	var countryCode: String?
	public var userId: Int?
	
	var sessionParameters: [String: String] {
		if countryCode == nil {
			return [:]
		} else {
			return ["countryCode": countryCode!,
					"limit": "999"]
		}
		
	}
	
	public var favorites: Favorites?
	public var helpers: Helpers!
	public var playlistEditing: PlaylistEditing!
	/// Running refreshes per login, keyed by its `Config`
	var activeTokenRefreshes: [ObjectIdentifier: Task<Void, Error>] = [:]
	/// Sends the authenticated requests. Tests replace it to answer without the network.
	var transport: HTTPTransport = Network.urlSessionTransport
	
	/// Stores the logins in the login keychain under `keychainService`
	public convenience init(config: Config?, keychainService: String = Bundle.main.bundleIdentifier ?? "TidalSwift") {
		self.init(config: config, credentialStore: KeychainCredentialStore(service: keychainService))
	}
	
	/// Loads the logins from `credentialStore` unless `config` is given, and stores them there from then on
	public init(config: Config?, credentialStore: any CredentialStore) {
		self.credentialStore = credentialStore
		if let config = config {
			self.config = config
		} else {
			if let loaded = Config.load(from: credentialStore, migratingLegacyDefaults: credentialStore is KeychainCredentialStore) {
				self.config = loaded.config
				savedCredentials = loaded.savedCredentials
				countryCode = loaded.savedCredentials?.countryCode
				userId = loaded.savedCredentials?.userId
				if let second = Config.loadSecond(from: credentialStore), second.credentials.userId == userId {
					secondConfig = second.config
					savedSecondCredentials = second.credentials
				}
			} else {
				self.config = Config(
					accessToken: "",
					refreshToken: "",
					clientID: ""
				)
			}
		}
		helpers = Helpers(session: self)
		playlistEditing = PlaylistEditing(session: self)
	}
}
