//
//  FeatherApp.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import Nuke
import OSLog
import IDeviceSwift

@main
struct FeatherApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
	let heartbeat = HeartbeatManager.shared
	@StateObject var downloadManager = DownloadManager.shared
	@StateObject var accentColorManager = AccentColorManager.shared
    @StateObject var extractManager = ExtractManager.shared
	@StateObject var logsManager = LogsManager.shared
	@StateObject var libraryState = XSignLibraryState.shared
	@AppStorage(AppLanguage.key) private var _appLanguage: String = AppLanguage.vi.rawValue
	@Environment(\.scenePhase) private var _scenePhase
	let storage = Storage.shared

	var body: some Scene {
		WindowGroup {
			VStack {
                ExtractHeaderView(extractManager: extractManager)
                    .transition(.move(edge: .top).combined(with: .opacity))
				// xSign v7: ở tab Thư viện đã có thanh riêng, ẩn thanh gốc để khỏi hiện 2 chỗ
				if !libraryState.isLibraryVisible {
					DownloadHeaderView(downloadManager: downloadManager)
						.transition(.move(edge: .top).combined(with: .opacity))
				}
				VariedTabbarView()
					.environment(\.managedObjectContext, storage.context)
					.onOpenURL(perform: _handleURL)
					.transition(.move(edge: .top).combined(with: .opacity))
			}
			.environment(\.locale, Locale(identifier: _appLanguage))
			.animation(.smooth, value: downloadManager.manualDownloads.description)
            .animation(.smooth, value: extractManager.extractItems.description)
			.animation(.smooth, value: libraryState.isLibraryVisible)
			.onChange(of: _scenePhase) { phase in
				// v1.9.9: nhật ký chẩn đoán nhận tệp. Cho biết app có được đánh thức khi chia sẻ hay không
				XSignImportLog.shared.log("VÒNG ĐỜI", "scenePhase → \(phase)")
			}
			.onReceive(accentColorManager.objectWillChange) { _ in
				accentColorManager.updateGlobalTintColor()
			}
			.onAppear {
				accentColorManager.updateGlobalTintColor()
				// xSign v7: khởi động sớm để không bỏ lỡ tên tệp của lượt nhập đầu tiên
				_ = ImportProgressModel.shared
				_ = ImportedFileNames.shared
				if logsManager.isCapturing { logsManager.startCapture() }
			}
		}
	}
	
	private func _handleURL(_ url: URL) {
		let log = XSignImportLog.shared
		// v1.9.9: ghi lại MỌI URL hệ thống đưa vào app (kể cả loại không hỗ trợ) để biết lỗi nằm ở đâu
		log.log("MỞ URL", "onOpenURL được gọi\n" + log.describe(url: url))
		
		if url.scheme == "ksign" {
			if let fullPath = url.validatedScheme(after: "/source/") {
				FR.handleSource(fullPath) { }
			}
			
			if
				let fullPath = url.validatedScheme(after: "/install/"),
				let downloadURL = URL(string: fullPath)
			{
				_ = DownloadManager.shared.startDownload(from: downloadURL, id: "FeatherManualDownload_\(UUID().uuidString)")
			}
		} else {
			// v1.9.9: không phân biệt hoa thường (Telegram / Zalo có thể đổi thành .IPA)
			let ext = url.pathExtension.lowercased()
			if ext == "ipa" || ext == "tipa" {
				if log.isDuplicateOpen(url) {
					log.log("MỞ URL", "Bỏ qua: cùng URL vừa được xử lý trong 2 giây (iOS gửi trùng)")
					return
				}
				
				// v1.9.9: bản cũ gặp tệp ngoài sandbox mà startAccessing… trả về false thì BỎ QUA IM LẶNG (return),
				// nên trên iOS 26 người dùng thấy "không nhận file". Nay chỉ ghi nhận kết quả và vẫn thử nhập tiếp.
				var didStartAccessing = false
				if url.isFileURL {
					didStartAccessing = url.startAccessingSecurityScopedResource()
					log.log("MỞ URL", "startAccessingSecurityScopedResource = \(didStartAccessing)   isFileFromFileProvider = \(FileManager.default.isFileFromFileProvider(at: url))")
					if !didStartAccessing {
						log.log("MỞ URL", "Không có security-scope (bình thường nếu tệp đã nằm trong sandbox xSign). Vẫn thử nhập.")
					}
				}
				
				// xSign v1.9.0: đi cùng đường với nút "+" → Nhập từ Tệp.
				// Tạo lượt tải trong DownloadManager để thanh tiến trình (tab Ứng dụng tải về)
				// và việc ghi nhớ tên tệp gốc hoạt động với file mở từ Telegram, Zalo, WhatsApp…
				let id = "FeatherManualDownload_\(UUID().uuidString)"
				let dl = DownloadManager.shared.startArchive(from: url, id: id)
				let accessed = didStartAccessing
				DownloadManager.shared.handlePachageFile(url: url, dl: dl) { err in
					if accessed {
						url.stopAccessingSecurityScopedResource()
					}
					if let err {
						log.log("MỞ URL", "KẾT QUẢ: LỖI \(err)")
						UIAlertController.showAlertWithOk(
							title: "Error",
							message: .localized("Whoops!, something went wrong when extracting the file. \nMaybe try switching the extraction library in the settings?")
						)
					} else {
						log.log("MỞ URL", "KẾT QUẢ: nhập thành công '\(url.lastPathComponent)'")
						// bản sao hệ thống đặt trong Inbox của xSign không còn cần nữa → xóa cho nhẹ máy
						if url.isFileURL, url.path.contains("Inbox"), !FileManager.default.isFileFromFileProvider(at: url) {
							try? FileManager.default.removeItem(at: url)
						}
					}
				}
				
				return
			}
			
            if ext == "ksign" {
                UIAlertController.showAlertWithOk(title: .localized("Error"), message: .localized("xSign certificate file (.ksign) is now unsupported from v1.5.1, please refer to use .p12 and .mobileprovision instead."))
				return
            }
			
			// v1.9.9: trước đây tệp khác bị bỏ qua im lặng. Nay báo cho người dùng biết xSign đã nhận được tệp gì.
			log.log("MỞ URL", "Bỏ qua: đuôi '\(url.pathExtension)' không phải ipa / tipa / ksign")
			if url.isFileURL {
				UIAlertController.showAlertWithOk(
					title: .localized("Error"),
					message: String.localized("Tệp không được hỗ trợ (chỉ nhận .ipa và .tipa)") + "\n" + url.lastPathComponent
				)
			}
		}
	}
	
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        
        // xSign v1.9.9: ghi nhật ký khởi động TRƯỚC mọi việc khác (kể cả _clean) để thấy tmp / Inbox lúc mới mở
        XSignImportLog.shared.logLaunch(launchOptions: launchOptions)
        
        // xSign v1.9.2: chốt mặc định "Bán cục bộ" trước khi có bất kỳ lượt cài nào
        ServerInstaller.ensureDefaultServerMethod()
        
        AppLanguage.bootstrap()
        _createPipeline()
        _createSourcesDirectory()
        if !UserDefaults.standard.bool(forKey: "hasInitializedBuiltInSources") {
            _initializeBuiltInSources()
            UserDefaults.standard.set(true, forKey: "hasInitializedBuiltInSources")
            // xSign v1.9.3: cài mới đã dùng sẵn kho MDH, không cần chuyển kho
            UserDefaults.standard.set(true, forKey: "xsign.replacedKsignRepo.v1")
        } else {
            // xSign v1.9.3: bản cài từ trước → thêm kho MDH, bỏ "Ksign Repository" (một lần)
            Storage.shared.replaceKsignRepositoryWithMDH()
        }
        
        _clean()
        
        _copyServerCertificates()
        _addDefaultCertificates()

#if SERVER
        // fallback just in case xd
        _downloadSSLCertificates()
#endif
        return true
    }
    
    private func _initializeBuiltInSources() { 
        Storage.shared.addBuiltInSources()
    }
    
    private func _createPipeline() {
        DataLoader.sharedUrlCache.diskCapacity = 0
        
        let pipeline = ImagePipeline {
            let dataLoader: DataLoader = {
                let config = URLSessionConfiguration.default
                config.urlCache = nil
                return DataLoader(configuration: config)
            }()
            let dataCache = try? DataCache(name: "thewonderofyou.Feather.datacache") // disk cache
            let imageCache = Nuke.ImageCache() // memory cache
            dataCache?.sizeLimit = 500 * 1024 * 1024
            imageCache.costLimit = 100 * 1024 * 1024
            $0.dataCache = dataCache
            $0.imageCache = imageCache
            $0.dataLoader = dataLoader
            $0.dataCachePolicy = .automatic
            $0.isStoringPreviewsInMemoryCache = false
        }
        
        ImagePipeline.shared = pipeline
    }
    
    private func _createSourcesDirectory() {
        let fileManager = FileManager.default
        
        let appDirectory = URL.documentsDirectory.appendingPathComponent("App")
        try? fileManager.createDirectoryIfNeeded(at: appDirectory)
        
        let directories = ["Signed", "Unsigned", "Archives", "Server", "Tweaks"].map {
            appDirectory.appendingPathComponent($0)
        }
        
        for url in directories {
            try? fileManager.createDirectoryIfNeeded(at: url)
        }
    }
    
    private func _clean() {
        let fileManager = FileManager.default
        let tmpDirectory = fileManager.temporaryDirectory
        let log = XSignImportLog.shared
        
        guard let files = try? fileManager.contentsOfDirectory(atPath: tmpDirectory.path()) else { return }
        var removed: [String] = []
        var kept: [String] = []
        
        for file in files {
            let itemURL = tmpDirectory.appendingPathComponent(file)
            
            // xSign v1.9.9: KHÔNG xóa thư mục "<bundle>-Inbox". Đây là nơi iOS đặt bản sao của tệp được chia sẻ / "Mở bằng"
            // (Telegram, Tệp…). Bản cũ xóa sạch tmp ngay lúc mở app nên khi app được mở nguội bởi việc chia sẻ,
            // tệp đã mất trước khi onOpenURL kịp xử lý. Chỉ dọn các mục trong Inbox đã quá 1 ngày.
            if file.contains("Inbox") {
                kept.append(file)
                if let inner = try? fileManager.contentsOfDirectory(atPath: itemURL.path) {
                    for name in inner {
                        let innerURL = itemURL.appendingPathComponent(name)
                        let date = (try? innerURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                        if let date, Date().timeIntervalSince(date) > 86_400 {
                            try? fileManager.removeItem(at: innerURL)
                            removed.append("\(file)/\(name)")
                        }
                    }
                }
                continue
            }
            
            try? fileManager.removeItem(atPath: itemURL.path)
            removed.append(file)
        }
        
        log.log("DỌN TMP", "giữ lại: \(kept.isEmpty ? "(không)" : kept.joined(separator: ", "))   |   đã xóa \(removed.count) mục")
    }
    
    private func _copyServerCertificates() {
        let fileManager = FileManager.default
        let serverDirectory = URL.documentsDirectory.appendingPathComponent("App/Server")
        
        try? fileManager.createDirectoryIfNeeded(at: serverDirectory)
        
        let filesToCopy = ["server.crt", "server.pem", "commonName.txt"]
        
        for fileName in filesToCopy {
            guard let bundleURL = Bundle.main.url(forResource: fileName.components(separatedBy: ".").first!, withExtension: fileName.components(separatedBy: ".").last!) else {
                print("File \(fileName) not found in app bundle")
                continue
            }
            
            let destinationURL = serverDirectory.appendingPathComponent(fileName)
            
            try? fileManager.removeItem(at: destinationURL)
            
            do {
                try fileManager.copyItem(at: bundleURL, to: destinationURL)
            } catch {
                print("Error copying \(fileName): \(error)")
            }
        }
    }
    
    private func _addDefaultCertificates() {
            guard
                UserDefaults.standard.bool(forKey: "feather.didImportDefaultCertificates") == false,
                let signingAssetsURL = Bundle.main.url(forResource: "signing-assets", withExtension: nil)
            else {
                return
            }
            
            do {
                let folderContents = try FileManager.default.contentsOfDirectory(
                    at: signingAssetsURL,
                    includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles
                )
                
                for folderURL in folderContents {
                    guard folderURL.hasDirectoryPath else { continue }
                    
                    let certName = folderURL.lastPathComponent
                    
                    let p12Url = folderURL.appendingPathComponent("cert.p12")
                    let provisionUrl = folderURL.appendingPathComponent("cert.mobileprovision")
                    let passwordUrl = folderURL.appendingPathComponent("cert.txt")
                    
                    guard
                        FileManager.default.fileExists(atPath: p12Url.path),
                        FileManager.default.fileExists(atPath: provisionUrl.path),
                        FileManager.default.fileExists(atPath: passwordUrl.path)
                    else {
                        Logger.misc.warning("Skipping \(certName): missing required files")
                        continue
                    }
                    
                    let password = try String(contentsOf: passwordUrl, encoding: .utf8)
                    
                    FR.handleCertificateFiles(
                        p12URL: p12Url,
                        provisionURL: provisionUrl,
                        p12Password: password,
                        certificateName: certName,
                    ) { _ in
                        
                    }
                }
                UserDefaults.standard.set(true, forKey: "feather.didImportDefaultCertificates")
            } catch {
                Logger.misc.error("Failed to list signing-assets: \(error)")
            }
        }

#if SERVER
    private func _downloadSSLCertificates() {
        let serverURL = "https://backloop.dev/pack.json"
        
        FR.downloadSSLCertificates(from: serverURL) { success in
            if success {
                print("SSL certificates downloaded successfully")
            } else {
                print("Failed to download SSL certificates")
            }
        }
    }
#endif
}
