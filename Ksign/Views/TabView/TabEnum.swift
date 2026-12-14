//
//  TabEnum.swift
//  feather
//
//  Created by samara on 22.03.2025.
//
//  xSign v1.9.5: danh sách tab trên thanh, tab mặc định và icon đọc từ `XSignTabConfig.launch`
//  (cấu hình người dùng chỉnh trong Cài đặt → Điều chỉnh thanh điều hướng).
//  xSign v1.9.8: Tệp → "Dự án", Thư viện → "Ứng dụng"; đổi icon Dự án / Ứng dụng / App Store / Tải về;
//  Tab Nguồn đã xoá (App Store thay thế, cùng nội dung); Chứng chỉ không còn là tab trên thanh (vào qua Cài đặt).
//

import SwiftUI
import NimbleViews

enum TabEnum: String, CaseIterable, Hashable {
    case files
	case library
	case settings
	case certificates
	case appstore
    case downloader
	var title: String {
		switch self {
        case .files:        return .localized("Dự án")
		case .library: 		return .localized("Ứng dụng")
		case .settings: 	return .localized("Settings")
		case .certificates:	return .localized("Certificates")
		case .appstore: 	return .localized("App Store")
        case .downloader:   return .localized("Downloads")
		}
	}
	
	/// Icon đang dùng trên thanh: icon người dùng chọn (nếu hợp lệ), không thì icon gốc
	var icon: String {
		if let custom = XSignTabConfig.launch.icons[rawValue],
		   !custom.isEmpty,
		   UIImage(systemName: custom) != nil {
			return custom
		}
		return defaultIcon
	}
	
	var defaultIcon: String {
		switch self {
        case .files:        return "shippingbox.fill"
		case .library: 		return "tray.full.fill"
		case .settings: 	return "gearshape.2"
		case .certificates: return "person.text.rectangle"
		case .appstore: 	return "globe.desk"
        case .downloader:    return "folder.fill"
		}
	}
	
	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		switch tab {
        case .files: FilesView()
		case .library: LibraryView()
		case .settings: SettingsView()
		case .certificates: NBNavigationView(.localized("Certificates")) { CertificatesView() }
		case .appstore: AppstoreView()
        case .downloader: DownloaderView()
		}
	}
	
	/// 5 tab gốc của Ksign / xSign trước v1.9.5
	static var factoryTabs: [TabEnum] {
		return [
            .files,
            .library,
            .downloader,
			.settings,
            .appstore, // tab cuối = ô tròn riêng trên iOS 26
		]
	}
	
	/// Tab hiện trên thanh (theo cấu hình lúc mở app)
	static var defaultTabs: [TabEnum] {
		return XSignTabConfig.launch.visibleTabs
	}
	
	/// v1.9.8: Chứng chỉ không còn là tab trên thanh điều hướng, cũng không có trong danh sách "Chưa thêm"
	/// (Chứng chỉ vẫn vào được qua Cài đặt → Chứng chỉ)
	var isAvailableOnBar: Bool {
		return self != .certificates
	}
	
	/// Tab mở đầu tiên sau khi khởi động
	static var launchDefaultTab: TabEnum {
		return XSignTabConfig.launch.defaultTabEnum
	}
}
