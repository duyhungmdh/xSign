//
//  TabbarController.swift
//  feather
//
//  Created by samara on 5/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//
//  xSign v1.9.5: tab mở đầu tiên lấy từ cấu hình thanh điều hướng, nên TabView có `selection`
//  và mọi Tab mang một giá trị chuỗi (rawValue của TabEnum).
//  xSign v1.9.8: bỏ tab Chứng chỉ và mục Nguồn khỏi thanh bên / thanh tab (tab Nguồn đã xoá, App Store thay thế).
//

import SwiftUI

@available(iOS 18, *)
struct ExtendedTabbarView: View {
	@AppStorage("Feather.tabCustomization") var customization = TabViewCustomization()
	
	@State private var _selection: String = TabEnum.launchDefaultTab.rawValue
		
	private var _separateTab: TabEnum? {
		TabEnum.defaultTabs.count > 1 ? TabEnum.defaultTabs.last : nil
	}
	
	private var _mainTabs: [TabEnum] {
		TabEnum.defaultTabs.filter { $0 != _separateTab }
	}
	
	/// iOS 26 vẽ tab vai trò `.search` thành ô tròn tách khỏi thanh; iOS 18 giữ tab thường
	private var _separateRole: TabRole? {
		if #available(iOS 26, *) { return .search }
		return nil
	}
	
	var body: some View {
		TabView(selection: $_selection) {
			ForEach(_mainTabs, id: \.hashValue) { tab in
				Tab(tab.title, systemImage: tab.icon, value: tab.rawValue) {
					TabEnum.view(for: tab)
				}
			}
			
			// xSign v2.3.0: tab cuối trong cấu hình nằm ở ô tròn riêng
			if let tab = _separateTab {
				Tab(tab.title, systemImage: tab.icon, value: tab.rawValue, role: _separateRole) {
					TabEnum.view(for: tab)
				}
			}
		}
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($customization)
	}
}
