import AVFoundation
import PencilKit
import SwiftUI

@MainActor
final class Voice: ObservableObject {
  @Published var recording = false
  @Published var data: Data?
  var recorder: AVAudioRecorder?
  var player: AVAudioPlayer?
  private let path = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
  func start() async throws {
    guard await AVAudioApplication.requestRecordPermission() else { throw VoiceError.denied }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
    try session.setActive(true)
    let next = try AVAudioRecorder(
      url: path,
      settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000,
      ])
    guard next.record() else { throw VoiceError.failed }
    recorder = next
    recording = true
  }
  func finish() throws {
    recorder?.stop()
    recording = false
    data = try Data(contentsOf: path)
    try? FileManager.default.removeItem(at: path)
  }
  func play(_ bytes: Data) throws {
    player?.stop()
    player = try AVAudioPlayer(data: bytes)
    player?.play()
  }
  func cancel() {
    recorder?.stop()
    player?.stop()
    try? FileManager.default.removeItem(at: path)
    if recorder != nil { try? AVAudioSession.sharedInstance().setActive(false) }
    recorder = nil
    player = nil
    data = nil
  }
  enum VoiceError: LocalizedError {
    case denied, failed
    var errorDescription: String? {
      self == .denied ? "音声を添えるには設定でマイクを許可してください。" : "録音を開始できませんでした。"
    }
  }
}

enum InkTool: String, CaseIterable {
  case red = "赤ペン"
  case blue = "青ペン"
  case eraser = "消しゴム"
  var tool: any PKTool {
    if self == .eraser { return PKEraserTool(.vector) }
    return PKInkingTool(.pen, color: self == .red ? .systemRed : .systemBlue, width: 4)
  }
}

@MainActor
final class Sketch: NSObject, ObservableObject, PKCanvasViewDelegate {
  let canvas = PKCanvasView()
  @Published var hasInk = false
  override init() {
    super.init()
    canvas.delegate = self
    canvas.accessibilityIdentifier = "ink-canvas"
    canvas.isOpaque = false
    canvas.backgroundColor = .clear
    canvas.isScrollEnabled = false
    canvas.overrideUserInterfaceStyle = .light
    canvas.drawingPolicy = .pencilOnly
    canvas.tool = InkTool.red.tool
  }
  func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
    hasInk = !canvasView.drawing.strokes.isEmpty
  }
  func resize(from old: CGSize, to new: CGSize) {
    guard hasInk, old.width > 0, old.height > 0, new.width > 0, new.height > 0 else { return }
    canvas.drawing = canvas.drawing.transformed(
      using: CGAffineTransform(scaleX: new.width / old.width, y: new.height / old.height))
  }
  func render(_ image: UIImage) -> Data? {
    let bounds = canvas.bounds
    guard bounds.width > 0, bounds.height > 0 else { return nil }
    let size = image.size
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let ink = canvas.drawing.image(
      from: CGRect(origin: .zero, size: bounds.size), scale: size.width / bounds.width)
    return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
      ink.draw(in: CGRect(origin: .zero, size: size))
    }
  }
}

struct InkLayer: UIViewRepresentable {
  let sketch: Sketch
  let tool: InkTool
  let finger: Bool
  func makeUIView(context: Context) -> PKCanvasView { sketch.canvas }
  func updateUIView(_ uiView: PKCanvasView, context: Context) {
    uiView.tool = tool.tool
    uiView.drawingPolicy = finger ? .anyInput : .pencilOnly
  }
}

struct Editor: View {
  let item: Picture
  let exchange: Exchange
  let sent: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @StateObject private var sketch = Sketch()
  @StateObject private var voice = Voice()
  @State private var baseline: Attachment?
  @State private var image: UIImage?
  @State private var tool = InkTool.red
  @State private var finger = false
  @State private var original = false
  @State private var text = ""
  @State private var error: String?
  @State private var replyID = UUID()
  @State private var busy = false
  @State private var confirm = false
  var changed: Bool {
    sketch.hasInk || voice.data != nil || voice.recording
      || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 12) {
        if let error { Text(error).font(.callout).foregroundStyle(.red).padding(.horizontal) }
        if let image {
          controls
          GeometryReader { proxy in
            let scale = min(
              proxy.size.width / image.size.width, proxy.size.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            ZStack {
              if original, let data = baseline?.original, let clean = UIImage(data: data) {
                Image(uiImage: clean).resizable()
              } else {
                Image(uiImage: image).resizable()
              }
              InkLayer(sketch: sketch, tool: tool, finger: finger).opacity(original ? 0 : 1)
            }
            .frame(width: size.width, height: size.height).clipped()
            .onChange(of: size) { old, new in sketch.resize(from: old, to: new) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
          footer
        } else if error == nil {
          ProgressView("画像を開いています")
        }
      }
      .disabled(busy)
      .background(Color(uiColor: .systemGroupedBackground))
      .navigationTitle(item.screen.caption)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("閉じる") { if changed { confirm = true } else { dismiss() } }.disabled(busy)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(sketch.hasInk ? "画像を送る" : "会話に送る", systemImage: "arrow.up.circle.fill") {
            Task { await send() }
          }
          .accessibilityIdentifier("send-reply").disabled(busy || !changed || original)
          .buttonStyle(.borderedProminent)
        }
      }
      .confirmationDialog("未送信のメッセージを破棄しますか？", isPresented: $confirm, titleVisibility: .visible) {
        Button("破棄する", role: .destructive) { dismiss() }
        Button("編集を続ける", role: .cancel) {}
      }
    }
    .task { await load() }
    .onDisappear {
      voice.cancel()
      baseline = nil
      image = nil
      sketch.canvas.drawing = PKDrawing()
      sketch.canvas.undoManager?.removeAllActions()
    }
  }
  var controls: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 14) {
        Picker("ツール", selection: $tool) {
          ForEach(InkTool.allCases, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
        }.pickerStyle(.segmented).frame(width: 240)
        Button("取り消す", systemImage: "arrow.uturn.backward") { sketch.canvas.undoManager?.undo() }
        Button("やり直す", systemImage: "arrow.uturn.forward") { sketch.canvas.undoManager?.redo() }
        Toggle("指でも描く", isOn: $finger).toggleStyle(.button).accessibilityIdentifier("finger")
        Toggle("原画", isOn: $original).toggleStyle(.button)
      }.padding(.horizontal)
    }
  }
  var footer: some View {
    HStack {
      TextField("ひとこと添える", text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(
        .roundedBorder)
      if let audio = voice.data ?? baseline?.audio {
        Button("再生", systemImage: "play.fill") {
          do { try voice.play(audio) } catch { self.error = error.localizedDescription }
        }.disabled(voice.recording)
      }
      Button(
        voice.recording ? "停止" : "録音",
        systemImage: voice.recording ? "stop.circle.fill" : "mic.fill"
      ) {
        Task {
          do { if voice.recording { try voice.finish() } else { try await voice.start() } } catch {
            self.error = error.localizedDescription
          }
        }
      }.tint(voice.recording ? .red : .indigo)
    }.padding()
  }
  func load() async {
    do {
      let result = try await exchange.open(item)
      guard let picture = UIImage(data: result.annotation ?? result.original),
        picture.size.width == CGFloat(item.screen.width),
        picture.size.height == CGFloat(item.screen.height)
      else { throw ExchangeError.invalid }
      try Task.checkCancellation()
      baseline = result

      image = picture
      if !item.turn.seen { try await exchange.seen(item) }
    } catch { self.error = error.localizedDescription }
  }
  func send() async {
    guard !busy, let baseline, let image else { return }
    busy = true
    defer { busy = false }
    do {
      if voice.recording { try voice.finish() }
      let ink = sketch.hasInk ? sketch.render(image) : nil
      if sketch.hasInk && ink == nil { throw ExchangeError.invalid }
      try await exchange.save(
        item, baseline: baseline, ink: ink, text: text,
        audio: voice.data, id: replyID)
      sent(replyID.uuidString.lowercased())
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
}
