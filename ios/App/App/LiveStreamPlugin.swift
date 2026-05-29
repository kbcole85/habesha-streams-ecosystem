import Capacitor
import AVFoundation
import HaishinKit
import VideoToolbox
import UIKit

/// Capacitor plugin mirroring the Android `LiveStreamPlugin.java` API exactly.
/// JS side (`src/plugins/LiveStreamPlugin.ts`) is platform-agnostic — neither
/// the React app nor the GoLive page needs to know which platform is rendering.
///
/// RTMP push uses HaishinKit (https://github.com/HaishinKit/HaishinKit.swift)
/// which is the iOS equivalent of pedroSG94's RootEncoder on Android.
@objc(LiveStreamPlugin)
public class LiveStreamPlugin: CAPPlugin {

    // MARK: - State

    private var rtmpConnection: RTMPConnection?
    private var rtmpStream: RTMPStream?
    private var hkView: MTHKView?
    private var isStreaming = false
    private var isFrontCamera = true
    private var isMuted = false
    private var orientationLocked = false
    private var savedWebViewBackground: UIColor?
    private var savedWebViewOpaque: Bool = true

    /// publish() must wait until the RTMP connection reports connectSuccess.
    /// We stash the requested stream key here and consume it from rtmpStatusHandler.
    private var pendingStreamKey: String?

    /// HaishinKit doesn't fire an "onNewBitrate" event the way pedroSG94 does on
    /// Android, so we poll `stream.info.byteCount` once per second, diff it, and
    /// emit a bitrateUpdate event to match the Android plugin's contract.
    private var bitrateTimer: Timer?
    private var lastByteCount: Int64 = 0

    // MARK: - Plugin methods

    @objc override public func requestPermissions(_ call: CAPPluginCall) {
        // Request camera and microphone permission. On iOS, both prompts
        // appear at first request; subsequent calls return the cached state.
        AVCaptureDevice.requestAccess(for: .video) { videoGranted in
            AVCaptureDevice.requestAccess(for: .audio) { audioGranted in
                call.resolve([
                    "camera": videoGranted ? "granted" : "denied",
                    "microphone": audioGranted ? "granted" : "denied"
                ])
            }
        }
    }

    @objc func startPreview(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                call.reject("Plugin released")
                return
            }
            do {
                try self.setupSession()
                try self.attachPreview()
                self.attachCameraAndMic()
                self.applyFrontCameraMirror()
                call.resolve(["success": true])
            } catch {
                call.reject("Failed to start preview: \(error.localizedDescription)")
            }
        }
    }

    @objc func startStreaming(_ call: CAPPluginCall) {
        guard let rtmpUrl = call.getString("rtmpUrl"), !rtmpUrl.isEmpty else {
            call.reject("rtmpUrl is required")
            return
        }
        guard let streamKey = call.getString("streamKey"), !streamKey.isEmpty else {
            call.reject("streamKey is required")
            return
        }
        guard let conn = rtmpConnection, rtmpStream != nil else {
            call.reject("Call startPreview first")
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // Pin orientation NOW (not in startPreview) so the user could rotate
            // freely while previewing but the stream can't rotate mid-broadcast.
            self.lockCurrentOrientation()
            self.applyEncoderSettingsForCurrentOrientation()
            // publish() is deferred — fires from rtmpStatusHandler on connectSuccess.
            self.pendingStreamKey = streamKey
            conn.connect(rtmpUrl)
            self.isStreaming = true
            self.startBitrateTimer()
            call.resolve(["success": true])
        }
    }

    @objc func stopStreaming(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            self?.cleanup()
            call.resolve(["success": true])
        }
    }

    @objc func switchCamera(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let stream = self.rtmpStream else {
                call.reject("Preview not started")
                return
            }
            self.isFrontCamera.toggle()
            let position: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
            if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
                stream.attachCamera(device) { _, error in
                    if let error = error {
                        print("[LiveStream] attachCamera error: \(error)")
                    }
                }
            }
            self.applyFrontCameraMirror()
            call.resolve(["front": self.isFrontCamera])
        }
    }

    @objc func toggleMute(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let stream = self.rtmpStream else {
                call.reject("Preview not started")
                return
            }
            self.isMuted.toggle()
            stream.audioMixerSettings.isMuted = self.isMuted
            call.resolve(["muted": self.isMuted])
        }
    }

    @objc func getStatus(_ call: CAPPluginCall) {
        call.resolve([
            "streaming": isStreaming,
            "frontCamera": isFrontCamera,
            "muted": isMuted
        ])
    }

    // MARK: - Setup helpers

    private func setupSession() throws {
        // Audio session: playback+record so streamer hears mic monitoring etc.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .videoChat, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let connection = RTMPConnection()
        let stream = RTMPStream(connection: connection)
        rtmpConnection = connection
        rtmpStream = stream

        // Listen for connection-level events (connect/disconnect) on the connection.
        connection.addEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)
        connection.addEventListener(.ioError, selector: #selector(rtmpErrorHandler), observer: self)
        // Stream-level events (publish-start/failed) come through the stream itself.
        stream.addEventListener(.rtmpStatus, selector: #selector(streamStatusHandler), observer: self)
    }

    private func attachPreview() throws {
        guard let bridgeVC = bridge?.viewController, let parentView = bridgeVC.view else {
            throw NSError(domain: "LiveStream", code: 1, userInfo: [NSLocalizedDescriptionKey: "No view controller"])
        }

        // Make WKWebView transparent so the native MTHKView behind it shows.
        // Mirrors the Android pattern of setting the WebView background to clear.
        if let webView = self.webView {
            savedWebViewBackground = webView.backgroundColor
            savedWebViewOpaque = webView.isOpaque
            webView.isOpaque = false
            webView.backgroundColor = .clear
            // Scroll view too — WKWebView nests one
            webView.scrollView.backgroundColor = .clear
        }

        // Remove any leftover preview from a prior session.
        hkView?.removeFromSuperview()

        let view = MTHKView(frame: parentView.bounds)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.videoGravity = .resizeAspectFill   // edge-to-edge, TikTok/IG style
        view.attachStream(rtmpStream)
        // Insert at index 0 so it sits BEHIND the WebView.
        parentView.insertSubview(view, at: 0)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: parentView.topAnchor),
            view.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
        ])
        hkView = view
    }

    private func attachCameraAndMic() {
        guard let stream = rtmpStream else { return }

        let position: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            stream.attachCamera(device) { _, error in
                if let error = error { print("[LiveStream] attachCamera: \(error)") }
            }
        }
        if let mic = AVCaptureDevice.default(for: .audio) {
            stream.attachAudio(mic) { _, error in
                if let error = error { print("[LiveStream] attachAudio: \(error)") }
            }
        }
    }

    /// Front-camera selfie convention: preview mirrored (user sees themselves
    /// like a mirror), stream un-mirrored (viewers see text correctly).
    /// HaishinKit's MTHKView mirrors the front camera preview by default at the
    /// view layer; the encoded stream is not mirrored by default. We don't
    /// override either here.
    private func applyFrontCameraMirror() {
        // Intentionally no-op — defaults match the desired behaviour. Kept as
        // a hook in case a future HaishinKit upgrade changes the defaults.
    }

    private func applyEncoderSettingsForCurrentOrientation() {
        guard let stream = rtmpStream else { return }

        let isLandscape = currentInterfaceOrientation().isLandscape

        // 720x1280 portrait or 1280x720 landscape — same as Android plugin.
        let width: Int = isLandscape ? 1280 : 720
        let height: Int = isLandscape ? 720 : 1280

        var videoSettings = stream.videoSettings
        videoSettings.videoSize = CGSize(width: width, height: height)
        videoSettings.bitRate = 2_500 * 1000
        videoSettings.maxKeyFrameIntervalDuration = 2
        stream.videoSettings = videoSettings

        var audioSettings = stream.audioSettings
        audioSettings.bitRate = 128 * 1000
        stream.audioSettings = audioSettings
    }

    private func lockCurrentOrientation() {
        // Set the orientation mask the AppDelegate consults via
        // supportedInterfaceOrientationsFor. While this mask is non-nil, iOS
        // refuses to rotate the app away from it. cleanup() clears the mask.
        let mask: UIInterfaceOrientationMask
        switch currentInterfaceOrientation() {
        case .landscapeLeft:        mask = .landscapeLeft
        case .landscapeRight:       mask = .landscapeRight
        case .portraitUpsideDown:   mask = .portraitUpsideDown
        default:                    mask = .portrait
        }
        LiveStreamOrientationLock.shared.locked = mask
        orientationLocked = true
    }

    /// `UIDevice.current.orientation` reports physical device tilt and can be
    /// `.unknown` / `.faceUp` / `.faceDown` even mid-stream. The interface
    /// orientation (what the app is actually showing) is the right signal.
    private func currentInterfaceOrientation() -> UIInterfaceOrientation {
        if #available(iOS 13.0, *) {
            if let scene = bridge?.viewController?.view.window?.windowScene {
                return scene.interfaceOrientation
            }
        }
        // Fallback for iOS 12 / unattached windows.
        return .portrait
    }

    // MARK: - Event handlers

    @objc private func rtmpStatusHandler(_ notification: Notification) {
        let event = Event.from(notification)
        guard let data: ASObject = event.data as? ASObject,
              let code: String = data["code"] as? String else { return }
        switch code {
        case RTMPConnection.Code.connectSuccess.rawValue:
            // RTMP handshake complete — only now is it safe to publish().
            if let streamKey = pendingStreamKey, let stream = rtmpStream {
                DispatchQueue.main.async {
                    stream.publish(streamKey)
                }
                pendingStreamKey = nil
            }
            notifyListeners("streamStatus", data: ["status": "connected"])
        case RTMPConnection.Code.connectFailed.rawValue,
             RTMPConnection.Code.connectClosed.rawValue:
            isStreaming = false
            pendingStreamKey = nil
            stopBitrateTimer()
            notifyListeners("streamStatus", data: ["status": "disconnected", "reason": code])
        default:
            return
        }
    }

    @objc private func streamStatusHandler(_ notification: Notification) {
        // Surface publish-start / publish-bad-name (auth) so the JS layer can
        // distinguish "TCP connected but Mux rejected the key" from "all good".
        let event = Event.from(notification)
        guard let data: ASObject = event.data as? ASObject,
              let code: String = data["code"] as? String else { return }
        switch code {
        case "NetStream.Publish.Start":
            notifyListeners("streamStatus", data: ["status": "connected"])
        case "NetStream.Publish.BadName",
             "NetStream.Publish.Failed":
            isStreaming = false
            stopBitrateTimer()
            notifyListeners("streamStatus", data: ["status": "authError", "reason": code])
        default:
            return
        }
    }

    @objc private func rtmpErrorHandler(_ notification: Notification) {
        isStreaming = false
        stopBitrateTimer()
        notifyListeners("streamStatus", data: [
            "status": "failed",
            "reason": "RTMP I/O error"
        ])
    }

    // MARK: - Bitrate measurement

    private func startBitrateTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.bitrateTimer?.invalidate()
            self.lastByteCount = 0
            self.bitrateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                guard let self = self, let stream = self.rtmpStream else { return }
                let total = Int64(stream.info.byteCount.value)
                let delta = total - self.lastByteCount
                self.lastByteCount = total
                // Match Android's units: bits per second.
                let bitsPerSecond = max(0, delta * 8)
                self.notifyListeners("bitrateUpdate", data: ["bitrate": bitsPerSecond])
            }
        }
    }

    private func stopBitrateTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.bitrateTimer?.invalidate()
            self?.bitrateTimer = nil
        }
    }

    // MARK: - Cleanup

    private func cleanup() {
        stopBitrateTimer()
        pendingStreamKey = nil

        rtmpStream?.removeEventListener(.rtmpStatus, selector: #selector(streamStatusHandler), observer: self)
        rtmpStream?.close()
        rtmpStream = nil

        rtmpConnection?.removeEventListener(.rtmpStatus, selector: #selector(rtmpStatusHandler), observer: self)
        rtmpConnection?.removeEventListener(.ioError, selector: #selector(rtmpErrorHandler), observer: self)
        rtmpConnection?.close()
        rtmpConnection = nil

        hkView?.removeFromSuperview()
        hkView = nil

        // Restore WebView opacity.
        if let webView = self.webView {
            webView.isOpaque = savedWebViewOpaque
            webView.backgroundColor = savedWebViewBackground ?? .white
            webView.scrollView.backgroundColor = savedWebViewBackground ?? .white
        }

        if orientationLocked {
            LiveStreamOrientationLock.shared.locked = nil
            orientationLocked = false
        }

        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])

        isStreaming = false
    }
}
