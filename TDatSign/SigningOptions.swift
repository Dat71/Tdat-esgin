import SwiftUI

struct SigningOptions {
    var version = ""
    var packageName = ""
    var clone = false
    var removePlugins = false
    var documentBrowser = false
    var removeURLs = false
    var removeSupportedDevices = false
    var configurationOnly = false
    var fastCompression = false
    var installAfter = false
    var plistJSON = ""
    var icon: Data?
}
struct SigningOptionsView: View {
    @Binding var options: SigningOptions
    @State private var picking = false
    @State private var error: String?
    var body: some View {
        Form {
            Section("Ứng dụng") {
                TextField("Phiên bản · để trống để giữ nguyên", text: $options.version)
                TextField("Tên file IPA xuất ra", text: $options.packageName)
                Toggle("Nhân bản ứng dụng", isOn: $options.clone)
                Toggle("Cài đặt sau khi ký", isOn: $options.installAfter)
                Button(options.icon == nil ? "Chọn logo từ Tệp" : "Đổi logo đã chọn") { picking = true }
                if options.icon != nil { Button("Giữ logo gốc") { options.icon = nil } }
            }
            Section("Đóng gói") { Toggle("Ưu tiên tốc độ · không nén", isOn: $options.fastCompression) }
            Section("Tùy chọn") {
                Toggle("Xóa plugin / app extension", isOn: $options.removePlugins)
                Toggle("Xóa UISupportedDevices", isOn: $options.removeSupportedDevices)
                Toggle("Xóa URL schemes", isOn: $options.removeURLs)
                Toggle("Hỗ trợ trình duyệt tài liệu", isOn: $options.documentBrowser)
                Toggle("Chỉ sửa cấu hình, không ký", isOn: $options.configurationOnly)
            }
            Section("Thêm / thay giá trị Info.plist bằng JSON") {
                TextEditor(text: $options.plistJSON).font(.system(.caption, design: .monospaced)).frame(minHeight: 140)
                Text("Ví dụ: {\"CFBundleVersion\":\"2\"}. Thay phiên bản iOS tối thiểu không bổ sung API còn thiếu. Quyền ứng dụng vẫn phụ thuộc provisioning profile.").font(.caption)
            }
        }.navigationTitle("Tùy chọn ký")
            .sheet(isPresented: $picking) { AnyFilePicker { urls in
                picking = false
                do {
                    guard let url = urls.first else { return }
                    let data = try SignModel.importedData(url)
                    guard let image = UIImage(data: data), let png = image.pngData() else { throw SignError("Chọn ảnh PNG hoặc JPEG.") }
                    options.icon = png
                } catch { self.error = error.localizedDescription }
            } }
            .alert("Thông báo", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("Đóng") { error = nil } } message: { Text(error ?? "") }
    }
}
