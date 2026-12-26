//
//  XSignIconCropView.swift
//  xSign v2.5.0
//
//  Cắt ảnh vuông cho biểu tượng: kéo để di chuyển, hai ngón để phóng to / thu nhỏ.
//

import SwiftUI
import UIKit

struct XSignIconCropRequest: Identifiable {
	let id = UUID()
	let image: UIImage
	let isDark: Bool
}

struct XSignIconCropView: View {
	let image: UIImage
	let onFinish: (UIImage?) -> Void
	
	@State private var _scale: CGFloat = 1
	@State private var _baseScale: CGFloat = 1
	@State private var _offset: CGSize = .zero
	@State private var _baseOffset: CGSize = .zero
	
	private let _output: CGFloat = 1024
	
	var body: some View {
		NavigationView {
			GeometryReader { geometry in
				let side = min(geometry.size.width, geometry.size.height) - 40
				
				ZStack {
					Color.black.ignoresSafeArea()
					
					VStack {
						Spacer(minLength: 0)
						ZStack {
							Image(uiImage: image)
								.resizable()
								.scaledToFill()
								.frame(width: side, height: side)
								.scaleEffect(_scale)
								.offset(_offset)
								.clipped()
								.contentShape(Rectangle())
								.gesture(_gesture(side: side))
							
							RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous)
								.stroke(Color.white.opacity(0.85), lineWidth: 1.5)
								.frame(width: side, height: side)
								.allowsHitTesting(false)
						}
						.frame(width: side, height: side)
						.clipShape(Rectangle())
						Spacer(minLength: 0)
					}
					.frame(maxWidth: .infinity)
				}
			}
			.navigationTitle(String.localized("Crop icon"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbarBackground(Color.black, for: .navigationBar)
			.toolbarBackground(.visible, for: .navigationBar)
			.toolbarColorScheme(.dark, for: .navigationBar)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(String.localized("Cancel")) { onFinish(nil) }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(String.localized("Done")) { onFinish(_render()) }
						.fontWeight(.semibold)
				}
			}
		}
		.navigationViewStyle(.stack)
		// xSign v2.6.0: KHÔNG dùng preferredColorScheme (nó đổi giao diện của cả app); chỉ tô tối màn cắt
	}
	
	private func _gesture(side: CGFloat) -> some Gesture {
		SimultaneousGesture(
			DragGesture()
				.onChanged { value in
					_offset = _clamped(
						CGSize(width: _baseOffset.width + value.translation.width, height: _baseOffset.height + value.translation.height),
						side: side
					)
				}
				.onEnded { _ in _baseOffset = _offset },
			MagnificationGesture()
				.onChanged { value in
					_scale = min(max(_baseScale * value, 1), 6)
					_offset = _clamped(_offset, side: side)
				}
				.onEnded { _ in
					_baseScale = _scale
					_baseOffset = _offset
				}
		)
	}
	
	/// Giữ ảnh luôn phủ kín khung vuông
	private func _clamped(_ offset: CGSize, side: CGFloat) -> CGSize {
		let limit = side * (_scale - 1) / 2
		return CGSize(
			width: min(max(offset.width, -limit), limit),
			height: min(max(offset.height, -limit), limit)
		)
	}
	
	/// Vẽ lại đúng vùng đang thấy trong khung vuông ra ảnh 1024x1024
	private func _render() -> UIImage? {
		guard image.size.width > 0, image.size.height > 0 else { return nil }
		
		let source = image.size
		let fill = max(1 / source.width, 1 / source.height)    // hệ số "scaledToFill" so với khung đơn vị
		let drawWidth = source.width * fill * _output * _scale
		let drawHeight = source.height * fill * _output * _scale
		let ratio = _output / max(UIScreen.main.bounds.width - 40, 1)   // điểm màn hình -> điểm ảnh xuất
		let x = (_output - drawWidth) / 2 + _offset.width * ratio
		let y = (_output - drawHeight) / 2 + _offset.height * ratio
		
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.opaque = true
		return UIGraphicsImageRenderer(size: CGSize(width: _output, height: _output), format: format).image { context in
			UIColor.black.setFill()
			context.fill(CGRect(x: 0, y: 0, width: _output, height: _output))
			image.draw(in: CGRect(x: x, y: y, width: drawWidth, height: drawHeight))
		}
	}
}
