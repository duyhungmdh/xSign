//
//  ImportLogView.swift
//  xSign v1.9.9
//
//  Cài đặt → Tính năng → Nhật ký nhập tệp.
//  Hiện nhật ký chẩn đoán việc nhận tệp từ Telegram / Tệp… (xem XSignImportLog).
//

import SwiftUI

struct ImportLogView: View {
	@ObservedObject private var _log = XSignImportLog.shared
	@State private var _showClear = false
	
	var body: some View {
		VStack(spacing: 0) {
			_hint()
			Divider()
			if _log.lines.isEmpty {
				Spacer()
				Text("Chưa có nhật ký")
					.foregroundStyle(.secondary)
				Spacer()
			} else {
				ScrollViewReader { proxy in
					ScrollView {
						LazyVStack(alignment: .leading, spacing: 3) {
							ForEach(Array(_log.lines.enumerated()), id: \.offset) { index, line in
								Text(line)
									.font(.system(size: 11, weight: .regular, design: .monospaced))
									.textSelection(.enabled)
									.frame(maxWidth: .infinity, alignment: .leading)
									.padding(.horizontal, 12)
									.id(index)
							}
						}
						.padding(.vertical, 6)
					}
					.onAppear {
						if let last = _log.lines.indices.last { proxy.scrollTo(last, anchor: .bottom) }
					}
					.onChange(of: _log.lines.count) { _ in
						if let last = _log.lines.indices.last { proxy.scrollTo(last, anchor: .bottom) }
					}
				}
			}
		}
		.navigationTitle(Text("Nhật ký nhập tệp"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .navigationBarTrailing) {
				Menu {
					Button {
						if let url = XSignImportLog.shared.exportCopy() {
							UIActivityViewController.show(activityItems: [url])
						}
					} label: {
						Label("Chia sẻ nhật ký", systemImage: "square.and.arrow.up")
					}
					.disabled(_log.lines.isEmpty)
					
					Button {
						UIPasteboard.general.string = XSignImportLog.shared.fullText()
					} label: {
						Label("Sao chép tất cả", systemImage: "doc.on.doc")
					}
					.disabled(_log.lines.isEmpty)
					
					Button {
						XSignImportLog.shared.logEnvironment(reason: "kiểm tra thủ công")
					} label: {
						Label("Kiểm tra cấu hình ngay", systemImage: "stethoscope")
					}
					
					Divider()
					
					Button(role: .destructive) {
						_showClear = true
					} label: {
						Label("Xóa nhật ký", systemImage: "trash")
					}
				} label: {
					Image(systemName: "ellipsis.circle")
				}
			}
		}
		.alert("Xóa nhật ký", isPresented: $_showClear) {
			Button("Hủy", role: .cancel) {}
			Button("Xóa", role: .destructive) { XSignImportLog.shared.clear() }
		} message: {
			Text("Toàn bộ nhật ký nhập tệp sẽ bị xóa.")
		}
	}
	
	@ViewBuilder
	private func _hint() -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text("Cách dùng")
				.font(.footnote.weight(.semibold))
			Text("1. Bấm ··· → Xóa nhật ký.\n2. Thoát hẳn xSign, rồi chia sẻ một tệp .ipa từ Telegram hoặc Tệp sang xSign.\n3. Quay lại đây, bấm ··· → Chia sẻ nhật ký và gửi cho người hỗ trợ.")
				.font(.footnote)
				.foregroundStyle(.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(12)
	}
}
