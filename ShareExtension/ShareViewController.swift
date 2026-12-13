//
//  ShareViewController.swift
//  xSign v2.0.1: Share Extension
//
//  Nhận bản sao tệp ngay trong app đang chia sẻ, mở một máy chủ nhỏ chỉ ở 127.0.0.1,
//  rồi gọi xSign tải tệp về. Không cần App Group nên không phụ thuộc profile.
//  Được `makefile` biên dịch, không nằm trong Ksign.xcodeproj.
//

import UIKit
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
		view.backgroundColor = UIColor(red: 0.07, green: 0.07, blue: 0.10, alpha: 1)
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
	
	// xSign v2.1.0: biểu tượng xSign bật lên, vòng sóng lan ra, các biểu tượng nhỏ quay quanh
	private func _buildAnimation() {
		let stage = UIView()
		stage.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(stage)
		NSLayoutConstraint.activate([
			stage.centerXAnchor.constraint(equalTo: view.centerXAnchor),
			stage.centerYAnchor.constraint(equalTo: view.centerYAnchor),
			stage.widthAnchor.constraint(equalToConstant: 240),
			stage.heightAnchor.constraint(equalToConstant: 240)
		])
		
		let gold = UIColor(red: 0.76, green: 0.66, blue: 0.48, alpha: 1)
		let now = CACurrentMediaTime()
		
		for index in 0..<3 {
			let ring = CAShapeLayer()
			ring.frame = CGRect(x: 0, y: 0, width: 240, height: 240)
			ring.path = UIBezierPath(ovalIn: CGRect(x: 50, y: 50, width: 140, height: 140)).cgPath
			ring.fillColor = UIColor.clear.cgColor
			ring.strokeColor = gold.cgColor
			ring.lineWidth = 2
			ring.opacity = 0
			stage.layer.addSublayer(ring)
			
			let scale = CABasicAnimation(keyPath: "transform.scale")
			scale.fromValue = 0.7
			scale.toValue = 1.6
			let fade = CABasicAnimation(keyPath: "opacity")
			fade.fromValue = 0.7
			fade.toValue = 0
			let group = CAAnimationGroup()
			group.animations = [scale, fade]
			group.duration = 1.5
			group.repeatCount = .infinity
			group.beginTime = now + Double(index) * 0.5
			ring.add(group, forKey: "wave")
		}
		
		let orbit = UIView(frame: CGRect(x: 0, y: 0, width: 240, height: 240))
		stage.addSubview(orbit)
		let symbols = ["app.fill", "checkmark.seal.fill", "key.fill"]
		for (index, symbol) in symbols.enumerated() {
			let angle = CGFloat(index) / CGFloat(symbols.count) * 2 * .pi
			let image = UIImageView(image: UIImage(systemName: symbol))
			image.tintColor = gold
			image.contentMode = .scaleAspectFit
			image.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
			image.center = CGPoint(x: 120 + 100 * cos(angle), y: 120 + 100 * sin(angle))
			orbit.addSubview(image)
		}
		let spin = CABasicAnimation(keyPath: "transform.rotation.z")
		spin.toValue = 2 * Double.pi
		spin.duration = 4
		spin.repeatCount = .infinity
		orbit.layer.add(spin, forKey: "spin")
		
		// Lấy biểu tượng của xSign: <app>/PlugIns/<appex> → <app>
		let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
		let appIcon = UIImage(contentsOfFile: appURL.appendingPathComponent("AppIcon60x60@2x.png").path)
		let icon = UIImageView(image: appIcon ?? UIImage(systemName: "signature"))
		icon.tintColor = gold
		icon.contentMode = .scaleAspectFit
		icon.frame = CGRect(x: 70, y: 70, width: 100, height: 100)
		icon.layer.cornerRadius = 22
		icon.clipsToBounds = true
		icon.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
		stage.addSubview(icon)
		UIView.animate(
			withDuration: 0.6, delay: 0.1,
			usingSpringWithDamping: 0.55, initialSpringVelocity: 0.8,
			options: [],
			animations: { icon.transform = .identity },
			completion: nil
		)
	}
	
	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		guard !_started else { return }
		_started = true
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
				// Chờ đủ để ảnh động kịp chạy
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self._openHost(port: port, name: name) }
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
