//
//  XSignQuickInstall.swift
//  xSign v2.1.0
//
//  Hộp thoại "Cài nhanh" cho tệp nhận từ app khác. Tệp CHỈ vào Thư viện khi người dùng chọn;
//  đóng hộp thoại thì tệp tạm bị xoá.
//

import SwiftUI
import UIKit
import CoreData
import Combine
import ZIPFoundation
import NimbleExtensions

// MARK: - Thông tin đọc từ IPA (không giải nén cả tệp)
struct XSignPackageInfo {
	var name: String?
	var identifier: String?
	var version: String?
	var icon: UIImage?
	var size: String = ""
	
	static func read(_ url: URL) -> XSignPackageInfo {
		var info = XSignPackageInfo()
		
		if let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber {
			info.size = ByteCountFormatter.string(fromByteCount: bytes.int64Value, countStyle: .file)
		}
		
		guard let archive = try? Archive(url: url, accessMode: .read) else { return info }
		
		var plistEntry: ZIPFoundation.Entry?
		var images: [ZIPFoundation.Entry] = []
		
		for entry in archive {
			let parts = entry.path.split(separator: "/")
			guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app") else { continue }
			if parts[2] == "Info.plist" { plistEntry = entry }
			if parts[2].hasSuffix(".png") { images.append(entry) }
		}
		
		func data(of entry: ZIPFoundation.Entry) -> Data? {
			var result = Data()
			guard (try? archive.extract(entry, consumer: { result.append($0) })) != nil else { return nil }
			return result
		}
		
		guard
			let plistEntry,
			let plistData = data(of: plistEntry),
			let plist = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any]
		else {
			return info
		}
		
		info.name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String)
		info.identifier = plist["CFBundleIdentifier"] as? String
		info.version = plist["CFBundleShortVersionString"] as? String
		
		let icons = plist["CFBundleIcons"] as? [String: Any]
		let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
		if let iconName = (primary?["CFBundleIconFiles"] as? [String])?.last {
			let best = images
				.filter { ($0.path as NSString).lastPathComponent.hasPrefix(iconName) }
				.max { $0.uncompressedSize < $1.uncompressedSize }
			if let best, let iconData = data(of: best) {
				info.icon = UIImage(data: iconData)
			}
		}
		
		return info
	}
}

// MARK: - Điều phối
final class XSignQuickInstall: ObservableObject {
	static let shared = XSignQuickInstall()
	
	/// App vừa nhập, đang chờ Thư viện mở màn hình ký
	@Published var pendingSign: AnyApp?
	
	private var _queue: [(staged: URL, fileName: String)] = []
	private var _isPresenting = false
	
	/// Gọi trên main thread
	func offer(staged: URL, fileName: String) {
		_queue.append((staged, fileName))
		_presentNext()
	}
	
	private func _presentNext(retries: Int = 20) {
		guard !_isPresenting, let item = _queue.first else { return }
		
		// App vừa mở có thể chưa có cửa sổ, chờ một chút
		guard let top = UIApplication.topViewController(), top.view.window != nil, !top.isBeingDismissed else {
			if retries > 0 {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self._presentNext(retries: retries - 1) }
			}
			return
		}
		
		_isPresenting = true
		_queue.removeFirst()
		
		weak var presented: UIViewController?
		let view = XSignQuickInstallView(staged: item.staged, fileName: item.fileName) { action in
			presented?.dismiss(animated: true) {
				self._isPresenting = false
				self._perform(action, staged: item.staged, fileName: item.fileName)
				self._presentNext()
			}
		}
		let controller = UIHostingController(rootView: view)
		controller.modalPresentationStyle = .overFullScreen
		controller.modalTransitionStyle = .crossDissolve
		controller.view.backgroundColor = .clear
		presented = controller
		top.present(controller, animated: true)
	}
	
	private func _perform(_ action: XSignQuickInstallView.Action, staged: URL, fileName: String) {
		let directory = staged.deletingLastPathComponent()
		
		guard action != .cancel else {
			try? FileManager.default.removeItem(at: directory)
			return
		}
		
		let dl = DownloadManager.shared.startArchive(from: staged, id: "FeatherManualDownload_\(UUID().uuidString)")
		
		DownloadManager.shared.handlePachageFile(url: staged, dl: dl) { error in
			try? FileManager.default.removeItem(at: directory)
			
			if let error {
				XSignImport.showError(error, fileName: fileName)
				return
			}
			
			guard action == .signAndInstall else { return }
			
			let request = NSFetchRequest<Imported>(entityName: "Imported")
			request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
			request.fetchLimit = 1
			if let app = (try? Storage.shared.context.fetch(request))?.first {
				self.pendingSign = AnyApp(base: app, signAndInstall: true)
			}
		}
	}
}

// MARK: - Mở màn hình ký từ Thư viện
struct XSignPendingSign: ViewModifier {
	@Binding var selection: AnyApp?
	
	func body(content: Content) -> some View {
		content.onReceive(XSignQuickInstall.shared.$pendingSign) { app in
			guard let app else { return }
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
				XSignQuickInstall.shared.pendingSign = nil
				selection = app
			}
		}
	}
}

// MARK: - Giao diện
struct XSignQuickInstallView: View {
	enum Action { case cancel, importOnly, signAndInstall }
	
	let staged: URL
	let fileName: String
	let onAction: (Action) -> Void
	
	@State private var _info: XSignPackageInfo?
	
	var body: some View {
		ZStack {
			Color.black.opacity(0.55).ignoresSafeArea()
			
			VStack(spacing: 14) {
				HStack {
					Label(String.localized("Quick Install"), systemImage: "bolt.fill")
						.font(.title3.bold())
					Spacer()
					Button { onAction(.cancel) } label: {
						Image(systemName: "xmark.circle.fill")
							.font(.title2)
							.foregroundStyle(.secondary)
					}
				}
				
				HStack(spacing: 12) {
					Group {
						if let icon = _info?.icon {
							Image(uiImage: icon).resizable()
						} else {
							Image(systemName: "shippingbox.fill").resizable().scaledToFit().padding(14)
						}
					}
					.frame(width: 62, height: 62)
					.background(Color(.tertiarySystemFill))
					.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
					
					VStack(alignment: .leading, spacing: 4) {
						Text(_info?.name ?? fileName).font(.headline).lineLimit(2)
						Text(_info?.identifier ?? (_info == nil ? String.localized("Reading IPA information…") : ""))
							.font(.caption.monospaced())
							.foregroundStyle(.secondary)
							.lineLimit(1)
					}
					Spacer(minLength: 0)
				}
				
				VStack(spacing: 8) {
					_row("Bundle ID", _info?.identifier)
					_row(.localized("Version"), _info?.version)
					_row(.localized("Size"), _info?.size)
					_row(.localized("File name"), fileName)
				}
				.padding(12)
				.background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
				
				Button { onAction(.signAndInstall) } label: {
					Label(String.localized("Sign & Install"), systemImage: "signature")
						.frame(maxWidth: .infinity)
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.large)
				
				HStack {
					Button { onAction(.cancel) } label: {
						Text(String.localized("Cancel")).frame(maxWidth: .infinity)
					}
					Button { onAction(.importOnly) } label: {
						Text(String.localized("Import to Apps")).frame(maxWidth: .infinity)
					}
				}
				.buttonStyle(.bordered)
				.controlSize(.large)
			}
			.padding(18)
			.background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
			.frame(maxWidth: 420)
			.padding(20)
		}
		.onAppear {
			let url = staged
			DispatchQueue.global(qos: .userInitiated).async {
				let info = XSignPackageInfo.read(url)
				DispatchQueue.main.async { _info = info }
			}
		}
	}
	
	private func _row(_ title: String, _ value: String?) -> some View {
		HStack {
			Text(title).foregroundStyle(.secondary)
			Spacer()
			Text(value ?? "—").lineLimit(1).truncationMode(.middle)
		}
		.font(.subheadline)
	}
}
