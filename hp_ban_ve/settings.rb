# encoding: UTF-8
module HPBanVe
  module Settings
    KEY = 'HPBanVe_v7'.freeze # giữ nguyên để không mất cài đặt người dùng đã chọn

    DEFAULTS = {
      # Nguồn lấy ID tấm, ưu tiên từ trái sang phải:
      #   name            = tên instance (Entity Info > Instance)
      #   definition      = tên định nghĩa (bỏ qua tên tự sinh "Group#12")
      #   dict:key        = thuộc tính trong attribute dictionary "dict"
      #   *:key           = khóa "key" trong bất kỳ dictionary nào
      'id_sources'     => 'name, *:id, *:ma, *:code, *:label, definition',
      'views'          => 'iso',
      'split_mode'     => 'nhom', # nhom = theo tên nhóm (gắn trên tấm, không có thì tên group con); chon = mỗi group được chọn
      # Tên nhóm gắn trên tấm (vd plugin HP LINK 3 ghi "Nhóm: TỦ 1" vào tấm): danh sách dict:key,
      # xét trên tấm rồi các group cha. Trống = chỉ chia theo tên group.
      'group_attr'     => 'HP_LINK3:group_name',
      'number_mode'    => 'khung', # khung = lần lượt theo từng hình; id = theo ID; vitri = quanh hình
      'draw_style'     => 'mau',   # mau = nền trắng, tấm giữ màu; trang = tấm trắng, nét đen đậm
      'id_only'        => true,    # bảng kê chỉ lấy tấm có ID ([146] Cánh hoặc ID thuộc tính)
      'skip_no_id'     => true,    # bỏ qua nhóm không có tấm nào có ID (người mẫu, ghi chú, đồ trang trí...)
      'engine'         => 'anh',   # anh = chụp ảnh SketchUp (nhanh); layout = viewport LayOut (chậm)
      'line_px'        => '2',     # độ đậm nét khi chụp ảnh (scale_factor của write_image)
      'split_views'    => true,    # tách hình: Khung / Cánh / Ngăn kéo / Chi tiết bên trong
      'page_layout'    => 'tu_dong', # mot = 1 trang; hai = tờ hình + tờ bảng kê; tu_dong = tùy nhóm
      'view3d'         => 'mau',   # hình 3D tổng thể nhóm: mau = màu thật; trang = tấm trắng; khong = không có
      'view3d_dir'     => 'iso',   # hướng nhìn hình 3D: iso = chéo góc; front = mặt trước (thấy cánh)
      'designer'       => '',      # tên người thiết kế – ô THIẾT KẾ trên khung tên (lưu đến khi sửa)
      'file_name'      => 'model', # tên file PDF: model = tên file SketchUp; nhom = theo tên group được chọn
      'xray'           => false,   # vẽ trong suốt (nhìn xuyên tấm) – tắt mặc định vì làm hình mờ
      'cat_canh'       => '^\s*(cánh|canh|door)',
      'cat_keo'        => 'ngăn kéo|ngan keo|hộc kéo|hoc keo|đáy hộc|mặt hộc|mặt kéo|thành hộc|thành trái|thành phải|tấm trước|tấm sau|drawer',
      'cat_keo_group'  => 'kéo|keo|hộc|hoc|drawer',
      # Khung: hồi/hông trái-phải, nóc, đáy, hậu, chân, phào, giằng (còn lại -> chi tiết bên trong)
      'cat_khung'      => '^\s*(hồi|hoi|hông|hong|nóc|noc|tấm nóc|đáy|day|tấm đáy|hậu|hau|tấm hậu|chân|chan|lên chân|len chân|thanh chân|phào|phao|giằng|giang)',
      'overview_view'  => 'front', # front = hình chiếu đứng; iso = trục đo
      'ov_corner_iso'  => true,    # trang tổng thể: group góc chữ L / U thì vẽ trục đo nhìn vào góc
      'label_style'    => 'name',  # name = "1 · TỦ 1"; plain = "nhóm 1"
      'open_view'      => true,    # thêm hình "đã ẩn cánh" khi có chi tiết bị che
      'speed'          => 'nhanh', # nhanh = raster độ phân giải cao, viền đậm (sắc nét nhất); dep = hybrid nét vector mảnh
      'fast_copy'      => true,    # bản sao tạm chỉ chứa group đang xuất
      'dpi'            => 'cao',   # cao = độ phân giải in cao (sắc nét); tb = trung bình
      'bom_style'      => 'tren',  # tren = từ trên xuống (mặc định); tcvn = sát khung tên, từ dưới lên
      'assembly_level' => 0,
      'exclude_tags'   => 'DIM|NOTE|Bounds|Groove|dogbone|fitting|_label|miscellaneous|Lights|corner_relief|edge_banding|HP_NHAN',
      'merge_same'     => true,
      'stop_at_id'     => true,
      'use_group_axes' => true,
      'image_width'    => 1600,
      'mat_regex'      => ''
    }.freeze

    module_function

    # Đọc cài đặt có bộ nhớ đệm: Sketchup.read_default bị gọi hàng chục nghìn lần khi xuất
    # (mỗi tấm, mỗi tia...) -> chỉ đọc 1 lần, ghi (set) thì cập nhật bộ nhớ đệm.
    def get(k)
      @cache ||= {}
      return @cache[k] if @cache.key?(k)
      v = Sketchup.read_default(KEY, k, DEFAULTS[k])
      @cache[k] = v.nil? ? DEFAULTS[k] : v
    end

    def set(k, v)
      Sketchup.write_default(KEY, k, v)
      (@cache ||= {})[k] = v
      @derived = {}
    end

    # Giá trị suy ra (danh sách, regex...) cũng nhớ lại cho tới khi đổi cài đặt
    def derived(key)
      @derived ||= {}
      return @derived[key] if @derived.key?(key)
      @derived[key] = yield
    end

    def id_sources
      derived(:id_sources) { get('id_sources').to_s.split(',').map(&:strip).reject(&:empty?) }
    end

    VALID_VIEWS = %w[iso iso_r front back left right top].freeze

    def views
      derived(:views) do
        v = get('views').to_s.split(',').map { |s| s.strip.downcase }.select { |s| VALID_VIEWS.include?(s) }
        v.empty? ? %w[iso] : v
      end
    end

    # Cách tạo hình: anh = chụp ảnh trong SketchUp (nhanh); layout = viewport LayOut (chậm)
    ENGINE_LABELS = {
      'anh' => 'Ảnh SketchUp – nhanh (khuyên dùng)',
      'layout' => 'Viewport LayOut – chậm, nhiều thao tác trên model'
    }.freeze

    def engine
      get('engine').to_s == 'layout' ? 'layout' : 'anh'
    end

    # Độ phân giải ảnh (điểm/inch) khi chụp ảnh SketchUp
    def image_dpi
      dpi_high ? 240.0 : 160.0
    end

    # Đã đo thử trên TES.skp: mức 1 = nét 1 điểm ảnh (mờ khi in), mức 2 = nét liền rõ, vẫn tách được
    # 2 cạnh tấm; mức 3-4 các cạnh sát nhau dính thành vệt. Độ đậm không làm chậm khi chụp.
    LINE_LABELS = { '1.5' => 'Vừa', '2' => 'Đậm – rõ nét (khuyên dùng)', '2.5' => 'Đậm hơn', '3' => 'Rất đậm' }.freeze

    def line_scale
      v = get('line_px').to_s.to_f
      v > 0 ? v : 2.0
    end

    def assembly_level
      get('assembly_level').to_i.clamp(0, 5)
    end

    SPLIT_LABELS = {
      'nhom' => 'Theo tên nhóm (gắn trên tấm, không có thì theo tên group)',
      'chon' => 'Theo group được chọn'
    }.freeze

    def split_mode
      get('split_mode').to_s == 'chon' ? 'chon' : 'nhom'
    end

    # [[dict, key], ...] nơi đọc tên nhóm gắn trên tấm
    def group_attrs
      derived(:group_attrs) do
        get('group_attr').to_s.split(',').map { |x| x.split(':', 2).map(&:strip) }
                         .select { |d, k| d && k && !d.empty? && !k.empty? }
      end
    end

    NUMBER_LABELS = {
      'khung' => 'Từng hình, theo chiều kim đồng hồ (khung → cánh → ngăn kéo → bên trong)',
      'id' => 'Theo thứ tự ID',
      'vitri' => 'Theo vị trí quanh hình (chiều kim đồng hồ)'
    }.freeze

    def number_mode
      v = get('number_mode').to_s
      NUMBER_LABELS.key?(v) ? v : 'khung'
    end

    BOM_LABELS = { 'tcvn' => 'TCVN: sát khung tên, từ dưới lên', 'tren' => 'Từ trên xuống' }.freeze

    def bom_bottom_up
      get('bom_style').to_s != 'tren'
    end

    def exclude_regex
      regex('exclude_tags')
    end

    def mat_regex
      regex('mat_regex')
    end

    def skip_no_id;     truthy(get('skip_no_id'));     end

    def merge_same;     truthy(get('merge_same'));     end
    def open_view;      truthy(get('open_view'));      end
    def fast_copy;      truthy(get('fast_copy'));      end
    def id_only;        truthy(get('id_only'));        end
    def split_views;    truthy(get('split_views'));    end
    def xray;           truthy(get('xray'));           end

    # Bố cục tờ nhóm (mỗi nhóm có thêm hình 3D tổng thể)
    PAGE_LABELS = {
      'tu_dong' => 'Tự động: hình đủ to thì 1 trang, không thì 2 trang',
      'mot' => '1 trang: hình + bảng kê chung 1 tờ',
      'hai' => '2 trang: tờ hình riêng, tờ bảng kê riêng'
    }.freeze

    def page_layout
      v = get('page_layout').to_s
      PAGE_LABELS.key?(v) ? v : 'tu_dong'
    end

    VIEW3D_LABELS = { 'mau' => 'Có – màu vật liệu', 'trang' => 'Có – tấm trắng nét đen', 'khong' => 'Không' }.freeze

    def view3d
      v = get('view3d').to_s
      VIEW3D_LABELS.key?(v) ? v : 'mau'
    end

    def view3d_on
      view3d != 'khong'
    end

    VIEW3D_DIR_LABELS = { 'iso' => 'Chéo góc (trục đo)', 'front' => 'Mặt trước (thấy cánh)' }.freeze

    def view3d_dir
      get('view3d_dir').to_s == 'front' ? 'front' : 'iso'
    end

    def designer
      get('designer').to_s.strip
    end

    FILE_NAME_LABELS = {
      'nhom' => 'Theo tên nhóm (group) được chọn',
      'model' => 'Theo tên file SketchUp'
    }.freeze

    def file_name_mode
      get('file_name').to_s == 'nhom' ? 'nhom' : 'model'
    end

    STYLE_LABELS = { 'mau' => 'Nền trắng – tấm giữ màu', 'trang' => 'Tấm trắng – nét đen đậm' }.freeze

    # tấm trắng, nét vector đậm
    def white_style
      get('draw_style').to_s == 'trang'
    end

    # Regex biên dịch 1 lần (trước đây biên dịch lại cho mỗi tấm)
    def regex(key)
      derived("re:#{key}") do
        s = get(key).to_s.strip
        begin
          s.empty? ? nil : Regexp.new(s, Regexp::IGNORECASE)
        rescue RegexpError
          nil
        end
      end
    end

    SPEED_LABELS = { 'nhanh' => 'Raster – viền đậm, sắc nét (khuyên dùng)', 'dep' => 'Vector – nét mảnh đều' }.freeze

    def fast_mode
      get('speed').to_s != 'dep'
    end

    DPI_LABELS = { 'cao' => 'Cao – nét sắc (khuyên dùng)', 'tb' => 'Trung bình – nét dày hơn, file nhẹ' }.freeze

    def dpi_high
      get('dpi').to_s != 'tb'
    end
    def stop_at_id;     truthy(get('stop_at_id'));     end
    def use_group_axes; truthy(get('use_group_axes')); end

    def image_width
      get('image_width').to_i.clamp(600, 6000)
    end

    def truthy(v)
      v == true || v.to_s =~ /\A(true|1|c[oó]|yes)\z/i ? true : false
    end

    OVERVIEW_LABELS = { 'front' => 'Hình chiếu đứng', 'iso' => 'Hình trục đo 3D' }.freeze
    LABEL_LABELS = { 'name' => '1 · TỦ 1 (số + tên nhóm)', 'plain' => 'nhóm 1' }.freeze

    def overview_view
      get('overview_view').to_s == 'iso' ? 'iso' : 'front'
    end

    def overview_corner_iso
      truthy(get('ov_corner_iso'))
    end

    def label_style
      get('label_style').to_s == 'plain' ? 'plain' : 'name'
    end

    # [khóa, nhãn, kiểu] kiểu: Hash nhãn = danh sách chọn, :yn = Có/Không, :text = ô nhập
    def fields
      [
        ['designer', 'Người thiết kế (ô THIẾT KẾ trên khung tên)', :text],
        ['file_name', 'Tên file PDF', FILE_NAME_LABELS],
        ['page_layout', 'Bố cục tờ nhóm', PAGE_LABELS],
        ['view3d', 'Hình 3D tổng thể nhóm', VIEW3D_LABELS],
        ['view3d_dir', 'Hình 3D: hướng nhìn', VIEW3D_DIR_LABELS],
        ['engine', 'Cách tạo hình', ENGINE_LABELS],
        ['draw_style', 'Kiểu hình vẽ', STYLE_LABELS],
        ['line_px', 'Độ đậm nét (ảnh SketchUp)', LINE_LABELS],
        ['dpi', 'Độ phân giải', DPI_LABELS],
        ['split_views', 'Tách hình: Khung / Cánh / Ngăn kéo / Bên trong', :yn],
        ['xray', 'Vẽ trong suốt X-ray (nhìn xuyên tấm, hình sẽ nhạt hơn)', :yn],
        ['skip_no_id', 'Bỏ qua nhóm không có tấm nào có ID (người mẫu, đồ trang trí...)', :yn],
        ['speed', 'Kiểu render (chỉ khi dùng viewport LayOut)', SPEED_LABELS],
        ['fast_copy', 'Bản sao tạm theo group (chỉ khi dùng viewport LayOut)', :yn],
        ['split_mode', 'Chia bản vẽ', SPLIT_LABELS],
        ['group_attr', 'Tên nhóm gắn trên tấm (dict:key, trống = không dùng)', :text],
        ['overview_view', 'Trang tổng thể: kiểu hình', OVERVIEW_LABELS],
        ['ov_corner_iso', 'Trang tổng thể: góc chữ L / U thì vẽ trục đo nhìn vào góc', :yn],
        ['label_style', 'Trang tổng thể: ghi chú nhóm', LABEL_LABELS],
        ['number_mode', 'Đánh số chỉ dẫn', NUMBER_LABELS],
        ['bom_style', 'Kiểu bảng kê', BOM_LABELS],
        ['id_only', 'Bảng kê chỉ lấy tấm có ID (bỏ rãnh, liên kết)', :yn],
        ['cat_canh', 'Tên chi tiết thuộc CÁNH (regex)', :text],
        ['cat_keo', 'Tên chi tiết thuộc NGĂN KÉO (regex)', :text],
        ['cat_keo_group', 'Tên group con là NGĂN KÉO (regex)', :text],
        ['cat_khung', 'Tên chi tiết thuộc KHUNG (regex)', :text],
        ['id_sources', 'Nguồn ID tấm (ưu tiên trái → phải)', :text],
        ['views', 'Hình trên tờ nhóm (iso; thêm: front, top, right...)', :text],
        ['exclude_tags', 'Bỏ qua Tag (regex)', :text],
        ['merge_same', 'Gộp tấm giống nhau (ID + kích thước + vật liệu)', :yn],
        ['use_group_axes', 'Hình chiếu theo trục của nhóm', :yn],
        ['mat_regex', 'Regex rút mã vật liệu (trống = tên vật liệu)', :text]
      ]
    end

    def dialog
      prompts = []
      defaults = []
      lists = []
      fields.each do |key, label, kind|
        prompts << label
        v = get(key)
        if kind == :yn
          defaults << (truthy(v) ? 'Có' : 'Không')
          lists << 'Có|Không'
        elsif kind.is_a?(Hash)
          defaults << (kind[v.to_s] || kind.values.first)
          lists << kind.values.join('|')
        else
          defaults << v.to_s
          lists << ''
        end
      end
      res = UI.inputbox(prompts, defaults, lists, 'Cài đặt HP Bản vẽ')
      return false unless res
      fields.each_with_index do |(key, _label, kind), i|
        val = res[i]
        if kind == :yn
          set(key, val == 'Có')
        elsif kind.is_a?(Hash)
          set(key, kind.key(val) || DEFAULTS[key])
        else
          set(key, val.to_s)
        end
      end
      true
    end
  end
end
