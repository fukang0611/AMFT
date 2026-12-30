import AppKit
import UniformTypeIdentifiers

func icon(_ name: String) -> NSImage {
  NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
}
func stack(_ views: [NSView], vertical: Bool = false, gap: CGFloat = 8) -> NSStackView {
  let s = NSStackView(views: views)
  s.orientation = vertical ? .vertical : .horizontal
  s.alignment = vertical ? .leading : .centerY
  s.spacing = gap
  return s
}
func mount(_ v: NSView, _ parent: NSView, _ inset: CGFloat = 0) {
  parent.addSubview(v)
  v.translatesAutoresizingMaskIntoConstraints = false
  NSLayoutConstraint.activate([
    v.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
    v.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
    v.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
    v.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
  ])
}
func text(_ title: String, _ size: CGFloat = 13, _ weight: NSFont.Weight = .regular) -> NSTextField
{
  let l = NSTextField(labelWithString: title)
  l.font = .systemFont(ofSize: size, weight: weight)
  l.lineBreakMode = .byTruncatingMiddle
  l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
  return l
}
let destinations = [
  ("内部存储", "internaldrive", ""), ("下载", "arrow.down.circle", "/Download"),
  ("相机", "camera", "/DCIM/Camera"), ("图片", "photo", "/Pictures"), ("视频", "film", "/Movies"),
  ("音乐", "music.note", "/Music"), ("文档", "doc", "/Documents"), ("蓝牙", "wave.3.right", "/Bluetooth"),
]
let transfers: OperationQueue = {
  let q = OperationQueue()
  q.maxConcurrentOperationCount = 1
  return q
}()
final class Payload: NSObject, @unchecked Sendable {
  let device: Device, entry: Entry
  init(_ d: Device, _ e: Entry) {
    device = d
    entry = e
  }
}
final class Browser: NSObject, @unchecked Sendable, NSApplicationDelegate, NSWindowDelegate,
  NSTableViewDataSource, NSTableViewDelegate, NSFilePromiseProviderDelegate, NSSearchFieldDelegate
{
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1160, height: 660),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
  var preview: QuickWindow?, loadingPreview = false, records = [String](),
    historyPopover: NSPopover?
  var historyButton = NSButton(), eye = NSButton(), wifi = NSButton()
  let offline = CommandLine.arguments.contains("--offline")
  let welcome = NSStackView()
  let phone = SidebarButton("未连接设备", "iphone", device: true)
  var phones =
    (try? JSONDecoder().decode(
      [KnownPhone].self, from: UserDefaults.standard.data(forKey: "recentPhones") ?? Data())) ?? []
  var identities = [String: String]()
  let inspector = Inspector(frame: .zero)
  var toggle = NSButton(), panelEnabled = !UserDefaults.standard.bool(forKey: "hideInspector")
  let table = FileTable(), search = NSSearchField(),
    crumb = NSStackView(), status = text("正在检查 USB 与 Wi-Fi…", 12), count = text("", 12),
    spinner = NSProgressIndicator(), hint = text("", 15, .medium)
  var devices = [Device](), device: Device?, entries = [Entry](), visible = [Entry](),
    dir = "/sdcard", history = [String](), future = [String](), links = [SidebarButton]()
  var prev = NSButton(), next = NSButton(), up = NSButton(), send = NSButton(), save = NSButton()
  var generation = 0, polling = false, busy = 0, preferred: String?, hidden = false, ready = false
  var temporary = UserDefaults.standard.dictionary(forKey: "hotspot") as? [String: String] ?? [:] {
    didSet { UserDefaults.standard.set(temporary, forKey: "hotspot") }
  }
  let date: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return f
  }()
  func button(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, image: icon(symbol), target: self, action: action)
    b.bezelStyle = .rounded
    b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    return b
  }
  @objc func aboutAMFT() {
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: "AMFT",
      .credits: NSAttributedString(
        string: "Android Mac File Transfer",
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]),
    ])
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    let menu = NSMenu()
    for (name, items) in [
      ("AMFT", [("关于 AMFT", "aboutAMFT", ""), ("退出 AMFT", "terminate:", "q")]),
      (
        "编辑",
        [
          ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"),
          ("全选", "selectAll:", "a"),
        ]
      ),
      (
        "浏览",
        [
          ("搜索当前目录", "focusFilter", "f"), ("快速查看", "quickLook", "y"), ("刷新", "reloadDir", "r"),
          ("返回", "back", "["), ("前进", "forward", "]"),
          ("显示或隐藏点文件", "toggleHidden", "."), ("发送到手机", "upload", "u"), ("保存到 Mac", "download", "s"),
        ]
      ),
    ] {
      let sub = NSMenu(title: name)
      menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      for (title, key, shortcut) in items {
        let m = sub.addItem(
          withTitle: title, action: NSSelectorFromString(key), keyEquivalent: shortcut)
        if name == "浏览" || key == "aboutAMFT" { m.target = self }
      }
    }
    NSApp.mainMenu = menu
    window.title = "AMFT · Android Mac File Transfer"
    window.minSize = NSSize(width: 910, height: 610)
    window.center()
    window.setFrameAutosaveName("DuQiaoBrowser")
    window.isReleasedWhenClosed = false
    window.delegate = self
    let sidebar = NSVisualEffectView()
    sidebar.material = .sidebar
    sidebar.state = .active
    sidebar.widthAnchor.constraint(equalToConstant: 206).isActive = true
    let title = text("AMFT", 20, .bold)
    let logo = NSImageView(image: NSApp.applicationIconImage)
    logo.imageScaling = .scaleProportionallyUpOrDown
    logo.widthAnchor.constraint(equalToConstant: 42).isActive = true
    logo.heightAnchor.constraint(equalToConstant: 42).isActive = true
    let tag = text("Android Mac File Transfer", 10, .medium)
    tag.textColor = .secondaryLabelColor
    let side = stack(
      [
        stack([logo, stack([title, tag], vertical: true, gap: 0)]), text("连接设备", 11, .semibold),
        phone,
      ], vertical: true, gap: 10)
    phone.target = self
    phone.action = #selector(selectDevice)
    wifi = button("无线连接…", "wifi", #selector(wireless))
    wifi.widthAnchor.constraint(equalToConstant: 178).isActive = true
    side.addArrangedSubview(wifi)
    side.setCustomSpacing(25, after: wifi)
    side.addArrangedSubview(text("个人收藏", 11, .semibold))
    for (i, item) in destinations.enumerated() {
      let b = SidebarButton(item.0, item.1)
      b.target = self
      b.action = #selector(favorite(_:))
      b.tag = i
      side.addArrangedSubview(b)
      side.setCustomSpacing(3, after: b)
      links.append(b)
    }
    side.addArrangedSubview(NSView())
    historyButton = button("传输记录", "clock.arrow.circlepath", #selector(showTransfers))
    historyButton.widthAnchor.constraint(equalToConstant: 178).isActive = true
    side.addArrangedSubview(historyButton)
    mount(side, sidebar, 14)
    prev = button("", "chevron.left", #selector(back))
    next = button("", "chevron.right", #selector(forward))
    up = button("", "arrow.up", #selector(parent))
    prev.toolTip = "返回"
    next.toolTip = "前进"
    up.toolTip = "上一级"
    let refresh = button("", "arrow.clockwise", #selector(reloadDir))
    refresh.toolTip = "刷新 ⌘R"
    send = button("发送", "arrow.up.to.line", #selector(upload))
    save = button("保存到 Mac", "arrow.down.to.line", #selector(download))
    search.placeholderString = "搜索当前目录"
    search.delegate = self
    search.widthAnchor.constraint(equalToConstant: 168).isActive = true
    eye = button("", "eye", #selector(quickLook))
    eye.toolTip = "快速查看 · 空格"
    toggle = button("", "sidebar.right", #selector(togglePanel))
    inspector.browser = self
    inspector.closeButton.target = self
    inspector.closeButton.action = #selector(togglePanel)
    let bar = stack([prev, next, up, refresh, NSView(), eye, send, save, search, toggle])
    table.browser = self
    let scroll = NSScrollView()
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    table.style = .inset
    table.rowHeight = 29
    table.usesAlternatingRowBackgroundColors = true
    table.allowsMultipleSelection = true
    for (id, title, w) in [
      ("name", "名称", 345), ("date", "修改日期", 160), ("size", "大小", 100), ("type", "种类", 105),
    ] {
      let col = NSTableColumn(identifier: .init(id))
      col.title = title
      col.width = CGFloat(w)
      col.minWidth = id == "name" ? 150 : 68
      col.resizingMask =
        id == "name" ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
      col.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
      table.addTableColumn(col)
    }
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    table.delegate = self
    table.dataSource = self
    table.target = self
    table.doubleAction = #selector(openItem)
    table.registerForDraggedTypes([.fileURL])
    table.setDraggingSourceOperationMask(.copy, forLocal: false)
    hint.textColor = .secondaryLabelColor
    hint.alignment = .center
    hint.maximumNumberOfLines = 3
    let area = NSView()
    mount(scroll, area)
    area.addSubview(hint)
    hint.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      hint.centerXAnchor.constraint(equalTo: area.centerXAnchor),
      hint.centerYAnchor.constraint(equalTo: area.centerYAnchor),
      hint.widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor, constant: -32),
    ])
    welcome.orientation = .vertical
    welcome.alignment = .centerX
    welcome.spacing = 12
    let badge = NSImageView(image: NSApp.applicationIconImage)
    badge.imageScaling = .scaleProportionallyUpOrDown
    badge.widthAnchor.constraint(equalToConstant: 94).isActive = true
    badge.heightAnchor.constraint(equalToConstant: 94).isActive = true
    welcome.addArrangedSubview(badge)
    let missing = !fm.isExecutableFile(atPath: adbPath)
    let heading = offline ? "已暂停设备连接" : missing ? "需要 Android 平台工具" : "连接你的 Android 设备"
    let explain =
      offline
      ? "重新打开 AMFT 即可恢复设备检测。"
      : missing ? "安装 Android SDK Platform Tools 后重新打开 AMFT 。" : "用数据线连接手机，解锁并允许 USB 调试。"
    welcome.addArrangedSubview(text(heading, 21, .semibold))
    let guide = text(explain, 14)
    guide.textColor = .secondaryLabelColor
    welcome.addArrangedSubview(guide)
    if !offline && !missing {
      let connect = button("通过 Wi-Fi 连接…", "wifi", #selector(wireless))
      connect.bezelColor = .systemIndigo
      welcome.addArrangedSubview(connect)
    }
    let tip = text("拖放双向传输     ·     空格快速查看     ·     ⌘F 搜索", 12)
    tip.textColor = .secondaryLabelColor
    welcome.addArrangedSubview(tip)
    welcome.setCustomSpacing(24, after: guide)
    area.addSubview(welcome)
    welcome.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      welcome.centerXAnchor.constraint(equalTo: area.centerXAnchor),
      welcome.centerYAnchor.constraint(equalTo: area.centerYAnchor),
    ])
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    status.textColor = .secondaryLabelColor
    count.textColor = .secondaryLabelColor
    let bottom = stack([spinner, status, NSView(), count])
    let center = stack([area, inspector], gap: 10)
    center.alignment = .height
    center.distribution = .fill
    inspector.widthAnchor.constraint(equalToConstant: 302).isActive = true
    area.widthAnchor.constraint(greaterThanOrEqualToConstant: 290).isActive = true
    let main = stack([bar, crumb, center, bottom], vertical: true, gap: 12)
    for v in [bar, center, bottom] {
      v.widthAnchor.constraint(equalTo: main.widthAnchor).isActive = true
    }
    crumb.heightAnchor.constraint(equalToConstant: 22).isActive = true
    crumb.widthAnchor.constraint(lessThanOrEqualTo: main.widthAnchor).isActive = true
    let panel = NSView()
    mount(main, panel, 14)
    let root = window.contentView!
    for v in [sidebar, panel] {
      v.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(v)
      v.topAnchor.constraint(equalTo: root.topAnchor).isActive = true
      v.bottomAnchor.constraint(equalTo: root.bottomAnchor).isActive = true
    }
    sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
    panel.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor).isActive = true
    panel.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
    bar.distribution = .fill
    bottom.distribution = .fill

    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    updateDeviceButton()
    render()
    if offline {
      status.stringValue = "离线模式"
      wifi.isEnabled = false
      return
    }
    if !fm.isExecutableFile(atPath: adbPath) {
      status.stringValue = "未找到 adb · 请查看安装说明"
      wifi.isEnabled = false
      return
    }
    poll()
    Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if busy > 0 || transfers.operationCount > 0 {
      status.stringValue = "传输完成后即可关闭"
      return false
    }
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if busy > 0 || transfers.operationCount > 0 {
      status.stringValue = "传输进行中，完成后即可退出"
      window.makeKeyAndOrderFront(nil)
      return .terminateCancel
    }
    inspector.reset()
    preview?.close()
    for (usb, endpoint) in temporary {
      if let d = devices.first(where: { $0.id == usb || $0.id == endpoint }),
        let serial = try? d.shell("getprop ro.serialno"),
        serial.trimmingCharacters(in: .whitespacesAndNewlines) == usb,
        let port = try? d.shell("getprop service.adb.tcp.port"),
        port.trimmingCharacters(in: .whitespacesAndNewlines)
          == String(endpoint.split(separator: ":").last!),
        (try? d.run(["usb"], timeout: 4)) != nil
      {
        _ = try? adb(["disconnect", endpoint])
        temporary[usb] = nil
      }
    }
    return .terminateNow
  }
  func poll() {
    guard !offline else { return }
    guard !polling else { return }
    polling = true
    let previous = identities
    DispatchQueue.global().async {
      let r = Result { try Device.all() }
      let keys = Dictionary(
        ((try? r.get()) ?? []).map { d -> (String, String) in
          if let key = previous[d.id] { return (d.id, key) }
          let serial =
            d.usb
            ? d.id
            : ((try? d.run(["shell", "getprop", "ro.serialno"], timeout: 3)) ?? "")
              .trimmingCharacters(in: .whitespacesAndNewlines)
          return (d.id, KnownPhone.keyFor(serial.isEmpty || serial == "unknown" ? d.id : serial))
        }, uniquingKeysWith: { first, _ in first })
      DispatchQueue.main.async {
        self.polling = false
        if case .failure(let e) = r { self.status.stringValue = e.localizedDescription }
        let list = (try? r.get()) ?? []
        guard list != self.devices || self.preferred != nil else { return }
        self.devices = list
        self.identities = keys
        for d in list where previous[d.id] == nil { self.remember(d) }
        let choice =
          list.first { $0.id == self.preferred } ?? list.first { $0 == self.device } ?? list.first {
            $0.usb
          } ?? list.first
        self.preferred = nil
        defer {
          if let choice { self.remember(choice) }
          self.updateDeviceButton()
        }
        if choice != self.device {
          if let current = self.device, let choice,
            self.temporary[current.id] == choice.id || self.temporary[choice.id] == current.id
          {
            self.device = choice
            self.reloadDir()
          } else {
            self.switchTo(choice)
          }
        }
      }
    }
  }
  @objc func choose(_ sender: NSMenuItem) {
    guard let d = devices.first(where: { $0.id == sender.toolTip }) else { return }
    remember(d)
    if d != device { switchTo(d) }
    updateDeviceButton()
  }
  func switchTo(_ d: Device?) {
    preview?.close()
    device = d
    history = []
    future = []
    dir = "/sdcard"
    search.stringValue = ""
    reloadDir()
  }
  @objc func favorite(_ b: NSButton) { go("/sdcard" + destinations[b.tag].2) }
  func go(_ path: String) {
    if path != dir {
      history.append(dir)
      future = []
    }
    navigate(path)
  }
  func navigate(_ path: String) {
    dir = path
    search.stringValue = ""
    reloadDir()
  }
  @objc func back() {
    if let p = history.popLast() {
      future.append(dir)
      navigate(p)
    }
  }
  @objc func forward() {
    if let p = future.popLast() {
      history.append(dir)
      navigate(p)
    }
  }
  @objc func parent() { if dir != "/sdcard" { go((dir as NSString).deletingLastPathComponent) } }
  @objc func openItem() {
    let i = table.clickedRow
    guard visible.indices.contains(i) else { return }
    if visible[i].folder { go(visible[i].path) } else { download() }
  }
  @objc func toggleHidden() {
    hidden.toggle()
    render()
  }
  @objc func reloadDir() {
    generation += 1
    let token = generation
    let path = dir
    entries = []
    ready = false
    render()
    guard let d = device else {
      status.stringValue = "等待连接"
      return
    }
    hint.stringValue = "正在读取…"
    DispatchQueue.global().async {
      let result = Result { try d.list(path) }
      DispatchQueue.main.async {
        guard token == self.generation else { return }
        do {
          self.entries = try result.get()
          self.ready = true
          self.render()
        } catch { self.hint.stringValue = error.localizedDescription }
      }
    }
  }
  func controlTextDidChange(_ obj: Notification) { render() }
  @objc func jump(_ b: NSButton) { if let path = b.toolTip { go(path) } }
  func render() {
    prev.isEnabled = !history.isEmpty
    next.isEnabled = !future.isEmpty
    up.isEnabled = dir != "/sdcard"
    send.isEnabled = ready
    for b in links { b.select(dir == "/sdcard" + destinations[b.tag].2, enabled: device != nil) }
    crumb.arrangedSubviews.forEach { $0.removeFromSuperview() }
    let parts = dir.split(separator: "/")
    for i in parts.indices where i == 0 || i >= parts.count - 3 {
      if i > 0 { crumb.addArrangedSubview(text(i > 1 && i == parts.count - 3 ? "…  ›" : "›")) }
      let b = NSButton(
        title: i == 0 ? "内部存储" : String(parts[i]), target: self, action: #selector(jump(_:)))
      b.toolTip = "/" + parts[0...i].joined(separator: "/")
      b.isBordered = false
      b.lineBreakMode = .byTruncatingMiddle
      b.font = .systemFont(ofSize: 13, weight: i == parts.count - 1 ? .semibold : .regular)
      b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      crumb.addArrangedSubview(b)
    }
    let sort = table.sortDescriptors.first
    let term = search.stringValue
    visible = entries.filter {
      (hidden || !$0.name.hasPrefix("."))
        && (term.isEmpty || $0.name.localizedCaseInsensitiveContains(term))
    }.sorted { a, b in
      if a.folder != b.folder { return a.folder }
      let (x, y) = sort?.ascending == false ? (b, a) : (a, b)
      switch sort?.key {
      case "size" where x.size != y.size: return x.size < y.size
      case "date" where x.date != y.date: return x.date < y.date
      case "type" where kind(x) != kind(y): return kind(x) < kind(y)
      default: return x.name.localizedStandardCompare(y.name) == .orderedAscending
      }
    }
    table.deselectAll(nil)
    table.reloadData()
    updateCount()
    welcome.isHidden = device != nil
    crumb.isHidden = device == nil
    table.enclosingScrollView?.isHidden = device == nil
    updateDeviceButton()
    updateInspector()
    search.isEnabled = device != nil

    hint.isHidden = device == nil || !visible.isEmpty
    hint.stringValue =
      device == nil
      ? "连接手机并允许 USB 调试，或选择左侧「无线连接」" : (term.isEmpty ? "将 Finder 中的文件拖到这里" : "没有匹配的项目")
    if busy == 0 && device != nil
      && (status.stringValue.hasPrefix("正在检查") || status.stringValue == "等待连接")
    {
      status.stringValue = "拖入文件发送至当前目录，拖出到 Finder 保存"
    }
  }
  func kind(_ e: Entry) -> String {
    if e.folder { return "文件夹" }
    let ext = (e.name as NSString).pathExtension
    return ext.isEmpty ? "文件" : ext.uppercased()
  }
  func updateCount() {
    let n = table.numberOfSelectedRows
    count.stringValue = (n > 0 ? "已选 \(n)  /  " : "") + "\(visible.count) 项"
    save.isEnabled = n > 0
    eye.isEnabled = previewable
    if n > 0 {
      let files = table.selectedRowIndexes.compactMap {
        visible.indices.contains($0) ? visible[$0] : nil
      }
      if !files.contains(where: { $0.folder }) {
        count.stringValue +=
          "  ·  "
          + ByteCountFormatter.string(
            fromByteCount: files.reduce(0) { $0 + $1.size }, countStyle: .file)
      }
    }
  }
  func tableViewSelectionDidChange(_ n: Notification) {
    updateCount()
    updateInspector()
  }
  func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) { render() }
  func numberOfRows(in t: NSTableView) -> Int { visible.count }
  func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let e = visible[row]
    let key = column!.identifier.rawValue
    if key == "name" {
      let img = NSImageView(
        image: NSWorkspace.shared.icon(
          for: e.folder
            ? .folder : (UTType(filenameExtension: (e.name as NSString).pathExtension) ?? .data)))
      img.widthAnchor.constraint(equalToConstant: 22).isActive = true
      img.heightAnchor.constraint(equalToConstant: 22).isActive = true
      img.imageScaling = .scaleProportionallyUpOrDown
      let s = stack([img, text(e.name)], gap: 8)
      s.toolTip = e.name
      return s
    }
    let label = text(
      key == "date"
        ? date.string(from: e.date)
        : key == "size"
          ? (e.folder ? "—" : ByteCountFormatter.string(fromByteCount: e.size, countStyle: .file))
          : kind(e), 12)
    label.textColor = .secondaryLabelColor
    let cell = NSView()
    cell.addSubview(label)
    label.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
      label.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
      label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }
  func start(_ label: String) {
    busy += 1
    spinner.startAnimation(nil)
    status.stringValue = label
  }
  func finish(_ label: String, _ error: Error?) {
    busy -= 1
    if busy == 0 { spinner.stopAnimation(nil) }
    status.stringValue = error?.localizedDescription ?? label
    status.toolTip = status.stringValue
    if let error {
      let a = NSAlert()
      a.messageText = "操作未完成"
      a.informativeText = error.localizedDescription
      a.beginSheetModal(for: window)
    }
  }
  func batch(_ names: [String], refresh: Bool, _ job: @escaping (Int) throws -> Void) {
    guard !names.isEmpty else { return }
    start("已加入传输队列")
    transfers.addOperation {
      var failures = [String]()
      for (i, name) in names.enumerated() {
        DispatchQueue.main.async { self.status.stringValue = "\(i+1) / \(names.count)    " + name }
        let ok: Bool
        do {
          try job(i)
          ok = true
        } catch {
          ok = false
          failures.append(name + " · " + error.localizedDescription)
        }
        DispatchQueue.main.async { self.logTransfer(name, refresh ? "发送" : "保存", ok) }
      }
      let error =
        failures.isEmpty
        ? nil : fail("失败 \(failures.count) 项\n" + failures.prefix(4).joined(separator: "\n"))
      DispatchQueue.main.async {
        self.finish("已完成 \(names.count) 项传输", error)
        if refresh { self.reloadDir() }
      }
    }
  }
  func push(_ files: [URL]) {
    guard let d = device, ready else { return }
    let path = dir
    batch(files.map { $0.lastPathComponent }, refresh: true) { try d.upload(files[$0], to: path) }
  }
  @objc func upload() {
    guard ready else { return }
    let original = device
    let path = dir
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.canChooseDirectories = true
    p.prompt = "发送到手机"
    if p.runModal() == .OK && device == original && dir == path { push(p.urls) }
  }
  @objc func download() {
    guard let d = device else { return }
    let selected = table.selectedRowIndexes.compactMap {
      visible.indices.contains($0) ? visible[$0] : nil
    }
    guard !selected.isEmpty else { return }
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.canCreateDirectories = true
    p.prompt = "保存到这里"
    if p.runModal() == .OK, let folder = p.url {
      batch(selected.map { $0.name }, refresh: false) {
        try d.download(selected[$0], to: folder.appendingPathComponent(selected[$0].name))
      }
    }
  }
  func tableView(
    _ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
    proposedDropOperation op: NSTableView.DropOperation
  ) -> NSDragOperation {
    guard ready, info.draggingSource as? NSTableView !== t,
      info.draggingPasteboard.canReadObject(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    else { return [] }
    t.setDropRow(-1, dropOperation: .on)
    return .copy
  }
  func tableView(
    _ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
    dropOperation op: NSTableView.DropOperation
  ) -> Bool {
    accept(info.draggingPasteboard)
  }
  func accept(_ pb: NSPasteboard) -> Bool {
    guard ready,
      let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        as? [URL], !urls.isEmpty
    else { return false }
    push(urls)
    return true
  }
  func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
    guard let d = device, visible.indices.contains(row) else { return nil }
    let e = visible[row]
    let type = UTType(filenameExtension: (e.name as NSString).pathExtension)
    let uti: UTType = e.folder ? .folder : (type?.conforms(to: .data) == true ? type! : .data)
    let p = NSFilePromiseProvider(fileType: uti.identifier, delegate: self)
    p.userInfo = Payload(d, e)
    return p
  }
  func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType type: String) -> String {
    (p.userInfo as! Payload).entry.name
  }
  func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { transfers }
  nonisolated func filePromiseProvider(
    _ p: NSFilePromiseProvider, writePromiseTo url: URL,
    completionHandler done: @escaping (Error?) -> Void
  ) {
    let x = p.userInfo as! Payload
    DispatchQueue.main.async { self.start("正在保存 " + x.entry.name) }
    let r = Result { try x.device.download(x.entry, to: url) }
    let err: Error?
    switch r {
    case .success: err = nil
    case .failure(let e): err = e
    }
    done(err)
    DispatchQueue.main.async {
      self.logTransfer(x.entry.name, "保存", err == nil)
      self.finish("已保存 " + x.entry.name, err)
    }
  }
  @objc func wireless() {
    guard !offline, busy == 0 else { return }
    let dialog = NSAlert()
    dialog.messageText = "无线连接"
    dialog.informativeText =
      "手机开热点时，可用 USB 启动临时 ADB 端口。传统 ADB 传输未加密，仅在可信热点使用，结束后点「关闭热点调试」。\n\n系统无线调试请填写手机显示的局域网地址。首次配对需填配对端口和六位码，连接端口在无线调试主页。"
    let host = NSTextField(string: "")
    let port = NSTextField()
    let pair = NSTextField()
    let code = NSSecureTextField()
    host.placeholderString = "手机 IPv4 地址"
    port.placeholderString = "连接端口"
    pair.placeholderString = "配对端口（可选）"
    code.placeholderString = "配对码"
    let form = stack([host, port, pair, code], vertical: true)
    for field in [host, port, pair, code] {
      field.widthAnchor.constraint(equalToConstant: 330).isActive = true
    }
    form.frame = NSRect(x: 0, y: 0, width: 330, height: 120)
    dialog.accessoryView = form
    dialog.addButton(withTitle: "配对 / 连接")
    let enable = dialog.addButton(withTitle: "USB 转热点直连")
    let usb = devices.first {
      $0.usb && ($0 == device || device?.usb == false && devices.filter { $0.usb }.count == 1)
    }
    enable.isEnabled = usb != nil
    let stop = dialog.addButton(withTitle: "关闭热点调试")
    let target = temporary.first { $0.key == device?.id || $0.value == device?.id }
    stop.isEnabled = target != nil
    dialog.addButton(withTitle: "取消")
    dialog.window.initialFirstResponder = host
    let action = dialog.runModal().rawValue - 1000
    guard (0...2).contains(action) else { return }
    let ip = host.stringValue
    let connection = port.stringValue
    let pairing = pair.stringValue
    let pin = code.stringValue
    start("正在连接设备…")
    DispatchQueue.global().async {
      let result = Result { () throws -> String in
        if action == 1, let usb { return try usb.wireless() }
        if action == 2, let target {
          let id = try Device.all().contains { $0.id == target.key } ? target.key : target.value
          guard
            try adb(["-s", id, "shell", "getprop", "ro.serialno"]).trimmingCharacters(
              in: .whitespacesAndNewlines) == target.key
          else { throw fail("设备已变更，请重新连接原手机") }
          try adb(["-s", id, "usb"])
          _ = try? adb(["disconnect", target.value])
          return target.key
        }
        let a = ip.components(separatedBy: ".").compactMap { UInt8($0) }
        guard a.count == 4, a.map({ String($0) }).joined(separator: ".") == ip,
          a[0] == 10 || a[0] == 192 && a[1] == 168 || a[0] == 172 && (16...31).contains(a[1])
        else { throw fail("请填写局域网 IPv4 地址") }
        if !pairing.isEmpty || !pin.isEmpty {
          guard (UInt16(pairing) ?? 0) > 0, pin.count == 6, pin.allSatisfy({ $0.isNumber }) else {
            throw fail("请检查配对端口和六位配对码")
          }
          let r = try adb(["pair", ip + ":" + pairing], input: pin)
          guard r.contains("Successfully paired") else { throw fail(r) }
          if connection.isEmpty { return "" }
        }
        guard (UInt16(connection) ?? 0) > 0 else { throw fail("请填写无线调试主页的连接端口") }
        let id = ip + ":" + connection
        let r = try adb(["connect", id])
        guard r.contains("connected to") else { throw fail(r) }
        return id
      }
      DispatchQueue.main.async {
        do {
          let id = try result.get()
          if action == 1, let usb { self.temporary[usb.id] = id }
          if action == 2, let target { self.temporary[target.key] = nil }
          self.finish(action == 2 ? "已关闭热点调试" : id.isEmpty ? "配对成功，请填写连接端口" : "已连接 " + id, nil)
          self.preferred = id
          self.poll()
        } catch { self.finish("", error) }
      }
    }
  }
}
let app = NSApplication.shared
let browser = Browser()
app.setActivationPolicy(.regular)
app.delegate = browser
app.run()
