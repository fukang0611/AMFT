import AVKit
import AppKit
import Quartz
import UniformTypeIdentifiers

final class PreviewTask: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  private weak var process: Process?
  func attach(_ p: Process) {
    lock.lock()
    defer { lock.unlock() }
    process = p
    if cancelled && p.isRunning { p.terminate() }
  }
  func cancel() {
    lock.lock()
    defer { lock.unlock() }
    cancelled = true
    if let p = process, p.isRunning { p.terminate() }
  }
  var stopped: Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }
}

final class Inspector: NSView {
  let content = NSView(), heading = text("", 14, .semibold), meta = text("", 12)
  let notice = text("", 13), load = NSButton(), closeButton = NSButton()
  var current: Entry?, file: URL?, task: PreviewTask?, delay: DispatchWorkItem?
  var player: AVPlayer?, quick: QLPreviewView?
  var playButton: NSButton?
  private var observation: NSKeyValueObservation?
  private var playbackStatus: NSKeyValueObservation?
  private var posterTask: Task<Void, Never>?
  var expandOnLoad = false
  @objc func playVideo() {
    player?.play()
    playButton?.isHidden = true
  }
  weak var browser: Browser?
  var media = NSView()
  override init(frame: NSRect) {
    super.init(frame: frame)
    isHidden = true
    let rule = NSBox()
    rule.boxType = .separator
    addSubview(rule)
    rule.translatesAutoresizingMaskIntoConstraints = false
    let header = text("预览", 13, .semibold)
    closeButton.image = icon("xmark.circle.fill")
    closeButton.title = ""
    closeButton.isBordered = false
    closeButton.toolTip = "隐藏预览边栏"
    closeButton.contentTintColor = .secondaryLabelColor
    let bar = stack([header, NSView(), closeButton])
    meta.textColor = .secondaryLabelColor
    heading.lineBreakMode = .byTruncatingMiddle
    notice.textColor = .secondaryLabelColor
    notice.maximumNumberOfLines = 5
    notice.lineBreakMode = .byWordWrapping
    notice.alignment = .center
    load.title = "载入预览"
    load.bezelStyle = .rounded
    load.target = self
    load.action = #selector(fetch)
    let message = stack([notice, load], vertical: true, gap: 12)
    message.alignment = .centerX
    content.addSubview(message)
    message.translatesAutoresizingMaskIntoConstraints = false
    let col = stack([bar, heading, meta, content], vertical: true, gap: 9)
    col.setCustomSpacing(3, after: heading)
    mount(col, self, 14)
    for v in [bar, heading, meta, content] {
      v.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      rule.widthAnchor.constraint(equalToConstant: 1),
      rule.leadingAnchor.constraint(equalTo: leadingAnchor),
      rule.topAnchor.constraint(equalTo: topAnchor),
      rule.bottomAnchor.constraint(equalTo: bottomAnchor),
      message.centerXAnchor.constraint(equalTo: content.centerXAnchor),
      message.centerYAnchor.constraint(equalTo: content.centerYAnchor),
      notice.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -16),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
  func reset() {
    delay?.cancel()
    delay = nil
    task?.cancel()
    task = nil
    expandOnLoad = false
    observation = nil
    playbackStatus = nil
    playButton = nil
    posterTask?.cancel()
    posterTask = nil
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    player = nil
    quick?.close()
    quick = nil
    media.removeFromSuperview()
    media = NSView()
    if let file { try? fm.removeItem(at: file.deletingLastPathComponent()) }
    file = nil
    current = nil
    load.isHidden = true
    notice.stringValue = ""
  }
  func show(_ e: Entry?) {
    reset()
    isHidden = e == nil
    guard let e else { return }
    current = e
    heading.stringValue = e.name
    heading.toolTip = e.name
    meta.stringValue =
      ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file) + "   ·   "
      + (browser?.date.string(from: e.date) ?? "")
    if e.size == 0 {
      notice.stringValue = "空文件"
      return
    }
    let type = UTType(filenameExtension: (e.name as NSString).pathExtension)
    if e.size > 100 * 1024 * 1024 {
      notice.stringValue = "文件超过 100 MiB\n预览需要下载完整文件"
      load.isHidden = false
      return
    }
    if type == nil || type?.isDynamic == true || type?.conforms(to: .archive) == true
      || type?.conforms(to: .executable) == true
    {
      notice.stringValue = "此格式可尝试使用快速查看"
      load.isHidden = false
      return
    }
    notice.stringValue = "正在准备预览…"
    let work = DispatchWorkItem { [weak self] in self?.fetch() }
    delay = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
  }
  @objc func fetch() {
    guard let e = current, let d = browser?.device, task == nil else { return }
    delay?.cancel()
    delay = nil
    load.isHidden = true
    notice.stringValue = "正在载入…"
    let job = PreviewTask()
    task = job
    let folder = fm.temporaryDirectory.appendingPathComponent("AMFT-panel-" + UUID().uuidString)
    let url = folder.appendingPathComponent(e.name)
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result {
        try fm.createDirectory(
          at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard !job.stopped else { throw fail("已取消") }
        try d.download(e, to: url, previewTask: job)
      }
      DispatchQueue.main.async {
        guard self.task === job, !job.stopped else {
          try? fm.removeItem(at: folder)
          return
        }
        self.task = nil
        do {
          try result.get()
          self.file = url
          self.notice.stringValue = ""
          self.display(url)
          if self.expandOnLoad {
            self.expandOnLoad = false
            self.browser?.quickLook()
          }
        } catch {
          try? fm.removeItem(at: folder)
          self.notice.stringValue = "预览失败\n" + error.localizedDescription
          self.load.isHidden = false
        }
      }
    }
  }
  func display(_ url: URL) {
    let type = UTType(filenameExtension: url.pathExtension) ?? .data
    if ["m3u", "m3u8", "pls"].contains(url.pathExtension.lowercased()) {
      notice.stringValue = "播放列表不自动载入外部媒体"
      return
    }
    if type.conforms(to: .audiovisualContent)
      || ["mkv", "webm", "avi", "mp4", "mov", "m4v"].contains(url.pathExtension.lowercased())
    {
      let v = AVPlayerView()
      v.controlsStyle = .inline
      let p = AVPlayer(url: url)
      p.pause()
      v.player = p
      player = p
      media = v
    } else if type.conforms(to: .image), let image = NSImage(contentsOf: url) {
      let view = NSImageView(image: image)
      view.imageScaling = .scaleProportionallyDown
      view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
      media = view
    } else if type.conforms(to: .plainText) || type.conforms(to: .sourceCode)
      || ["md", "json", "log", "csv", "yaml", "txt"].contains(url.pathExtension.lowercased()),
      let handle = try? FileHandle(forReadingFrom: url)
    {
      defer { try? handle.close() }
      let data = (try? handle.read(upToCount: 262145)) ?? Data()
      let scroll = NSTextView.scrollableTextView()
      let view = scroll.documentView as! NSTextView
      view.isEditable = false
      view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
      view.textContainerInset = NSSize(width: 6, height: 8)
      let bytes = Data(data.prefix(262144))
      let value =
        bytes.starts(with: [255, 254]) || bytes.starts(with: [254, 255])
        ? String(data: bytes, encoding: .utf16) : nil
      view.string =
        (value ?? String(decoding: bytes, as: UTF8.self))
        + (data.count > 262144 ? "\n… 仅显示前 256 KiB" : "")
      media = scroll
    } else {
      guard let v = QLPreviewView(frame: content.bounds, style: .normal) else {
        notice.stringValue = "暂不支持此格式"
        return
      }
      v.autostarts = false
      v.shouldCloseWithWindow = false
      v.previewItem = url as NSURL
      quick = v
      media = v
    }
    mount(media, content)
    if let player {
      let button = NSButton(
        image: icon("play.circle.fill"), target: self, action: #selector(playVideo))
      button.isBordered = false
      button.contentTintColor = .white
      button.symbolConfiguration = .init(pointSize: 44, weight: .medium)
      button.toolTip = "播放"
      button.setAccessibilityLabel("播放")
      button.wantsLayer = true
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
      shadow.shadowBlurRadius = 6
      shadow.shadowOffset = .zero
      button.shadow = shadow
      let cover = NSImageView()
      cover.imageScaling = .scaleProportionallyUpOrDown
      cover.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      cover.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
      media.addSubview(cover)
      cover.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        cover.leadingAnchor.constraint(equalTo: media.leadingAnchor),
        cover.trailingAnchor.constraint(equalTo: media.trailingAnchor),
        cover.topAnchor.constraint(equalTo: media.topAnchor),
        cover.bottomAnchor.constraint(equalTo: media.bottomAnchor, constant: -50),
      ])
      if let asset = player.currentItem?.asset {
        posterTask = Task { @MainActor [weak cover] in
          let generator = AVAssetImageGenerator(asset: asset)
          generator.appliesPreferredTrackTransform = true
          generator.maximumSize = CGSize(width: 960, height: 960)
          if let result = try? await generator.image(
            at: CMTime(seconds: 0.25, preferredTimescale: 600)), !Task.isCancelled
          {
            cover?.image = NSImage(cgImage: result.image, size: .zero)
          }
        }
      }
      playbackStatus = player.observe(\.status, options: [.initial, .new]) { [weak self] p, _ in
        DispatchQueue.main.async {
          guard let self, self.player === p, p.status == .failed else { return }
          self.media.isHidden = true
          self.notice.stringValue = "当前系统无法播放此格式"
        }
      }
      media.addSubview(button)
      button.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        button.centerXAnchor.constraint(equalTo: media.centerXAnchor),
        button.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
        button.widthAnchor.constraint(equalToConstant: 52),
        button.heightAnchor.constraint(equalToConstant: 52),
      ])
      playButton = button
      observation = player.observe(\.rate, options: [.new]) { [weak button, weak cover] p, _ in
        DispatchQueue.main.async {
          if p.rate != 0 {
            button?.isHidden = true
            cover?.isHidden = true
          }
        }
      }
    }
  }
}

extension Browser {
  @objc func togglePanel() {
    panelEnabled.toggle()
    UserDefaults.standard.set(!panelEnabled, forKey: "hideInspector")
    updateInspector()
  }
  func updateInspector() {
    let entry = panelEnabled && previewable ? visible[table.selectedRow] : nil
    inspector.show(entry)
    toggle.contentTintColor = panelEnabled ? .controlAccentColor : .secondaryLabelColor
    toggle.toolTip = panelEnabled ? "隐藏预览边栏" : "选中文件时显示预览边栏"
    fitColumns()
  }
  func windowDidResize(_ notification: Notification) { fitColumns() }
  func fitColumns() {
    guard table.tableColumns.count == 4 else { return }
    let narrow = window.frame.width < 1080
    let hasPreview = !inspector.isHidden
    table.tableColumns[3].isHidden = hasPreview
    table.tableColumns[1].isHidden = hasPreview && narrow
    let room = window.frame.width - 234 - (hasPreview ? 312 : 0)
    let others = table.tableColumns.dropFirst().filter { !$0.isHidden }.reduce(CGFloat.zero) {
      $0 + $1.width + table.intercellSpacing.width
    }
    table.tableColumns[0].width = max(150, room - others - 35)
    DispatchQueue.main.async { [weak self] in self?.table.sizeLastColumnToFitIfNeeded() }
  }
}

extension NSTableView {
  fileprivate func sizeLastColumnToFitIfNeeded() {
    guard let scroll = enclosingScrollView, scroll.contentSize.width > 0, !tableColumns.isEmpty
    else { return }
    let used = tableColumns.filter { !$0.isHidden }.reduce(CGFloat.zero) {
      $0 + $1.width + intercellSpacing.width
    }
    let delta = scroll.contentSize.width - used - 32
    if abs(delta) > 1 { tableColumns[0].width = max(150, tableColumns[0].width + delta) }
  }
}
