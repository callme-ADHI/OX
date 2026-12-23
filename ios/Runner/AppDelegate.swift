import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var tickPlayer: AVAudioPlayer?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    prepareTickAudio()

    let channel = FlutterMethodChannel(
      name: "com.ox.ox/radial_audio",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "warmUp":
        self?.tickPlayer?.prepareToPlay()
        result(nil)
      case "playTick":
        self?.playTick()
        result(nil)
      case "coolDown":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func prepareTickAudio() {
    try? AVAudioSession.sharedInstance().setCategory(
      .ambient,
      options: [.mixWithOthers]
    )
    let wavData = buildMechanicalTickWav()
    if let player = try? AVAudioPlayer(data: wavData) {
      player.volume = 1.0
      player.prepareToPlay()
      tickPlayer = player
    }
  }

  private func playTick() {
    if let player = tickPlayer {
      player.currentTime = 0
      player.play()
    }
  }

  private func buildMechanicalTickWav() -> Data {
    let sampleRate: Int32 = 44100
    let numSamples = 882
    var pcm = Data(capacity: numSamples * 2)

    for i in 0..<numSamples {
      let t = Double(i) / Double(sampleRate)
      let attack = min(1.0, t / 0.00025)
      let snap = 0.62 * sin(2.0 * .pi * 1950.0 * t) * exp(-t * 420.0)
      let body = 0.38 * sin(2.0 * .pi * 780.0 * t) * exp(-t * 260.0)
      let transient = 0.25 * sin(2.0 * .pi * 3400.0 * t) * exp(-t * 1400.0)
      let raw = Int(attack * (snap + body + transient) * 30000.0)
      var sample = Int16(max(-32767, min(32767, raw))).littleEndian
      withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
    }

    var header = Data()
    func appendLE32(_ v: UInt32) {
      var val = v.littleEndian
      withUnsafeBytes(of: &val) { header.append(contentsOf: $0) }
    }
    func appendLE16(_ v: UInt16) {
      var val = v.littleEndian
      withUnsafeBytes(of: &val) { header.append(contentsOf: $0) }
    }

    let dataSize = UInt32(pcm.count)
    header.append(contentsOf: "RIFF".utf8)
    appendLE32(36 + dataSize)
    header.append(contentsOf: "WAVE".utf8)
    header.append(contentsOf: "fmt ".utf8)
    appendLE32(16)
    appendLE16(1)
    appendLE16(1)
    appendLE32(UInt32(sampleRate))
    appendLE32(UInt32(sampleRate * 2))
    appendLE16(2)
    appendLE16(16)
    header.append(contentsOf: "data".utf8)
    appendLE32(dataSize)
    header.append(pcm)
    return header
  }
}
