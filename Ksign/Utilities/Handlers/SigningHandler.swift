//
//  SigningHandler.swift
//  Feather
//
//  Created by samara on 17.04.2025.
//

import Foundation
import Zsign
import UIKit
import OSLog

final class SigningHandler: NSObject {
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _movedAppPath: URL?
	// using uuid string is the best way to find the
	// app we want to sign, it does not matter what
	// type of app it is
	private var _app: AppInfoPresentable
	private var _options: Options
	private let _uniqueWorkDir: URL
	// the options struct is not gonna decode these so
	// we're just going to do this. If appicon is not
	// specified, we're not going to modify the app
	// icon. If the cert pair is not there, fallback
	// to adhoc signing (if the option is on, otherwise
	// throw an error
	var appIcon: UIImage?
	/// xSign v2.5.0: biểu tượng tối, ghi vào Assets.car (chỉ thay được khi app đã có sẵn biểu tượng tối)
	var darkIcon: UIImage?
	var appCertificate: CertificatePair?
	
	init(app: AppInfoPresentable, options: Options = OptionsManager.shared.options) {
		self._app = app
		self._options = options
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherSigning_\(_uuid)", isDirectory: true)
		super.init()
	}
	
	/// xSign v7.3: báo chặng cho hộp thoại ký. stage 1 = Chuẩn bị, 2 = Đang ký, 3 = Đóng gói; fraction 0...1
	var onProgress: ((Int, Double) -> Void)?
	private func _report(_ stage: Int, _ fraction: Double) { onProgress?(stage, fraction) }
	
	/// Nhật ký + tên bước cho hộp thoại "Đang xử lý"
	private func _log(_ source: String, _ message: String, level: String = "I") {
		SigningProgressCenter.shared.log(source, message, level: level)
	}
	
	private func _step(_ title: String) {
		SigningProgressCenter.shared.setStep(title)
	}
	
	func copy() async throws {
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}

		_report(1, 0.05)
		try _fileManager.createDirectoryIfNeeded(at: _uniqueWorkDir)
		
		let movedAppURL = _uniqueWorkDir.appendingPathComponent(appUrl.lastPathComponent)
		
		print(appUrl)
		print(movedAppURL)
		
		try _fileManager.copyItem(at: appUrl, to: movedAppURL)
		_movedAppPath = movedAppURL
		_report(1, 0.4)
		print("[\(_uuid)] Moved Payload to: \(movedAppURL.path)")
	}
	
	func modify() async throws {
		guard let movedAppPath = _movedAppPath else {
			throw SigningFileHandlerError.appNotFound
		}
		
		_step(String.localized("Editing app info"))
		guard
			let infoDictionary = NSDictionary(
				contentsOf: movedAppPath.appendingPathComponent("Info.plist")
			)!.mutableCopy() as? NSMutableDictionary
		else {
			throw SigningFileHandlerError.infoPlistNotFound
		}
		
		try await _modifyDict(using: infoDictionary, with: _options, to: movedAppPath)
		_log("Hồ sơ", "Đã cập nhật Info.plist")
		_report(1, 0.55)
		
		// xSign v2.6.1:
		// - Có biểu tượng tối và Assets.car thay được (ảnh phẳng): ghi ảnh tối + ảnh sáng vào Assets.car,
		//   giữ nguyên CFBundleIconName để iOS tự đổi theo giao diện.
		// - Còn lại, nếu có đổi biểu tượng chính: dùng tệp PNG rời (app như Instagram vẫn đổi được).
		var iconWrittenToCar = false
		if let dark = darkIcon {
			_step(String.localized("Replacing icon"))
			do {
				guard let car = XSignCar.carURL(inApp: movedAppPath) else { throw XSignCarError.noIcon }
				let names = XSignCar.iconNames(from: (infoDictionary as NSDictionary) as? [String: Any] ?? [:])
				if let reason = XSignCar.unsupportedReason(carURL: car, iconNames: names) {
					throw XSignCarError.unsupported(reason)
				}
				let darkCount = try XSignCar.replaceIcon(carURL: car, image: dark, appearance: 1, iconNames: names)
				_log("Biểu tượng", "Đã thay biểu tượng tối (\(darkCount) mục trong Assets.car)")
				if let light = appIcon {
					let lightCount = try XSignCar.replaceIcon(carURL: car, image: light, appearance: 0, iconNames: names)
					_log("Biểu tượng", "Đã thay biểu tượng chính (\(lightCount) mục trong Assets.car)")
					iconWrittenToCar = true
				}
			} catch {
				_log("Biểu tượng", "Không thay được biểu tượng tối: \(error.localizedDescription)", level: "W")
			}
		}
		
		if let icon = appIcon, !iconWrittenToCar {
			_step(String.localized("Replacing icon"))
			try await _modifyDict(using: infoDictionary, for: icon, to: movedAppPath)
			_log("Biểu tượng", "Đã thay biểu tượng chính")
		}
		
		if let name = _options.appName {
			try await _modifyLocalesForName(name, for: movedAppPath)
		}
		
		if _options.removeWatchPlaceholder {
			try await _removePlaceholderWatch(for: movedAppPath)
		}
		
		if !_options.removeFiles.isEmpty {
			try await _removeFiles(for: movedAppPath, from: _options.removeFiles)
		}
		
        try await _removeCodeSignature(for: movedAppPath)
		try await _removeProvisioning(for: movedAppPath)
		_log("Hồ sơ", "Đã xoá chữ ký và provisioning cũ")
		_report(1, 0.7)
		
        _step(String.localized("Fixing dependencies"))
        // xSign v2.4.3: chỉ inject MỘT lần (trước đây gọi 2 lần: mỗi tweak bị chép / chèn lặp lại)
        let injectStart = CFAbsoluteTimeGetCurrent()
        try await _inject(for: movedAppPath, with: _options.injectionFiles, with: _options)
        _log("Tiêm", String(format: "Đã xử lý các plugin tiêm (%d tệp, %.1fs)", _options.injectionFiles.count, CFAbsoluteTimeGetCurrent() - injectStart))
        
        if _options.experiment_supportLiquidGlass {
            try await _locateMachosAndChangeToSDK26(for: movedAppPath)
        }
        
        if #available(iOS 19, *) {
            try await _locateMachosAndFixupArm64eSlice(for: movedAppPath)
        }
		
        _report(1, 0.9)
        let handler = ZsignHandler(appUrl: movedAppPath, options: _options, cert: appCertificate)
        try await handler.disinject()
        _report(1, 1.0)
		_log("Hệ thống", "Chuẩn bị xong")
		
		if !_options.onlyModify {
			_report(2, 0.05)
			let handler = ZsignHandler(appUrl: movedAppPath, options: _options, cert: appCertificate)
			let signStart = CFAbsoluteTimeGetCurrent()
			_step(String.localized("Signing app"))
			_log("Zsign", "Bắt đầu ký")
			defer {
				_log("Zsign", String(format: "Ký xong (%.1fs)", CFAbsoluteTimeGetCurrent() - signStart))
			}
			
			if _options.doAdhocSigning {
				try await handler.adhocSign()
			} else if (appCertificate != nil) {
				try await handler.sign()
			} else {
				throw SigningFileHandlerError.missingCertifcate
			}
		}
        _report(2, 1.0)
        _report(3, 0.15)
        _step(String.localized("Packaging"))
        try await self.move()
        _report(3, 0.6)
        try await self.addToDatabase()
        _report(3, 1.0)

        if let error = handler.hadError {
            throw error
        }
	}
	
	func move() async throws {
		guard let movedAppPath = _movedAppPath else {
			throw SigningFileHandlerError.appNotFound
		}
		
		var destinationURL = try await _directory()
		
		try _fileManager.createDirectoryIfNeeded(at: destinationURL)
		
		destinationURL = destinationURL.appendingPathComponent(movedAppPath.lastPathComponent)
		
		try _fileManager.moveItem(at: movedAppPath, to: destinationURL)
		print("[\(_uuid)] Moved App to: \(destinationURL.path)")
		try? _fileManager.removeItem(at: _uniqueWorkDir)
	}
	
	func addToDatabase() async throws {
		let app = try await _directory()
		
		guard let appUrl = _fileManager.getPath(in: app, for: "app") else {
			return
		}
		
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let bundle = Bundle(url: appUrl)

            Storage.shared.addSigned(
                uuid: _uuid,
                certificate: _options.doAdhocSigning ? nil : appCertificate,
                appName: bundle?.name,
                appIdentifier: bundle?.bundleIdentifier,
                appVersion: bundle?.version,
                appIcon: bundle?.iconFileName
            ) { _ in
                Logger.signing.info("[\(self._uuid)] Added to database")
                continuation.resume()
            }
		}
	}
	
	private func _directory() async throws -> URL {
		// Documents/App/Signed/\(UUID)
		_fileManager.signed(_uuid)
	}
	
	func clean() async throws {
		try _fileManager.removeFileIfNeeded(at: _uniqueWorkDir)
	}
}

extension SigningHandler {
	private func _modifyDict(using infoDictionary: NSMutableDictionary, with options: Options, to app: URL) async throws {
		if options.fileSharing { infoDictionary.setObject(true, forKey: "UISupportsDocumentBrowser" as NSCopying) }
		if options.itunesFileSharing { infoDictionary.setObject(true, forKey: "UIFileSharingEnabled" as NSCopying) }
		if options.proMotion { infoDictionary.setObject(true, forKey: "CADisableMinimumFrameDurationOnPhone" as NSCopying) }
		if options.gameMode { infoDictionary.setObject(true, forKey: "GCSupportsGameMode" as NSCopying)}
		if options.ipadFullscreen { infoDictionary.setObject(true, forKey: "UIRequiresFullScreen" as NSCopying) }
		if options.removeSupportedDevices { infoDictionary.removeObject(forKey: "UISupportedDevices") }
		if options.removeURLScheme { infoDictionary.removeObject(forKey: "CFBundleURLTypes") }
		if options.experiment_supportLiquidGlass {infoDictionary.removeObject(forKey: "UIDesignRequiresCompatibility") }
		if options.experiment_disableLiquidGlass { infoDictionary.setObject(true, forKey: "UIDesignRequiresCompatibility" as NSCopying) }	
		
		// these are for picker arrays, we check if the default option is named "Default" before applying
		if options.appAppearance != Options.defaultOptions.appAppearance {
			infoDictionary.setObject(options.appAppearance, forKey: "UIUserInterfaceStyle" as NSCopying)
		}
		if options.minimumAppRequirement != Options.defaultOptions.minimumAppRequirement {
			infoDictionary.setObject(options.minimumAppRequirement, forKey: "MinimumOSVersion" as NSCopying)
		}
		
		// this is because only zsign modified these
		if options.onlyModify {
			if let customIdentifier = options.appIdentifier {
				infoDictionary.setObject(customIdentifier, forKey: "CFBundleIdentifier" as NSCopying)
			}
			if let customName = options.appName {
				infoDictionary.setObject(customName, forKey: "CFBundleDisplayName" as NSCopying)
				infoDictionary.setObject(customName, forKey: "CFBundleName" as NSCopying)
			}
			if let customVersion = options.appVersion {
				infoDictionary.setObject(customVersion, forKey: "CFBundleShortVersionString" as NSCopying)
				infoDictionary.setObject(customVersion, forKey: "CFBundleVersion" as NSCopying)
			}
		}
		
		try infoDictionary.write(to: app.appendingPathComponent("Info.plist"))
	}
	
	private func _modifyDict(using infoDictionary: NSMutableDictionary, for image: UIImage, to app: URL) async throws {
		// (tên tệp, cạnh tính bằng điểm ảnh)
		let files: [(name: String, side: CGFloat)] = [
			("xSignIcon60x60@2x.png", 120),
			("xSignIcon60x60@3x.png", 180),
			("xSignIcon76x76@2x~ipad.png", 152),
			("xSignIcon83.5x83.5@2x~ipad.png", 167)
		]
		
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.opaque = true
		
		for file in files {
			let rect = CGRect(x: 0, y: 0, width: file.side, height: file.side)
			let data = UIGraphicsImageRenderer(size: rect.size, format: format).pngData { context in
				UIColor.black.setFill()
				context.fill(rect)
				image.draw(in: rect)
			}
			try data.write(to: app.appendingPathComponent(file.name))
		}
		
		// Khoá ở cấp ngoài cùng cũng trỏ tới biểu tượng gốc, phải bỏ
		for key in ["CFBundleIconName", "CFBundleIconFile", "CFBundleIconFiles"] {
			infoDictionary.removeObject(forKey: key)
		}
		
		let variants: [(key: String, files: [String])] = [
			("CFBundleIcons", ["xSignIcon60x60"]),
			("CFBundleIcons~ipad", ["xSignIcon60x60", "xSignIcon76x76", "xSignIcon83.5x83.5"])
		]
		for variant in variants {
			// giữ biểu tượng thay thế của app, chỉ thay biểu tượng chính
			var icons = infoDictionary[variant.key] as? [String: Any] ?? [:]
			icons["CFBundlePrimaryIcon"] = ["CFBundleIconFiles": variant.files]
			infoDictionary[variant.key] = icons
		}
		
		try infoDictionary.write(to: app.appendingPathComponent("Info.plist"))
	}
	
	private func _removePlaceholderWatch(for app: URL) async throws {
		let path = app.appendingPathComponent("com.apple.WatchPlaceholder")
		try _fileManager.removeFileIfNeeded(at: path)
	}
	
	private func _removeFiles(for app: URL, from appendingComponent: [String]) async throws {
		let filesToRemove = appendingComponent.map {
			app.appendingPathComponent($0)
		}
		
		for url in filesToRemove {
			try _fileManager.removeFileIfNeeded(at: url)
		}
	}
	
	private func _modifyLocalesForName(_ name: String, for app: URL) async throws {
		let localizationBundles = try _fileManager
			.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "lproj" }
		
		localizationBundles.forEach { bundleURL in
			let plistURL = bundleURL.appendingPathComponent("InfoPlist.strings")
			
			guard
				_fileManager.fileExists(atPath: plistURL.path),
				let dictionary = NSMutableDictionary(contentsOf: plistURL)
			else {
				return
			}
			
			dictionary["CFBundleDisplayName"] = name
			dictionary.write(toFile: plistURL.path, atomically: true)
		}
	}
    
    private func _removeCodeSignature(for app: URL) async throws {
        let provisioningFilePath = app.appendingPathComponent("_CodeSignature")
        try _fileManager.removeFileIfNeeded(at: provisioningFilePath)
    }
	
	private func _removeProvisioning(for app: URL) async throws {
		let provisioningFilePath = app.appendingPathComponent("embedded.mobileprovision")
		try _fileManager.removeFileIfNeeded(at: provisioningFilePath)
	}
	
	private func _inject(for app: URL, with tweaks: [URL], with options: Options) async throws {
		let handler = TweakHandler(app: app, with: tweaks, options: options)
		do {
			try await handler.getInputFiles()
		} catch {
			throw error
		}
	}
    private func _locateMachosAndChangeToSDK26(for app: URL) async throws {
        if let url = Bundle(url: app)?.executableURL {
            LCPatchMachOForSDK26(app.appendingPathComponent(url.relativePath).relativePath)
        }
    }
    
    @available(iOS 19, *)
    private func _locateMachosAndFixupArm64eSlice(for app: URL) async throws {
        let machoFiles = _enumerateFiles(at: app) {
            $0.hasSuffix(".dylib") || $0.hasSuffix(".framework")
        }
        
        for fileURL in machoFiles {
            switch fileURL.pathExtension {
            case "dylib":
                LCPatchMachOFixupARM64eSlice(fileURL.path)
            case "framework":
                if
                    let bundle = Bundle(url: fileURL),
                    let execURL = bundle.executableURL
                {
                    LCPatchMachOFixupARM64eSlice(execURL.path)
                }
            default:
                continue
            }
        }
    }
    
    private func _enumerateFiles(at base: URL, where predicate: (String) -> Bool) -> [URL] {
        guard let fileEnum = _fileManager.enumerator(atPath: base.path) else {
            return []
        }
        
        var results: [URL] = []
        
        while let file = fileEnum.nextObject() as? String {
            if predicate(file) {
                results.append(base.appendingPathComponent(file))
            }
        }
        
        return results
    }
}

enum SigningFileHandlerError: Error, LocalizedError {
	case appNotFound
	case infoPlistNotFound
	case missingCertifcate
	case disinjectFailed
	case signFailed
	
	var errorDescription: String? {
		switch self {
		case .appNotFound:
			return "Unable to locate bundle path."
		case .infoPlistNotFound:
			return "Unable to locate info.plist path."
		case .missingCertifcate:
			return "No certificate was specified."
		case .disinjectFailed:
			return "Removing mach-O load paths failed."
		case .signFailed:
			return "Signing failed."
		}
	}
}
