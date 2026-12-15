# HP Bản vẽ – xuất PDF bản vẽ lắp ráp nội thất (SketchUp 2023 – 2026)

Plugin SketchUp: chọn group rồi xuất **1 file PDF** bản vẽ lắp ráp theo nhóm. Mỗi file có trang tổng thể,
hình tách Khung / Cánh / Ngăn kéo / Bên trong kèm số chỉ dẫn, hình 3D có kích thước, và bảng kê chi tiết
(ID, kích thước, mã vật liệu). Xuất PDF cần SketchUp Pro (LayOut API). File đang mở không bị thay đổi.

## Cài đặt

1. Tải `dist/hp_ban_ve_v3.9.1.rbz`.
2. Trong SketchUp mở **Extensions › Extension Manager › Install Extension**, rồi chọn file `.rbz`.

## 3.9.1 – sửa lỗi trang tổng thể "Không dựng được tờ này"
Khi nhãn tên nhóm nằm đè đúng lên điểm nó trỏ tới, đường dẫn dài 0 mm. LayOut báo lỗi
`The length between start point and end point must be non-zero`, và cả trang tổng thể bị hỏng.
Nay đường dài gần 0 (dưới 0,05 mm, không nhìn thấy) được bỏ qua; chấm, ô nhãn và chữ vẫn vẽ.

## 3.9.0 – trang tổng thể bếp góc chữ L / U vẽ trục đo nhìn vào góc
Hình chiếu đứng của bếp góc chữ L chỉ thấy được một dãy; dãy bên chỉ hiện thành một cạnh. Nay nếu group
có tủ quay mặt vuông góc với mặt trước chung (góc chữ L / U), trang tổng thể tự vẽ **hình trục đo nhìn
chéo vào góc**. Mắt được đặt phía trước cả hai dãy, nên thấy hết mặt cánh.
- Tủ thẳng hàng vẫn dùng hình chiếu đứng như cũ.
- Tấm ốp lẻ (dưới 4 tấm) quay ngang không bị tính là một dãy tủ.
- Tắt ở **Cài đặt › Trang tổng thể: góc chữ L / U thì vẽ trục đo nhìn vào góc**.

## 3.8.2 – sửa tờ nhóm bị ngược khi nhóm có tấm đặt xa thân tủ
Ví dụ TỦ QA1 (1991.7 × 6522 × 2780 mm): ngoài thân tủ còn có cánh, tấm ngang, nẹp đặt cách xa vài mét.
Tâm cả nhóm rơi ra ngoài thân tủ, nên hình bị nhìn từ phía sau (thấy tấm Hậu). Nay plugin xét thêm
cụm tấm liền nhau lớn nhất (thân tủ chính). Chỉ khi hướng theo thân tủ **ngược hẳn** hướng cũ thì mới lật
lại. Tủ liền một khối, nhiều tủ rời cùng hướng và bếp chữ L/thẳng giữ nguyên như trước.

## 3.8.1 – sửa trang tổng thể bị ngược
Bếp chữ L / chữ U: trang tổng thể bị nhìn từ phía sau (ngược) vì hướng mặt trước được tính theo tâm của
cả group, mà tâm này nằm phía trước dãy tủ chính. Nay mỗi cánh được xét theo tâm của chính tủ chứa nó.
Chỉ trang tổng thể thay đổi; các tờ của từng nhóm và bếp thẳng giữ nguyên như cũ.

## Có gì mới trong 3.8.0

### Chia bản vẽ theo tên nhóm gắn trên tấm
Plugin HP LINK 3 lưu tên nhóm vào từng tấm, ở thuộc tính `HP_LINK3 › group_name`. Đó cũng là chữ
"Nhóm: TỦ 1" hiện trên nhãn. Từ bản này, **mỗi tên nhóm như vậy là 1 bản vẽ**, không còn phụ thuộc
cấu trúc group trong SketchUp.

- Tấm lấy tên nhóm của chính nó. Nếu tấm không có, plugin lấy tên nhóm gắn trên group cha gần nhất.
  Tấm không có tên nhóm nào thì chia theo tên group như cũ.
- Các tấm cùng nhóm nằm rải ở nhiều group vẫn gộp vào **1 bản vẽ**. Ví dụ: 15 tấm "PT DIỀM", mỗi tấm là
  một group riêng, ra 1 tờ "PT DIỀM" thay vì 15 tờ.
- Các nhóm nằm lẫn trong một group lớn được tách đúng nhóm. Ví dụ: TỦ 1 và TỦ 3 trong cùng khung tủ.
- Cột **Nhóm** trong bảng kê và ô **TÊN NHÓM** trên khung tên lấy theo tên nhóm này.
- Hộp xác nhận trước khi xuất liệt kê tên các nhóm sẽ ra bản vẽ.
- **Kiểm tra thuộc tính tấm (ID)** hiện thêm dòng "Nhóm gắn trên tấm".
- Khi chọn tất cả (Ctrl+A), nhãn trên tag bị loại trừ (HP_NHAN...) không còn bị tính là group.
- Cài đặt **Tên nhóm gắn trên tấm** mặc định là `HP_LINK3:group_name`. Có thể ghi nhiều nguồn cách nhau
  bằng dấu phẩy; để trống thì chia theo tên group như bản cũ.

### Tên file PDF
Mặc định vẫn theo tên file SketchUp như cũ. Đổi ở **Cài đặt › Tên file PDF › Theo tên group được chọn**
thì tên file thành, ví dụ, `TỦ BẾP BV 1.pdf`.

## 3.7.0 – xuất PDF nhanh hơn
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
ruby -I test/stub test/run_tests.rb hp_ban_ve            # test ngoài SketchUp, so sánh với bản 3.6.0
ruby -I test/stub test/collector_link_test.rb hp_ban_ve  # chia bản vẽ theo tên nhóm gắn trên tấm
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
