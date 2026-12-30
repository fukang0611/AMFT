import AppKit
import Quartz

final class FileTable: NSTableView {
  weak var browser: Browser?
  override func keyDown(with event: NSEvent) {
    if event.modifierFlags.intersection([.option, .control, .command]).isEmpty {
      if event.keyCode == 49 {
        if !event.isARepeat { browser?.quickLook() }
        return
      }
      if event.keyCode == 36, let b = browser, b.visible.indices.contains(selectedRow) {
        let e = b.visible[selectedRow]
        if e.folder { b.go(e.path) } else { b.quickLook() }
        return
      }
    }
    super.keyDown(with: event)
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let i = row(at: convert(event.locationInWindow, from: nil))
    guard i >= 0, let b = browser else { return nil }
    if !selectedRowIndexes.contains(i) {
      selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
    }
    let menu = NSMenu()
    if b.previewable {
      menu.addItem(withTitle: "快速查看", action: #selector(Browser.quickLook), keyEquivalent: " ")
        .target = b
    }
    menu.addItem(withTitle: "保存到 Mac…", action: #selector(Browser.download), keyEquivalent: "")
      .target = b
    menu.addItem(withTitle: "复制手机路径", action: #selector(Browser.copyPaths), keyEquivalent: "")
      .target = b
    return menu
  }
}

final class QuickWindow: NSWindow, NSWindowDelegate {
  private var listener: Any?
  private var cleanup: URL?
  init(file: URL, cache: URL?) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    cleanup = cache
    isReleasedWhenClosed = false
    title = file.lastPathComponent
    delegate = self
    let view = QLPreviewView(frame: contentView!.bounds, style: .normal)!
    view.shouldCloseWithWindow = true
    view.autostarts = false
    contentView = view
    view.previewItem = file as NSURL
    listener = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, self.isKeyWindow, [49, 53].contains(e.keyCode) else { return e }
      if !e.isARepeat { self.close() }
      return nil
    }
    center()
    makeKeyAndOrderFront(nil)
  }
  func windowWillClose(_ notification: Notification) {
    if let listener {
      NSEvent.removeMonitor(listener)
      self.listener = nil
    }
    if let cleanup {
      try? fm.removeItem(at: cleanup)
      self.cleanup = nil
    }
  }
}

extension Browser {
  var previewable: Bool {
    table.numberOfSelectedRows == 1 && visible.indices.contains(table.selectedRow)
      && !visible[table.selectedRow].folder
  }
  @objc func copyPaths() {
    let paths = table.selectedRowIndexes.map { visible[$0].path }.joined(separator: "\n")
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(paths, forType: .string)
    status.stringValue = "已复制手机路径"
  }
  @objc func quickLook() {
    if let preview, preview.isVisible {
      preview.close()
      return
    }
    guard previewable, let d = device, !loadingPreview else { return }
    let e = visible[table.selectedRow]
    if let cached = inspector.file, inspector.current?.path == e.path {
      let dir = fm.temporaryDirectory.appendingPathComponent("AMFT-window-" + UUID().uuidString)
      let copy = dir.appendingPathComponent(e.name)
      do {
        try fm.createDirectory(
          at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try fm.linkItem(at: cached, to: copy)
        inspector.player?.pause()
        preview = QuickWindow(file: copy, cache: dir)
        return
      } catch { try? fm.removeItem(at: dir) }
    }
    if inspector.task != nil || (inspector.delay != nil && inspector.current?.size ?? 0 > 0) {
      inspector.expandOnLoad = true
      if inspector.task == nil { inspector.fetch() }
      return
    }
    let size = ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file)
    if e.size > 100 * 1024 * 1024 {
      let a = NSAlert()
      a.messageText = "预览需要先下载 " + size
      a.informativeText = "将完整文件临时保存到 Mac，关闭预览后清理。"
      a.addButton(withTitle: "继续")
      a.addButton(withTitle: "取消")
      guard a.runModal() == .alertFirstButtonReturn else { return }
    }
    let folder = fm.temporaryDirectory.appendingPathComponent("AMFT-preview-" + UUID().uuidString)
    let file = folder.appendingPathComponent(e.name)
    let token = generation
    loadingPreview = true
    start("正在准备预览 · " + size + " · " + e.name)
    transfers.addOperation {
      let result = Result {
        try fm.createDirectory(
          at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try d.download(e, to: file)
      }
      DispatchQueue.main.async {
        self.loadingPreview = false
        do {
          try result.get()
          guard token == self.generation, self.previewable,
            self.visible[self.table.selectedRow].path == e.path
          else {
            try? fm.removeItem(at: folder)
            self.finish("已取消预览", nil)
            return
          }
          self.finish("空格或 Esc 关闭预览", nil)
          self.preview = QuickWindow(file: file, cache: folder)
        } catch {
          try? fm.removeItem(at: folder)
          self.finish("", error)
        }
      }
    }
  }
  @objc func focusFilter() { window.makeFirstResponder(search) }
  @objc func showTransfers() {
    let pop = NSPopover()
    let vc = NSViewController()
    let content = stack([text("本次传输", 16, .semibold)], vertical: true, gap: 13)
    if records.isEmpty { content.addArrangedSubview(text("暂无记录。退出应用后记录自动清空。")) }
    for item in records.prefix(10) {
      let line = text(item, 12)
      line.toolTip = item
      line.widthAnchor.constraint(lessThanOrEqualToConstant: 370).isActive = true
      content.addArrangedSubview(line)
    }
    vc.view = NSView(frame: NSRect(x: 0, y: 0, width: 406, height: content.fittingSize.height + 36))
    mount(content, vc.view, 18)
    pop.behavior = .transient
    pop.contentViewController = vc
    historyPopover = pop
    pop.show(relativeTo: historyButton.bounds, of: historyButton, preferredEdge: .maxX)
  }
  func logTransfer(_ file: String, _ direction: String, _ ok: Bool) {
    let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    records.insert(time + "   " + direction + "   " + (ok ? "完成" : "失败") + "   " + file, at: 0)
    records = Array(records.prefix(10))
  }
}
