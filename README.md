# HP Bản vẽ – xuất PDF bản vẽ lắp ráp nội thất (SketchUp 2023 – 2026)

Plugin SketchUp: chọn group rồi xuất **1 file PDF** bản vẽ lắp ráp theo nhóm. Mỗi file có trang tổng thể,
hình tách Khung / Cánh / Ngăn kéo / Bên trong kèm số chỉ dẫn, hình 3D có kích thước, và bảng kê chi tiết
(ID, kích thước, mã vật liệu). Xuất PDF cần SketchUp Pro (LayOut API). File đang mở không bị thay đổi.

## Cài đặt

1. Tải `dist/hp_ban_ve_v3.7.0.rbz`.
2. Trong SketchUp mở **Extensions › Extension Manager › Install Extension**, rồi chọn file `.rbz`.

## Có gì mới trong 3.7.0

### Tên bản vẽ theo tên nhóm
- Tên file PDF gợi ý lấy theo **tên group được chọn**, ví dụ `TỦ BẾP BV 1.pdf` (bản cũ lấy tên file SketchUp).
  - Chọn 2–3 group thì ghép tên: `TỦ 1 + TỦ 2 BV 1.pdf`.
  - Chọn nhiều hơn 3 group (xuất cả dự án), hoặc group chưa đặt tên, thì dùng tên file SketchUp.
  - Mỗi tên có bộ đếm BV riêng (`TỦ BẾP BV 1`, `TỦ BẾP BV 2`...).
- Hộp xác nhận trước khi xuất hiện dòng **Tên bản vẽ**.
- Muốn đặt tên như bản cũ: **Cài đặt › Tên file PDF › Theo tên file SketchUp**.

### Xuất PDF nhanh hơn
- **Bắn tia ít hơn.** Với dòng bảng kê có nhiều tấm giống nhau, plugin xét tấm gần người nhìn nhất trước.
  Tấm thứ 2 chỉ được bắn tia khi tấm đầu bị che nhiều. Bản cũ luôn bắn 54 tia, bản mới thường chỉ 27.
- **Không gán lại cài đặt hiển thị khi giá trị không đổi** (X-ray, RenderMode...). Bản cũ gán lại 2–3 lần
  cho mỗi nhóm, mỗi lần đều báo cho observer của các plugin khác.
- **Bỏ clip mask thừa.** Ảnh nằm gọn trong ô hình thì không cắt nữa, nên LayOut bớt việc khi render PDF.
  Ảnh tràn ra ngoài ô vẫn được cắt như cũ.
- **Nhớ bề rộng chữ.** Bảng kê tự thu nhỏ cỡ chữ cho vừa cột. Bản cũ tính lại từng ký tự của cả bảng
  ở mỗi bước thu nhỏ.
- **Xếp số chỉ dẫn nhanh hơn.** Phép kiểm tra cắt nhau và tính khoảng cách không còn tạo đối tượng tạm,
  kết quả giữ y hệt bản cũ (đã có test so sánh).
- **Thu thập tấm nhanh hơn.** Danh sách group con được nhớ theo định nghĩa, không duyệt lại hình học
  của mỗi tấm nhiều lần.

### Bảng đo thời gian trong nhật ký
Cuối mỗi lần xuất, nhật ký (**Extensions › HP Bản vẽ › Xem nhật ký lỗi**) có thêm bảng như dưới đây (số liệu chỉ là ví dụ):

```
--- Thời gian từng phần ---
Thu thập tấm / nhóm                    1.2 s
Chụp hình (tổng)                      38.0 s
  ẩn / hiện tấm                        2.1 s
  bắn tia tìm điểm nhìn thấy           6.4 s  (21000 tia)
  write_image (ảnh PNG)               25.3 s  (96 ảnh, 410 triệu điểm ảnh)
Dựng trang LayOut (tổng)              12.5 s
  ...
LayOut render + ghi PDF               20.1 s
```

Nếu vẫn chậm, gửi bảng này để biết phần nào cần tối ưu tiếp. Đổi **Cài đặt › Độ phân giải › Trung bình**
sẽ giảm khoảng 55% số điểm ảnh phải chụp, đổi lại nét kém sắc hơn.

## Phát triển

```bash
ruby -I test/stub test/run_tests.rb hp_ban_ve   # test ngoài SketchUp, so sánh với bản 3.6.0
./build_rbz.sh                                  # tạo dist/hp_ban_ve_v<phiên bản>.rbz
```

| File | Nội dung |
| --- | --- |
| `hp_ban_ve.rb` | Loader, đăng ký extension, số phiên bản |
| `hp_ban_ve/main.rb` | Lệnh, menu, toolbar, đặt tên file |
| `hp_ban_ve/collector.rb` | Thu thập tấm / nhóm, bảng kê |
| `hp_ban_ve/pdf_export.rb` | Chụp hình, dựng trang LayOut, xuất PDF |
| `hp_ban_ve/view_tools.rb` | Camera, ẩn/hiện, xếp số chỉ dẫn |
| `hp_ban_ve/settings.rb` | Cài đặt |
| `hp_ban_ve/log.rb` | Nhật ký và bảng đo thời gian |
