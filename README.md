# LegosKey

Bộ gõ tiếng Việt nhỏ gọn cho macOS, chạy trên thanh menu, viết bằng Swift. Không kết nối mạng, không ghi lại phím gõ.

## Tính năng

- Telex và VNI, bỏ dấu ở giữa hoặc cuối từ
- Bật/tắt bằng Control + Shift hoặc Option + Z
- Trả lại từ không phải tiếng Việt khi hết từ (`window`, `user`…)
- Xoá lùi qua dấu cách vẫn sửa được dấu của từ trước
- Kiểu đặt dấu cũ (hòa) hoặc mới (hoà)
- Khởi động cùng máy

## Cài đặt

Cần macOS 13 trở lên, chip Apple và Command Line Tools (`xcode-select --install`).

```bash
./build.sh
ditto build/LegosKey.app /Applications/LegosKey.app
xattr -cr /Applications/LegosKey.app
open /Applications/LegosKey.app
```

Sau đó cấp quyền trong System Settings → Privacy & Security → Accessibility, và chọn bàn phím ABC của macOS.
Khi cập nhật, hãy thoát app và xoá bản cũ trong Applications trước khi chép bản mới.

`build.sh` ký app bằng chứng chỉ tên `LegosKey Local Signing` trong Keychain nếu có, nhờ đó quyền Accessibility
được giữ sau mỗi lần build. Không có chứng chỉ thì app được ký tạm và phải cấp quyền lại sau mỗi lần build.

## Mã nguồn

- `Sources/Engine.swift`: xử lý tiếng Việt, không phụ thuộc giao diện macOS
- `Sources/main.swift`: bắt phím, gửi chữ, menu
- `Tests/main.swift`: test, gồm cả gõ sai và xoá ngẫu nhiên (`build.sh` tự chạy)

## Giấy phép

[MIT](LICENSE)
