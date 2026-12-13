//
//  XSignImport.swift
//  xSign v2.0.0
//
//  Nhận tệp .ipa / .tipa do app khác gửi sang (Telegram, Zalo, Tệp…).
//  Tệp có thể nằm ngoài vùng của xSign, nên phải xin quyền đọc rồi chép
//  vào thư mục tạm của xSign TRƯỚC khi giải nén.
//

import Foundation
import UIKit
import NimbleExtensions

enum XSignImport {
	static func importPackage(from source: URL) {
		// Luôn xin quyền, ngay trong lúc nhận URL. `false` chỉ có nghĩa là URL này
		// không cần quyền riêng (ví dụ tệp đã nằm trong Inbox), không phải là lỗi.
		let scoped = source.startAccessingSecurityScopedResource()
		
		let id = "FeatherManualDownload_\(UUID().uuidString)"
		let dl = DownloadManager.shared.startArchive(from: source, id: id)
		
		DispatchQueue.global(qos: .userInitiated).async {
			let result = Result { try XSignImport._stage(source) }
			if scoped { source.stopAccessingSecurityScopedResource() }
			
			DispatchQueue.main.async {
				XSignImport._process(result, dl: dl, source: source)
			}
		}
	}
	
	/// xSign v2.0.1: `xsignshare://import?port=&token=&name=` do Share Extension gọi.
	static func importFromShare(_ url: URL) {
		let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
		func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
		
		guard
			let port = value("port").flatMap({ UInt16($0) }),
			let token = value("token").flatMap({ UUID(uuidString: $0) }),
			let rawName = value("name"),
			let remote = URL(string: "http://127.0.0.1:\(port)/\(token.uuidString)")
		else {
			return
		}
		
		// Chỉ lấy tên tệp, không nhận đường dẫn
		let name = (rawName as NSString).lastPathComponent
		let source = FileManager.default.temporaryDirectory.appendingPathComponent(name)
		guard ["ipa", "tipa"].contains(source.pathExtension.lowercased()) else { return }
		
		let dl = DownloadManager.shared.startArchive(from: source, id: "FeatherManualDownload_\(UUID().uuidString)")
		
		URLSession.shared.downloadTask(with: remote) { temporary, response, error in
			// Tệp tạm của URLSession bị xoá khi thoát closure, nên chép ngay tại đây
			let result = Result<URL, Error> {
				guard let temporary, (response as? HTTPURLResponse)?.statusCode == 200 else {
					throw error ?? URLError(.badServerResponse)
				}
				let directory = FileManager.default.temporaryDirectory
					.appendingPathComponent("xSignIncoming_\(UUID().uuidString)", isDirectory: true)
				try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
				let destination = directory
					.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
					.appendingPathExtension(source.pathExtension.lowercased())
				try FileManager.default.moveItem(at: temporary, to: destination)
				return destination
			}
			
			DispatchQueue.main.async {
				XSignImport._process(result, dl: dl, source: source)
			}
		}.resume()
	}
	
	private static func _process(_ result: Result<URL, Error>, dl: Download, source: URL) {
		switch result {
		case .success(let staged):
			DownloadManager.shared.handlePachageFile(url: staged, dl: dl) { error in
				try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
				if let error {
					XSignImport._showError(error, fileName: source.lastPathComponent)
				} else {
					XSignImport._removeInboxCopy(source)
					// Báo rõ đã nhận, vì người dùng có thể đang ở tab khác
					UIAlertController.showAlertWithOk(
						title: "xSign",
						message: "\(source.lastPathComponent)\n" + .localized("Imported into Apps › Downloaded Apps.")
					)
				}
			}
		case .failure(let error):
			DownloadManager.shared.failImport(dl)
			_showError(error, fileName: source.lastPathComponent)
		}
	}
	
	/// Chép tệp vào `tmp/xSignIncoming_<uuid>/`. Đuôi tệp đổi thành chữ thường
	/// vì thư viện giải nén phân biệt `.IPA` với `.ipa`.
	private static func _stage(_ source: URL) throws -> URL {
		let fileManager = FileManager.default
		let directory = fileManager.temporaryDirectory
			.appendingPathComponent("xSignIncoming_\(UUID().uuidString)", isDirectory: true)
		try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
		
		let destination = directory
			.appendingPathComponent(source.deletingPathExtension().lastPathComponent)
			.appendingPathExtension(source.pathExtension.lowercased())
		
		var coordinationError: NSError?
		var copyError: Error?
		
		NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readURL in
			do {
				try fileManager.copyItem(at: readURL, to: destination)
			} catch {
				copyError = error
			}
		}
		
		if let error = copyError ?? coordinationError {
			try? fileManager.removeItem(at: directory)
			throw error
		}
		
		return destination
	}
	
	/// iOS chép tệp "Mở bằng" vào thư mục Inbox của app. Nhập xong thì xoá cho đỡ tốn chỗ.
	/// Không bao giờ đụng tới tệp nằm ngoài Inbox của xSign.
	private static func _removeInboxCopy(_ url: URL) {
		let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
		let file = url.resolvingSymlinksInPath()
		let parent = file.deletingLastPathComponent().lastPathComponent
		
		guard
			file.path.hasPrefix(home + "/"),
			parent == "Inbox" || parent.hasSuffix("-Inbox")
		else {
			return
		}
		
		try? FileManager.default.removeItem(at: file)
	}
	
	private static func _showError(_ error: Error, fileName: String) {
		let detail = (error as? ImportedFileHandlerError)?.description ?? error.localizedDescription
		UIAlertController.showAlertWithOk(
			title: .localized("Error"),
			message: "\(fileName)\n\(detail)"
		)
	}
}
