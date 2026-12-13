//
//  XSignImportLog.swift
//  xSign v1.9.9
//
//  Nhật ký chẩn đoán việc NHẬN TỆP từ ngoài vào app (chia sẻ / "Mở bằng" từ Telegram, Tệp, Zalo…).
//  - Ghi bền vào Documents/xSign-import-log.txt (sống qua lần tắt/mở app, tối đa ~256 KB)
//  - Đồng thời in ra stdout nên cũng thấy ở Cài đặt → Nhật ký
//  - Xem / chia sẻ / sao chép ở Cài đặt → Nhật ký nhập tệp
//

import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class XSignImportLog: ObservableObject {
	static let shared = XSignImportLog()
	
	/// Các dòng gần nhất (cho màn hình xem)
	@Published private(set) var lines: [String] = []
	
	private let _queue = DispatchQueue(label: "xsign.importlog")
	private let _fileURL: URL
	private let _maxBytes = 256 * 1024
	private let _formatter: DateFormatter
	private let _lock = NSLock()
	private var _recentOpens: [String: Date] = [:]
	
	private init() {
		_fileURL = URL.documentsDirectory.appendingPathComponent("xSign-import-log.txt")
		let f = DateFormatter()
		f.locale = Locale(identifier: "en_US_POSIX")
		f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
		_formatter = f
		
		if let text = try? String(contentsOf: _fileURL, encoding: .utf8) {
			let all = text.components(separatedBy: "\n").filter { !$0.isEmpty }
			lines = Array(all.suffix(500))
		}
	}
	
	// MARK: - Ghi log
	func log(_ tag: String, _ message: String) {
		let now = Date()
		_queue.async { [self] in
			let line = "\(_formatter.string(from: now)) [\(tag)] \(message)"
			print("[XSignImport] \(line)")
			_append(line)
			DispatchQueue.main.async {
				self.lines.append(line)
				if self.lines.count > 600 {
					self.lines.removeFirst(self.lines.count - 600)
				}
			}
		}
	}
	
	func clear() {
		_queue.async { [self] in
			try? Data().write(to: _fileURL)
			DispatchQueue.main.async { self.lines.removeAll() }
		}
	}
	
	/// Toàn bộ nhật ký (đọc từ tệp)
	func fullText() -> String {
		_queue.sync {
			(try? String(contentsOf: _fileURL, encoding: .utf8)) ?? ""
		}
	}
	
	/// Sao chép nhật ký ra tệp tạm có tên theo ngày giờ để chia sẻ
	func exportCopy() -> URL? {
		let text = fullText()
		guard !text.isEmpty else { return nil }
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd-HHmmss"
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("xSign-import-log-\(f.string(from: Date())).txt")
		do {
			try text.write(to: url, atomically: true, encoding: .utf8)
			return url
		} catch {
			return nil
		}
	}
	
	private func _append(_ line: String) {
		let data = Data((line + "\n").utf8)
		let fm = FileManager.default
		if !fm.fileExists(atPath: _fileURL.path) {
			fm.createFile(atPath: _fileURL.path, contents: nil)
		}
		guard let handle = try? FileHandle(forWritingTo: _fileURL) else { return }
		do {
			try handle.seekToEnd()
			try handle.write(contentsOf: data)
			try handle.close()
		} catch {
			try? handle.close()
			return
		}
		_trimIfNeeded()
	}
	
	/// Quá ~256 KB thì bỏ nửa đầu (cắt ở đầu dòng)
	private func _trimIfNeeded() {
		guard
			let attrs = try? FileManager.default.attributesOfItem(atPath: _fileURL.path),
			let size = attrs[.size] as? NSNumber,
			size.intValue > _maxBytes,
			let data = try? Data(contentsOf: _fileURL)
		else { return }
		var tail = data.suffix(_maxBytes / 2)
		if let nl = tail.firstIndex(of: 0x0A) {
			tail = tail[tail.index(after: nl)...]
		}
		try? Data(tail).write(to: _fileURL)
	}
	
	// MARK: - Chống xử lý trùng
	/// iOS đôi khi chuyển cùng một URL hai lần (khi mở app và khi vào foreground)
	func isDuplicateOpen(_ url: URL) -> Bool {
		_lock.lock()
		defer { _lock.unlock() }
		let key = url.absoluteString
		let now = Date()
		if let last = _recentOpens[key], now.timeIntervalSince(last) < 2.0 {
			return true
		}
		_recentOpens[key] = now
		return false
	}
	
	// MARK: - Mô tả URL / thư mục
	func describe(url: URL) -> String {
		var parts: [String] = []
		parts.append("url = \(url.absoluteString)")
		parts.append("scheme = \(url.scheme ?? "-")   isFileURL = \(url.isFileURL)")
		guard url.isFileURL else { return parts.joined(separator: "\n") }
		
		let fm = FileManager.default
		parts.append("path = \(url.path)")
		parts.append("tên = \(url.lastPathComponent)   đuôi = '\(url.pathExtension)'")
		
		var isDir: ObjCBool = false
		let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
		parts.append("tồn tại = \(exists)   làThưMục = \(isDir.boolValue)   đọcĐược = \(fm.isReadableFile(atPath: url.path))")
		
		if let attrs = try? fm.attributesOfItem(atPath: url.path), let size = attrs[.size] as? NSNumber {
			parts.append("dung lượng = \(size.int64Value) byte")
		}
		
		let keys: Set<URLResourceKey> = [.typeIdentifierKey, .contentTypeKey, .isUbiquitousItemKey]
		if let rv = try? url.resourceValues(forKeys: keys) {
			let ubi = rv.isUbiquitousItem.map { String($0) } ?? "nil"
			parts.append("typeIdentifier = \(rv.typeIdentifier ?? "nil")   contentType = \(rv.contentType?.identifier ?? "nil")   iCloud = \(ubi)")
		}
		
		// vị trí: trong sandbox của app (bản sao hệ thống đặt vào Inbox) hay ngoài (Tệp / Telegram…)
		let p = url.path.replacingOccurrences(of: "/private", with: "")
		let home = NSHomeDirectory().replacingOccurrences(of: "/private", with: "")
		let inOwn = p.hasPrefix(home)
		var place = inOwn ? "TRONG sandbox của xSign" : "NGOÀI sandbox xSign (cần security-scope)"
		if url.path.contains("Inbox") { place += ", thư mục Inbox" }
		if url.path.contains("/tmp/") { place += ", trong tmp" }
		if FileManager.default.isFileFromFileProvider(at: url) { place += ", FileProvider" }
		parts.append("vị trí = \(place)")
		
		if let handle = try? FileHandle(forReadingFrom: url) {
			let head = try? handle.read(upToCount: 4)
			try? handle.close()
			let hex = head.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "-"
			parts.append("4 byte đầu = \(hex)   (zip/ipa hợp lệ = 504b0304)")
		} else {
			parts.append("mở đọc tệp = THẤT BẠI")
		}
		return parts.joined(separator: "\n")
	}
	
	func listing(of dir: URL, limit: Int = 30) -> String {
		guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
			return "(không có hoặc không đọc được)"
		}
		if names.isEmpty { return "(trống)" }
		let shown = names.sorted().prefix(limit).joined(separator: ", ")
		return "\(names.count) mục: \(shown)\(names.count > limit ? " …" : "")"
	}
	
	// MARK: - Báo cáo môi trường
	func logLaunch(launchOptions: [UIApplication.LaunchOptionsKey: Any]?) {
		log("KHỞI ĐỘNG", "════════ app khởi động (tiến trình mới) ════════")
		let state = UIApplication.shared.applicationState.rawValue
		let keys = (launchOptions?.keys.map { $0.rawValue } ?? []).sorted()
		var text = "applicationState = \(state) (0 active, 1 inactive, 2 background)   launchOptions = \(keys)"
		if let url = launchOptions?[.url] as? URL {
			text += "\nlaunchOptions[.url]:\n" + describe(url: url)
		}
		log("KHỞI ĐỘNG", text)
		logEnvironment(reason: "khởi động")
	}
	
	func logEnvironment(reason: String) {
		let info = Bundle.main.infoDictionary ?? [:]
		var out: [String] = []
		
		let version = info["CFBundleShortVersionString"] as? String ?? "?"
		let build = info["CFBundleVersion"] as? String ?? "?"
		out.append("app = \(version) (\(build))   bundle = \(Bundle.main.bundleIdentifier ?? "?")")
		out.append("iOS = \(UIDevice.current.systemVersion)   máy = \(DeviceInfo.modelIdentifier)")
		out.append("UIFileSharingEnabled = \(info["UIFileSharingEnabled"] ?? "nil")   LSSupportsOpeningDocumentsInPlace = \(info["LSSupportsOpeningDocumentsInPlace"] ?? "nil")   UISupportsDocumentBrowser = \(info["UISupportsDocumentBrowser"] ?? "nil")")
		
		if let docTypes = info["CFBundleDocumentTypes"] as? [[String: Any]] {
			for (i, doc) in docTypes.enumerated() {
				let name = doc["CFBundleTypeName"] as? String ?? "?"
				let rank = doc["LSHandlerRank"] as? String ?? "?"
				let types = (doc["LSItemContentTypes"] as? [String] ?? []).joined(separator: ", ")
				out.append("loại tệp #\(i + 1) '\(name)' rank=\(rank): \(types)")
			}
		} else {
			out.append("CFBundleDocumentTypes: KHÔNG CÓ")
		}
		if let exported = info["UTExportedTypeDeclarations"] as? [[String: Any]] {
			let ids = exported.compactMap { $0["UTTypeIdentifier"] as? String }.joined(separator: ", ")
			out.append("UTI app tự khai báo (exported): \(ids)")
		}
		
		out.append(contentsOf: _utiReport())
		out.append("tmp: \(listing(of: FileManager.default.temporaryDirectory))")
		out.append("Documents/Inbox: \(listing(of: URL.documentsDirectory.appendingPathComponent("Inbox")))")
		log("MÔI TRƯỜNG", "(\(reason))\n" + out.joined(separator: "\n"))
	}
	
	/// iOS hiểu đuôi .ipa là UTI nào? Đây là chỗ nghi ngờ chính khi lên iOS 26:
	/// nếu .ipa không còn quy về nya.asami.ipa thì tệp mang UTI của Apple và app không khớp loại tệp đã khai báo.
	private func _utiReport() -> [String] {
		var out: [String] = []
		for ext in ["ipa", "tipa"] {
			let all = UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: nil).map { $0.identifier }
			var line = ".\(ext) → UTI khớp: [\(all.joined(separator: ", "))]"
			if let main = UTType(filenameExtension: ext) {
				let parents = main.supertypes.map { $0.identifier }.sorted().joined(separator: ", ")
				line += "   UTI chính: \(main.identifier)   cha: [\(parents)]"
			} else {
				line += "   UTI chính: nil"
			}
			out.append(line)
		}
		let ours = UTType("nya.asami.ipa")
		let apple = UTType("com.apple.itunes.ipa")
		out.append("UTType('nya.asami.ipa') = \(ours?.identifier ?? "nil")   UTType('com.apple.itunes.ipa') = \(apple?.identifier ?? "nil")")
		if let ours, let apple {
			out.append("nya.asami.ipa conforms com.apple.itunes.ipa = \(ours.conforms(to: apple))   ngược lại = \(apple.conforms(to: ours))")
		}
		if let byExt = UTType(filenameExtension: "ipa"), let ours {
			out.append("UTType(đuôi ipa) == nya.asami.ipa ? \(byExt == ours)")
		}
		return out
	}
}
