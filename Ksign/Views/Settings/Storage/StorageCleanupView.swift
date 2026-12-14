//
//  StorageCleanupView.swift
//  xSign (personal customization)
//
//  Dung lượng & Dọn dẹp.
//  v2.2.0: tổng dung lượng + thanh màu, phân bố vị trí, mục dọn dẹp mở rộng để chọn
//  từng tệp, cảnh báo dữ liệu quan trọng, nút dọn các mục đã chọn.
//
//  An toàn: cơ sở dữ liệu, tuỳ chọn, pairingFile và chứng chỉ máy chủ chỉ được đo,
//  không bao giờ xoá. Đang tải / giải nén thì không cho dọn.
//

import SwiftUI
import CoreData
import Nuke

// MARK: - Model
private enum StorageCategory: String, CaseIterable, Identifiable {
	case cache, input, unsigned, signed, archives, project, certificates, system
	
	var id: String { rawValue }
	
	var title: String {
		switch self {
		case .cache: return "Bộ nhớ đệm & tệp tạm"
		case .input: return "Tệp nhập & tải về"
		case .unsigned: return "App đã nhập"
		case .signed: return "App đã ký"
		case .archives: return "IPA đã đóng gói"
		case .project: return "Tệp trong Dự án"
		case .certificates: return "Chứng chỉ ký"
		case .system: return "Dữ liệu hệ thống"
		}
	}
	
	var detail: String {
		switch self {
		case .cache: return "Tệp tạm, ảnh và dữ liệu đệm. Xoá an toàn."
		case .input: return "IPA gốc trong Downloads và Inbox"
		case .unsigned: return "App trong mục Ứng dụng tải về"
		case .signed: return "App đã ký trong Thư viện"
		case .archives: return "Tệp IPA đã xuất / chia sẻ"
		case .project: return "Tệp, thư mục và tweak bạn lưu trong app"
		case .certificates: return "Tệp P12 và provisioning profile"
		case .system: return "Cơ sở dữ liệu, tuỳ chọn, tệp ghép đôi. Không xoá được."
		}
	}
	
	var icon: String {
		switch self {
		case .cache: return "bolt.horizontal.circle"
		case .input: return "square.and.arrow.down"
		case .unsigned: return "app.dashed"
		case .signed: return "checkmark.seal"
		case .archives: return "archivebox"
		case .project: return "folder"
		case .certificates: return "signature"
		case .system: return "lock.shield"
		}
	}
	
	var color: Color {
		switch self {
		case .cache: return .blue
		case .input: return .purple
		case .unsigned: return .green
		case .signed: return .teal
		case .archives: return .brown
		case .project: return .orange
		case .certificates: return .yellow
		case .system: return .gray
		}
	}
	
	var badge: (text: String, color: Color)? {
		switch self {
		case .input, .unsigned, .signed, .archives, .project: return ("Quan trọng", .orange)
		case .certificates: return ("Rủi ro cao", .red)
		case .cache, .system: return nil
		}
	}
	
	var warning: String? {
		switch self {
		case .input: return "Tệp gốc sẽ bị xoá; tệp chưa nhập sẽ không lấy lại được."
		case .unsigned: return "App đã nhập sẽ biến mất khỏi Thư viện."
		case .signed: return "App đã ký sẽ biến mất khỏi Thư viện (app đã cài trên máy không bị ảnh hưởng)."
		case .archives: return "Các tệp IPA đã đóng gói sẽ bị xoá."
		case .project: return "Tệp trong tab Dự án sẽ bị xoá vĩnh viễn."
		case .certificates: return "Mất chứng chỉ thì không ký được cho tới khi nhập lại."
		case .cache, .system: return nil
		}
	}
}

private struct StorageItem: Identifiable {
	let url: URL
	let name: String
	let size: Int64
	var id: String { url.path }
}

private struct StorageReport {
	var items: [StorageCategory: [StorageItem]] = [:]
	var documents: Int64 = 0
	var library: Int64 = 0
	var temporary: Int64 = 0
	
	func size(_ category: StorageCategory) -> Int64 {
		(items[category] ?? []).reduce(0) { $0 + $1.size }
	}
	
	var total: Int64 { documents + library + temporary }
}

// MARK: - View
struct StorageCleanupView: View {
	@State private var _report = StorageReport()
	@State private var _selected: Set<String> = []
	@State private var _expanded: Set<StorageCategory> = []
	@State private var _isLoading = true
	@State private var _isCleaning = false
	@State private var _confirm = false
	@State private var _message: String?
	
	private var _categories: [StorageCategory] {
		StorageCategory.allCases
			.filter { _report.size($0) > 0 }
			.sorted { _report.size($0) > _report.size($1) }
	}
	
	private var _selectedSize: Int64 {
		_report.items.values.joined()
			.filter { _selected.contains($0.id) }
			.reduce(0) { $0 + $1.size }
	}
	
	private var _warnings: [String] {
		_categories
			.filter { category in (_report.items[category] ?? []).contains { _selected.contains($0.id) } }
			.compactMap { $0.warning }
	}
	
	var body: some View {
		ScrollView {
			VStack(spacing: 14) {
				_summaryCard
				_locationCard
				_categoryCard
				_warningCard
			}
			.padding(16)
		}
		.background(Color(.systemGroupedBackground).ignoresSafeArea())
		.navigationTitle("Dung lượng")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				Button { _reload() } label: { Image(systemName: "arrow.clockwise") }
					.disabled(_isLoading || _isCleaning)
			}
		}
		.safeAreaInset(edge: .bottom) { _cleanButton }
		.onAppear { _reload() }
		.alert("Dọn mục đã chọn?", isPresented: $_confirm) {
			Button("Dọn ngay", role: .destructive) { _clean() }
			Button("Huỷ", role: .cancel) { }
		} message: {
			Text(verbatim: "Sẽ giải phóng khoảng \(_format(_selectedSize)). Không thể hoàn tác.")
		}
		.alert("Thông báo", isPresented: Binding(get: { _message != nil }, set: { if !$0 { _message = nil } })) {
			Button("OK", role: .cancel) { }
		} message: {
			Text(verbatim: _message ?? "")
		}
	}
}

// MARK: - Cards
extension StorageCleanupView {
	private func _card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 12, content: content)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(18)
			.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
	}
	
	private var _summaryCard: some View {
		_card {
			HStack(alignment: .firstTextBaseline) {
				Text("Dung lượng xSign").font(.headline)
				Spacer()
				if _isLoading {
					ProgressView()
				} else {
					Text(verbatim: _format(_report.total)).font(.title2.bold())
				}
			}
			Text("Gồm tệp, bộ nhớ đệm và dữ liệu tạm của ứng dụng này")
				.font(.footnote).foregroundStyle(.secondary)
			_colorBar
			HStack(alignment: .bottom) {
				VStack(alignment: .leading, spacing: 2) {
					Text("Đã chọn để giải phóng").font(.footnote).foregroundStyle(.secondary)
					Text(verbatim: _format(_selectedSize)).font(.title3.bold())
				}
				Spacer()
				Text("Mặc định chỉ chọn bộ nhớ đệm an toàn")
					.font(.caption).foregroundStyle(.secondary)
					.multilineTextAlignment(.trailing)
			}
		}
	}
	
	private var _colorBar: some View {
		GeometryReader { geometry in
			HStack(spacing: 2) {
				ForEach(_categories) { category in
					Capsule()
						.fill(category.color)
						.frame(width: max(3, geometry.size.width * _fraction(_report.size(category)) - 2))
				}
			}
			.frame(width: geometry.size.width, alignment: .leading)
			.clipped()
		}
		.frame(height: 14)
	}
	
	private var _locationCard: some View {
		_card {
			Text("Phân bố vị trí").font(.headline)
			_locationRow("Documents", _report.documents)
			_locationRow("Library", _report.library)
			_locationRow("tmp", _report.temporary)
		}
	}
	
	private func _locationRow(_ name: String, _ size: Int64) -> some View {
		VStack(spacing: 6) {
			HStack {
				Text(verbatim: name)
				Spacer()
				Text(verbatim: _format(size)).foregroundStyle(.secondary)
			}
			ProgressView(value: Double(_fraction(size)))
		}
	}
	
	private var _categoryCard: some View {
		_card {
			Text("Mục dọn dẹp").font(.headline)
			Text("Sắp xếp theo dung lượng. Mở rộng để chọn từng tệp.")
				.font(.footnote).foregroundStyle(.secondary)
			ForEach(_categories) { category in
				Divider()
				_categoryRow(category)
				if _expanded.contains(category) {
					ForEach(_report.items[category] ?? []) { item in
						_itemRow(item, in: category)
					}
				}
			}
		}
	}
	
	private func _checkmark(_ isOn: Bool, partial: Bool, color: Color) -> some View {
		Image(systemName: isOn ? "checkmark.circle.fill" : (partial ? "minus.circle.fill" : "circle"))
			.font(.title3)
			.foregroundStyle(isOn || partial ? color : Color.secondary)
	}
	
	private func _categoryRow(_ category: StorageCategory) -> some View {
		let ids = (_report.items[category] ?? []).map { $0.id }
		let count = ids.filter { _selected.contains($0) }.count
		let locked = category == .system
		
		return HStack(spacing: 12) {
			Button {
				if count == ids.count {
					_selected.subtract(ids)
				} else {
					_selected.formUnion(ids)
				}
			} label: {
				_checkmark(count == ids.count && !locked, partial: count > 0 && count < ids.count, color: category.color)
			}
			.buttonStyle(.plain)
			.disabled(locked || _isCleaning)
			.opacity(locked ? 0.3 : 1)
			
			Button {
				withAnimation {
					if _expanded.contains(category) {
						_expanded.remove(category)
					} else {
						_expanded.insert(category)
					}
				}
			} label: {
				_categoryLabel(category)
			}
			.buttonStyle(.plain)
		}
	}
	
	private func _categoryLabel(_ category: StorageCategory) -> some View {
		let size = _report.size(category)
		let percent = Double(_fraction(size)) * 100
		
		return HStack(spacing: 10) {
			Image(systemName: category.icon)
				.font(.title3)
				.foregroundStyle(category.color)
				.frame(width: 28)
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: category.title).font(.subheadline.weight(.semibold))
				if let badge = category.badge {
					Text(verbatim: badge.text)
						.font(.caption2.weight(.semibold))
						.foregroundStyle(badge.color)
						.padding(.horizontal, 7)
						.padding(.vertical, 2)
						.background(badge.color.opacity(0.15), in: Capsule())
				}
				Text(verbatim: category.detail)
					.font(.caption).foregroundStyle(.secondary)
					.multilineTextAlignment(.leading)
			}
			Spacer(minLength: 4)
			VStack(alignment: .trailing, spacing: 2) {
				Text(verbatim: _format(size)).font(.subheadline)
				Text(verbatim: percent < 0.1 ? "<0.1%" : String(format: "%.0f%%", percent))
					.font(.caption2).foregroundStyle(.secondary)
			}
			Image(systemName: _expanded.contains(category) ? "chevron.down" : "chevron.right")
				.font(.caption).foregroundStyle(.secondary)
		}
		.contentShape(Rectangle())
	}
	
	private func _itemRow(_ item: StorageItem, in category: StorageCategory) -> some View {
		let isOn = _selected.contains(item.id)
		
		return Button {
			if isOn {
				_selected.remove(item.id)
			} else {
				_selected.insert(item.id)
			}
		} label: {
			HStack(spacing: 10) {
				if category != .system {
					_checkmark(isOn, partial: false, color: category.color)
				}
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: item.name).font(.footnote).lineLimit(1).truncationMode(.middle)
					Text(verbatim: item.url.path.replacingOccurrences(of: NSHomeDirectory() + "/", with: ""))
						.font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
				}
				Spacer(minLength: 4)
				Text(verbatim: _format(item.size)).font(.caption).foregroundStyle(.secondary)
			}
			.padding(.leading, 40)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(category == .system || _isCleaning)
	}
	
	@ViewBuilder
	private var _warningCard: some View {
		if !_warnings.isEmpty {
			_card {
				Label("Đã chọn dữ liệu quan trọng", systemImage: "exclamationmark.triangle.fill")
					.font(.headline)
					.foregroundStyle(.orange)
				ForEach(_warnings, id: \.self) { warning in
					Text(verbatim: "• " + warning).font(.footnote).foregroundStyle(.secondary)
				}
			}
		}
	}
	
	@ViewBuilder
	private var _cleanButton: some View {
		if _selectedSize > 0 {
			Button {
				_confirm = true
			} label: {
				HStack {
					if _isCleaning { ProgressView() }
					Text(verbatim: _isCleaning ? "Đang dọn…" : "Dọn mục đã chọn \(_format(_selectedSize))")
						.fontWeight(.semibold)
				}
				.frame(maxWidth: .infinity)
				.padding(.vertical, 6)
			}
			.buttonStyle(.borderedProminent)
			.controlSize(.large)
			.tint(_warnings.isEmpty ? Color.accentColor : Color.orange)
			.disabled(_isCleaning || _isLoading)
			.padding(.horizontal, 16)
			.padding(.vertical, 8)
		}
	}
}

// MARK: - Logic
extension StorageCleanupView {
	private func _fraction(_ size: Int64) -> CGFloat {
		_report.total > 0 ? CGFloat(size) / CGFloat(_report.total) : 0
	}
	
	private func _format(_ bytes: Int64) -> String {
		ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
	}
	
	/// Chỉ rõ kiểu để tránh trùng `fetchRequest()` do Core Data sinh ra
	private func _all<T: NSManagedObject>(_ entity: String) -> [T] {
		(try? Storage.shared.context.fetch(NSFetchRequest<T>(entityName: entity))) ?? []
	}
	
	/// Tên hiển thị của app theo uuid (đọc Core Data ở luồng chính).
	private func _appNames() -> [String: String] {
		var names: [String: String] = [:]
		for app in _all("Imported") as [Imported] {
			if let uuid = app.uuid { names[uuid] = app.name }
		}
		for app in _all("Signed") as [Signed] {
			if let uuid = app.uuid { names[uuid] = app.name }
		}
		for cert in _all("CertificatePair") as [CertificatePair] {
			if let uuid = cert.uuid { names[uuid] = cert.nickname ?? "Chứng chỉ" }
		}
		return names
	}
	
	private func _reload() {
		_isLoading = true
		let names = _appNames()
		Task { @MainActor in
			let report = await Task.detached(priority: .userInitiated) {
				StorageScanner.scan(names: names)
			}.value
			_report = report
			_selected = Set((report.items[.cache] ?? []).map { $0.id })
			_isLoading = false
		}
	}
	
	private func _clean() {
		guard DownloadManager.shared.downloads.isEmpty, ExtractManager.shared.extractItems.isEmpty else {
			_message = "Đang tải hoặc giải nén. Hãy chờ xong rồi dọn lại."
			return
		}
		
		_isCleaning = true
		let before = _report.total
		let chosen = _report.items.mapValues { items in items.filter { _selected.contains($0.id) } }
		
		// Bản ghi Core Data xoá ở luồng chính, trước khi xoá tệp
		_deleteRecords(chosen)
		
		let names = _appNames()
		Task { @MainActor in
			let report = await Task.detached(priority: .userInitiated) {
				StorageScanner.remove(chosen)
				return StorageScanner.scan(names: names)
			}.value
			_report = report
			_selected = []
			_isCleaning = false
			_message = "Đã giải phóng \(_format(max(before - report.total, 0)))."
			UINotificationFeedbackGenerator().notificationOccurred(.success)
		}
	}
	
	private func _deleteRecords(_ chosen: [StorageCategory: [StorageItem]]) {
		let context = Storage.shared.context
		let apps = Set(((chosen[.unsigned] ?? []) + (chosen[.signed] ?? [])).map { $0.url.lastPathComponent })
		let certificates = Set((chosen[.certificates] ?? []).map { $0.url.lastPathComponent })
		
		for app in _all("Imported") as [Imported] {
			if apps.contains(app.uuid ?? "") { context.delete(app) }
		}
		for app in _all("Signed") as [Signed] {
			if apps.contains(app.uuid ?? "") { context.delete(app) }
		}
		for cert in _all("CertificatePair") as [CertificatePair] {
			if certificates.contains(cert.uuid ?? "") { context.delete(cert) }
		}
		if context.hasChanges { Storage.shared.saveContext() }
	}
}

// MARK: - Scanner (chạy ở luồng nền)
private enum StorageScanner {
	static func scan(names: [String: String]) -> StorageReport {
		let fm = FileManager.default
		let documents = URL.documentsDirectory
		let app = documents.appendingPathComponent("App")
		let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
		let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
		let temporary = fm.temporaryDirectory
		
		var report = StorageReport()
		report.documents = size(documents)
		report.library = size(library)
		report.temporary = size(temporary)
		
		let tmpItems = children(temporary)
		let inboxFolders = tmpItems.filter { $0.lastPathComponent.hasSuffix("-Inbox") }
		
		report.items[.cache] = items(
			tmpItems.filter { !$0.lastPathComponent.hasSuffix("-Inbox") } + children(caches),
			names: names
		)
		report.items[.input] = items(
			children(documents.appendingPathComponent("Downloads"))
			+ children(documents.appendingPathComponent("Inbox"))
			+ inboxFolders.flatMap { children($0) },
			names: names
		)
		report.items[.unsigned] = items(children(fm.unsigned), names: names)
		report.items[.signed] = items(children(fm.signed), names: names)
		report.items[.archives] = items(children(fm.archives), names: names)
		report.items[.certificates] = items(children(fm.certificates), names: names)
		
		let reserved: Set<String> = ["App", "Downloads", "Inbox", "Certificates", "Server", "pairingFile.plist"]
		report.items[.project] = items(
			children(documents).filter { !reserved.contains($0.lastPathComponent) }
			+ children(app.appendingPathComponent("Tweaks")),
			names: names
		)
		
		// Phần còn lại (không xoá được) = tổng trừ các mục đã phân loại
		let known = StorageCategory.allCases.reduce(Int64(0)) { $0 + report.size($1) }
		let rest = max(report.total - known, 0)
		report.items[.system] = [StorageItem(url: library, name: "Cơ sở dữ liệu và cấu hình", size: rest)]
		
		return report
	}
	
	static func remove(_ chosen: [StorageCategory: [StorageItem]]) {
		let fm = FileManager.default
		
		for (category, items) in chosen where category != .system {
			for item in items {
				if category == .cache, item.url.path.contains("/Library/Caches/") {
					// Giữ lại thư mục đệm vì thư viện ảnh còn đang dùng
					if item.url.lastPathComponent == Bundle.main.bundleIdentifier {
						URLCache.shared.removeAllCachedResponses()
					} else if item.url.hasDirectoryPath {
						for child in children(item.url) { try? fm.removeItem(at: child) }
					} else {
						try? fm.removeItem(at: item.url)
					}
				} else {
					try? fm.removeItem(at: item.url)
				}
			}
			if category == .cache, !items.isEmpty {
				(ImagePipeline.shared.configuration.dataCache as? DataCache)?.removeAll()
				(ImagePipeline.shared.configuration.imageCache as? Nuke.ImageCache)?.removeAll()
			}
		}
		
		let app = URL.documentsDirectory.appendingPathComponent("App")
		for name in ["Signed", "Unsigned", "Archives", "Server", "Tweaks"] {
			try? fm.createDirectoryIfNeeded(at: app.appendingPathComponent(name))
		}
	}
	
	private static func children(_ url: URL) -> [URL] {
		(try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
	}
	
	private static func items(_ urls: [URL], names: [String: String]) -> [StorageItem] {
		urls
			.map { StorageItem(url: $0, name: names[$0.lastPathComponent] ?? $0.lastPathComponent, size: size($0)) }
			.filter { $0.size > 0 }
			.sorted { $0.size > $1.size }
	}
	
	private static func size(_ url: URL) -> Int64 {
		let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
		
		if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
			return Int64(values.totalFileAllocatedSize ?? 0)
		}
		
		guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
		
		var total: Int64 = 0
		for case let file as URL in enumerator {
			guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
			total += Int64(values.totalFileAllocatedSize ?? 0)
		}
		return total
	}
}
