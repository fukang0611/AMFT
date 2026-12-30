import AppKit
import CryptoKit

// Keep labels independent of the widths of individual SF Symbols.
final class SidebarButton: NSButton {
  let glyph = NSImageView(), caption = text("", 13, .medium), detail = text("", 11),
    trailing = NSImageView(image: icon("chevron.up.chevron.down"))
  let showsDevice: Bool
  init(_ name: String, _ symbol: String, device: Bool = false) {
    showsDevice = device
    super.init(frame: .zero)
    isBordered = false
    title = ""
    setAccessibilityLabel(name)
    wantsLayer = true
    layer?.cornerRadius = 8
    glyph.image = icon(symbol)
    glyph.symbolConfiguration = .init(pointSize: device ? 24 : 14, weight: .regular)
    glyph.imageScaling = .scaleProportionallyUpOrDown
    caption.stringValue = name
    caption.lineBreakMode = .byTruncatingTail
    trailing.symbolConfiguration = .init(pointSize: 10, weight: .medium)
    trailing.contentTintColor = .secondaryLabelColor
    for view in [glyph, caption, detail, trailing] {
      addSubview(view)
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    detail.isHidden = !device
    trailing.isHidden = !device
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: 178),
      heightAnchor.constraint(equalToConstant: device ? 54 : 31),
      glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      glyph.widthAnchor.constraint(equalToConstant: 22),
      glyph.heightAnchor.constraint(equalToConstant: device ? 30 : 20),
      glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
      caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 38),
      caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: device ? -23 : -8),
      caption.centerYAnchor.constraint(equalTo: centerYAnchor, constant: device ? -9 : 0),
      detail.leadingAnchor.constraint(equalTo: caption.leadingAnchor),
      detail.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 10),
      trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
      trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  func select(_ active: Bool, enabled: Bool) {
    isEnabled = enabled
    glyph.contentTintColor = enabled ? .controlAccentColor : .disabledControlTextColor
    caption.textColor = enabled ? .labelColor : .disabledControlTextColor
    layer?.backgroundColor =
      active && enabled ? NSColor.controlAccentColor.withAlphaComponent(0.17).cgColor : nil
  }
}

struct KnownPhone: Codable, Equatable {
  let key: String, name: String
  static func keyFor(_ serial: String) -> String {
    SHA256.hash(data: Data(serial.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

extension Browser {
  func updateDeviceButton() {
    let name = device?.name ?? phones.first?.name ?? "未连接设备"
    let detail =
      device.map { $0.usb ? "USB · 已连接" : "Wi-Fi · 已连接" } ?? (phones.isEmpty ? "等待连接" : "未连接")
    phone.caption.stringValue = name
    phone.detail.stringValue = detail
    phone.glyph.contentTintColor = device == nil ? .secondaryLabelColor : .controlAccentColor
    phone.caption.textColor = device == nil ? .secondaryLabelColor : .labelColor
    phone.detail.textColor = device == nil ? .secondaryLabelColor : .systemGreen
    phone.layer?.backgroundColor =
      (device == nil
      ? NSColor.labelColor.withAlphaComponent(0.05)
      : NSColor.controlAccentColor.withAlphaComponent(0.11)).cgColor
    phone.setAccessibilityLabel(name + " " + detail)
    phone.toolTip = name + " · " + detail
    phone.trailing.isHidden = devices.isEmpty && phones.isEmpty
    phone.isEnabled = !phone.trailing.isHidden
  }
  func remember(_ d: Device) {
    guard let key = identities[d.id] else { return }
    let record = KnownPhone(key: key, name: d.name)
    phones = [record] + phones.filter { $0.key != key }.prefix(11)
    UserDefaults.standard.set(try? JSONEncoder().encode(phones), forKey: "recentPhones")
  }
  @objc func selectDevice() {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for (i, d) in devices.enumerated() {
      let item = menu.addItem(withTitle: d.label, action: #selector(choose(_:)), keyEquivalent: "")
      item.image = icon("iphone")
      item.tag = i
      item.target = self
      item.state = d == device ? .on : .off
      item.toolTip = d.id
    }
    let disconnected = phones.filter { !identities.values.contains($0.key) }
    if !devices.isEmpty && !disconnected.isEmpty { menu.addItem(.separator()) }
    for p in disconnected {
      let row = menu.addItem(withTitle: p.name + " · 未连接", action: nil, keyEquivalent: "")
      row.image = icon("iphone")
      row.isEnabled = false
    }
    if !disconnected.isEmpty {
      menu.addItem(.separator())
      menu.addItem(withTitle: "清除离线设备记录", action: #selector(clearPhones), keyEquivalent: "")
        .target = self
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: phone.bounds.maxY), in: phone)
  }
  @objc func clearPhones() {
    phones.removeAll { !identities.values.contains($0.key) }
    UserDefaults.standard.set(try? JSONEncoder().encode(phones), forKey: "recentPhones")
    updateDeviceButton()
  }
}
