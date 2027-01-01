# TDat Sign

Ứng dụng iPhone/iPad ký IPA trực tiếp trên thiết bị. iOS 16 trở lên.

## Tải và cài lần đầu

Vào [Releases](https://github.com/Dat71/Tdat-esgin/releases/latest), tải **TDatSign-unsigned.ipa**.
IPA của TDat Sign chưa được ký; dùng công cụ ký hiện có và chứng chỉ của bạn để cài lần đầu.
Nếu Releases chưa có tệp, kiểm tra [Actions](https://github.com/Dat71/Tdat-esgin/actions).

## Ký một IPA

1. Mở TDat Sign → **Nhập / thay chứng chỉ**.
2. Chọn `.p12`, nhập mật khẩu và chọn `.mobileprovision` khớp với P12.
3. Bấm **Kiểm tra và lưu trên máy**. Chứng chỉ và mật khẩu được giữ trong Keychain của app.
4. Chọn IPA từ ứng dụng Tệp. Có thể nhập tên mới hoặc Bundle ID được profile cho phép.
5. Bấm **Ký IPA** và giữ app mở đến khi hoàn tất.
6. Mở tab **Đã ký** → **Lưu / chia sẻ**, hoặc **Cài trên iPhone** khi đã cấu hình HTTPS.

Chứng chỉ không được gửi lên GitHub hay máy chủ bên ngoài. GitHub Actions chỉ build mã nguồn.
Không đưa P12, profile, mật khẩu hoặc khóa riêng vào repo.

## Cài qua localhost trên chính iPhone

App có máy chủ HTTPS bằng Network.framework, chỉ lắng nghe trên **127.0.0.1**, dùng cổng tự chọn,
đường dẫn ngẫu nhiên và truyền IPA theo từng khối để giảm RAM.

Vào **Cài đặt → Nhập chứng chỉ máy chủ HTTPS**: nhập P12 máy chủ có khóa riêng,
mật khẩu và tên miền trỏ về 127.0.0.1 (ví dụ `localhost.direct` khi DNS của máy phân giải đúng).
Chứng chỉ phải khớp tên miền, còn hạn và được iOS tin cậy. P12 ký app và P12 máy chủ HTTPS có mục đích khác nhau.
Repo không chứa chứng chỉ TLS/khóa riêng dùng chung, không tự chấp nhận chứng chỉ TLS không tin cậy.

Khi bấm cài, app kiểm tra HTTPS bằng hệ thống xác minh TLS của iOS trước khi mở `itms-services`.
Thông báo “đã gửi yêu cầu” không đồng nghĩa cài thành công: iOS vẫn kiểm tra thiết bị, profile và chứng chỉ.
iOS có thể tạm dừng máy chủ khi app chuyển nền; thời gian chạy nền không được bảo đảm.
Không có cấu hình HTTPS thì vẫn ký và xuất IPA được.

## Giới hạn hiện tại

- Chưa kiểm thử trên iPhone thật; build thành công chỉ xác nhận khả năng biên dịch và đóng gói.
- Cần chứng chỉ và provisioning profile hợp lệ cho thiết bị, Bundle ID và quyền của app.
- Không tạo chứng chỉ Apple hoặc gia hạn/chấp nhận chứng chỉ bị thu hồi.
- Không giải mã IPA App Store được bảo vệ. Dùng IPA do bạn build hoặc được phép ký.
- Không bảo đảm tương thích mọi app/extension; profile riêng của extension có thể cần công cụ nâng cao.
- Từ chối IPA có symlink hoặc đường dẫn trùng/bất thường. Nhập tệp không giới hạn loại hoặc dung lượng cố định; dung lượng khả dụng và giới hạn iOS vẫn áp dụng.
- Metadata profile được đọc từ plist bên trong CMS; kiểm tra này không thay cho xác minh Apple của iOS.
- Keychain dùng `WhenUnlockedThisDeviceOnly`; đổi nhóm Keychain/chứng chỉ ký app có thể làm mất quyền đọc dữ liệu cũ.

## Build

Trên macOS có Xcode và XcodeGen:

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project TDatSign.xcodeproj -scheme TDatSign -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
bash scripts/package.sh
```

GitHub Actions thực hiện cùng quy trình và phát hành IPA chưa ký. Không cần đưa chứng chỉ cá nhân vào CI.

## Thành phần nguồn mở

- [ZSignApple / zsign-ios](https://github.com/zwsn/zsign-ios), Apache-2.0, ghim commit `a7f275fb4830ea48adf536fcddee7d05471970d0`; chứa thành phần zsign và OpenSSL theo giấy phép tương ứng.
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation), MIT, phiên bản 0.9.19.

Mã TDat Sign trong repo được phát hành theo MIT; giấy phép thư viện phụ thuộc vẫn áp dụng cho từng thành phần.

## Bản 1.1

Tab Tệp tin có menu ba chấm nhập mọi loại tệp, tạo thư mục, tìm kiếm, nút info để đổi tên cả đuôi, Move/Copy theo đường dẫn thư mục trong Tệp tin, nén ZIP và xóa có xác nhận. Hex Editor đọc và ghi đè từng trang 256 byte, không nạp cả tệp vào RAM.

Bộ chọn tệp dùng UIDocumentPicker với chế độ sao chép và loại .item, khắc phục lọc IPA/P12 bị mờ. Có tùy chọn phiên bản, Bundle ID nhân bản, logo, tên IPA xuất, mức nén nhanh, xóa plugin, URL schemes, UISupportedDevices, trình duyệt tài liệu, JSON Info.plist và chỉ sửa cấu hình. Cài sau ký vẫn cần HTTPS hợp lệ. Chưa có chèn dylib/framework/deb, sửa phụ thuộc jailbreak hay tùy chỉnh entitlements.
