import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: SignModel
    @State private var showIPA = false
    @State private var showCertificate = false
    @State private var showTLS = false
    @State private var bundleID = ""
    @State private var displayName = ""

    var body: some View {
        TabView {
            NavigationStack { FileBrowser(directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) }.tabItem { Label("Tệp tin", systemImage: "folder.fill") }
            NavigationStack {
                Form {
                    Section {
                        Label("Ký trực tiếp trên iPhone", systemImage: "iphone.gen3.radiowaves.left.and.right")
                            .font(.headline).foregroundStyle(.blue)
                        Text("Nhập IPA và chứng chỉ, sau đó bấm Ký IPA. Giữ ứng dụng mở trong lúc ký.")
                            .foregroundStyle(.secondary)
                    }
                    Section("1 · Chọn IPA") {
                        Button { showIPA = true } label: { Label("Nhập từ Tệp", systemImage: "doc.badge.plus") }
                        if model.selectedIPA != nil { Label("Đã có IPA để ký", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    }
                    Section("2 · Chứng chỉ") {
                        if let identity = model.identity {
                            Label(identity.name, systemImage: "checkmark.shield.fill")
                            LabeledContent("Hạn profile", value: identity.expiry.formatted(date: .abbreviated, time: .omitted))
                        } else { Text("Chưa nhập chứng chỉ").foregroundStyle(.secondary) }
                        Button("Nhập / thay chứng chỉ") { showCertificate = true }
                    }
                    Section("3 · Tùy chọn") {
                        NavigationLink("Tùy chọn nâng cao, phiên bản và logo") { SigningOptionsView(options: $model.options) }
                        TextField("Bundle ID · để trống để giữ nguyên", text: $bundleID)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Tên ứng dụng · để trống để giữ nguyên", text: $displayName)
                    }
                    Section {
                        Button { model.sign(bundleID: bundleID, name: displayName) } label: {
                            HStack { Spacer(); Label("Ký IPA", systemImage: "signature"); Spacer() }.font(.headline)
                        }.disabled(model.selectedIPA == nil || (model.identity == nil && !model.options.configurationOnly))
                    }
                    Section("Trạng thái") {
                        if model.busy { ProgressView() }
                        Text(model.status).font(.callout)
                    }
                }.disabled(model.busy)
                    .navigationTitle("TDat Sign")
            }.tabItem { Label("Ký IPA", systemImage: "signature") }

            NavigationStack {
                List {
                    if model.apps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Chưa có IPA đã ký", systemImage: "shippingbox")
                            Text("Ký IPA ở tab đầu tiên. Tệp hoàn tất sẽ xuất hiện tại đây.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(model.apps) { app in
                        VStack(alignment: .leading, spacing: 10) {
                            Label(app.name, systemImage: "app.fill").font(.headline)
                            Text("\(app.bundleID) · \(app.version)").font(.caption).foregroundStyle(.secondary)
                            Text(app.date.formatted()).font(.caption2).foregroundStyle(.secondary)
                            HStack {
                                ShareLink(item: model.file(app)) { Label("Lưu / chia sẻ", systemImage: "square.and.arrow.up") }
                                Spacer()
                                Button("Cài trên iPhone") { model.install(app) }.buttonStyle(.borderedProminent)
                            }.font(.callout)
                        }.padding(.vertical, 5)
                            .swipeActions { Button("Xóa", role: .destructive) { model.delete(app) } }
                    }
                    if model.serverURL != nil {
                        Section("Máy chủ đang mở") {
                            Text("IPA đang được phục vụ trên địa chỉ loopback của iPhone.")
                            Button("Dừng máy chủ", role: .destructive) { model.stopServer() }
                        }
                    }
                    Section { Text(model.status).font(.callout) }
                }.disabled(model.busy).navigationTitle("IPA đã ký")
            }.tabItem { Label("Đã ký", systemImage: "shippingbox.fill") }

            NavigationStack {
                Form {
                    Section("Chứng chỉ ký IPA") {
                        if let identity = model.identity {
                            Text(identity.name)
                            Text("Được lưu trên máy bằng Keychain. Không tải chứng chỉ hoặc mật khẩu lên máy chủ.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Xóa chứng chỉ đã lưu", role: .destructive) { model.deleteCertificate() }
                        }
                        Button("Nhập P12 và mobileprovision") { showCertificate = true }
                    }
                    Section("Cài qua localhost · HTTPS") {
                        if let tls = model.tls {
                            LabeledContent("Tên miền", value: tls.host)
                            Button("Xóa cấu hình HTTPS", role: .destructive) { model.deleteTLS() }
                        } else { Text("Chưa cấu hình HTTPS").foregroundStyle(.secondary) }
                        Button("Nhập chứng chỉ máy chủ HTTPS") { showTLS = true }
                        Text("Cài IPA cần HTTPS được iOS tin cậy. Đây là chứng chỉ máy chủ riêng, khác P12 ký IPA. Tên miền phải trỏ về 127.0.0.1 và khớp chứng chỉ HTTPS. Nếu chưa có, dùng Lưu / chia sẻ để xuất IPA đã ký.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Thông tin") {
                        LabeledContent("Phiên bản", value: "1.0.0")
                        Text("TDat Sign cũng cần được ký và cài lần đầu. Chứng chỉ phải còn hiệu lực, profile phải cho phép thiết bị và Bundle ID. iOS quyết định kết quả cài đặt.")
                        Text("Giữ app mở khi ký. Khi cài, xác nhận hộp thoại iOS ngay; máy chủ có thể bị iOS tạm dừng khi chạy nền.")
                        Text("Ký: ZSignApple / zsign-ios. Đóng gói: ZIPFoundation.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(model.busy).navigationTitle("Cài đặt")
            }.tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }
        }.tint(.blue)
            .sheet(isPresented: $showIPA) { AnyFilePicker { urls in showIPA = false; if let url = urls.first { model.importIPA(url) } } }
            .sheet(isPresented: $showCertificate) { CertificateForm() }
            .sheet(isPresented: $showTLS) { HTTPSForm() }
            .alert("Thông báo", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("Đóng", role: .cancel) { model.error = nil }
            } message: { Text(model.error ?? "") }
    }
}

private struct CertificateForm: View {
    @EnvironmentObject private var model: SignModel
    @Environment(\.dismiss) private var dismiss
    @State private var p12: Data?
    @State private var profile: Data?
    @State private var p12Name = "Chọn tệp .p12"
    @State private var profileName = "Chọn tệp .mobileprovision"
    @State private var password = ""
    @State private var pickP12 = false
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Tệp chứng chỉ") {
                    Button(p12Name) { pickP12 = true; picking = true }
                    SecureField("Mật khẩu P12 · có thể để trống", text: $password)
                    Button(profileName) { pickP12 = false; picking = true }
                }
                Section {
                    Button("Kiểm tra và lưu trên máy") {
                        do {
                            guard let p12, let profile else { return }
                            try model.saveCertificate(p12: p12, password: password, provision: profile)
                            password = ""; self.p12 = nil; self.profile = nil; dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(p12 == nil || profile == nil)
                    Text("Ứng dụng sẽ nhớ chứng chỉ khi mở lại. Xóa được trong tab Cài đặt.").font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Chứng chỉ ký IPA").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }.sheet(isPresented: $picking) { AnyFilePicker { urls in
            picking = false
            do {
                guard let url = urls.first else { return }
                guard url.pathExtension.lowercased() == (pickP12 ? "p12" : "mobileprovision") else { throw SignError("Chọn đúng loại tệp.") }
                let data = try SignModel.importedData(url)
                if pickP12 { p12 = data; p12Name = url.lastPathComponent }
                else { profile = data; profileName = url.lastPathComponent }
            } catch { self.error = error.localizedDescription }
        }
        }.alert("Chưa lưu được", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Đóng", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }
}

private struct HTTPSForm: View {
    @EnvironmentObject private var model: SignModel
    @Environment(\.dismiss) private var dismiss
    @State private var p12: Data?
    @State private var filename = "Chọn P12 máy chủ HTTPS"
    @State private var password = ""
    @State private var host = "localhost.direct"
    @State private var picking = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Máy chủ trên iPhone") {
                    TextField("Tên miền trỏ về 127.0.0.1", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(filename) { picking = true }
                    SecureField("Mật khẩu P12 HTTPS", text: $password)
                }
                Section {
                    Text("Dùng chứng chỉ máy chủ có khóa riêng và chuỗi chứng chỉ phù hợp. iOS phải tin cậy chứng chỉ và tên miền phải khớp. Chứng chỉ tự ký chưa được tin cậy sẽ không cài được.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Lưu cấu hình HTTPS") {
                        do {
                            guard let p12 else { return }
                            try model.saveTLS(p12: p12, password: password, host: host.trimmingCharacters(in: .whitespacesAndNewlines))
                            password = ""; self.p12 = nil; dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(p12 == nil)
                }
            }.navigationTitle("HTTPS nội bộ").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }.sheet(isPresented: $picking) { AnyFilePicker { urls in
            picking = false
            do { guard let url = urls.first else { return }; p12 = try SignModel.importedData(url); filename = url.lastPathComponent }
            catch { self.error = error.localizedDescription }
        }
        }.alert("Chưa lưu được", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Đóng", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }
}
