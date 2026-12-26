//
//  XSignCar.swift
//  xSign v2.5.0
//
//  Thay ảnh biểu tượng (sáng / tối) bên trong Assets.car của app, để iOS tự đổi biểu tượng
//  theo giao diện sáng / tối. Chỉ thay ảnh của rendition đã có sẵn, không thêm rendition mới:
//  app nào chưa có biểu tượng tối trong Assets.car thì không thay được.
//
//  Cách làm (đã kiểm chứng bằng bản Python trên Assets.car thật, đọc lại ảnh khớp từng điểm ảnh):
//   - Assets.car là tệp BOM. Chỉ đổi khối CSI của rendition AppIcon (layout 12) có appearance cần thay.
//   - Khối CSI mới = tiêu đề + TLV giữ nguyên, thay phần ảnh (MLEC/KCBC, mỗi khối KCBC là một luồng LZFSE).
//   - Khối mới ghi nối vào cuối tệp, rồi sửa bảng chỉ mục BOM trỏ tới. Mọi khối khác giữ nguyên.
//

import Foundation
import UIKit
import Compression

enum XSignCarError: LocalizedError {
	case invalid(String)
	case noIcon
	case unsupported(String)
	
	var errorDescription: String? {
		switch self {
		case .invalid(let reason): return "Assets.car không hợp lệ: \(reason)"
		case .noIcon: return "Ứng dụng này không có biểu tượng tương ứng trong Assets.car nên không thay được."
		case .unsupported(let reason): return "Chưa hỗ trợ: \(reason)"
		}
	}
}

enum XSignCar {
	/// Tìm Assets.car của app (nằm ngay trong thư mục .app)
	static func carURL(inApp appURL: URL) -> URL? {
		let url = appURL.appendingPathComponent("Assets.car")
		return FileManager.default.fileExists(atPath: url.path) ? url : nil
	}
	
	/// Tên AppIcon khai báo trong Info.plist (CFBundleIconName), để tìm đúng facet
	static func iconNames(from info: [String: Any]) -> [String] {
		var names: [String] = []
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			if
				let icons = info[key] as? [String: Any],
				let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
				let name = primary["CFBundleIconName"] as? String
			{
				names.append(name)
			}
		}
		return names
	}
	
	/// xSign v2.6.1: không ghi gì. Trả về nil nếu thay được cả ảnh sáng lẫn tối; ngược lại là lý do.
	/// Chỉ thay được khi biểu tượng là ảnh phẳng thường. Biểu tượng nhiều lớp (iOS 26) hoặc ảnh lớn
	/// nằm trong ảnh ghép thì iOS vẫn lấy ảnh gốc dù ta đã ghi ảnh mới.
	static func unsupportedReason(carURL: URL, iconNames: [String]) -> String? {
		do {
			let found = try _iconRenditions(carURL: carURL, iconNames: iconNames)
			var flat = Set<Int>()
			var others = Set<Int>()
			
			for item in found.items {
				let layout = item.csi.u16le(36)
				switch layout {
				case 12:
					guard item.appearance == 0 || item.appearance == 1 else { continue }
					let payload = 184 + item.csi.u32le(168)
					guard
						payload + 32 <= item.csi.count,
						item.csi.subdata(in: payload..<(payload + 4)) == Data("MLEC".utf8),
						item.csi.subdata(in: (payload + 16)..<(payload + 20)) == Data("KCBC".utf8)
					else { return "kiểu mã hoá ảnh chưa hỗ trợ" }
					flat.insert(item.appearance)
				case 1010:
					continue   // danh sách cỡ ảnh
				case 1003:
					// tham chiếu tới ảnh ghép: cỡ nhỏ thì bỏ qua, cỡ màn hình chính thì không thay được
					if item.csi.u32le(12) >= 120 { others.insert(layout) }
				default:
					others.insert(layout)
				}
			}
			
			if !others.isEmpty {
				return "biểu tượng nhiều lớp hoặc ảnh ghép (layout \(others.sorted().map(String.init).joined(separator: ", ")))"
			}
			if !flat.contains(0) { return "không có ảnh sáng để thay" }
			if !flat.contains(1) { return "không có biểu tượng tối" }
			return nil
		} catch {
			return error.localizedDescription
		}
	}
	
	/// appearance: 0 = sáng, 1 = tối. Trả về số khối đã thay.
	@discardableResult
	static func replaceIcon(carURL: URL, image: UIImage, appearance: Int, iconNames: [String]) throws -> Int {
		let found = try _targets(carURL: carURL, appearance: appearance, iconNames: iconNames)
		guard !found.blocks.isEmpty else { throw XSignCarError.noIcon }
		
		// 1) Dựng toàn bộ khối mới trước, lỗi thì chưa ghi gì vào tệp
		var replacements: [(index: Int, data: Data)] = []
		var cache: [Int: Data] = [:]   // cùng kích thước thì dùng chung ảnh đã nén
		
		for (index, csi) in found.blocks {
			let width = csi.u32le(12)
			let height = csi.u32le(16)
			guard width == height, width > 0 else { throw XSignCarError.unsupported("biểu tượng không vuông") }
			
			let infoLength = csi.u32le(168)
			let payloadOffset = 184 + infoLength
			guard payloadOffset + 32 <= csi.count else { throw XSignCarError.invalid("CSI quá ngắn") }
			
			let oldPayload = csi.subdata(in: payloadOffset..<csi.count)
			guard oldPayload.prefix(4) == Data("MLEC".utf8), oldPayload.subdata(in: 16..<20) == Data("KCBC".utf8) else {
				throw XSignCarError.unsupported("kiểu mã hoá ảnh của biểu tượng")
			}
			let rowsPerChunk = oldPayload.u32le(28)
			guard rowsPerChunk > 0 else { throw XSignCarError.invalid("KCBC") }
			
			let key = width &* 100_000 &+ rowsPerChunk
			let body: Data
			if let cached = cache[key] {
				body = cached
			} else {
				body = try _encode(image: image, side: width, rowsPerChunk: rowsPerChunk)
				cache[key] = body
			}
			
			var payload = oldPayload.prefix(16)   // MLEC, giữ nguyên
			payload.append(body)
			
			var block = Data(csi.prefix(184))
			block.append(csi.subdata(in: 184..<payloadOffset))   // TLV giữ nguyên
			block.append(payload)
			_putLE32(&block, at: 180, value: payload.count)       // payloadLength
			replacements.append((index, block))
		}
		
		// 2) Ghi nối vào cuối tệp, rồi sửa bảng chỉ mục
		let handle = try FileHandle(forUpdating: carURL)
		defer { try? handle.close() }
		
		var end = try handle.seekToEnd()
		for (index, block) in replacements {
			if end % 4 != 0 {
				let pad = Int(4 - end % 4)
				try handle.write(contentsOf: Data(count: pad))
				end += UInt64(pad)
			}
			let address = end
			try handle.write(contentsOf: block)
			end += UInt64(block.count)
			
			var entry = Data()
			entry.append(_be32(Int(address)))
			entry.append(_be32(block.count))
			try handle.seek(toOffset: UInt64(found.indexOffset + 4 + 8 * index))
			try handle.write(contentsOf: entry)
			try handle.seek(toOffset: end)
		}
		try handle.synchronize()
		return replacements.count
	}
}

// MARK: - BOM / CAR
private struct CarTargets {
	let indexOffset: Int
	let blocks: [(Int, Data)]   // (chỉ số khối trong bảng chỉ mục, nội dung CSI)
}

private struct Bom {
	let data: Data
	let indexOffset: Int
	let blocks: [(address: Int, length: Int)]
	let vars: [String: Int]
	
	init(_ data: Data) throws {
		guard data.count > 64, data.prefix(8) == Data("BOMStore".utf8) else { throw XSignCarError.invalid("không phải BOMStore") }
		self.data = data
		
		indexOffset = data.u32be(16)
		let varsOffset = data.u32be(24)
		guard indexOffset + 4 <= data.count, varsOffset + 4 <= data.count else { throw XSignCarError.invalid("header") }
		
		let count = data.u32be(indexOffset)
		guard indexOffset + 4 + count * 8 <= data.count else { throw XSignCarError.invalid("bảng chỉ mục") }
		var list: [(address: Int, length: Int)] = []
		list.reserveCapacity(count)
		for i in 0..<count {
			list.append((address: data.u32be(indexOffset + 4 + 8 * i), length: data.u32be(indexOffset + 8 + 8 * i)))
		}
		blocks = list
		
		var map: [String: Int] = [:]
		let varCount = data.u32be(varsOffset)
		var p = varsOffset + 4
		for _ in 0..<varCount {
			guard p + 5 <= data.count else { throw XSignCarError.invalid("vars") }
			let index = data.u32be(p)
			let length = Int(data[data.startIndex + p + 4])
			guard p + 5 + length <= data.count else { throw XSignCarError.invalid("vars") }
			if let name = String(data: data.subdata(in: (p + 5)..<(p + 5 + length)), encoding: .utf8) { map[name] = index }
			p += 5 + length
		}
		vars = map
	}
	
	func block(_ index: Int) throws -> Data {
		guard blocks.indices.contains(index) else { throw XSignCarError.invalid("chỉ số khối \(index)") }
		let (address, length) = blocks[index]
		guard address >= 0, length >= 0, address + length <= data.count else { throw XSignCarError.invalid("khối \(index) ngoài tệp") }
		return data.subdata(in: address..<(address + length))
	}
	
	/// Các cặp (khóa, giá trị) của cây, duyệt theo chuỗi lá. Số mục không khớp thì báo lỗi (không sửa gì).
	func entries(of name: String) throws -> [(key: Int, value: Int)] {
		guard let treeIndex = vars[name] else { throw XSignCarError.invalid("thiếu \(name)") }
		let tree = try block(treeIndex)
		guard tree.count >= 21, tree.prefix(4) == Data("tree".utf8) else { throw XSignCarError.invalid("\(name) không phải cây") }
		
		var node = tree.u32be(8)
		let expected = tree.u32be(16)
		
		// đi xuống lá trái nhất
		var guardDepth = 0
		while true {
			let page = try block(node)
			guard page.count >= 12 else { throw XSignCarError.invalid("nút cây") }
			if page.u16be(0) != 0 { break }
			node = page.u32be(12)
			guardDepth += 1
			if guardDepth > 16 { throw XSignCarError.invalid("cây quá sâu") }
		}
		
		var out: [(Int, Int)] = []
		var seen = Set<Int>()
		while true {
			guard seen.insert(node).inserted else { throw XSignCarError.invalid("vòng lặp trong cây") }
			let page = try block(node)
			let count = page.u16be(2)
			let forward = page.u32be(4)
			guard page.count >= 12 + count * 8 else { throw XSignCarError.invalid("nút lá") }
			for k in 0..<count {
				out.append((key: page.u32be(12 + 8 * k + 4), value: page.u32be(12 + 8 * k)))
			}
			if forward == 0 { break }
			node = forward
		}
		
		guard out.count == expected else { throw XSignCarError.invalid("số mục của \(name) không khớp (\(out.count)/\(expected))") }
		return out.map { (key: $0.0, value: $0.1) }
	}
}

extension XSignCar {
	fileprivate static func _targets(carURL: URL, appearance: Int, iconNames: [String]) throws -> CarTargets {
		let found = try _iconRenditions(carURL: carURL, iconNames: iconNames)
		var blocks: [(Int, Data)] = []
		for item in found.items where item.appearance == appearance && item.csi.u16le(36) == 12 {   // chỉ rendition ảnh
			blocks.append((item.block, item.csi))
		}
		return CarTargets(indexOffset: found.indexOffset, blocks: blocks)
	}
	
	/// Mọi rendition thuộc AppIcon
	fileprivate static func _iconRenditions(carURL: URL, iconNames: [String]) throws -> (indexOffset: Int, items: [(appearance: Int, block: Int, csi: Data)]) {
		let data = try Data(contentsOf: carURL, options: .mappedIfSafe)
		let bom = try Bom(data)
		
		// KEYFORMAT: 'tmfk', phiên bản, số thuộc tính, rồi danh sách mã thuộc tính (little-endian)
		guard let keyFormatIndex = bom.vars["KEYFORMAT"] else { throw XSignCarError.invalid("thiếu KEYFORMAT") }
		let keyFormat = try bom.block(keyFormatIndex)
		guard keyFormat.count >= 12 else { throw XSignCarError.invalid("KEYFORMAT") }
		let attributeCount = keyFormat.u32le(8)
		guard keyFormat.count >= 12 + attributeCount * 4 else { throw XSignCarError.invalid("KEYFORMAT") }
		var attributes: [Int] = []
		for i in 0..<attributeCount { attributes.append(keyFormat.u32le(12 + 4 * i)) }
		
		guard let appearanceIndex = attributes.firstIndex(of: 7), let identifierIndex = attributes.firstIndex(of: 17) else {
			throw XSignCarError.invalid("KEYFORMAT thiếu appearance / identifier")
		}
		
		// facet AppIcon -> identifier. Ưu tiên đúng tên trong Info.plist; không có mới lấy mọi facet "AppIcon*"
		var exact = Set<Int>()
		var loose = Set<Int>()
		for entry in try bom.entries(of: "FACETKEYS") {
			let nameData = try bom.block(entry.key)
			guard let name = String(data: nameData, encoding: .utf8) else { continue }
			let isExact = iconNames.contains(name)
			guard isExact || name.hasPrefix("AppIcon") else { continue }
			
			let value = try bom.block(entry.value)
			guard value.count >= 6 else { continue }
			let n = value.u16le(4)
			guard value.count >= 6 + n * 4 else { continue }
			for k in 0..<n where value.u16le(6 + 4 * k) == 17 {
				let id = value.u16le(6 + 4 * k + 2)
				if isExact { exact.insert(id) } else { loose.insert(id) }
			}
		}
		let identifiers = exact.isEmpty ? loose : exact
		guard !identifiers.isEmpty else { throw XSignCarError.noIcon }
		
		var items: [(appearance: Int, block: Int, csi: Data)] = []
		var seen = Set<Int>()
		for entry in try bom.entries(of: "RENDITIONS") {
			let key = try bom.block(entry.key)
			guard key.count >= attributeCount * 2 else { continue }
			guard identifiers.contains(key.u16le(2 * identifierIndex)) else { continue }
			guard seen.insert(entry.value).inserted else { continue }
			
			let csi = try bom.block(entry.value)
			guard csi.count >= 184, csi.prefix(4) == Data("ISTC".utf8) else { throw XSignCarError.invalid("CSI") }
			items.append((appearance: key.u16le(2 * appearanceIndex), block: entry.value, csi: csi))
		}
		
		return (indexOffset: bom.indexOffset, items: items)
	}
	
	/// Ảnh vuông -> BGRA premultiplied, nền đen (biểu tượng app phải không trong suốt), chia khối KCBC, mỗi khối LZFSE
	fileprivate static func _encode(image: UIImage, side: Int, rowsPerChunk: Int) throws -> Data {
		guard let cgImage = _cgImage(from: image) else { throw XSignCarError.invalid("không đọc được ảnh") }
		
		let bytesPerRow = side * 4
		var pixels = [UInt8](repeating: 0, count: bytesPerRow * side)
		let drew: Bool = pixels.withUnsafeMutableBytes { buffer in
			guard
				let space = CGColorSpace(name: CGColorSpace.sRGB),
				let context = CGContext(
					data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
					space: space,
					bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
				)
			else { return false }
			
			let rect = CGRect(x: 0, y: 0, width: side, height: side)
			context.setFillColor(UIColor.black.cgColor)
			context.fill(rect)
			context.interpolationQuality = .high
			context.draw(cgImage, in: rect)
			return true
		}
		guard drew else { throw XSignCarError.invalid("không tạo được bitmap") }
		
		var result = Data()
		var row = 0
		while row < side {
			let rows = min(rowsPerChunk, side - row)
			let start = row * bytesPerRow
			let count = rows * bytesPerRow
			
			let capacity = count + 64 * 1024
			var output = [UInt8](repeating: 0, count: capacity)
			let written: Int = pixels.withUnsafeBufferPointer { source in
				compression_encode_buffer(&output, capacity, source.baseAddress! + start, count, nil, COMPRESSION_LZFSE)
			}
			guard written > 0 else { throw XSignCarError.invalid("nén LZFSE thất bại") }
			
			result.append(Data("KCBC".utf8))
			result.append(_le32(0))
			result.append(_le32(0))
			result.append(_le32(rows))
			result.append(_le32(written))
			result.append(contentsOf: output[0..<written])
			row += rows
		}
		return result
	}
	
	fileprivate static func _cgImage(from image: UIImage) -> CGImage? {
		if let cg = image.cgImage, image.imageOrientation == .up { return cg }
		// vẽ lại để áp dụng hướng ảnh
		let size = image.size
		guard size.width > 0, size.height > 0 else { return nil }
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.opaque = false
		return UIGraphicsImageRenderer(size: size, format: format).image { _ in
			image.draw(in: CGRect(origin: .zero, size: size))
		}.cgImage
	}
	
	fileprivate static func _le32(_ value: Int) -> Data {
		var v = UInt32(truncatingIfNeeded: value).littleEndian
		return Data(bytes: &v, count: 4)
	}
	
	fileprivate static func _be32(_ value: Int) -> Data {
		var v = UInt32(truncatingIfNeeded: value).bigEndian
		return Data(bytes: &v, count: 4)
	}
	
	fileprivate static func _putLE32(_ data: inout Data, at offset: Int, value: Int) {
		let bytes = _le32(value)
		for i in 0..<4 { data[data.startIndex + offset + i] = bytes[bytes.startIndex + i] }
	}
}

// MARK: - Đọc số nguyên từ Data (chỉ số tính từ đầu dữ liệu)
private extension Data {
	func u16le(_ o: Int) -> Int { Int(self[startIndex + o]) | Int(self[startIndex + o + 1]) << 8 }
	func u16be(_ o: Int) -> Int { Int(self[startIndex + o]) << 8 | Int(self[startIndex + o + 1]) }
	func u32le(_ o: Int) -> Int {
		Int(self[startIndex + o]) | Int(self[startIndex + o + 1]) << 8 | Int(self[startIndex + o + 2]) << 16 | Int(self[startIndex + o + 3]) << 24
	}
	func u32be(_ o: Int) -> Int {
		Int(self[startIndex + o]) << 24 | Int(self[startIndex + o + 1]) << 16 | Int(self[startIndex + o + 2]) << 8 | Int(self[startIndex + o + 3])
	}
}
