import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

struct AnyFilePicker: UIViewControllerRepresentable {
    var multiple = false
    var completion: ([URL]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = multiple
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: ([URL]) -> Void
        init(_ completion: @escaping ([URL]) -> Void) { self.completion = completion }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion([]) }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(urls) }
    }
}

struct FileBrowser: View {
    @EnvironmentObject var model: SignModel
    let directory: URL
    @State private var files: [URL] = []
    @State private var search = ""
    @State private var picking = false
    @State private var selected: URL?
    @State private var action = ""
    @State private var input = ""
    @State private var prompt = false
    @State private var hex: URL?
    @State private var working = false
    @State private var message: String?
    private var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var body: some View {
        List {
            if working { ProgressView("Đang xử lý tệp…") }
            ForEach(files.filter { search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search) }, id: \.path) { url in
                HStack {
                    if url.hasDirectoryPath {
                        NavigationLink { FileBrowser(directory: url) } label: { row(url, icon: "folder.fill") }
                    } else {
                        Button { if url.pathExtension.lowercased() == "ipa" { model.importIPA(url) } else { hex = url } } label: { row(url, icon: "doc.fill") }.buttonStyle(.plain)
                    }
                    Menu {
                        if !url.hasDirectoryPath {
                            if url.pathExtension.lowercased() == "ipa" { Button("Chọn để ký IPA") { model.importIPA(url) } }
                            Button("Hex Editor") { hex = url }
                            ShareLink(item: url) { Text("Chia sẻ / xuất tệp") }
                        }
                        Button("Move to…") { ask("Di chuyển", url) }
                        Button("Copy to…") { ask("Sao chép", url) }
                        Button("Nén ZIP") { compress(url) }
                        Button("Đổi tên cả đuôi file") { ask("Đổi tên", url, value: url.lastPathComponent) }
                        Button("Xóa", role: .destructive) { ask("Xóa", url) }
                    } label: { Image(systemName: "info.circle").font(.title2).foregroundStyle(.cyan) }
                }
            }
        }.listStyle(.plain).searchable(text: $search, prompt: "Tìm kiếm")
            .navigationTitle(directory == root ? "Tệp tin" : directory.lastPathComponent)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Nhập tệp") { picking = true }
                    Button("Tạo thư mục") { ask("Tạo thư mục", directory) }
                    Button("Làm mới") { refresh() }
                } label: { Image(systemName: "ellipsis").font(.title2) }
            } }.onAppear { refresh() }
            .sheet(isPresented: $picking) { AnyFilePicker(multiple: true) { urls in picking = false; importFiles(urls) } }
            .sheet(item: Binding(get: { hex.map { HexItem(url: $0) } }, set: { hex = $0?.url })) { item in HexView(url: item.url) }
            .alert(action, isPresented: $prompt) {
                if action != "Xóa" { TextField(action == "Đổi tên" || action == "Tạo thư mục" ? "Tên mới" : "Đường dẫn thư mục trong Tệp tin", text: $input).autocorrectionDisabled().textInputAutocapitalization(.never) }
                Button("Hủy", role: .cancel) {}
                Button(action == "Xóa" ? "Xóa" : "Lưu", role: action == "Xóa" ? .destructive : nil) { perform() }
            } message: { Text(action == "Xóa" ? "Xóa mục này và nội dung bên trong?" : "Move/Copy: nhập đường dẫn thư mục tính từ Tệp tin; để trống để chọn thư mục gốc.") }
            .alert("Thông báo", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("Đóng") { message = nil } } message: { Text(message ?? "") }
    }
    func row(_ url: URL, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 5) {
                Text(url.lastPathComponent).lineLimit(2)
                Text(detail(url)).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 8)
    }
    func detail(_ url: URL) -> String {
        if url.hasDirectoryPath { return "\((try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? 0) mục" }
        let attributes = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return ByteCountFormatter.string(fromByteCount: Int64(attributes?.fileSize ?? 0), countStyle: .file)
    }
    func refresh() { files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }
    func ask(_ action: String, _ url: URL, value: String = "") { self.action = action; selected = url; input = value; prompt = true }
    func run(_ operation: @escaping () throws -> Void) {
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            var errorText: String?
            do { try operation() } catch { errorText = error.localizedDescription }
            DispatchQueue.main.async { working = false; message = errorText; refresh() }
        }
    }
    func importFiles(_ urls: [URL]) {
        run {
            for source in urls {
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                let destination = directory.appendingPathComponent(source.lastPathComponent)
                guard !FileManager.default.fileExists(atPath: destination.path) else { throw SignError("Đã có tệp \(source.lastPathComponent). Đổi tên tệp cũ trước khi nhập.") }
                try FileManager.default.copyItem(at: source, to: destination)
            }
        }
    }
    func perform() {
        guard let selected else { return }
        let value = input
        let operation = action
        run {
            let fm = FileManager.default
            if operation == "Xóa" { try fm.removeItem(at: selected); return }
            if operation == "Đổi tên" || operation == "Tạo thư mục" {
                guard !value.isEmpty, value != ".", value != "..", !value.contains("/"), !value.contains("\\"), !value.contains("\0") else { throw SignError("Tên không hợp lệ.") }
                let destination = directory.appendingPathComponent(value)
                if operation == "Đổi tên" { try fm.moveItem(at: selected, to: destination) }
                else { try fm.createDirectory(at: destination, withIntermediateDirectories: false) }
            } else {
                let folder = root.appendingPathComponent(value, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
                guard folder.path == root.path || folder.path.hasPrefix(root.path + "/") else { throw SignError("Chọn thư mục trong Tệp tin.") }
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw SignError("Thư mục đích chưa tồn tại.") }
                let destination = folder.appendingPathComponent(selected.lastPathComponent)
                guard !destination.path.hasPrefix(selected.path + "/") else { throw SignError("Không đặt thư mục vào chính nó.") }
                if operation == "Di chuyển" { try fm.moveItem(at: selected, to: destination) } else { try fm.copyItem(at: selected, to: destination) }
            }
        }
    }
    func compress(_ url: URL) { run { try FileManager.default.zipItem(at: url, to: directory.appendingPathComponent(url.lastPathComponent + ".zip"), compressionMethod: .deflate) } }
}
struct HexItem: Identifiable { let url: URL; var id: String { url.path } }
struct HexView: View {
    let url: URL
    @Environment(\.dismiss) var dismiss
    @State private var offset = "0"
    @State private var text = ""
    @State private var message = ""
    @State private var length = 0
    var body: some View {
        NavigationStack {
            Form {
                Text(url.lastPathComponent)
                TextField("Offset (thập phân)", text: $offset).keyboardType(.numberPad)
                Button("Đọc 256 byte") { read() }
                TextEditor(text: $text).font(.system(.caption, design: .monospaced)).frame(minHeight: 250)
                Button("Ghi đè đúng số byte đang đọc") { write() }
                Text(message).font(.caption)
            }.navigationTitle("Hex Editor").toolbar { Button("Đóng") { dismiss() } }.onAppear { read() }
        }
    }
    func read() {
        do {
            guard let position = UInt64(offset) else { throw SignError("Offset không hợp lệ") }
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            try file.seek(toOffset: position)
            let data = try file.read(upToCount: 256) ?? Data(); length = data.count
            text = data.map { String(format: "%02X", $0) }.joined(separator: " ")
            message = "\(length) byte tại offset \(position). Chỉnh tệp đã ký có thể làm chữ ký mất hiệu lực."
        } catch { message = error.localizedDescription }
    }
    func write() {
        do {
            let parts = text.split(whereSeparator: { $0.isWhitespace })
            guard let position = UInt64(offset), parts.count == length, length > 0 else { throw SignError("Đọc lại trang trước khi ghi; phải giữ đúng số byte.") }
            let bytes = try parts.map { part -> UInt8 in guard part.count == 2, let byte = UInt8(part, radix: 16) else { throw SignError("Mỗi byte gồm 2 ký tự hex.") }; return byte }
            let file = try FileHandle(forUpdating: url); defer { try? file.close() }
            let size = try file.seekToEnd(); guard position <= size, UInt64(bytes.count) <= size - position else { throw SignError("Ngoài giới hạn tệp") }
            try file.seek(toOffset: position); try file.write(contentsOf: Data(bytes)); try file.synchronize(); message = "Đã lưu."
        } catch { message = error.localizedDescription }
    }
}
