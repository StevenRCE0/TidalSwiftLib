//
//  Network.swift
//  TidalSwift
//
//  Created by Melvin Gundlach on 12.03.19.
//  Copyright © 2019 Melvin Gundlach. All rights reserved.
//

import Foundation
import OSLog
import RegexBuilder

nonisolated private let logger = Logger(category: "Network")

nonisolated struct Response: Sendable {
	let data: Data
	let statusCode: Int?
	let etag: Int?
	
	/// Requests that Tidal rejects still return a response, e.g. 404 for an unknown track
	var isSuccess: Bool {
		statusCode.map { (200..<300).contains($0) } ?? false
	}
}

/// Sends a request. Tests pass one that answers without the network.
typealias HTTPTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

/// Tidal rejected a request, e.g. with 404 for an ID it doesn't know
nonisolated public struct RequestError: Error, Equatable, CustomStringConvertible {
	public let statusCode: Int
	/// Tidal's more specific code, e.g. 2001 for a resource it doesn't have
	public let subStatus: Int?
	/// Tidal's explanation, e.g. "Track not found"
	public let userMessage: String?
	
	init(statusCode: Int, subStatus: Int? = nil, userMessage: String? = nil) {
		self.statusCode = statusCode
		self.subStatus = subStatus
		self.userMessage = userMessage
	}
	
	/// Reads Tidal's error body, `{ "status": 404, "subStatus": 2001, "userMessage": "Track not found" }`, if there is one
	init(statusCode: Int, body: Data) {
		struct Body: Decodable {
			let subStatus: Int?
			let userMessage: String?
		}
		let decoded = try? JSONDecoder().decode(Body.self, from: body)
		self.init(statusCode: statusCode, subStatus: decoded?.subStatus, userMessage: decoded?.userMessage)
	}
	
	public var description: String {
		"Tidal answered \(statusCode)" + (userMessage.map { ": \($0)" } ?? "")
	}
}

nonisolated public enum Network {}

nonisolated extension Network {
	
	// MARK: - Queries
	
	enum HttpMethod: String, Sendable {
		case get = "GET"
		case post = "POST"
		case put = "PUT"
		case patch = "PATCH"
		case delete = "DELETE"
	}
	
	/// The media type of `openapi.tidal.com`, which takes and answers JSON:API documents
	static let jsonAPIContentType = "application/vnd.api+json"
	
	static func encodeParameters(_ parameters: [String: String]) -> String {
		let queryItems = parameters.map { URLQueryItem(name: $0, value: $1) }
		var components = URLComponents()
		components.queryItems = queryItems
		// URLComponents leaves + as is, which servers decode as a space. Every + left is part of a name or value.
		return components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
	}
	
	#if DEBUG
	nonisolated(unsafe) private static let secretKey = /access_token|refresh_token|id_token|client_secret|device_code|deviceCode|user_code|userCode|code|code_verifier/
	nonisolated(unsafe) private static let formSecretRegex = Regex {
		Anchor.wordBoundary
		Capture { secretKey }
		"="
		/[^&]*/
	}
	nonisolated(unsafe) private static let jsonSecretRegex = Regex {
		"\""
		Capture { secretKey }
		/"\s*:\s*"[^"]*"/
	}
	
	/// Blanks secrets in form-encoded request bodies and JSON responses, so they can be logged
	static func redactingSecrets(_ string: String) -> String {
		string
			.replacing(formSecretRegex) { "\($0.1)=<redacted>" }
			.replacing(jsonSecretRegex) { "\"\($0.1)\":\"<redacted>\"" }
	}
	#endif
	
	static let urlSessionTransport: HTTPTransport = { request in
		try await URLSession.shared.data(for: request)
	}
	
	/// - Parameter jsonBody: A JSON:API document to send. With it, the parameters are part of the URL.
	@concurrent
	static func request(method: HttpMethod, url: URL, parameters: [String: String], etag: Int? = nil, jsonBody: Data? = nil, accessToken: String?, xTidalToken: String?, transport: HTTPTransport = urlSessionTransport) async throws -> Response {
		var request = URLRequest(url: url)
		request.setValue(jsonBody == nil ? "application/x-www-form-urlencoded" : jsonAPIContentType, forHTTPHeaderField: "Content-Type")
		if let accessToken = accessToken {
			request.setValue(accessToken, forHTTPHeaderField: "Authorization")
		}
		if let xTidalToken = xTidalToken {
			request.setValue(xTidalToken, forHTTPHeaderField: "X-Tidal-Token")
		}
		if let etag = etag {
			request.setValue("\"\(etag)\"", forHTTPHeaderField: "If-None-Match")
		}
		
		request.httpMethod = method.rawValue
		// POSTs send their parameters as a form, unless they send a document. All others have them in the URL.
		if method == .post && jsonBody == nil {
			request.httpBody = encodeParameters(parameters).data(using: .utf8)
		} else {
			let urlString = request.url!.absoluteString + "?" + encodeParameters(parameters)
			request.url = URL(string: urlString)
			request.httpBody = jsonBody
		}
		logger.debug("\(request.httpMethod!, privacy: .public) \(request.url!.absoluteString)")
		// Private, as they hold the access token
		logger.debug("Headers: \(request.allHTTPHeaderFields ?? [:], privacy: .private)")
		#if DEBUG
		if let httpBody = request.httpBody, let body = String(data: httpBody, encoding: .utf8) {
			logger.debug("Body: \(redactingSecrets(body))")
		}
		#endif
		
		let (data, response) = try await transport(request)
		
		let statusCode = (response as? HTTPURLResponse)?.statusCode
		
		// Get the Etag if it exists
		var etag: Int?
		if let httpURLResponse = response as? HTTPURLResponse,
			let etagString = httpURLResponse.allHeaderFields["Etag"] as? String {
			let etagSubString = etagString.dropFirst().dropLast()
			etag = Int(etagSubString)
		}
		
		#if DEBUG
		if let responseString = String(data: data, encoding: .utf8) {
			logger.debug("Response \(statusCode ?? 0, privacy: .public): \(redactingSecrets(responseString))")
		} else {
			logger.debug("Response \(statusCode ?? 0, privacy: .public) is not UTF8")
		}
		#endif
		
		return Response(data: data, statusCode: statusCode, etag: etag)
	}
	
	static func get(url: URL, parameters: [String: String], accessToken: String?, xTidalToken: String?) async throws -> Response {
		try await request(method: .get, url: url, parameters: parameters, accessToken: accessToken, xTidalToken: xTidalToken)
	}
	
	static func get<Result: Decodable>(url: URL, parameters: [String: String], accessToken: String?, xTidalToken: String?, decoder: JSONDecoder = .custom) async throws -> Result {
		let response = try await request(method: .get, url: url, parameters: parameters, accessToken: accessToken, xTidalToken: xTidalToken)
		return try decoder.decode(Result.self, from: response.data)
	}
	
	static func post(url: URL, parameters: [String: String], etag: Int? = nil, accessToken: String?, xTidalToken: String?) async throws -> Response {
		try await request(method: .post, url: url, parameters: parameters, etag: etag, accessToken: accessToken, xTidalToken: xTidalToken)
	}
	
	static func post<Result: Decodable>(url: URL, parameters: [String: String], etag: Int? = nil, accessToken: String?, xTidalToken: String?, decoder: JSONDecoder = .custom) async throws -> Result {
		let response = try await request(method: .post, url: url, parameters: parameters, etag: etag, accessToken: accessToken, xTidalToken: xTidalToken)
		return try decoder.decode(Result.self, from: response.data)
	}
	
	static func delete(url: URL, parameters: [String: String], etag: Int? = nil, accessToken: String?, xTidalToken: String?) async throws -> Response {
		try await request(method: .delete, url: url, parameters: parameters, etag: etag, accessToken: accessToken, xTidalToken: xTidalToken)
	}
	
	// MARK: - Downloads
	
	// Path Structure example: path/to/file -> [path, to, file]. Cannot be empty
	public static func download(_ url: URL, path: URL, overwrite: Bool = false) async throws {
//		print("=== Network Download ===")
//		print("Download URL: \(url)")
//		print("Temp Local URL: \(dataUrl)")
//		print("Final Local URL: \(path)")
//		print("=======================")
		
		try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
		
		// No need to download if we're not overwriting and file exists
		if !overwrite && FileManager.default.fileExists(atPath: path.relativePath) {
			return
		}
		
		let (downloadURL, response) = try await URLSession.shared.download(from: url)
		
		// Otherwise an error page, e.g. for an expired URL, would be stored as the file
		if let statusCode = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(statusCode) {
			try? FileManager.default.removeItem(at: downloadURL)
			throw URLError(.badServerResponse)
		}
		
		// If we want to overwrite and the file exists, delete the existing file
		if overwrite && FileManager.default.fileExists(atPath: path.relativePath) {
			try FileManager.default.removeItem(at: path)
		}
		try FileManager.default.moveItem(at: downloadURL, to: path)
	}
}
