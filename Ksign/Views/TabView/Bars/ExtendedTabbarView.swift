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
		
	var body: some View {
		TabView(selection: $_selection) {
			ForEach(TabEnum.defaultTabs, id: \.hashValue) { tab in
				Tab(tab.title, systemImage: tab.icon, value: tab.rawValue) {
					TabEnum.view(for: tab)
				}
			}
		}
		.onReceive(XSignQuickInstall.shared.$pendingSign) { app in
			if app != nil { _selection = TabEnum.library.rawValue }
		}
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($customization)
	}
}
