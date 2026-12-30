import Foundation

let fm = FileManager.default
func fail(_ reason: String) -> NSError {
  NSError(domain: "AMFT", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
}
func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
let adbPath =
  [
    "/opt/homebrew/bin/adb", "/usr/local/bin/adb",
    NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb",
  ].first(where: fm.isExecutableFile(atPath:)) ?? "/opt/homebrew/bin/adb"
@discardableResult func adb(
  _ args: [String], input: String? = nil, timeout: Double = 15, previewTask: PreviewTask? = nil
) throws
  -> String
{
  let p = Process()
  let out = Pipe()
  let stdin = Pipe()
  p.executableURL = URL(fileURLWithPath: adbPath)
  p.arguments = args
  p.standardOutput = out
  p.standardError = out
  p.standardInput = stdin
  try p.run()
  previewTask?.attach(p)
  if let input { stdin.fileHandleForWriting.write(Data((input + "\n").utf8)) }
  stdin.fileHandleForWriting.closeFile()
  if timeout > 0 {
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak p] in
      if let p, p.isRunning { p.terminate() }
    }
  }
  let data = out.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  let result = String(decoding: data, as: UTF8.self)
  guard p.terminationStatus == 0 else {
    throw fail(result.isEmpty ? "连接超时或设备已断开" : String(result.suffix(480)))
  }
  return result
}
struct Device: Equatable {
  let id: String, name: String, usb: Bool
  var label: String { (usb ? "USB" : "Wi-Fi") + " · " + name }
  static func all() throws -> [Device] {
    try adb(["devices", "-l"]).split(separator: "\n").compactMap { line in
      let a = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
      guard a.count > 1, a[1] == "device" else { return nil }
      let model = a.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) } ?? a[0]
      return Device(
        id: a[0],
        name: model == "24031PN0DC"
          ? "小米 14 Ultra" : model.replacingOccurrences(of: "_", with: " "),
        usb: a.contains { $0.hasPrefix("usb:") } || !a[0].contains(":") && !a[0].contains("._adb-"))
    }
  }
  @discardableResult func run(_ a: [String], timeout: Double = 15) throws -> String {
    try adb(["-s", id] + a, timeout: timeout)
  }
  @discardableResult func shell(_ s: String) throws -> String { try run(["shell", "-T", s]) }
  func list(_ dir: String) throws -> [Entry] {
    let raw = try shell(
      "cd " + quote(dir)
        + " && find . -mindepth 1 -maxdepth 1 -exec stat -c '%f %s %Y %n\u{1f}' {} +")
    var entries = [Entry]()
    for line in raw.components(separatedBy: "\u{1f}\n") where !line.isEmpty {
      let a = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
      guard a.count == 4, let mode = Int(a[0], radix: 16), let bytes = Int64(a[1]),
        let t = Double(a[2]), a[3].hasPrefix("./")
      else { throw fail("无法读取目录，部分文件不可访问或文件名含特殊字符") }
      let name = String(a[3].dropFirst(2))
      guard !name.contains("/"), name != ".", name != "..", !name.isEmpty else {
        throw fail("无效文件名")
      }
      if [0x4000, 0x8000].contains(mode & 0xf000) {
        entries.append(
          Entry(
            path: dir + "/" + name, folder: mode & 0xf000 == 0x4000, size: bytes,
            date: Date(timeIntervalSince1970: t)))
      }
    }
    return entries
  }
  func upload(_ src: URL, to dir: String) throws {
    let dest = quote(dir + "/" + src.lastPathComponent)
    let stage = dir + "/.amft-" + UUID().uuidString
    let tmp = quote(stage)
    let check = "if [ -e \(dest) ] || [ -L \(dest) ]; then echo '同名项目已存在，未覆盖'; exit 1; fi"
    try shell(check)
    let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
    func validate(_ u: URL) throws {
      let v = try u.resourceValues(forKeys: keys)
      guard v.isSymbolicLink != true, v.isDirectory == true || v.isRegularFile == true else {
        throw fail("不支持符号链接或特殊文件")
      }
      if v.isDirectory == true {
        for child in try fm.contentsOfDirectory(at: u, includingPropertiesForKeys: Array(keys)) {
          try validate(child)
        }
      }
    }
    try validate(src)
    do {
      try run(["push", src.path, stage], timeout: 0)
      try shell(check + "; mv -nT \(tmp) \(dest) && test ! -e \(tmp)")
    } catch {
      _ = try? shell("rm -rf \(tmp)")
      throw error
    }
  }
  func download(_ e: Entry, to dest: URL, previewTask: PreviewTask? = nil) throws {
    guard !fm.fileExists(atPath: dest.path) else { throw fail("同名项目已存在，未覆盖") }
    let tmp = dest.deletingLastPathComponent().appendingPathComponent(
      ".amft-" + UUID().uuidString)
    defer { try? fm.removeItem(at: tmp) }
    try adb(["-s", id, "pull", e.path, tmp.path], timeout: 0, previewTask: previewTask)
    if !e.folder,
      (try fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.int64Value != e.size
    {
      throw fail("文件大小发生变化，请刷新后重试")
    }
    try fm.moveItem(at: tmp, to: dest)
  }
  func wireless() throws -> String {
    guard usb else { throw fail("请先选择 USB 设备") }
    let ip = try adbGateway()
    let addresses = try shell("ip -4 addr")
    guard addresses.contains("inet " + ip + "/") else { throw fail("Mac 需要连接这台手机的热点。也可以手动配对。") }
    let serial = try shell("getprop ro.serialno")
    guard serial.trimmingCharacters(in: .whitespacesAndNewlines) == id else {
      throw fail("手机序列号与当前 USB 设备不符")
    }
    let current = try shell("getprop service.adb.tcp.port").trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard (Int(current) ?? 0) <= 0 else { throw fail("手机已有 ADB 端口 " + current + "，请直接使用连接端口连接") }
    let port = Int.random(in: 30000...49999)
    let target = ip + ":\(port)"
    try run(["tcpip", String(port)])
    do {
      for _ in 0..<6 {
        Thread.sleep(forTimeInterval: 0.8)
        if let r = try? adb(["connect", target], timeout: 4), r.contains("connected to"),
          try adb(["-s", target, "shell", "-T", "getprop ro.serialno"]) == serial
        {
          return target
        }
      }
      throw fail("无线连接失败，请检查热点和调试授权")
    } catch {
      _ = try? adb(["disconnect", target])
      _ = try? run(["usb"])
      throw error
    }
  }
}
func adbGateway() throws -> String {
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: "/usr/sbin/ipconfig")
  p.arguments = ["getoption", "en0", "router"]
  p.standardOutput = pipe
  try p.run()
  let ip = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    .trimmingCharacters(in: .whitespacesAndNewlines)
  guard !ip.isEmpty else { throw fail("未找到 Wi-Fi 网关") }
  return ip
}
struct Entry {
  let path: String, folder: Bool, size: Int64, date: Date
  var name: String { String(path.split(separator: "/").last!) }
}
