//
//  XSignTiming.swift
//  xSign v2.4.3
//
//  Ghi thời gian từng chặng ký / đóng gói / cài vào Documents/XSignTiming.log
//  (xem trong tab Dự án) để biết chặng nào chậm. Tệp tự cắt khi quá 64 KB.
//

import Foundation

enum XSignTiming {
	private static let _queue = DispatchQueue(label: "mdh.xsign.timing", qos: .utility)
	private static let _url = URL.documentsDirectory.appendingPathComponent("XSignTiming.log")
	
	static func begin() -> CFAbsoluteTime { CFAbsoluteTimeGetCurrent() }
	
	static func end(_ stage: String, _ start: CFAbsoluteTime) {
		mark(String(format: "%@ %.2fs", stage, CFAbsoluteTimeGetCurrent() - start))
	}
	
	static func mark(_ text: String) {
		let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
		_queue.async {
			let fm = FileManager.default
			if !fm.fileExists(atPath: _url.path) { fm.createFile(atPath: _url.path, contents: nil) }
			
			if let size = (try? fm.attributesOfItem(atPath: _url.path))?[.size] as? Int, size > 64 * 1024,
			   let data = try? Data(contentsOf: _url) {
				try? data.suffix(size / 2).write(to: _url)
			}
			
			guard let handle = try? FileHandle(forWritingTo: _url) else { return }
			defer { try? handle.close() }
			_ = try? handle.seekToEnd()
			try? handle.write(contentsOf: Data(line.utf8))
		}
	}
}
