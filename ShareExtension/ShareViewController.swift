//
//  ShareViewController.swift
//  xSign v2.0.1: Share Extension
//
//  Nhận bản sao tệp ngay trong app đang chia sẻ, mở một máy chủ nhỏ chỉ ở 127.0.0.1,
//  rồi gọi xSign tải tệp về. Không cần App Group nên không phụ thuộc profile.
//  Được `makefile` biên dịch, không nằm trong Ksign.xcodeproj.
//

import UIKit
import AVFoundation
import Network
import UniformTypeIdentifiers

@objc(XSignShareViewController)
final class XSignShareViewController: UIViewController {
	private let _label = UILabel()
	private let _queue = DispatchQueue(label: "mdh.xsign.share")
	private let _done = DispatchSemaphore(value: 0)
	private let _token = UUID().uuidString
	private var _listener: NWListener?
	private var _file: URL?
	private var _started = false
	private var _finished = false
	private let _stack = UIStackView()
	private let _player = AVQueuePlayer()
	private var _looper: AVPlayerLooper?
	private var _shownAt: CFTimeInterval = 0
	
	// xSign v2.0.2: khung trong suốt, làm việc âm thầm
	override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
		super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
		modalPresentationStyle = .overFullScreen
	}
	
	required init?(coder: NSCoder) {
		super.init(coder: coder)
		modalPresentationStyle = .overFullScreen
	}
	
	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .black
		_buildAnimation()
		
		_label.text = "xSign: tệp đang được nhận, chờ thêm một chút…"
		_label.numberOfLines = 0
		_label.textAlignment = .center
		
		let close = UIButton(type: .system)
		close.setTitle("Đóng", for: .normal)
		close.addAction(UIAction { [weak self] _ in self?._finish() }, for: .touchUpInside)
		
		_stack.addArrangedSubview(_label)
		_stack.addArrangedSubview(close)
		_stack.axis = .vertical
		_stack.spacing = 20
		_stack.isLayoutMarginsRelativeArrangement = true
		_stack.directionalLayoutMargins = .init(top: 20, leading: 20, bottom: 20, trailing: 20)
		_stack.backgroundColor = .secondarySystemBackground
		_stack.layer.cornerRadius = 16
		_stack.overrideUserInterfaceStyle = .dark
		_stack.isHidden = true
		_stack.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(_stack)
		
		// Chỉ hiện khi quá lâu, để còn nút thoát
		DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
			self?._stack.isHidden = false
		}
		NSLayoutConstraint.activate([
			_stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
			_stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
			_stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
		])
	}
	
	// xSign v2.2.0: phát video ngắn (2,2 giây, lặp lại nếu chuyển tệp lâu hơn)
	private func _buildAnimation() {
		guard let url = Bundle.main.url(forResource: "xsign-intro", withExtension: "mp4") else { return }
		
		_player.isMuted = true
		_player.preventsDisplaySleepDuringVideoPlayback = false
		_looper = AVPlayerLooper(player: _player, templateItem: AVPlayerItem(url: url))
		
		let stage = PlayerView()
		stage.playerLayer.player = _player
		stage.playerLayer.videoGravity = .resizeAspect
		stage.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(stage)
		
		// Ô vuông theo bề ngang khung, tối đa 420; nền đen nên liền với video
		let width = stage.widthAnchor.constraint(equalTo: view.widthAnchor)
		width.priority = .defaultHigh
		NSLayoutConstraint.activate([
			stage.centerXAnchor.constraint(equalTo: view.centerXAnchor),
			stage.centerYAnchor.constraint(equalTo: view.centerYAnchor),
			stage.heightAnchor.constraint(equalTo: stage.widthAnchor),
			stage.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
			stage.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor),
			width
		])
	}
	
	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		guard !_started else { return }
		_started = true
		_shownAt = CACurrentMediaTime()
		_player.play()
		_load()
	}
	
	private func _load() {
		let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
		guard let provider = items.flatMap({ $0.attachments ?? [] }).first else {
			return _show("Không có tệp nào được gửi.")
		}
		
		let type = provider.registeredTypeIdentifiers.first {
			$0 != UTType.fileURL.identifier && $0 != UTType.url.identifier
		} ?? UTType.data.identifier
		let suggested = provider.suggestedName
		
		provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
			guard let self else { return }
			guard let url else {
				return self._show("Không đọc được tệp.\n\(error?.localizedDescription ?? "")")
			}
			
			// Tệp tạm này bị xoá khi thoát khỏi closure, nên phải chép ngay
			var name = url.lastPathComponent
			if url.pathExtension.isEmpty, let suggested { name = suggested }
			
			let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
			do {
				try FileManager.default.copyItem(at: url, to: copy)
			} catch {
				return self._show("Không chép được tệp.\n\(error.localizedDescription)")
			}
			
			guard ["ipa", "tipa"].contains((name as NSString).pathExtension.lowercased()) else {
				try? FileManager.default.removeItem(at: copy)
				return self._show("Chỉ nhập được tệp .ipa và .tipa.\n\(name)")
			}
			
			self._file = copy
			self._serve(name: name)
		}
	}
	
	private func _serve(name: String) {
		let parameters = NWParameters.tcp
		parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
		
		guard let listener = try? NWListener(using: parameters) else {
			return _show("Không mở được kết nối nội bộ.")
		}
		_listener = listener
		
		listener.newConnectionHandler = { [weak self] connection in
			guard let self else { return }
			connection.start(queue: self._queue)
			self._receive(connection)
		}
		listener.stateUpdateHandler = { [weak self] state in
			guard let self else { return }
			switch state {
			case .ready:
				guard let port = listener.port?.rawValue else { return }
				self._keepAlive()
				// Chờ video chạy hết một lượt rồi mới mở xSign
				DispatchQueue.main.async {
					let wait = max(0, 2.2 - (CACurrentMediaTime() - self._shownAt))
					DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self._openHost(port: port, name: name) }
				}
			case .failed(let error):
				self._show("Không mở được kết nối nội bộ.\n\(error.localizedDescription)")
			default:
				break
			}
		}
		listener.start(queue: _queue)
	}
	
	/// Giữ extension sống trong lúc xSign đang tải tệp
	private func _keepAlive() {
		ProcessInfo.processInfo.performExpiringActivity(withReason: "xSign transfer") { [weak self] expired in
			guard let self else { return }
			if expired {
				self._done.signal()
			} else {
				_ = self._done.wait(timeout: .now() + 120)
			}
		}
	}
	
	private func _openHost(port: UInt16, name: String) {
		var components = URLComponents()
		components.scheme = "xsignshare"
		components.host = "import"
		components.queryItems = [
			URLQueryItem(name: "port", value: String(port)),
			URLQueryItem(name: "token", value: _token),
			URLQueryItem(name: "name", value: name)
		]
		guard let url = components.url else { return }
		
		var responder: UIResponder? = self
		while let current = responder {
			if let application = current as? UIApplication {
				application.open(url, options: [:]) { [weak self] opened in
					if !opened { self?._show("Không mở được xSign.") }
				}
				return
			}
			responder = current.next
		}
		_show("Không mở được xSign.")
	}
	
	private func _receive(_ connection: NWConnection) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
			guard
				let self,
				let data,
				let request = String(data: data, encoding: .utf8),
				request.hasPrefix("GET /\(self._token) "),
				let file = self._file,
				let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
				let handle = try? FileHandle(forReadingFrom: file)
			else {
				connection.cancel()
				return
			}
			
			let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\n\r\n"
			connection.send(content: Data(header.utf8), completion: .contentProcessed { error in
				if error == nil { self._sendChunk(handle, over: connection) }
			})
		}
	}
	
	/// Gửi từng khối 1 MB vì extension bị giới hạn bộ nhớ
	private func _sendChunk(_ handle: FileHandle, over connection: NWConnection) {
		let chunk = (try? handle.read(upToCount: 1 << 20)) ?? nil
		
		guard let chunk, !chunk.isEmpty else {
			try? handle.close()
			connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
				DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?._finish() }
			})
			return
		}
		
		connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
			if error == nil { self?._sendChunk(handle, over: connection) }
		})
	}
	
	private func _show(_ message: String) {
		// Có lỗi thì phải hiện, không được im lặng
		DispatchQueue.main.async {
			self._label.text = message
			self._stack.isHidden = false
		}
	}
	
	private func _finish() {
		guard !_finished else { return }
		_finished = true
		_listener?.cancel()
		if let _file { try? FileManager.default.removeItem(at: _file) }
		_done.signal()
		extensionContext?.completeRequest(returningItems: nil)
	}
}

private final class PlayerView: UIView {
	override class var layerClass: AnyClass { AVPlayerLayer.self }
	var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
