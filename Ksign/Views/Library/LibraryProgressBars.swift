//
//  LibraryProgressBars.swift
//  xSign v7
//
//  Thanh tiến trình dẹt (4 pt, bo tròn 2 đầu) cho tab Thư viện:
//  - Ứng dụng tải về: tiến trình thêm/giải nén tệp (1 tệp hoặc nhiều tệp)
//  - Ứng dụng đã ký: tiến trình cài đặt theo 4 chặng
//    (Đóng gói → Gửi dữ liệu → Đang cài → Xong)
//

import SwiftUI
import CoreData
import Combine
import IDeviceSwift

// MARK: - Khoảng cách & màu dùng chung (v7)
enum XSignBarLayout {
	/// Khoảng cách thanh → bộ chọn 2 tab. Bộ chọn đã có sẵn 8 pt bên dưới, nên thêm 8 pt = 16 pt.
	static let gapTop: CGFloat = 8
	/// Khoảng cách thanh → dòng tiêu đề danh sách. Chỉnh số này nếu thấy lệch so với 16 pt trong phác thảo.
	static let gapBottom: CGFloat = 8
}

/// xSign v2.5.2: 4 màu cố định, không theo màu chủ đạo (tránh 2 chặng trùng xanh dương).
/// Ký: Chuẩn bị tím · Đang ký xanh dương · Đóng gói cam · Xong xanh lá
/// Cài: Đóng gói tím · Gửi dữ liệu xanh dương · Đang cài cam · Xong xanh lá
enum XSignStageColor {
	static let purple = Color(red: 0.62, green: 0.35, blue: 0.90)
	static let blue = Color(red: 0.20, green: 0.50, blue: 1.0)
	static let orange = Color(red: 1.0, green: 0.55, blue: 0.0)
	
	/// `index` tính từ 0
	static func color(_ index: Int) -> Color {
		switch index {
		case 0: return purple
		case 1: return blue
		case 2: return orange
		default: return .green
		}
	}
}

// MARK: - Thanh dẹt dùng chung
struct XSignThinBar: View {
	var fraction: Double
	var color: Color
	
	var body: some View {
		GeometryReader { geo in
			ZStack(alignment: .leading) {
				Capsule().fill(Color(UIColor.systemFill))
				Capsule()
					.fill(color)
					.frame(width: geo.size.width * CGFloat(min(1, max(0, fraction))))
			}
		}
		.frame(height: 4)
		.animation(.easeOut(duration: 0.2), value: fraction)
	}
}

// MARK: - Model: tiến trình thêm tệp (tab Ứng dụng tải về)
/// Theo dõi `DownloadManager.shared.downloads` (cả nhập từ Tệp, từ URL, từ Nguồn).
/// Gom các tệp đang chạy thành 1 "lô": số tệp xong / tổng + % chung.
final class ImportProgressModel: ObservableObject {
	static let shared = ImportProgressModel()
	
	enum Phase { case idle, running, done }
	
	@Published private(set) var phase: Phase = .idle
	@Published private(set) var fraction: Double = 0
	@Published private(set) var finished: Int = 0
	@Published private(set) var total: Int = 0
	@Published private(set) var currentName: String = ""
	
	private var _seen = Set<String>()
	private var _activeNames: [String: String] = [:] // id lượt tải → tên tệp (để ghi nhớ tên gốc)
	private var _hideWork: DispatchWorkItem?
	private var _timer: AnyCancellable?
	private var _failed = 0 // số tệp lỗi trong lô hiện tại
	
	private init() {
		// `Download.progress` là thuộc tính lồng nhau nên không tự báo thay đổi
		// lên mảng `downloads`; đọc lại 5 lần/giây là đủ mượt và rất nhẹ.
		_timer = Timer.publish(every: 0.2, on: .main, in: .common)
			.autoconnect()
			.sink { [weak self] _ in self?._tick() }
	}
	
	private func _tick() {
		let active = DownloadManager.shared.downloads
		
		// v7: tệp nào vừa biến mất khỏi danh sách đang chạy = đã nhập xong → nhớ tên tệp gốc
		let activeIDs = Set(active.map { $0.id })
		for (id, name) in _activeNames where !activeIDs.contains(id) {
			if DownloadManager.shared.failedIDs.remove(id) != nil {
				_failed += 1
			} else {
				ImportedFileNames.shared.downloadFinished(fileName: name)
			}
			_activeNames[id] = nil
		}
		for d in active { _activeNames[d.id] = d.fileName }
		
		if active.isEmpty {
			if phase == .running { _finishBatch() }
			return
		}
		
		_hideWork?.cancel()
		_hideWork = nil
		
		// Bắt đầu lô mới (lần đầu, hoặc sau khi lô trước đã hoàn tất)
		if phase != .running {
			_seen.removeAll()
			total = 0
			finished = 0
			fraction = 0
			phase = .running
		}
		
		for d in active where !_seen.contains(d.id) {
			_seen.insert(d.id)
			total += 1
		}
		
		let done = max(0, total - active.count)
		let partial = active.reduce(0.0) { $0 + $1.overallProgress }
		let value = total > 0 ? (Double(done) + partial) / Double(total) : 0
		
		if done != finished { finished = done }
		if let name = active.first?.fileName, name != currentName { currentName = name }
		// Không cho thanh lùi lại khi có thêm tệp vào giữa chừng
		let next = min(1, max(fraction, value))
		if abs(next - fraction) >= 0.005 { fraction = next }
	}
	
	private func _finishBatch() {
		let succeeded = total - _failed
		_failed = 0
		// Lỗi hết thì ẩn thanh, không báo "Hoàn tất"
		guard succeeded > 0 else {
			phase = .idle
			total = 0
			finished = 0
			fraction = 0
			_seen.removeAll()
			return
		}
		total = succeeded
		finished = total
		fraction = 1
		phase = .done
		
		let work = DispatchWorkItem { [weak self] in
			guard let self else { return }
			self.phase = .idle
			self.total = 0
			self.finished = 0
			self.fraction = 0
			self._seen.removeAll()
		}
		_hideWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
	}
}

// MARK: - View: tab Ứng dụng tải về
struct ImportProgressBar: View {
	@ObservedObject private var _model = ImportProgressModel.shared
	
	var body: some View {
		Group {
			if _model.phase != .idle {
				let isDone = _model.phase == .done
				let tint: Color = isDone ? .green : .accentColor
				
				VStack(spacing: 4) {
					HStack(spacing: 6) {
						_label(isDone: isDone, tint: tint)
							.lineLimit(1)
							.truncationMode(.middle)
						Spacer(minLength: 8)
						Text("\(Int((_model.fraction * 100).rounded()))%")
							.monospacedDigit()
							.foregroundStyle(tint)
					}
					.font(.caption2)
					.foregroundStyle(isDone ? AnyShapeStyle(Color.green) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
					
					XSignThinBar(fraction: _model.fraction, color: tint)
				}
				.padding(.horizontal)
				.padding(.top, XSignBarLayout.gapTop)
				.padding(.bottom, XSignBarLayout.gapBottom)
				.transition(.opacity.combined(with: .move(edge: .top)))
				.accessibilityElement(children: .combine)
				.accessibilityValue(Text("\(Int((_model.fraction * 100).rounded()))%"))
			}
		}
		.animation(.easeInOut(duration: 0.25), value: _model.phase)
	}
	
	private func _label(isDone: Bool, tint: Color) -> Text {
		let multiple = _model.total > 1
		if isDone {
			let head = Text(verbatim: String.localized("Completed") + " · ")
			return multiple
			? head + Text(verbatim: "\(_model.total)/\(_model.total) " + String.localized("files"))
			: head + Text(verbatim: _model.currentName)
		}
		let adding = Text(verbatim: String.localized("Adding") + " ")
		if multiple {
			return adding
			+ Text(verbatim: "\(_model.finished)/\(_model.total)").foregroundColor(tint)
			+ Text(verbatim: " " + String.localized("files") + " · " + _model.currentName)
		}
		return adding + Text(verbatim: "· " + _model.currentName)
	}
}

// MARK: - Model: tiến trình cài đặt (tab Ứng dụng đã ký)
/// 4 chặng: 1 Đóng gói · 2 Gửi dữ liệu · 3 Đang cài · 4 Xong.
/// `InstallPreviewView` đẩy trạng thái vào đây; `InstallProgressBar` chỉ hiển thị.
final class InstallProgressCenter: ObservableObject {
	static let shared = InstallProgressCenter()
	
	enum Phase { case idle, running, done, failed }
	
	@Published private(set) var phase: Phase = .idle
	@Published private(set) var appName: String = ""
	@Published private(set) var stage: Int = 1            // 1...3 khi đang chạy
	@Published private(set) var stageFraction: Double = 0 // 0...1 trong chặng hiện tại
	/// v7: hộp thoại cài đặt đang mở → thanh sau lưng danh sách không hiện (tránh hiện 2 chỗ)
	@Published private(set) var sheetOpen: Bool = false
	/// xSign v2.5.2: nhật ký + đồng hồ cho bảng cài đặt
	@Published private(set) var logs: [String] = []
	@Published private(set) var startDate: Date?
	@Published private(set) var endDate: Date?
	@Published var showsLog: Bool = true
	private var _logged = Set<String>()
	
	static let stageCount = 4
	private var _hideWork: DispatchWorkItem?
	
	private init() {}
	
	/// Tổng % (mỗi chặng chiếm 1/4)
	var overall: Double {
		phase == .done ? 1 : (Double(stage - 1) + stageFraction) / Double(Self.stageCount)
	}
	
	func segmentFraction(_ index: Int) -> Double {
		if phase == .done { return 1 }
		let n = index + 1
		if n < stage { return 1 }
		if n == stage { return stageFraction }
		return 0
	}
	
	// MARK: Điều khiển
	func begin(appName: String) {
		_hideWork?.cancel()
		_hideWork = nil
		self.appName = appName
		stage = 1
		stageFraction = 0
		phase = .running
		sheetOpen = true
		logs = []
		_logged = []
		startDate = Date()
		endDate = nil
		showsLog = true
		let rule = String(repeating: "─", count: 34)
		log("Hệ thống", rule)
		log("Hệ thống", "Tác vụ  Cài đặt")
		log("Hệ thống", "Dự án  \(appName)")
		log("Hệ thống", "iOS \(UIDevice.current.systemVersion)")
		log("Hệ thống", rule)
	}
	
	/// Chỉ gọi trên luồng chính
	func log(_ source: String, _ message: String, level: String = "I") {
		logs.append("\(XSignLogStamp.now()) \(level) \(source)  \(message)")
		if logs.count > 400 { logs.removeFirst(logs.count - 400) }
	}
	
	/// Mỗi mốc chỉ ghi một lần (trạng thái được báo lại liên tục)
	private func _logOnce(_ key: String, _ source: String, _ message: String, level: String = "I") {
		if _logged.insert(key).inserted { log(source, message, level: level) }
	}
	
	/// Mốc 25 / 50 / 75 / 100%
	private func _logProgress(_ source: String, _ value: Double) {
		for mark in [25, 50, 75, 100] where value * 100 >= Double(mark) {
			_logOnce("\(source)\(mark)", source, "\(mark)%")
		}
	}
	
	func sync(_ vm: InstallerStatusViewModel) {
		guard phase == .running else { return }
		
		switch vm.status {
		case .none:
			_logOnce("pack", "Đóng gói", "Đang tạo tệp .ipa")
			_logProgress("Đóng gói", Double(vm.packageProgress))
			_set(1, Double(vm.packageProgress))
		case .ready:
			_logOnce("ready", "Máy chủ", "Sẵn sàng, chờ iOS xác nhận cài đặt")
			_set(2, 0.15)
		case .sendingManifest:
			_logOnce("manifest", "Máy chủ", "Đang gửi manifest")
			_set(2, 0.5)
		case .sendingPayload:
			_logOnce("payload", "Máy chủ", "Đang gửi tệp ứng dụng")
			_set(2, 0.85)
		case .installing:
			_logOnce("installing", "Cài đặt", "iOS đang cài ứng dụng")
			_logProgress("Cài đặt", Double(vm.installProgress))
			_set(3, Double(vm.installProgress))
		case .completed:
			complete()
		case .broken(let error):
			log("Lỗi", String(describing: error), level: "E")
			fail()
		}
	}
	
	func complete() {
		guard phase == .running else { return }
		phase = .done
		endDate = Date()
		log("Hệ thống", "Hoàn tất")
		stage = Self.stageCount
		stageFraction = 1
		let work = DispatchWorkItem { [weak self] in self?.dismiss() }
		_hideWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
	}
	
	func fail() {
		guard phase == .running else { return }
		phase = .failed
		endDate = Date()
	}
	
	func dismiss() {
		_hideWork?.cancel()
		_hideWork = nil
		phase = .idle
		stage = 1
		stageFraction = 0
	}
	
	/// Gọi khi bảng cài đặt đóng: nếu đang dở dang thì ẩn thanh (tránh đứng im).
	/// Đang cài dở thì ẩn thanh (như v6); đã xong / lỗi thì thanh hiện lại ở danh sách.
	func sheetClosed() {
		sheetOpen = false
		if phase == .running { dismiss() }
	}
	
	private func _set(_ newStage: Int, _ fraction: Double) {
		let f = min(1, max(0, fraction))
		guard newStage >= stage else { return } // chặng không lùi
		if newStage != stage {
			stage = newStage
			stageFraction = f
		} else if abs(f - stageFraction) >= 0.005 || f == 0 || f == 1 {
			stageFraction = f
		}
	}
}

// MARK: - View: tab Ứng dụng đã ký
struct InstallProgressBar: View {
	@ObservedObject private var _center = InstallProgressCenter.shared
	
	private var _steps: [String] {
		[
			String.localized("Packaging"),
			String.localized("Sending data"),
			String.localized("Installing"),
			String.localized("Done")
		]
	}
	
	var body: some View {
		Group {
			if _center.phase != .idle && !_center.sheetOpen {
				let isDone = _center.phase == .done
				let isFailed = _center.phase == .failed
				let tint: Color = isDone ? .green : XSignStageColor.color(_center.stage - 1)
				
				VStack(spacing: 4) {
					HStack(spacing: 6) {
						Text(verbatim: _title(isDone: isDone, isFailed: isFailed))
							.lineLimit(1)
							.truncationMode(.middle)
						Spacer(minLength: 8)
						if isFailed {
							Button {
								_center.dismiss()
							} label: {
								Image(systemName: "xmark.circle.fill")
							}
							.buttonStyle(.plain)
						} else {
							Text("\(Int((_center.overall * 100).rounded()))%")
								.monospacedDigit()
								.foregroundStyle(tint)
						}
					}
					.font(.caption2)
					.foregroundStyle(
						isDone ? AnyShapeStyle(Color.green)
						: isFailed ? AnyShapeStyle(Color.red)
						: AnyShapeStyle(HierarchicalShapeStyle.secondary)
					)
					
					HStack(spacing: 4) {
						ForEach(0..<InstallProgressCenter.stageCount, id: \.self) { i in
							XSignThinBar(
								fraction: _center.segmentFraction(i),
								color: (isFailed && i + 1 == _center.stage) ? .red : XSignStageColor.color(i)
							)
						}
					}
					
					if !isDone {
						HStack(spacing: 4) {
							ForEach(0..<InstallProgressCenter.stageCount, id: \.self) { i in
								Text(verbatim: _steps[i])
									.font(.system(size: 9.5, weight: i + 1 == _center.stage ? .semibold : .regular))
									.foregroundStyle(_stepStyle(i, isFailed: isFailed))
									.frame(maxWidth: .infinity)
									.lineLimit(1)
									.minimumScaleFactor(0.7)
							}
						}
					}
				}
				.padding(.horizontal)
				.padding(.top, XSignBarLayout.gapTop)
				.padding(.bottom, XSignBarLayout.gapBottom)
				.transition(.opacity.combined(with: .move(edge: .top)))
				.accessibilityElement(children: .combine)
			}
		}
		.animation(.easeInOut(duration: 0.25), value: _center.phase)
		.animation(.easeInOut(duration: 0.25), value: _center.sheetOpen)
	}
	
	private func _title(isDone: Bool, isFailed: Bool) -> String {
		let step = _steps[min(max(_center.stage, 1), 4) - 1]
		if isDone {
			return String.localized("Completed") + " · " + _center.appName
		}
		let counter = "\(_center.stage)/\(InstallProgressCenter.stageCount)"
		if isFailed {
			return String.localized("Error") + " · " + counter + " · " + step
		}
		return String.localized("Install") + " \(counter) · " + step + " · " + _center.appName
	}
	
	private func _stepStyle(_ index: Int, isFailed: Bool) -> AnyShapeStyle {
		let n = index + 1
		if n == _center.stage {
			return isFailed ? AnyShapeStyle(Color.red) : AnyShapeStyle(XSignStageColor.color(index))
		}
		return n < _center.stage ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(HierarchicalShapeStyle.tertiary)
	}
}

// MARK: - Nền hộp thoại (v7.2): đậm hơn trắng một chút ở chế độ Sáng
enum XSignSheetBG {
	static let color = Color(UIColor { t in
		t.userInterfaceStyle == .dark
		? UIColor(red: 0.11, green: 0.11, blue: 0.118, alpha: 1)
		: UIColor(red: 0.925, green: 0.925, blue: 0.94, alpha: 1)
	})
}

extension View {
	/// Đổi nền hộp thoại (iOS 16.4+); bản thấp hơn dùng nền của nội dung.
	@ViewBuilder
	func xsignSheetBackground() -> some View {
		if #available(iOS 16.4, *) {
			self.presentationBackground(XSignSheetBG.color)
		} else {
			self
		}
	}
}

// MARK: - Khối tiến trình 4 chặng dùng chung (cài đặt + ký)
struct XSignStageProgress: View {
	let steps: [String]
	let stage: Int          // 1...4
	let overall: Double     // 0...1
	let segment: (Int) -> Double
	let isDone: Bool
	let isFailed: Bool
	
	private var _index: Int { min(max(stage, 1), steps.count) - 1 }
	private var _percent: Int { Int((overall * 100).rounded()) }
	private var _tint: Color {
		if isFailed { return .red }
		if isDone { return .green }
		return XSignStageColor.color(_index)
	}
	
	var body: some View {
		VStack(spacing: 8) {
			HStack(spacing: 6) {
				_titleText.lineLimit(1).truncationMode(.tail)
				Spacer(minLength: 8)
				Text(verbatim: "\(_percent)%")
					.monospacedDigit()
					.fontWeight(.semibold)
					.foregroundStyle(_tint)
			}
			.font(.subheadline)
			
			HStack(spacing: 4) {
				ForEach(0..<steps.count, id: \.self) { i in
					XSignThinBar(
						fraction: segment(i),
						color: (isFailed && i == _index) ? .red : XSignStageColor.color(i)
					)
				}
			}
			
			HStack(spacing: 4) {
				ForEach(0..<steps.count, id: \.self) { i in
					Text(verbatim: steps[i])
						.font(.system(size: 12, weight: i == _index ? .semibold : .regular))
						.foregroundStyle(i == _index ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
						.frame(maxWidth: .infinity)
						.lineLimit(1)
						.minimumScaleFactor(0.7)
				}
			}
		}
		.accessibilityElement(children: .combine)
	}
	
	/// "Bước **3/4** · Đang cài"  |  "Hoàn tất"  |  "Lỗi · Bước 2/4 · Gửi dữ liệu"
	private var _titleText: Text {
		let counter = "\(stage)/\(steps.count)"
		let step = steps[_index]
		if isDone {
			return Text(verbatim: String.localized("Completed")).fontWeight(.semibold).foregroundColor(.green)
		}
		if isFailed {
			return Text(verbatim: String.localized("Error") + " · " + String.localized("Step") + " " + counter + " · " + step)
				.foregroundColor(.red)
		}
		return Text(verbatim: String.localized("Step") + " ")
			+ Text(verbatim: counter).fontWeight(.bold)
			+ Text(verbatim: " · " + step)
	}
}

// MARK: - Phần đầu hộp thoại: icon + tên + (tuỳ chọn) dòng chứng chỉ
struct XSignSheetHeader: View {
	let app: AppInfoPresentable
	var certificateName: String? = nil
	
	/// "Nhãn: giá trị" — nhãn xám, giá trị đậm (giá trị có thể tô màu riêng)
	@ViewBuilder
	private func _line(_ label: String, _ value: String, valueColor: Color? = nil) -> some View {
		(Text(verbatim: label + ": ").foregroundColor(.secondary)
		 + Text(verbatim: value).foregroundColor(valueColor ?? .primary))
			.font(.footnote)
			.lineLimit(1)
			.truncationMode(.middle)
	}
	
	var body: some View {
		HStack(alignment: .top, spacing: 14) {
			FRAppIconView(app: app, size: 50)
			VStack(alignment: .leading, spacing: 2) {
				Text(app.name ?? .localized("Unknown"))
					.font(.title3.weight(.bold))
					.lineLimit(1)
				if let version = app.version {
					_line(String.localized("Version"), version)
				}
				if let id = app.identifier {
					_line("Bundle ID", id)
				}
				if let certificateName, !certificateName.isEmpty {
					_line(String.localized("Certificate"), certificateName, valueColor: Color.xsignAction)
				}
			}
			Spacer(minLength: 0)
		}
	}
}

// MARK: - Giờ ghi nhật ký
enum XSignLogStamp {
	private static let _formatter: DateFormatter = {
		let f = DateFormatter()
		f.dateFormat = "HH:mm:ss.SSS"
		return f
	}()
	static func now() -> String { _formatter.string(from: Date()) }
}

// MARK: - xSign v2.5.2: bảng "Đang xử lý" dùng chung cho ký và cài đặt
enum XSignProcessLayout {
	/// Ký và cài đặt dùng cùng một chiều cao; kéo lên để xem thêm nhật ký
	static let detents: Set<PresentationDetent> = [.fraction(0.62), .large]
}

struct XSignProcessSheet<Extra: View>: View {
	var app: AppInfoPresentable?
	var certificateName: String?
	let leftTitle: String
	let leftAction: () -> Void
	@Binding var showsLog: Bool
	let logs: [String]
	let steps: [String]
	let stage: Int
	let overall: Double
	let segment: (Int) -> Double
	let isDone: Bool
	let isFailed: Bool
	let startDate: Date?
	let endDate: Date?
	@ViewBuilder var extra: () -> Extra
	
	private var _stepName: String { steps[min(max(stage, 1), steps.count) - 1] }
	
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			_topBar
			if let app {
				XSignSheetHeader(app: app, certificateName: certificateName)
			}
			HStack(spacing: 8) {
				Text(verbatim: _stepName).font(.subheadline.weight(.bold))
				Text(verbatim: app?.name ?? "")
					.font(.footnote)
					.foregroundStyle(.secondary)
					.lineLimit(1)
				Spacer(minLength: 8)
				TimelineView(.periodic(from: .now, by: 1)) { context in
					Text(verbatim: _elapsed(until: endDate ?? context.date))
						.font(.system(.footnote, design: .monospaced))
						.foregroundStyle(.secondary)
				}
			}
			XSignStageProgress(
				steps: steps,
				stage: stage,
				overall: overall,
				segment: segment,
				isDone: isDone,
				isFailed: isFailed
			)
			extra()
			if showsLog {
				XSignSigningLog(lines: logs)
			} else {
				Spacer(minLength: 0)
			}
		}
		.padding(.horizontal, 16)
		.padding(.top, 18)
		.padding(.bottom, 12)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		// kéo nội dung xuống sát đáy, không chừa dải trắng của vùng an toàn
		.ignoresSafeArea(edges: .bottom)
		.background(XSignSheetBG.color.ignoresSafeArea())
	}
	
	private var _topBar: some View {
		ZStack {
			Text(String.localized("Processing")).font(.headline)
			HStack {
				Button(action: leftAction) {
					Text(verbatim: leftTitle)
						.font(.subheadline)
						.padding(.horizontal, 14)
						.padding(.vertical, 8)
						.background(Capsule().fill(Color(UIColor.tertiarySystemFill)))
				}
				Spacer()
				Button { showsLog.toggle() } label: {
					Image(systemName: showsLog ? "list.bullet.rectangle.fill" : "list.bullet.rectangle")
						.frame(width: 36, height: 36)
						.background(Circle().fill(Color(UIColor.tertiarySystemFill)))
				}
			}
		}
	}
	
	private func _elapsed(until end: Date) -> String {
		guard let start = startDate else { return "00:00" }
		let seconds = max(0, Int(end.timeIntervalSince(start)))
		return String(format: "%02d:%02d", seconds / 60, seconds % 60)
	}
}

// MARK: - Nội dung hộp thoại cài đặt
struct InstallSheetContent: View {
	let app: AppInfoPresentable
	@Environment(\.dismiss) private var _dismiss
	@ObservedObject private var _center = InstallProgressCenter.shared
	
	/// Chứng chỉ đã dùng để ký app này (hiện ở dòng "Chứng chỉ:")
	private var _certificateName: String? {
		guard let cert = Storage.shared.getCertificate(from: app) else { return nil }
		return cert.nickname ?? Storage.shared.getProvisionFileDecoded(for: cert)?.Name
	}
	
	var body: some View {
		XSignProcessSheet(
			app: app,
			certificateName: _certificateName,
			// Đóng bảng cài = dừng máy chủ cài đặt, nên không có "Chạy nền"
			leftTitle: String.localized("Close"),
			leftAction: { _dismiss() },
			showsLog: $_center.showsLog,
			logs: _center.logs,
			steps: [String.localized("Packaging"), String.localized("Sending data"), String.localized("Installing"), String.localized("Done")],
			stage: _center.stage,
			overall: _center.overall,
			segment: { _center.segmentFraction($0) },
			isDone: _center.phase == .done,
			isFailed: _center.phase == .failed,
			startDate: _center.startDate,
			endDate: _center.endDate
		) {
			EmptyView()
		}
	}
}

// MARK: - Tiến trình ký (v7.2)
/// 4 chặng: 1 Chuẩn bị · 2 Đang ký · 3 Đóng gói · 4 Xong.
/// Màn hình ký gọi `begin` khi bấm "Bắt đầu ký", `update` khi tiến độ đổi, `complete`/`fail` khi kết thúc.
final class SigningProgressCenter: ObservableObject {
	static let shared = SigningProgressCenter()
	
	enum Phase { case idle, running, done, failed }
	
	@Published private(set) var phase: Phase = .idle
	@Published private(set) var stage: Int = 1
	@Published private(set) var stageFraction: Double = 0
	@Published private(set) var certificateName: String = ""
	@Published private(set) var app: AppInfoPresentable?
	/// v1.9.4: ký xong mà không tự đóng → hộp thoại giữ lại và hiện nút Chia sẻ / Cài đặt
	@Published private(set) var showsResultActions: Bool = false
	/// xSign v2.5.0: nhật ký, tên bước hiện tại và đồng hồ cho hộp thoại "Đang xử lý"
	@Published private(set) var logs: [String] = []
	@Published private(set) var stepTitle: String = ""
	@Published private(set) var startDate: Date?
	@Published private(set) var endDate: Date?
	@Published var showsLog: Bool = true
	
	static let stageCount = 4
	private var _hideWork: DispatchWorkItem?
	private var _creepTimer: Timer?
	/// Việc chạy sau khi hộp thoại đóng (vd. xoá app gốc, để hộp thoại không đọc app đã xoá)
	private var _afterDismiss: (() -> Void)?
	private init() {}
	
	var overall: Double {
		phase == .done ? 1 : (Double(stage - 1) + stageFraction) / Double(Self.stageCount)
	}
	
	func segmentFraction(_ index: Int) -> Double {
		if phase == .done { return 1 }
		let n = index + 1
		if n < stage { return 1 }
		if n == stage { return stageFraction }
		return 0
	}
	
	/// Có thể gọi từ luồng nền: mọi thay đổi được chuyển về luồng chính, đúng thứ tự gọi
	private func _main(_ block: @escaping () -> Void) {
		if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
	}
	
	func begin(app: AppInfoPresentable, certificateName: String) {
		_main { [self] in
			_hideWork?.cancel(); _hideWork = nil
			_afterDismiss = nil
			self.app = app
			self.certificateName = certificateName
			showsResultActions = false
			stage = 1
			stageFraction = 0
			logs = []
			startDate = Date()
			endDate = nil
			showsLog = true
			stepTitle = String.localized("Preparing")
			phase = .running
			_startCreep()
			_logHeader(app: app, certificateName: certificateName)
		}
	}
	
	/// Dòng nhật ký: "10:07:59.041 I Hệ thống  nội dung". level: I thông tin, W cảnh báo, E lỗi.
	func log(_ source: String, _ message: String, level: String = "I") {
		let stamp = Self._stampFormatter.string(from: Date())
		let line = "\(stamp) \(level) \(source)  \(message)"
		_main { [self] in
			logs.append(line)
			if logs.count > 400 { logs.removeFirst(logs.count - 400) }
		}
	}
	
	func setStep(_ title: String) {
		_main { [self] in stepTitle = title }
	}
	
	private static let _stampFormatter: DateFormatter = {
		let f = DateFormatter()
		f.dateFormat = "HH:mm:ss.SSS"
		return f
	}()
	
	private static var _deviceModel: String {
		var info = utsname()
		uname(&info)
		return withUnsafePointer(to: &info.machine) {
			$0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
		}
	}
	
	/// Đang ở trong `_main`, nên ghi thẳng vào `logs`
	private func _logHeader(app: AppInfoPresentable, certificateName: String) {
		let rule = String(repeating: "─", count: 34)
		let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
		let lines: [(String, String)] = [
			("Hệ thống", rule),
			("Hệ thống", "Tác vụ mới bắt đầu  \(Date().formatted(date: .numeric, time: .standard))"),
			("Hệ thống", "xSign v\(version)  ·  \(Self._deviceModel)  ·  iOS \(UIDevice.current.systemVersion)"),
			("Hệ thống", "Tác vụ  Đóng gói & ký"),
			("Hệ thống", "Dự án  \(app.name ?? "?")"),
			("Hệ thống", "Định danh  \(app.identifier ?? "?")"),
			("Hệ thống", "Phiên bản  \(app.version ?? "?")"),
			("Hệ thống", "Chứng chỉ  \(certificateName.isEmpty ? "—" : certificateName)"),
			("Hệ thống", rule)
		]
		for (source, text) in lines {
			logs.append("\(Self._stampFormatter.string(from: Date())) I \(source)  \(text)")
		}
	}
	
	func update(stage newStage: Int, fraction: Double) {
		_main { [self] in
			guard phase == .running, newStage >= stage else { return }
			let clamped = min(1, max(0, fraction))
			if newStage == stage {
				stageFraction = max(stageFraction, clamped)   // không lùi trong cùng chặng
			} else {
				stage = min(newStage, Self.stageCount - 1)
				stageFraction = clamped
				stepTitle = [String.localized("Preparing"), String.localized("Signing app"), String.localized("Packaging"), String.localized("Done")][min(max(stage, 1), 4) - 1]
			}
		}
	}
	
	/// Đặt việc chạy khi hộp thoại đã đóng hẳn
	func runAfterDismiss(_ block: @escaping () -> Void) {
		_main { [self] in _afterDismiss = block }
	}
	
	/// `autoDismiss` = true (Ký & Cài đặt): đóng sau 1,5 giây như cũ để mở hộp thoại cài.
	/// `autoDismiss` = false (Ký thường): hộp thoại giữ lại, hiện nút Chia sẻ / Cài đặt cho tới khi người dùng đóng.
	func complete(autoDismiss: Bool = false) {
		_main { [self] in
			guard phase == .running else { return }
			_stopCreep()
			phase = .done
			endDate = Date()
			stepTitle = String.localized("Done")
			logs.append("\(Self._stampFormatter.string(from: Date())) I Hệ thống  Hoàn tất")
			stage = Self.stageCount
			stageFraction = 1
			if autoDismiss {
				let work = DispatchWorkItem { [weak self] in self?.dismiss() }
				_hideWork = work
				DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
			} else {
				showsResultActions = true
			}
		}
	}
	
	func fail() {
		_main { [self] in
			guard phase == .running else { return }
			_stopCreep()
			phase = .failed
			endDate = Date()
		}
	}
	
	func dismiss() {
		_main { [self] in
			_hideWork?.cancel(); _hideWork = nil
			_stopCreep()
			phase = .idle
			showsResultActions = false
			stage = 1
			stageFraction = 0
			app = nil
			let job = _afterDismiss
			_afterDismiss = nil
			job?()
		}
	}
	
	// Zsign không báo % thật, nên trong mỗi chặng thanh trôi chậm dần tới ~90% để người dùng thấy đang chạy
	private func _startCreep() {
		_stopCreep()
		_creepTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
			guard let self, self.phase == .running else { return }
			let cap = 0.9
			if self.stageFraction < cap {
				self.stageFraction += (cap - self.stageFraction) * 0.05
			}
		}
	}
	
	private func _stopCreep() {
		_creepTimer?.invalidate()
		_creepTimer = nil
	}
}

struct SigningSheetContent: View {
	@ObservedObject private var _center = SigningProgressCenter.shared
	@ObservedObject private var _fileNames = ImportedFileNames.shared
	
	/// Bản ghi đã ký mới nhất (sau khi ký xong). Cùng cách LibraryView lấy app cho "Ký & Cài đặt".
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .none
	) private var _signedApps: FetchedResults<Signed>
	
	private var _steps: [String] {
		[String.localized("Preparing"), String.localized("Signing app"), String.localized("Packaging"), String.localized("Done")]
	}
	
	private var _signedApp: Signed? { _signedApps.first }
	
	/// Tên tệp .ipa sẽ chia sẻ: tên tệp gốc + "-signed", không có thì ghép từ tên + phiên bản
	private var _shareFileName: String? {
		guard let signed = _signedApp else { return nil }
		return XSignShare.signedFileName(source: _center.app, signed: signed)
	}
	
	var body: some View {
		XSignProcessSheet(
			app: _center.app,
			certificateName: _center.certificateName,
			leftTitle: _center.phase == .running ? String.localized("Run in background") : String.localized("Close"),
			leftAction: {
				if _center.phase == .running {
					NotificationCenter.default.post(name: NSNotification.Name("xsign.signingToBackground"), object: nil)
				} else {
					SigningProgressCenter.shared.dismiss()
				}
			},
			showsLog: $_center.showsLog,
			logs: _center.logs,
			steps: _steps,
			stage: _center.stage,
			overall: _center.overall,
			segment: { _center.segmentFraction($0) },
			isDone: _center.phase == .done,
			isFailed: _center.phase == .failed,
			startDate: _center.startDate,
			endDate: _center.endDate
		) {
			if _center.showsResultActions, _center.phase == .done, let signed = _signedApp {
				_resultActions(signed)
			}
		}
	}
	
	/// Hàng dưới cùng: tên tệp .ipa + nút Chia sẻ + nút Cài đặt
	@ViewBuilder
	private func _resultActions(_ signed: Signed) -> some View {
		HStack(spacing: 10) {
			Text(verbatim: _shareFileName ?? "")
				.font(.system(.footnote, design: .monospaced))
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.truncationMode(.middle)
			Spacer(minLength: 4)
			
			Button {
				XSignShare.shareSignedIPA(signed, fileName: _shareFileName)
			} label: {
				Label(String.localized("Share"), systemImage: "square.and.arrow.up")
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)
					.fixedSize()
					.padding(.horizontal, 14)
					.padding(.vertical, 9)
					.foregroundStyle(Color.xsignAction)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color.xsignAction.opacity(0.14))
					)
			}
			.buttonStyle(.plain)
			
			Button {
				// LibraryView nhận thông báo này, đánh dấu "mở hộp thoại cài sau khi hộp thoại ký đóng"
				NotificationCenter.default.post(name: NSNotification.Name("feather.installApp"), object: nil)
				SigningProgressCenter.shared.dismiss()
			} label: {
				Label(String.localized("Install"), systemImage: "square.and.arrow.down")
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)
					.fixedSize()
					.padding(.horizontal, 14)
					.padding(.vertical, 9)
					.foregroundStyle(Color.white)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color.xsignAction)
					)
			}
			.buttonStyle(.plain)
		}
		.padding(.top, 4)
	}
}

/// Bảng nhật ký: nền sẫm hơn hộp thoại, tự cuộn xuống dòng mới nhất
struct XSignSigningLog: View {
	let lines: [String]
	
	private static let _background = Color(UIColor { t in
		t.userInterfaceStyle == .dark
		? UIColor(red: 0.045, green: 0.045, blue: 0.05, alpha: 1)
		: UIColor(red: 0.815, green: 0.815, blue: 0.84, alpha: 1)
	})
	
	var body: some View {
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 3) {
					ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
						if line.contains("────") {
							Rectangle()
								.fill(Color.primary.opacity(0.35))
								.frame(height: 1)
								.padding(.vertical, 5)
						} else {
							Text(verbatim: line)
								.font(.system(size: 11.5, design: .monospaced))
								.foregroundColor(Color.primary.opacity(0.7))
								.frame(maxWidth: .infinity, alignment: .leading)
								.textSelection(.enabled)
						}
					}
					Color.clear.frame(height: 1).id("xsign.log.end")
				}
				.padding(12)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background(Self._background)
			.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			.onAppear { proxy.scrollTo("xsign.log.end", anchor: .bottom) }
			.onChange(of: lines.count) { _ in
				withAnimation(.linear(duration: 0.1)) { proxy.scrollTo("xsign.log.end", anchor: .bottom) }
			}
		}
	}
}
