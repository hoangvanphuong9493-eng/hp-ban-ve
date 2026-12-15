# encoding: UTF-8
module HPBanVe
  # Xuất PDF bản vẽ lắp ráp qua LayOut API (SketchUp Pro).
  #
  # An toàn cho file đang mở:
  #  - Mọi thao tác ẩn/hiện, tạo scene đều nằm trong 1 operation và bị HỦY (abort) ở cuối,
  #    nên model gốc không có thay đổi nào, không bị lưu, không thêm scene, lịch sử Undo giữ nguyên.
  #  - LayOut chỉ đọc 1 BẢN SAO TẠM (save_copy) trong thư mục temp, xuất xong tự xóa.
  #  - Không dùng observer, không chạy ngầm.
  module PdfExport
    PREFIX = 'HPBV'.freeze
    PAGE_W_MM = 420.0
    PAGE_H_MM = 297.0
    # Khung tên: 1 dải ngang suốt chân trang, dính viền khung trang (khung trang: 5 mm từ mép giấy)
    TS_H = 15.0
    TS_Y = PAGE_H_MM - 5.0 - TS_H # 277: đỉnh dải khung tên
    CX1 = PAGE_W_MM - 10.0        # 410: mép phải vùng nội dung
    CY1 = TS_Y - 4.0              # 273: đáy vùng hình / bảng
    LEFT_W = 252.0  # vùng hình khi hình + bảng kê chung 1 trang (x 10..262)
    RIGHT_X = 268.0 # cột phải (1 trang): bảng kê
    RIGHT_W = 142.0
    BOM2_W = 262.0  # tờ bảng kê riêng: bề rộng bảng (bên phải: hình 3D + tổng hợp vật liệu)
    MAIN_ROWS = 50
    CONT_ROWS = 56
    BOM2_SPLIT = 26 # tờ bảng kê riêng: quá số dòng này thì chia 2 bảng song song (dòng cao, chữ to)
    BOM2_CAP = 96   # tờ bảng kê riêng chứa tối đa (2 bảng x 48 dòng), thừa mới sang tờ "tiếp"
    AUTO_MAX_ROWS = 30 # tự động: nhóm nhiều chi tiết hơn -> tách 2 trang (bảng kê riêng chữ to)
    OV_SLOT = [10.0, 10.0, LEFT_W, CY1 - 10.0].freeze
    GAP = 4.0       # khe giữa các ô hình
    BOM_RH = 6.0    # chiều cao dòng bảng kê khi hình 3D nằm dưới bảng (cột phải)
    MIN_3D_H = 85.0 # ô hình 3D ở cột phải phải cao ít nhất chừng này, không thì đưa vào vùng hình
    BLUE = [26, 86, 219].freeze

    module_function

    def available?
      defined?(Layout::Document) && defined?(Layout::SketchUpModel) ? true : false
    end

    # ---------- đơn vị: LayOut dùng inch, mình tính bằng mm ----------
    def mm(v)
      v.to_f / 25.4
    end

    def pt2(x, y)
      Geom::Point2d.new(mm(x), mm(y))
    end

    def bounds(x, y, w, h)
      Geom::Bounds2d.new(mm(x), mm(y), mm(w), mm(h))
    end

    def color(rgb)
      Sketchup::Color.new(*rgb)
    end

    def hex_color(hex)
      c = hex.to_s.sub('#', '')
      c = 'FFFFFF' unless c =~ /\A\h{6}\z/
      Sketchup::Color.new(c[0, 2].to_i(16), c[2, 2].to_i(16), c[4, 2].to_i(16))
    end

    # Kiểu cũ (không tách hình): 1 hình chính + hàng hình chiếu phụ bên dưới
    def slots(n)
      return [OV_SLOT.dup] if n <= 1
      hh = CY1 - 10.0
      mh = (hh * 0.62).round(1)
      eh = hh - mh - GAP
      main = [10.0, 10.0, LEFT_W, mh]
      k = n - 1
      w = (LEFT_W - GAP * (k - 1)) / k
      [main] + (0...k).map { |i| [10.0 + i * (w + GAP), 10.0 + mh + GAP, w, eh] }
    end

    def scene_name(asm, v)
      format('%s_%03d_%s', PREFIX, asm.index, v)
    end

    def overview_scene(ov)
      format('%s_TT_%02d', PREFIX, ov.index)
    end

    def has_overview?(pj)
      pj[:assemblies].size >= 2
    end

    # Kiểu hình trang tổng thể: theo Cài đặt. Riêng group dạng góc chữ L / chữ U (có tủ quay mặt vuông góc
    # với mặt trước chung) thì vẽ trục đo nhìn chéo vào góc -> thấy hết các dãy tủ (hình chiếu đứng chỉ
    # thấy cạnh của dãy bên). Tủ thẳng hàng: hình chiếu đứng như cũ. Nhớ theo từng group.
    def overview_view_of(pj)
      pj[:ov_view] ||= begin
        v = Settings.overview_view
        v == 'front' && Settings.overview_corner_iso ? (corner_view(pj) || 'front') : v
      end
    end

    # 'iso' (mắt phía trước-trái) / 'iso_r' (trước-phải): đặt mắt phía trước cả 2 dãy; nil = không phải góc
    def corner_view(pj)
      x, y, = ViewTools.axes(pj[:overview])
      f = y.reverse
      side = 0.0
      n = 0
      pj[:assemblies].each do |a|
        next unless a.front && a.parts.size >= 4 # tủ thật, không phải 1 tấm ốp lẻ
        next unless a.front.dot(f).abs < 0.5 && a.front.dot(x).abs > 0.5
        side += a.front.dot(x)
        n += 1
      end
      return nil if n.zero?
      side > 0 ? 'iso_r' : 'iso'
    rescue StandardError
      nil
    end

    # Các thực thể cấp ngoài cùng của 1 dự án (nhóm gộp từ nhiều tấm rời có nhiều cái)
    def top_roots(pj)
      (pj[:tops] || [pj[:overview].path.first]).uniq
    end

    # ---------- Kế hoạch trang ----------
    # [{type: :overview|:sheet|:bom|:cont, pi:, ai:, k:, no:}]
    # :sheet = tờ hình (1 trang: kèm bảng kê); :bom = tờ bảng kê riêng (bố cục 2 trang)
    # pi = chỉ số group, ai = chỉ số nhóm trong group (không giữ tham chiếu entity)
    def plan(projects)
      pages = []
      projects.each_with_index do |pj, pi|
        pages << { type: :overview, pi: pi } if has_overview?(pj)
        pj[:assemblies].each_with_index do |a, ai|
          lay = layout_of(a)
          pages << { type: :sheet, pi: pi, ai: ai }
          pages << { type: :bom, pi: pi, ai: ai } if lay[:mode] == :hai
          extra = [a.rows.size - first_cap(lay), 0].max
          ((extra + CONT_ROWS * 2 - 1) / (CONT_ROWS * 2)).times do |k|
            pages << { type: :cont, pi: pi, ai: ai, k: k }
          end
        end
      end
      pages.each_with_index { |p, i| p[:no] = i + 1 }
      pages
    end

    # Số dòng bảng kê nằm trên tờ chính của nhóm (tờ chung 1 trang hoặc tờ bảng kê riêng)
    def first_cap(lay)
      lay && lay[:mode] == :hai ? BOM2_CAP : MAIN_ROWS
    end

    # ---------- Bước 1: dựng scene trên model rồi lưu bản sao tạm, sau đó hủy hết ----------
    # keep_root: nếu có, tạm xóa mọi thứ khác ở cấp ngoài + dọn định nghĩa thừa
    # -> bản sao tạm chỉ chứa group này (nhỏ, LayOut nạp và render nhanh). Tất cả bị hủy ở cuối.
    def build_temp_copy(model, projects, views, sl, tmp_skp, keep_roots = nil)
      Prof.time(:capture) { build_temp_copy_raw(model, projects, views, sl, tmp_skp, keep_roots) }
    end

    def build_temp_copy_raw(model, projects, views, sl, tmp_skp, keep_roots = nil)
      view = model.active_view
      cam0 = ViewTools.backup_camera(view)
      pages = model.pages
      model.start_operation('HP Bản vẽ (tạm)', true)
      begin
        if keep_roots && !keep_roots.empty?
          keep = Array(keep_roots)
          others = model.entities.to_a.reject { |e| keep.include?(e) }
          model.entities.erase_entities(others) unless others.empty?
          [model.definitions, model.materials].each do |coll|
            begin
              coll.purge_unused
            rescue StandardError
              nil
            end
          end
        end
        disp = ViewTools.prepare_display(model, Settings.fast_mode)
        # cách cũ: mỗi hình = 1 scene trong bản sao tạm (LayOut tự render)
        add = lambda do |name, _slot, _corners, _pts, _tight = false|
          pg = pages.add(name)
          pg.transition_time = 0.0 if pg.respond_to?(:transition_time=)
          pg.include_in_animation = false if pg.respond_to?(:include_in_animation=)
          nil
        end
        projects.each { |pj| build_project_views(model, view, pj, views, sl, add) }
        ViewTools.restore_display(model, disp)
        # SketchUp 2026: save_copy trả về false khi lưu thất bại (không báo lỗi)
        saved = model.save_copy(tmp_skp)
        Log.write("Lưu bản sao tạm thất bại (save_copy = false)") if saved == false
      ensure
        model.abort_operation
        cleanup_leftovers(model)
        view.camera = cam0
      end
      raise 'Không tạo được bản sao tạm của model.' unless File.exist?(tmp_skp)
    end

    # ---------- Dựng mọi hình của 1 group (dùng chung cho cả 2 cách tạo hình) ----------
    # add.call(tên, ô_giấy, góc_khối, điểm_3D) -> nil (scene) hoặc thông tin ảnh đã chụp
    def build_project_views(model, view, pj, views, sl, add)
      if has_overview?(pj)
        ov = pj[:overview]
        ViewTools.set_xray(model, Settings.xray)
        hidden = ViewTools.isolate(model, ov)
        begin
          dir, up = ViewTools.direction(ov, overview_view_of(pj))
          d = dir.normalize
          targets = begin
            overview_targets(model, pj, d)
          rescue StandardError => e
            Log.error(e, "điểm trỏ tổng thể #{ov.name}")
            []
          end
          # nhóm nào chưa tìm được điểm nhìn thấy -> tâm mặt tấm lớn nhất phía trước
          targets = pj[:assemblies].each_with_index.map { |a, i| targets[i] || overview_fallback(a, d) }
          pj[:ov_targets] = targets
          fit_for(view, ov.world_corners, dir, up, OV_SLOT, 1.3)
          pj[:ov_cap] = add.call(overview_scene(ov), OV_SLOT, ov.world_corners, targets)
        ensure
          ViewTools.restore(hidden)
        end
      end
      pj[:assemblies].each do |asm|
        hidden = ViewTools.isolate(model, asm)
        ViewTools.set_xray(model, Settings.xray)
        begin
          if views.size == 1 && Settings.split_views
            build_category_views(model, view, asm, add)
          else
            build_classic_views(model, view, asm, views, sl, add)
          end
        rescue StandardError => e
          Log.error(e, "dựng hình nhóm #{asm.name}")
          # dự phòng: 1 hình, số chỉ dẫn trỏ tâm mặt tấm
          begin
            dir, up = ViewTools.direction(asm, views.first)
            entries = default_entries(asm)
            fit_for(view, asm.world_corners, dir, up, OV_SLOT, 1.3)
            name = scene_name(asm, views.first)
            cap = add.call(name, OV_SLOT, asm.world_corners, entries.map { |en| en[3] || [en[1]] })
            asm.vis = { views: [{ key: :main, scene: name, slot: OV_SLOT.dup, entries: entries, cap: cap,
                                  label: "#{VIEW_LABELS[views.first]} – #{asm.name}" }], extra: [] }
          rescue StandardError => e2
            Log.error(e2, "dựng hình dự phòng #{asm.name}")
            asm.vis = nil
          end
        ensure
          ViewTools.restore(hidden)
        end
      end
    end

    # Điểm trỏ dự phòng của 1 nhóm trên trang tổng thể: tâm mặt tấm lớn nhất, gần người nhìn nhất
    def overview_fallback(a, d)
      cands = a.rows && !a.rows.empty? ? a.rows.flat_map(&:parts) : a.parts
      return a.world_corners.first if cands.empty?
      amax = cands.map { |p| p.facing_area(d) }.max || 0.0
      big = cands.select { |p| p.facing_area(d) >= amax * 0.6 }
      best = big.min_by { |p| c = p.face_anchor(d); c.x * d.x + c.y * d.y + c.z * d.z }
      best ? best.face_anchor(d) : a.world_corners.first
    end

    # Đặt camera: ảnh SketchUp -> vừa khung nhìn hiện tại (ảnh được cắt sau);
    # viewport LayOut -> theo tỉ lệ ô trên giấy
    def fit_for(view, corners, dir, up, slot, margin)
      if Settings.engine == 'anh'
        aspect = view.vpwidth.to_f / [view.vpheight.to_f, 1.0].max
        ViewTools.fit_camera(view, corners, dir, up, aspect, 1.04)
      else
        ViewTools.fit_camera(view, corners, dir, up, slot[2] / slot[3], margin)
      end
    end

    # ---------- Cách mới: chụp ảnh ngay trong SketchUp ----------
    # Không xóa tạm, không dọn thư viện, không tạo scene, không lưu bản sao, LayOut không phải
    # nạp/render model -> nhanh hơn nhiều với model lớn (hàng chục nghìn định nghĩa) và
    # không kích hoạt observer của các plugin khác. Chỉ ẩn/hiện trong 1 operation, hủy 1 lần ở cuối.
    MAX_PX = 7000.0

    def clip_ok?
      defined?(Layout::Image) && Layout::Image.method_defined?(:clip_mask=) ? true : false
    end

    def capture_all(model, projects, views, sl, img_dir)
      Prof.time(:capture) { capture_all_raw(model, projects, views, sl, img_dir) }
    end

    def capture_all_raw(model, projects, views, sl, img_dir)
      view = model.active_view
      cam0 = ViewTools.backup_camera(view)
      seq = 0
      top_hidden = []
      disp = nil
      model.start_operation('HP Bản vẽ (tạm)', true)
      begin
        disp = ViewTools.prepare_display(model, false)
        roots = projects.flat_map { |pj| top_roots(pj) }.uniq
        # ẩn 1 lần mọi thứ ở cấp ngoài không được xuất (thay vì ẩn lại cho từng nhóm)
        model.entities.each do |e|
          next if roots.include?(e) || !e.respond_to?(:hidden=) || e.hidden?
          e.hidden = true
          top_hidden << e
        end
        add = lambda do |_name, slot, corners, pts, tight = false|
          seq += 1
          capture_image(view, slot, corners, pts, img_dir, format('v%04d', seq), tight)
        end
        projects.each_with_index do |pj, pi|
          t0 = Time.now
          Sketchup.status_text = "HP Bản vẽ: chụp hình group #{pi + 1}/#{projects.size} (#{pj[:name]})..."
          others = (roots - top_roots(pj)).reject(&:hidden?)
          others.each { |e| e.hidden = true }
          begin
            build_project_views(model, view, pj, views, sl, add)
          ensure
            others.each { |e| e.hidden = false if e.valid? }
          end
          log_time("group #{pi + 1} (#{pj[:name]}): chụp hình", t0)
        end
      ensure
        top_hidden.each { |e| e.hidden = false if e.valid? }
        ViewTools.restore_display(model, disp) if disp
        model.abort_operation
        view.camera = cam0
      end
      seq
    end

    # Chụp khung nhìn hiện tại thành ảnh PNG và tính cách đặt ảnh vào ô trên giấy:
    # phần mô hình được phóng vừa ô (chừa lề cho số chỉ dẫn), phần thừa bị cắt bằng clip mask.
    # Trả về { file:, bounds: [x,y,w,h] mm, slot:, paper: [[x,y] inch | nil] cho từng điểm 3D,
    #          fit: [x,y,w,h] mm = khung bao mô hình trên giấy }
    # tight = hình không có số chỉ dẫn (hình 3D): lề hẹp -> hình to hơn
    # Chụp ĐÚNG khung bao của hình (không chụp cả khung nhìn SketchUp rồi cắt bỏ phần trắng):
    # đã đo – write_image giữ chiều cao camera, chiều ngang theo tỉ lệ ảnh, tâm ảnh = tâm camera.
    # -> camera song song cao vừa hình, ảnh đúng tỉ lệ hình: ít điểm ảnh hơn nhiều (nhanh hơn),
    # độ phân giải (nét) giữ nguyên. Vị trí trên giấy tính bằng phép chiếu, không hỏi màn hình.
    def capture_image(view, slot, corners, pts, img_dir, base, tight = false)
      cam0 = view.camera
      xa = cam0.xaxis # phải
      ya = cam0.yaxis # lên
      za = cam0.zaxis # hướng nhìn
      o = corners.first
      us = corners.map { |p| (p - o).dot(xa) }
      vs = corners.map { |p| (p - o).dot(ya) }
      u0, u1 = us.minmax
      v0, v1 = vs.minmax
      wm = [u1 - u0, 1e-3].max # khung bao hình chiếu (đơn vị model)
      hm = [v1 - v0, 1e-3].max
      x, y, w, h = slot
      m, top = view_margins(tight ? :v3d : :cat, w, h)
      iw = [w - 2 * m, 10.0].max
      ih = [h - top - m, 10.0].max
      s = [iw / wm, ih / hm].min                    # mm trên giấy / 1 đơn vị model
      # hình 3D (màu, không số) không cần nét mảnh như hình có số -> độ phân giải thấp hơn, chụp nhanh hơn
      dpi = tight ? Settings.image_dpi * 0.7 : Settings.image_dpi
      pad = 1.06                                    # lề ảnh quanh hình (viền đậm, khử răng cưa)
      k = s * dpi / 25.4                            # điểm ảnh / 1 đơn vị model
      k = [k, MAX_PX / (wm * pad), MAX_PX / (hm * pad)].min
      pw = [(wm * pad * k).ceil + 4, 16].max
      ph = [(hm * pad * k).ceil + 4, 16].max
      # camera: tâm = tâm hình chiếu, cao đúng bằng chiều cao ảnh (đơn vị model)
      target = o.offset(ViewTools.vsum(ViewTools.vscale(xa, (u0 + u1) / 2.0), ViewTools.vscale(ya, (v0 + v1) / 2.0)))
      bb = Geom::BoundingBox.new
      corners.each { |p| bb.add(p) }
      eye = target.offset(za.reverse, bb.diagonal.to_f * 3.0 + 100.0)
      cam = Sketchup::Camera.new(eye, target, ya)
      cam.perspective = false
      cam.height = ph / k
      view.camera = cam
      file = File.join(img_dir, "#{base}.png")
      ok = write_png(view, file, pw, ph)
      # tâm hình chiếu nằm giữa vùng vẽ của ô
      pcx = x + m + iw / 2.0
      pcy = y + top + ih / 2.0
      to_paper = lambda do |p|
        d = p - target
        [mm(pcx + d.dot(xa) * s), mm(pcy - d.dot(ya) * s)]
      end
      # Đường nét trên giấy: 12 cạnh khối của từng tấm – dùng để tìm khoảng trống trên mặt tấm
      # khi đặt chấm số chỉ dẫn
      pc = corners.map { |q| to_paper.call(q) }
      segs, hulls = paper_geometry(pc)
      # mỗi phần tử: 1 điểm 3D -> [x, y]; hoặc danh sách điểm có thể trỏ -> [[x, y], ...]
      paper = (pts || []).map do |p|
        if p.nil?
          nil
        elsif p.is_a?(Array)
          p.compact.map { |q| to_paper.call(q) }
        else
          to_paper.call(p)
        end
      end
      bw = pw / k * s # cỡ ảnh trên giấy (mm)
      bh = ph / k * s
      { file: ok ? file : nil, bounds: [pcx - bw / 2.0, pcy - bh / 2.0, bw, bh], slot: slot, paper: paper,
        segs: segs, hulls: hulls, fit: [pcx - wm * s / 2.0, pcy - hm * s / 2.0, wm * s, hm * s] }
    end

    # Lề trong ô hình [lề 4 phía, lề trên (có tiêu đề hình)] (mm).
    # Hình có số chỉ dẫn cần lề rộng cho vòng số; hình 3D (không số) chỉ cần chỗ cho đường kích thước.
    def view_margins(key, w, h)
      return [17.0, 17.0] if key == :v3d # chỗ cho đường kích thước + chữ số nằm ngang
      m = [[0.1 * [w, h].min, 10.0].max, 18.0].min
      [m, m + 4.0]
    end

    # Dùng lại 1 ảnh đã chụp ở ô khác (vd hình 3D trên tờ bảng kê): co giãn giữ tỉ lệ, canh giữa ô mới
    def recap(cap, slot)
      return nil unless cap && cap[:file] && cap[:fit]
      fx, fy, fw, fh = cap[:fit]
      x, y, w, h = slot
      m, top = view_margins(:v3d, w, h)
      iw = [w - 2 * m, 10.0].max
      ih = [h - top - m, 10.0].max
      k = [iw / [fw, 1e-6].max, ih / [fh, 1e-6].max].min
      nx = x + m + (iw - fw * k) / 2.0
      ny = y + top + (ih - fh * k) / 2.0
      bx, by, bw, bh = cap[:bounds]
      # điểm trên giấy (inch) cũng co giãn theo (dùng cho đường kích thước)
      paper = (cap[:paper] || []).map do |p|
        next nil unless p && p[0].is_a?(Numeric)
        [mm(nx) + (p[0] - mm(fx)) * k, mm(ny) + (p[1] - mm(fy)) * k]
      end
      { file: cap[:file], slot: slot, bounds: [nx + (bx - fx) * k, ny + (by - fy) * k, bw * k, bh * k],
        fit: [nx, ny, fw * k, fh * k], paper: paper }
    end

    # Từ góc khối trên giấy (8 điểm / tấm, có thể nil): 12 cạnh mỗi tấm + vùng hình (bao lồi) mỗi tấm
    def paper_geometry(pc)
      segs = []
      hulls = []
      (0...(pc.size / 8)).each do |g|
        b = g * 8
        BOX_EDGES.each { |i, j| segs << [pc[b + i], pc[b + j]] if pc[b + i] && pc[b + j] }
        hulls << ViewTools.convex_hull(pc[b, 8])
      end
      [segs, hulls]
    end

    # 12 cạnh của hộp bao: cặp chỉ số góc (BoundingBox#corner 0..7) khác nhau đúng 1 trục
    BOX_EDGES = [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7],
                 [0, 4], [1, 5], [2, 6], [3, 7]].freeze

    # Đường nét + vùng hình trên giấy cho viewport LayOut (cách cũ): chiếu góc khối qua viewport
    def paper_segments(vp, corners)
      return [[], []] unless vp && corners && !corners.empty? && corners.size <= 8 * 120
      pc = corners.map { |q| p = paper_pt(vp, q); p ? [p.x.to_f, p.y.to_f] : nil }
      paper_geometry(pc)
    end

    def write_png(view, file, w, h)
      Prof.time(:write_image, w * h / 1_000_000.0) { write_png_raw(view, file, w, h) }
    end

    def write_png_raw(view, file, w, h)
      opts = { filename: file, width: w, height: h, antialias: true, compression: 0.9, transparent: !clip_ok? }
      ok = begin
        view.write_image(opts.merge(scale_factor: Settings.line_scale))
      rescue ArgumentError, TypeError
        view.write_image(opts)
      end
      unless ok != false && File.exist?(file)
        Log.write("Không chụp được ảnh #{File.basename(file)} (#{w}×#{h})")
        return false
      end
      true
    end

    # Đặt ảnh đã chụp vào ô trên giấy, cắt phần thừa theo ô
    def place_image(doc, layer, page, cap)
      Prof.time(:place_image) { place_image_raw(doc, layer, page, cap) }
    end

    # Ảnh nằm gọn trong ô (thường gặp: ảnh được chụp sát khung hình, ô chừa lề cho số chỉ dẫn)?
    def inside_slot?(b, slot, inset)
      bx, by, bw, bh = b
      sx, sy, sw, sh = slot
      bx >= sx + inset && by >= sy + inset && bx + bw <= sx + sw - inset && by + bh <= sy + sh - inset
    end

    def place_image_raw(doc, layer, page, cap)
      return nil unless cap && cap[:file] && File.exist?(cap[:file])
      bx, by, bw, bh = cap[:bounds]
      img = Layout::Image.new(cap[:file], bounds(bx, by, bw, bh))
      # Chỉ cắt khi ảnh thật sự tràn ra ngoài ô: ảnh nằm gọn trong ô thì clip mask không đổi gì trên
      # giấy nhưng LayOut vẫn phải xử lý thêm 1 hình cắt cho mỗi ảnh lúc render PDF
      if clip_ok? && !inside_slot?(cap[:bounds], cap[:slot], 0.2)
        sx, sy, sw, sh = cap[:slot]
        begin
          img.clip_mask = Layout::Rectangle.new(bounds(sx + 0.2, sy + 0.2, sw - 0.4, sh - 0.4))
        rescue StandardError => e
          Log.write("Không cắt được ảnh theo ô: #{e.message}")
        end
      end
      doc.add_entity(img, layer, page)
      rect(doc, layer, page, *cap[:slot], 0.3)
      img
    end

    # Ô hình: ảnh (cách mới) hoặc viewport LayOut (cách cũ)
    def place_view(doc, layer, page, skp, v)
      if v[:cap]
        unless place_image(doc, layer, page, v[:cap])
          rect(doc, layer, page, *v[:slot], 0.3)
          text(doc, layer, page, 'Không chụp được hình này (xem nhật ký)', v[:slot][0] + 4.0, v[:slot][1] + 12.0, 8.0)
        end
        nil
      elsif skp
        viewport(doc, layer, page, skp, v[:scene], v[:slot])
      else
        rect(doc, layer, page, *v[:slot], 0.3)
        text(doc, layer, page, 'Không chụp được hình này (xem nhật ký)', v[:slot][0] + 4.0, v[:slot][1] + 12.0, 8.0)
        nil
      end
    end

    # Bắn 1 tia (bỏ qua vật đang ẩn); lỗi -> nil. Đếm số tia + thời gian vào bảng đo.
    def ray(model, r)
      t0 = Prof.now
      model.raytest(r, true)
    rescue StandardError
      nil
    ensure
      Prof.add(:raytest, Prof.now - t0)
    end

    # ---------- Kiểm tra tấm bị che (bắn tia từ phía người nhìn) ----------
    # Trả về [{row => điểm trúng}, [row bị che], [instance đang che]]
    def ray_visibility(model, asm, rows, d)
      part_of = {}
      asm.parts.each { |p| part_of[p.instance] = p }
      bb = Geom::BoundingBox.new
      asm.world_corners.each { |p| bb.add(p) }
      back = bb.diagonal.to_f * 2.0 + 1000.0
      rev = d.reverse
      seen = {}
      hidden_rows = []
      blockers = {}
      rows.each do |r|
        found = nil
        r.parts.first(3).each do |p|
          p.face_samples(d).each do |pt|
            hit = ray(model, [pt.offset(rev, back), d])
            next unless hit
            path = hit[1] || []
            if path.include?(p.instance)
              found = hit[0]
              break
            end
            blk = path.find { |e| part_of[e] }
            blockers[blk] = true if blk
          end
          break if found
        end
        if found
          seen[r] = found
        else
          hidden_rows << r
        end
      end
      [seen, hidden_rows, blockers.keys]
    end

    # Trang tổng thể: với mỗi nhóm, thử các tấm lớn nhất (quay ra người nhìn) cho tới khi gặp
    # điểm NHÌN THẤY thật trên tấm của chính nhóm đó (bắn tia khi các group khác đang ẩn).
    def overview_targets(model, pj, d)
      ov = pj[:overview]
      bb = Geom::BoundingBox.new
      ov.world_corners.each { |p| bb.add(p) }
      back = bb.diagonal.to_f * 2.0 + 1000.0
      rev = d.reverse
      pj[:assemblies].map do |a|
        cands = a.rows && !a.rows.empty? ? a.rows.flat_map(&:parts) : a.parts
        found = nil
        cands.sort_by { |p| -p.facing_area(d) }.first(12).each do |p|
          p.face_points(d, 0.9).each do |pt|
            hit = ray(model, [pt.offset(rev, back), d])
            next unless hit && (hit[1] || []).include?(p.instance)
            found = hit[0]
            break
          end
          break if found
        end
        found
      end
    end

    # ---------- Tách hình theo loại chi tiết ----------
    CAT_ORDER = %i[khung canh keo trong].freeze
    CAT_LABEL = { khung: 'KHUNG', canh: 'CÁNH', keo: 'NGĂN KÉO', trong: 'CHI TIẾT BÊN TRONG' }.freeze
    # Mỗi hình chỉ hiện đúng loại chi tiết của hình đó
    CAT_CONTEXT = { khung: %i[khung], canh: %i[canh], keo: %i[keo], trong: %i[trong] }.freeze

    # ---------- Bố cục tờ nhóm ----------
    # Các cách chia n hình thành tối đa kmax hàng (hoặc cột) liên tiếp, vd 3 -> [3] [1,2] [2,1] [1,1,1]
    def compositions(n, kmax)
      out = []
      rec = lambda do |left, parts|
        if left.zero?
          out << parts.dup
          next
        end
        next if parts.size >= kmax
        (1..left).each do |c|
          parts << c
          rec.call(left - c, parts)
          parts.pop
        end
      end
      rec.call(n, [])
      out
    end

    # Tỉ lệ vẽ (mm giấy / đơn vị model) của hình có khung bao ext = [rộng, cao] trong ô slot
    def view_scale(key, slot, ext)
      m, top = view_margins(key, slot[2], slot[3])
      iw = slot[2] - 2 * m
      ih = slot[3] - top - m
      return 0.0 if iw <= 1.0 || ih <= 1.0
      [iw / [ext[0], 1e-6].max, ih / [ext[1], 1e-6].max].min
    end

    # Ô của từng hình khi chia vùng thành các hàng (dir = :rows) hoặc các cột (:cols).
    # comp = số hình mỗi hàng, fr = tỉ lệ chiều cao các hàng; trong 1 hàng bề rộng chia theo nhu cầu
    # từng hình (hình dài được ô rộng hơn), ô không hẹp hơn 45 mm (chỗ cho số chỉ dẫn).
    def grid_slots(dir, comp, fr, keys, ext, x0, y0, w, h)
      out = {}
      rows = dir == :rows
      along = rows ? h : w
      across = rows ? w : h
      span = along - GAP * (comp.size - 1)
      pos = rows ? y0 : x0
      idx = 0
      comp.each_with_index do |cnt, ri|
        size = span * fr[ri]
        ks = keys[idx, cnt]
        idx += cnt
        avail = across - GAP * (cnt - 1)
        need = ks.map do |k|
          e = ext[k]
          m, top = rows ? view_margins(k, avail / cnt, size) : view_margins(k, size, avail / cnt)
          if rows
            s = [(size - top - m) / [e[1], 1e-6].max, 0.0].max
            e[0] * s + 2 * m
          else
            s = [(size - 2 * m) / [e[0], 1e-6].max, 0.0].max
            e[1] * s + top + m
          end
        end
        tot = [need.sum, 1e-6].max
        lens = need.map { |v| avail * v / tot }
        minl = [45.0, avail / cnt].min
        2.times do
          small = lens.each_index.select { |j| lens[j] < minl - 1e-9 }
          break if small.empty?
          big = lens.each_index.to_a - small
          deficit = small.sum { |j| minl - lens[j] }
          bsum = big.sum { |j| lens[j] }
          break if bsum <= deficit
          small.each { |j| lens[j] = minl }
          big.each { |j| lens[j] -= deficit * lens[j] / bsum }
        end
        q = rows ? x0 : y0
        ks.each_with_index do |k, j|
          len = lens[j]
          out[k] = if rows
                     [q.round(1), pos.round(1), len.round(1), size.round(1)]
                   else
                     [pos.round(1), q.round(1), size.round(1), len.round(1)]
                   end
          q += len + GAP
        end
        pos += size + GAP
      end
      out
    end

    # Xếp các hình (theo thứ tự keys) vào vùng [x0, y0, w, h] (mm). ext[k] = [rộng, cao] của hình k
    # theo hướng nhìn (đơn vị model). Thử chia 1-3 hàng hoặc 1-3 cột với nhiều tỉ lệ; chọn cách cho
    # TỈ LỆ VẼ nhỏ nhất lớn nhất (hình 3D được phép nhỏ hơn 25%) -> mọi hình đều to, gần cùng tỉ lệ.
    # Trả về [{key => [x, y, w, h]}, tỉ lệ vẽ nhỏ nhất của các hình có số chỉ dẫn]
    def arrange(keys, ext, x0, y0, w, h)
      n = keys.size
      return [{}, 0.0] if n.zero?
      best = nil
      best_v = -1.0
      best_min = 0.0
      %i[rows cols].each do |dir|
        compositions(n, [n, 3].min).each do |comp|
          next if comp.max > 4
          fracs = comp.size == 2 ? (6..14).map { |i| [i * 0.05, 1.0 - i * 0.05] } : [Array.new(comp.size, 1.0 / comp.size)]
          fracs.each do |fr|
            sl = grid_slots(dir, comp, fr, keys, ext, x0, y0, w, h)
            sc = keys.map { |k| view_scale(k, sl[k], ext[k]) * (k == :v3d ? 1.25 : 1.0) }
            v = sc.min + 0.05 * sc.sum / n
            next unless v > best_v + 1e-12
            best_v = v
            best = sl
            num = keys.reject { |k| k == :v3d }.map { |k| view_scale(k, sl[k], ext[k]) }
            best_min = num.empty? ? sc.min : num.min
          end
        end
      end
      [best, best_min]
    end

    # Bố cục tờ nhóm, tính TRƯỚC khi chụp hình (để biết số trang):
    #  :mot = hình + bảng kê chung 1 tờ; hình 3D nằm dưới bảng kê nếu bảng ngắn, không thì vào vùng hình
    #  :hai = tờ hình riêng (cả khổ giấy) + tờ bảng kê riêng (kèm hình 3D và tổng hợp vật liệu)
    #  tự động: 1 tờ nếu bảng kê vừa 1 tờ và hình trên tờ chung vẫn to ít nhất 80% so với tờ hình riêng
    def layout_for(asm)
      views = Settings.views
      return { mode: :mot, classic: true, slots: {} } unless views.size == 1 && Settings.split_views
      dir, up = ViewTools.direction(asm, views.first)
      cat_of = {}
      asm.parts.each { |p| cat_of[p] = Collector.category_of(p, asm) }
      listed = asm.rows.flat_map(&:parts)
      keys = CAT_ORDER.select { |k| asm.rows.any? { |r| cat_of[r.rep] == k } }
      keys = [:all] if keys.size <= 1
      ext = {}
      keys.each do |k|
        ctx = CAT_CONTEXT[k]
        sh = ctx ? listed.select { |p| ctx.include?(cat_of[p]) } : listed
        pts = sh.flat_map(&:world_corners)
        pts = asm.world_corners if pts.empty?
        ext[k] = ViewTools.projected_extent(pts, dir, up)
      end
      # nhóm chỉ có 1 tấm: hình 3D trùng hình chính -> bỏ (đỡ 1 lần chụp)
      with3d = Settings.view3d_on && asm.parts.size > 1
      if with3d
        d3, u3 = ViewTools.direction(asm, view3d_name(views.first))
        ext[:v3d] = ViewTools.projected_extent(asm.world_corners, d3, u3)
      end
      area_h = CY1 - 10.0
      # --- 1 trang ---
      nb = [asm.rows.size, MAIN_ROWS].min + 2
      bom_y1 = CY1
      y3 = 15.5 + nb * BOM_RH + 5.0
      if with3d && CY1 - y3 >= MIN_3D_H
        s1, m1 = arrange(keys, ext, 10.0, 10.0, LEFT_W, area_h)
        s1 = s1.merge(v3d: [RIGHT_X, y3.round(1), RIGHT_W, (CY1 - y3).round(1)])
        bom_y1 = 15.5 + nb * BOM_RH
      else
        s1, m1 = arrange(with3d ? [:v3d] + keys : keys, ext, 10.0, 10.0, LEFT_W, area_h)
      end
      # --- 2 trang ---
      s2, m2 = arrange(with3d ? [:v3d] + keys : keys, ext, 10.0, 10.0, CX1 - 10.0, area_h)
      mode =
        case Settings.page_layout
        when 'mot' then :mot
        when 'hai' then :hai
        else asm.rows.size <= AUTO_MAX_ROWS && m1 >= 0.8 * m2 ? :mot : :hai
        end
      lay = mode == :mot ? { slots: s1, bom_y1: bom_y1 } : { slots: s2, bom_y1: CY1 }
      lay.merge(mode: mode, keys: keys, ratio: m2 > 0 ? (m1 / m2).round(2) : 0.0)
    end

    # Bố cục đã tính của nhóm (tính 1 lần); lỗi thì về kiểu cũ 1 trang
    def layout_of(asm)
      asm.layout ||= begin
        layout_for(asm)
      rescue StandardError => e
        Log.error(e, "bố cục tờ #{asm.name}")
        { mode: :mot, classic: true, slots: {} }
      end
    end

    # Mỗi dòng: [row, điểm trỏ chính, bị_che?, các điểm có thể trỏ]. Các điểm rải khắp mặt tấm
    # để lúc đặt số chỉ dẫn chọn được điểm phía ngoài, không dồn các chấm vào tâm hình.
    # X-ray: mọi tấm đều thấy -> dùng cả lưới điểm (không cần bắn tia).
    def entries_for(model, asm, rows, d)
      if Settings.xray
        return rows.map { |r| c = r.candidate_points(d); [r, c.first, false, c] }
      end
      bb = Geom::BoundingBox.new
      asm.world_corners.each { |p| bb.add(p) }
      back = bb.diagonal.to_f * 2.0 + 1000.0
      rev = d.reverse
      rows.map do |r|
        vis = visible_candidates(model, r, d, rev, back)
        if vis.empty?
          a = r.anchor_point(d)
          [r, a, true, [a]]
        else
          [r, vis.first, false, vis]
        end
      end
    end

    # Đủ chừng này điểm nhìn thấy trên tấm gần nhất thì không bắn tia tấm giống hệt thứ 2 nữa
    VIS_ENOUGH = 8

    # Các điểm NHÌN THẤY trên mặt tấm (bắn tia từ phía người nhìn); rỗng = tấm bị che hoàn toàn.
    # Dòng có nhiều tấm giống nhau: xét tấm GẦN người nhìn nhất trước; tấm thứ 2 chỉ bắn tia khi
    # tấm đầu bị che nhiều (trước đây luôn bắn 2 x 27 tia cho mọi dòng có >= 2 tấm).
    def visible_candidates(model, row, d, rev, back)
      out = []
      parts = row.parts
      if parts.size > 1
        parts = parts.min_by(2) { |p| c = p.world_center; c.x * d.x + c.y * d.y + c.z * d.z }
      end
      parts.each_with_index do |p, i|
        break if i > 0 && out.size >= VIS_ENOUGH
        p.face_grid(d, 0.9).each do |pt|
          hit = ray(model, [pt.offset(rev, back), d])
          out << hit[0] if hit && (hit[1] || []).include?(p.instance)
        end
      end
      out
    end

    def build_category_views(model, view, asm, add)
      lay = layout_of(asm)
      vname = Settings.views.first
      dir, up = ViewTools.direction(asm, vname)
      d = dir.normalize
      cat_of = {}
      asm.parts.each { |p| cat_of[p] = Collector.category_of(p, asm) }
      row_cat = {}
      asm.rows.each { |r| row_cat[r] = cat_of[r.rep] }
      listed = asm.rows.flat_map(&:parts)
      keys = lay[:keys] || begin
        ks = CAT_ORDER.select { |k| asm.rows.any? { |r| row_cat[r] == k } }
        ks.size <= 1 ? [:all] : ks
      end
      # Đánh số lần lượt theo từng hình (khung -> cánh -> ngăn kéo -> bên trong), trong hình theo ID
      if Settings.number_mode == 'khung'
        n = 0
        keys.each do |key|
          list = key == :all ? asm.rows : asm.rows.select { |r| row_cat[r] == key }
          list.each { |r| r.no = (n += 1) }
        end
        asm.rows.sort_by!(&:no)
      end
      # ô của từng hình đã tính sẵn trong bố cục tờ (layout_for)
      slots = keys.map { |k| lay[:slots][k] }
      info = []
      keys.each_with_index do |key, i|
        ctx = CAT_CONTEXT[key]
        # chỉ hiện tấm CÓ TRONG BẢNG KÊ và đúng loại của hình -> hình và bảng luôn khớp
        shown = ctx ? listed.select { |p| ctx.include?(cat_of[p]) } : listed
        shown_inst = shown.map(&:instance)
        hide = (asm.parts.map(&:instance).uniq - shown_inst).reject(&:hidden?)
        hide.each { |e| e.hidden = true }
        begin
          rows = key == :all ? asm.rows : asm.rows.select { |r| row_cat[r] == key }
          entries = entries_for(model, asm, rows, d)
          corners = shown.flat_map(&:world_corners)
          corners = asm.world_corners if corners.empty?
          slot = slots[i]
          fit_for(view, corners, dir, up, slot, 1.3)
          name = scene_name(asm, "c_#{key}")
          cap = add.call(name, slot, corners, entries.map { |en| en[3] || [en[1]] })
          label = key == :all ? "#{VIEW_LABELS[vname]} – #{asm.name}" : "#{i + 1} · #{CAT_LABEL[key]} – #{asm.name}"
          info << { key: key, scene: name, slot: slot, entries: entries, label: label, cap: cap,
                    corners: cap ? nil : corners }
        ensure
          hide.each { |e| e.hidden = false if e.valid? }
        end
      end
      v3 = build_3d_view(model, view, asm, add, lay, dir, up)
      Log.write("  #{asm.name}: #{info.map { |v| "#{v[:key]}=#{v[:entries].size}" }.join(', ')}" \
                "#{v3 ? ', 3D' : ''} | bố cục #{lay[:mode] == :hai ? '2 trang' : '1 trang'} (tỉ lệ hình #{lay[:ratio]})")
      asm.vis = { views: info, extra: [], v3d: v3 }
    end

    # Hướng nhìn của hình 3D: chéo góc (như các hình tách) hoặc mặt trước (thấy cánh)
    def view3d_name(vname)
      Settings.view3d_dir == 'front' ? 'front' : vname
    end

    # Hình 3D tổng thể của nhóm: đủ mọi tấm (cả cánh, hộc kéo), màu vật liệu thật, trong suốt theo
    # cài đặt X-ray, không số chỉ dẫn
    def build_3d_view(model, view, asm, add, lay, _dir, _up)
      slot = lay[:slots] && lay[:slots][:v3d]
      return nil unless slot
      dir, up = ViewTools.direction(asm, view3d_name(Settings.views.first))
      name = scene_name(asm, 'c_3d')
      cap = nil
      plan = begin
        dim_plan(asm)
      rescue StandardError => e
        Log.error(e, "kích thước hình 3D #{asm.name}")
        nil
      end
      begin
        ViewTools.set_xray(model, Settings.xray)
        ViewTools.set_render_mode(model, Settings.view3d == 'trang' ? 1 : 2)
        fit_for(view, asm.world_corners, dir, up, slot, 1.08)
        cap = add.call(name, slot, asm.world_corners, plan ? plan[:pts] : [], true)
      rescue StandardError => e
        Log.error(e, "hình 3D #{asm.name}")
        return nil
      ensure
        ViewTools.set_render_mode(model, Settings.white_style ? 1 : 2)
        ViewTools.set_xray(model, Settings.xray)
      end
      { key: :v3d, scene: name, slot: slot, entries: [], label: "HÌNH 3D – #{asm.name}", cap: cap, dims: plan }
    end

    # ---------- Kích thước trên hình 3D ----------
    # Trục của nhóm, trực chuẩn: x = ngang mặt trước, y = sâu (trước -> sau), z = thẳng đứng
    def dim_axes(asm)
      _x, y, z = ViewTools.axes(asm)
      z = z.normalize
      y = y - ViewTools.vscale(z, y.dot(z))
      y = y.length > 1e-9 ? y.normalize : z.axes[1]
      [y.cross(z).normalize, y, z]
    end

    # Các cụm tách rời trong nhóm (tấm cách nhau > tol, vd 2 bộ cánh đặt xa nhau):
    # [[[x0, x1], [y0, y1], [z0, z1]], ...] theo trục nhóm (inch)
    def clusters_of(asm, ax, tol = 50.0 / 25.4)
      boxes = asm.parts.map do |p|
        cs = p.world_corners
        ax.map do |a|
          vals = cs.map { |q| q.x * a.x + q.y * a.y + q.z * a.z }
          [vals.min, vals.max]
        end
      end
      n = boxes.size
      parent = (0...n).to_a
      find = lambda do |i|
        i = parent[i] while parent[i] != i
        i
      end
      n.times do |i|
        ((i + 1)...n).each do |j|
          near = (0..2).all? { |k| boxes[i][k][0] - tol <= boxes[j][k][1] && boxes[j][k][0] - tol <= boxes[i][k][1] }
          next unless near
          ri = find.call(i)
          rj = find.call(j)
          parent[ri] = rj if ri != rj
        end
      end
      (0...n).group_by { |i| find.call(i) }.values.map do |g|
        (0..2).map { |k| [g.map { |i| boxes[i][k][0] }.min, g.map { |i| boxes[i][k][1] }.max] }
      end
    end

    # Kích thước của hình 3D: MỖI CỤM tách rời có kích thước riêng – dài (trên mép trên), cao (cạnh
    # phải), sâu (dưới cạnh trái, chỉ khi là hộp sâu >= 150 mm). Bỏ qua cụm nhỏ (tay nắm, phụ kiện...).
    # Trả về { pts: [điểm 3D cần chiếu lên giấy], dims: [{a:, b:, off: [trục, dấu], val:}], probe: [o, x, y, z] }
    def dim_plan(asm)
      ax = dim_axes(asm)
      cl = clusters_of(asm, ax)
      return nil if cl.empty?
      size = ->(c) { c.map { |lo, hi| hi - lo }.max }
      big = cl.map { |c| size.call(c) }.max
      cl = cl.select { |c| size.call(c) >= [150.0 / 25.4, 0.12 * big].max }.sort_by { |c| -size.call(c) }.first(4)
      return nil if cl.empty?
      pts = []
      idx = {}
      pt = lambda do |xv, yv, zv|
        idx[[xv, yv, zv]] ||= begin
          v = ViewTools.vsum(ViewTools.vscale(ax[0], xv), ViewTools.vscale(ax[1], yv), ViewTools.vscale(ax[2], zv))
          pts << Geom::Point3d.new(v.x, v.y, v.z)
          pts.size - 1
        end
      end
      # mỗi kích thước có vài chỗ đặt, chỗ đầu không vừa ô hình (vd góc khối là khoảng trống dưới
      # mặt bàn) thì thử chỗ sau
      dims = []
      min_len = 1.0 / 25.4
      cl.each do |(x0, x1), (y0, y1), (z0, z1)|
        if x1 - x0 > min_len # dài: trên mép trên phía sau / dưới mép dưới phía trước
          dims << { val: x1 - x0, alts: [{ a: pt.call(x0, y1, z1), b: pt.call(x1, y1, z1), off: [:z, 1.0] },
                                         { a: pt.call(x0, y0, z0), b: pt.call(x1, y0, z0), off: [:z, -1.0] }] }
        end
        if z1 - z0 > min_len # cao: cạnh đứng trước-phải / trước-trái
          dims << { val: z1 - z0, alts: [{ a: pt.call(x1, y0, z0), b: pt.call(x1, y0, z1), off: [:x, 1.0] },
                                         { a: pt.call(x0, y0, z0), b: pt.call(x0, y0, z1), off: [:x, -1.0] }] }
        end
        if y1 - y0 >= 150.0 / 25.4 # sâu (chỉ tủ dạng hộp): mép trên phải (đẩy ra phải, luôn ở ngoài hình) /
          # mép dưới trái (đẩy xuống) / mép trên trái (đẩy lên – dễ đè mặt nóc, để cuối)
          dims << { val: y1 - y0, alts: [{ a: pt.call(x1, y0, z1), b: pt.call(x1, y1, z1), off: [:x, 1.0] },
                                         { a: pt.call(x0, y0, z0), b: pt.call(x0, y1, z0), off: [:z, -1.0] },
                                         { a: pt.call(x0, y0, z1), b: pt.call(x0, y1, z1), off: [:z, 1.0] }] }
        end
      end
      (x0, _x1), (y0, _y1), (z0, _z1) = cl.first
      len = 1000.0 / 25.4
      probe = [pt.call(x0, y0, z0), pt.call(x0 + len, y0, z0), pt.call(x0, y0 + len, z0), pt.call(x0, y0, z0 + len)]
      { pts: pts, dims: dims, probe: probe }
    end

    DIM_OFF = 6.0 # mm: khoảng cách đường kích thước tới cạnh tủ

    # Vẽ kích thước lên hình 3D đã đặt trên giấy. Điểm giấy lấy từ ảnh đã chụp (cap[:paper])
    # hoặc hỏi viewport LayOut (cách cũ).
    def draw_dims(doc, layer, page, vp, v3, cap, slot = nil)
      Prof.time(:dims) { draw_dims_raw(doc, layer, page, vp, v3, cap, slot) }
    end

    def draw_dims_raw(doc, layer, page, vp, v3, cap, slot = nil)
      plan = v3 && v3[:dims]
      return unless plan && !plan[:dims].empty?
      # vùng được phép vẽ (inch): trong ô hình, chừa 1 mm – kích thước không bao giờ tràn sang hình khác
      clip = slot ? [mm(slot[0] + 1.0), mm(slot[1] + 1.0), mm(slot[0] + slot[2] - 1.0), mm(slot[1] + slot[3] - 1.0)] : nil
      pp = if cap && cap[:paper] && !cap[:paper].empty?
             cap[:paper]
           elsif vp && vp.respond_to?(:model_to_paper_point)
             plan[:pts].map { |q| p = paper_pt(vp, q); p ? [p.x.to_f, p.y.to_f] : nil }
           end
      return unless pp
      o, ix, iy, iz = plan[:probe].map { |i| pp[i] }
      return unless o && ix && iy && iz
      unit = lambda do |p|
        dx = p[0] - o[0]
        dy = p[1] - o[1]
        l = Math.hypot(dx, dy)
        l > 1e-9 ? [dx / l, dy / l] : nil
      end
      axes = { x: unit.call(ix), y: unit.call(iy), z: unit.call(iz) }
      col = color([0, 0, 0])
      skipped = 0
      plan[:dims].each do |dm|
        label = SheetHtml.fmt((dm[:val] * 25.4).round(1))
        tried = false
        done = (dm[:alts] || [dm]).any? do |al|
          a = pp[al[:a]]
          b = pp[al[:b]]
          u = axes[al[:off][0]]
          next false unless a && b && u
          # cạnh nhìn thẳng vào (vd chiều sâu ở hình mặt trước) -> không ghi
          next false if Math.hypot(b[0] - a[0], b[1] - a[1]) < mm(2.0)
          tried = true
          u = [u[0] * al[:off][1], u[1] * al[:off][1]]
          dim_line(doc, layer, page, a, b, u, label, col, clip)
        end
        skipped += 1 if tried && !done
      end
      Log.write("  #{v3[:label]}: bỏ #{skipped} kích thước tràn ra ngoài ô hình") if skipped > 0
    rescue StandardError => e
      Log.error(e, 'vẽ kích thước hình 3D')
    end

    # 1 kích thước trên giấy (inch): a, b = 2 đầu cạnh đo; u = hướng đẩy ra ngoài (vector đơn vị).
    # clip = [x0, y0, x1, y1]: nếu kích thước (đường + chữ) ra ngoài vùng này thì KHÔNG vẽ, trả về false.
    def dim_line(doc, layer, page, a, b, u, label, col, clip = nil)
      off = mm(DIM_OFF)
      gap = mm(1.0)
      over = mm(1.5)
      a2 = [a[0] + u[0] * off, a[1] + u[1] * off]
      b2 = [b[0] + u[0] * off, b[1] + u[1] * off]
      vx = b2[0] - a2[0]
      vy = b2[1] - a2[1]
      vl = Math.hypot(vx, vy)
      return false if vl < 1e-9
      v = [vx / vl, vy / vl]
      # chữ nằm ngang, đặt phía ngoài đường kích thước, không đè lên đường
      fs = 8.0
      hw = mm(text_w(label, fs, true) / 2.0 + 0.6)
      hh = mm(fs * 0.3528 / 2.0 + 0.6)
      n = [-v[1], v[0]]
      n = [-n[0], -n[1]] if n[0] * u[0] + n[1] * u[1] < 0
      need = hw * n[0].abs + hh * n[1].abs + mm(0.5)
      tx = (a2[0] + b2[0]) / 2.0 + n[0] * need
      ty = (a2[1] + b2[1]) / 2.0 + n[1] * need
      ends = [[a2[0] + u[0] * over, a2[1] + u[1] * over], [b2[0] + u[0] * over, b2[1] + u[1] * over]]
      if clip
        pts = [a2, b2] + ends + [[tx - hw, ty - hh], [tx + hw, ty + hh]]
        return false unless pts.all? { |p| p[0] >= clip[0] && p[0] <= clip[2] && p[1] >= clip[1] && p[1] <= clip[3] }
      end
      # đường gióng: cách cạnh 1 mm, vượt quá đường kích thước 1,5 mm
      [[a, a2], [b, b2]].each do |p, q|
        line(doc, layer, page, p[0] + u[0] * gap, p[1] + u[1] * gap, q[0] + u[0] * over, q[1] + u[1] * over, col, 0.15)
      end
      line(doc, layer, page, a2[0], a2[1], b2[0], b2[1], col, 0.25)
      al = [mm(2.2), vl * 0.3].min
      arrow(doc, layer, page, a2, [-v[0], -v[1]], al, al * 0.45, col)
      arrow(doc, layer, page, b2, v, al, al * 0.45, col)
      text_in(doc, layer, page, label, tx, ty, fs, true)
      true
    end

    # Mũi tên đặc (tam giác) tại tip, hướng dir (inch)
    def arrow(doc, layer, page, tip, dir, len, wid, col)
      bx = tip[0] - dir[0] * len
      by = tip[1] - dir[1] * len
      nx = -dir[1] * wid / 2.0
      ny = dir[0] * wid / 2.0
      pth = Layout::Path.new(Geom::Point2d.new(tip[0], tip[1]), Geom::Point2d.new(bx + nx, by + ny))
      pth.append_point(Geom::Point2d.new(bx - nx, by - ny))
      pth.close if pth.respond_to?(:close)
      doc.add_entity(pth, layer, page)
      st = pth.style
      st.solid_filled = true
      st.fill_color = col
      st.stroke_color = col
      st.stroke_width = 0.1 * 72.0 / 25.4
      pth.style = st
    rescue StandardError
      nil
    end

    # Kiểu cũ: hình đầu có số chỉ dẫn + các hình chiếu thêm (front, top...)
    def build_classic_views(model, view, asm, views, sl, add)
      dir, up = ViewTools.direction(asm, views.first)
      d = dir.normalize
      entries = entries_for(model, asm, asm.rows, d)
      info = []
      extra = []
      views.each_with_index do |v, k|
        dv, uv = ViewTools.direction(asm, v)
        fit_for(view, asm.world_corners, dv, uv, sl[k], k.zero? ? 1.3 : 1.15)
        name = scene_name(asm, v)
        if k.zero?
          cap = add.call(name, sl[k], asm.world_corners, entries.map { |en| en[3] || [en[1]] })
          info << { key: :main, scene: name, slot: sl[k], entries: entries, cap: cap,
                    corners: cap ? nil : asm.world_corners, label: "#{VIEW_LABELS[v]} – #{asm.name}" }
        else
          cap = add.call(name, sl[k], asm.world_corners, [])
          extra << { scene: name, slot: sl[k], label: VIEW_LABELS[v], cap: cap }
        end
      end
      asm.vis = { views: info, extra: extra }
    end

    # Lưới an toàn: nếu vì lý do nào đó scene tạm còn sót lại thì xóa đi
    def cleanup_leftovers(model)
      left = model.pages.to_a.select { |p| p.name.start_with?(PREFIX + '_') }
      return if left.empty?
      model.start_operation('HP Bản vẽ – dọn scene tạm', true)
      left.each { |p| model.pages.erase(p) }
      model.commit_operation
    rescue StandardError
      nil
    end

    # ---------- Tiện ích vẽ LayOut ----------
    def style_text(ent, size, bold = false)
      st = ent.style
      st.font_size = size
      st.text_bold = bold if st.respond_to?(:text_bold=)
      begin
        ent.apply_style(st, 0, ent.plain_text.length)
      rescue StandardError
        ent.style = st
      end
    rescue StandardError
      nil
    end

    # LayOut không cho tạo chữ rỗng -> bỏ qua chuỗi trống
    def text(doc, layer, page, str, x, y, size = 8.0, anchor = nil, bold = false)
      return nil if str.to_s.strip.empty?
      anchor ||= Layout::FormattedText::ANCHOR_TYPE_TOP_LEFT
      t = Layout::FormattedText.new(str.to_s, pt2(x, y), anchor)
      doc.add_entity(t, layer, page)
      style_text(t, size, bold)
      t
    end

    # text tại tọa độ inch (dùng cho nhãn tính theo giấy)
    def text_in(doc, layer, page, str, x, y, size, bold = false)
      return nil if str.to_s.strip.empty?
      t =Layout::FormattedText.new(str.to_s, Geom::Point2d.new(x, y), Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER)
      doc.add_entity(t, layer, page)
      style_text(t, size, bold)
      t
    end

    def apply_shape_style(ent, stroke_mm, fill, stroke_color = nil)
      st = ent.style
      st.stroke_width = stroke_mm * 72.0 / 25.4
      st.stroke_color = stroke_color if stroke_color
      if fill
        st.solid_filled = true
        st.fill_color = fill
      else
        st.solid_filled = false
      end
      ent.style = st
    rescue StandardError
      nil
    end

    def rect(doc, layer, page, x, y, w, h, stroke_mm = 0.25, fill = nil, stroke_color = nil)
      r = Layout::Rectangle.new(bounds(x, y, w, h))
      doc.add_entity(r, layer, page)
      apply_shape_style(r, stroke_mm, fill, stroke_color)
      r
    end

    def rect_in(doc, layer, page, x, y, w, h, stroke_mm, fill, stroke_color)
      r = Layout::Rectangle.new(Geom::Bounds2d.new(x, y, w, h))
      doc.add_entity(r, layer, page)
      apply_shape_style(r, stroke_mm, fill, stroke_color)
      r
    end

    # tọa độ inch. Đường dài ~0 (vd nhãn tên nhóm nằm đè đúng lên điểm nó trỏ) -> bỏ qua: LayOut báo lỗi
    # "length ... must be non-zero" làm hỏng cả trang; đường ngắn hơn 0,05 mm vốn không nhìn thấy.
    def line(doc, layer, page, x1, y1, x2, y2, col = nil, width_mm = nil)
      return nil if Math.hypot(x2 - x1, y2 - y1) < 0.002
      l = Layout::Path.new(Geom::Point2d.new(x1, y1), Geom::Point2d.new(x2, y2))
      doc.add_entity(l, layer, page)
      if col || width_mm
        begin
          st = l.style
          st.stroke_color = col if col
          st.stroke_width = width_mm * 72.0 / 25.4 if width_mm
          l.style = st
        rescue StandardError
          nil
        end
      end
      l
    end

    def line_mm(doc, layer, page, x1, y1, x2, y2, width_mm = nil)
      line(doc, layer, page, mm(x1), mm(y1), mm(x2), mm(y2), nil, width_mm)
    end

    def ellipse(doc, layer, page, cx, cy, r, fill, stroke = nil)
      e = Layout::Ellipse.new(Geom::Bounds2d.new(cx - r, cy - r, 2 * r, 2 * r))
      doc.add_entity(e, layer, page)
      begin
        st = e.style
        st.solid_filled = true
        st.fill_color = fill
        st.stroke_color = stroke if stroke
        e.style = st
      rescue StandardError
        nil
      end
      e
    end

    def page_frame(doc, layer, page)
      rect(doc, layer, page, 5.0, 5.0, PAGE_W_MM - 10.0, PAGE_H_MM - 10.0, 0.6)
    end

    def viewport(doc, layer, page, skp, scene, slot)
      x, y, w, h = slot
      vp = Layout::SketchUpModel.new(skp, bounds(x, y, w, h))
      idx = vp.scenes.index(scene)
      vp.current_scene = idx if idx
      # Raster ở độ phân giải in cao giữ được viền ngoài đậm của SketchUp -> sắc nét nhất.
      # Chỉ dùng Hybrid (vector) khi người dùng chọn "Vector – nét mảnh đều".
      vector = !Settings.fast_mode
      begin
        vp.render_mode = vector ? Layout::SketchUpModel::HYBRID_RENDER : Layout::SketchUpModel::RASTER_RENDER
      rescue StandardError
        nil
      end
      begin
        vp.line_weight = Settings.white_style ? 0.7 : 0.6 if vp.respond_to?(:line_weight=)
      rescue StandardError
        nil
      end
      begin
        vp.display_background = false # nền giấy trắng
      rescue StandardError
        nil
      end
      doc.add_entity(vp, layer, page)
      # Không render ở đây: lệnh xuất PDF sẽ render 1 lần ở độ phân giải in (tránh render 2 lần)
      rect(doc, layer, page, x, y, w, h, 0.3)
      vp
    end

    # Đổi điểm 3D -> tọa độ giấy. Nếu LayOut cần render trước mới tính được thì render 1 lần rồi thử lại.
    def paper_pt(vp, pt)
      vp.model_to_paper_point(pt)
    rescue StandardError
      begin
        vp.render if vp.respond_to?(:render)
        vp.model_to_paper_point(pt)
      rescue StandardError
        nil
      end
    end

    # Bảng đơn giản: rows[0] là tiêu đề. Trả về chiều cao (mm).
    def simple_table(doc, layer, page, x, y, widths, rows, rh = 5.0, fs = 7.0, centers = [])
      n = rows.size
      tbl = Layout::Table.new(bounds(x, y, widths.sum, rh * n), n, widths.size)
      begin
        widths.each_with_index { |wd, i| tbl.get_column(i).width = mm(wd) }
      rescue StandardError
        nil
      end
      rows.each_with_index do |row, ri|
        row.each_with_index do |val, ci|
          next if val.to_s.empty?
          anchor = ri.zero? || centers.include?(ci) ? Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER : Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT
          ft = Layout::FormattedText.new(val.to_s, Geom::Point2d.new(0, 0), anchor)
          style_text(ft, fs, ri.zero?)
          begin
            tbl[ri, ci].data = ft
          rescue StandardError
            nil
          end
        end
      end
      doc.add_entity(tbl, layer, page)
      rect(doc, layer, page, x, y, widths.sum, rh * n, 0.5)
      line_mm(doc, layer, page, x, y + rh, x + widths.sum, y + rh, 0.4)
      rh * n
    end

    # ---------- Khung tên: 1 dải ngang suốt chân trang ----------
    # cells: [[nhãn, giá trị, bề rộng (mm), chữ to?], ...]; nhãn nhỏ phía trên, giá trị đậm phía dưới,
    # giá trị dài tự thu nhỏ cỡ chữ cho vừa ô
    def title_strip(doc, layer, page, cells)
      Prof.time(:strip) { title_strip_raw(doc, layer, page, cells) }
    end

    def title_strip_raw(doc, layer, page, cells)
      x0 = 5.0
      w = PAGE_W_MM - 10.0
      y = TS_Y
      h = TS_H
      rect(doc, layer, page, x0, y, w, h, 0.6)
      k = w / cells.sum { |c| c[2] }
      x = x0
      cells.each_with_index do |(label, value, cw, big), i|
        cw *= k
        line_mm(doc, layer, page, x, y, x, y + h, 0.3) if i > 0
        text(doc, layer, page, label, x + 1.5, y + 1.0, 6.0)
        fs = big ? 11.5 : 9.5
        fs -= 0.5 while fs > 6.0 && text_w(value, fs, true) > cw - 4.0
        # khung chữ cố định đủ rộng/cao: chữ to không bị cắt (khung tự sinh theo cỡ chữ mặc định quá nhỏ)
        text_box(doc, layer, page, value, x + 1.5, y + 6.0, cw - 2.5, h - 6.5, fs, true)
        x += cw
      end
    end

    def text_box(doc, layer, page, str, x, y, w, h, size, bold = false)
      return nil if str.to_s.strip.empty?
      t = Layout::FormattedText.new(str.to_s, bounds(x, y, w, h))
      doc.add_entity(t, layer, page)
      style_text(t, size, bold)
      t
    rescue StandardError
      text(doc, layer, page, str, x, y, [size, 9.5].min, nil, bold)
    end

    def strip_cells(kind, project, name_label, name, size_txt, count_label, count_txt, code, sheet, total)
      [
        ['LOẠI BẢN VẼ', kind, 40.0, false],
        ['DỰ ÁN', project, 80.0, true],
        [name_label, name, 66.0, true],
        ['KÍCH THƯỚC (R × S × C)', size_txt, 62.0, false],
        [count_label, count_txt, 40.0, false],
        ['MÃ BV', code, 26.0, false],
        ['TỜ', "#{sheet}/#{total}", 22.0, false],
        ['NGÀY', Time.now.strftime('%d/%m/%Y'), 30.0, false],
        ['THIẾT KẾ', Settings.designer, 44.0, false]
      ]
    end

    def size_text(s)
      "#{SheetHtml.fmt s[0]} × #{SheetHtml.fmt s[1]} × #{SheetHtml.fmt s[2]} mm"
    end

    # Khung tên của các tờ thuộc 1 nhóm (tờ hình, tờ bảng kê, bảng kê tiếp)
    def sheet_strip(doc, layer, page, model, asm, pg, total, kind)
      title_strip(doc, layer, page,
                  strip_cells(kind, model.title.to_s, 'TÊN NHÓM', asm.name, size_text(asm.overall_size),
                              'SỐ CHI TIẾT', "#{asm.rows.size} loại / #{asm.part_count} tấm",
                              format('LR-%02d', asm.index), pg[:no], total))
    end

    # ---------- Số chỉ dẫn trên tờ nhóm ----------
    # entries: [[row, điểm 3D, bị_che?]] -> [placed, r] (tọa độ giấy, inch)
    # cap: ảnh đã chụp (điểm giấy tính sẵn lúc chụp); không có cap thì hỏi viewport LayOut
    def place_balloons(vp, entries, slot, cap = nil, corners = nil)
      Prof.time(:balloons_calc) { place_balloons_raw(vp, entries, slot, cap, corners) }
    end

    def place_balloons_raw(vp, entries, slot, cap = nil, corners = nil)
      x, y, w, h = slot.map { |v| mm(v) }
      segs, hulls = cap ? [cap[:segs] || [], cap[:hulls] || []] : paper_segments(vp, corners)
      # vùng chồng hình chỉ gây nhầm khi nhìn xuyên (X-ray); hình thường thì tấm khuất không hiện,
      # và điểm trỏ đã được bắn tia xác nhận là nhìn thấy
      hulls = [] unless Settings.xray
      # mỗi dòng: các điểm có thể trỏ trên giấy (inch)
      sets =
        if cap
          paper = cap[:paper] || []
          entries.each_with_index.map do |(r, _pt, hid, _c), i|
            list = paper[i]
            list = [list] if list && list.first.is_a?(Numeric)
            list = (list || []).compact
            list.empty? ? nil : { row: r, hidden: hid, cands: list }
          end.compact
        else
          return [[], 0] unless vp.respond_to?(:model_to_paper_point)
          entries.map do |r, pt, hid, cands|
            list = (cands || [pt]).first(12).map { |q| p = paper_pt(vp, q); p ? [p.x.to_f, p.y.to_f] : nil }.compact
            list.empty? ? nil : { row: r, hidden: hid, cands: list }
          end.compact
        end
      return [[], 0] if sets.empty?
      inset = mm(5.5)
      ViewTools.smart_balloons(sets, x + inset, y + mm(10), x + w - inset, y + h - inset, mm(3.2), segs, hulls)
    end

    def draw_balloons(doc, layer, page, placed, rr)
      Prof.time(:balloons_draw) { draw_balloons_raw(doc, layer, page, placed, rr) }
    end

    def draw_balloons_raw(doc, layer, page, placed, rr)
      blue = color(BLUE)
      white = color([255, 255, 255])
      placed.each do |b|
        ex, ey = ViewTools.leader_end(b, rr)
        line(doc, layer, page, b[:x], b[:y], ex, ey, blue)
        # điểm trỏ: chấm đặc = nhìn thấy; chấm rỗng = nằm khuất phía sau
        ellipse(doc, layer, page, b[:x], b[:y], rr * (b[:hidden] ? 0.28 : 0.2), b[:hidden] ? white : blue, blue)
        ellipse(doc, layer, page, b[:bx], b[:by], rr, white, blue)
        text_in(doc, layer, page, b[:row].no.to_s, b[:bx], b[:by], [rr * 72 * 1.1, 5.0].max.round(1), true)
      end
    end

    def default_entries(asm)
      dir, = ViewTools.direction(asm, Settings.views.first)
      d = dir.normalize
      asm.rows.map { |r| a = r.anchor_point(d); [r, a, false, [a]] }
    end

    # ---------- Nhãn tên nhóm trên trang tổng thể ----------
    def label_text(i, asm)
      Settings.label_style == 'plain' ? "nhóm #{i}" : "#{i} · #{asm.name}"
    end

    def group_labels(doc, layer, page, vp, pj, slot)
      cap = pj[:ov_cap]
      return false unless cap || vp.respond_to?(:model_to_paper_point)
      ov = pj[:overview]
      dir, = ViewTools.direction(ov, overview_view_of(pj))
      d = dir.normalize
      x, y, w, h = slot.map { |v| mm(v) }
      texts = pj[:assemblies].each_with_index.map { |a, i| label_text(i + 1, a) }
      lw = mm([[texts.map(&:length).max * 1.75 + 6.0, 18.0].max, 46.0].min)
      lh = mm(6.0)
      anchors = pj[:assemblies].each_with_index.map do |a, i|
        # trỏ vào điểm nhìn thấy trên tấm lớn nhất phía trước của CHÍNH nhóm đó
        if cap
          pp = (cap[:paper] || [])[i]
          next(pp ? { i: i, x: pp[0].to_f, y: pp[1].to_f } : nil)
        end
        target = (pj[:ov_targets] && pj[:ov_targets][i]) || overview_fallback(a, d)
        pp = paper_pt(vp, target)
        pp ? { i: i, x: pp.x.to_f, y: pp.y.to_f } : nil
      end.compact
      return false if anchors.empty?
      placed, = ViewTools.perimeter_balloons(anchors, x + lw / 2 + mm(3), y + mm(12) + lh / 2,
                                             x + w - lw / 2 - mm(3), y + h - lh / 2 - mm(3), lw / 2.4)
      blue = color(BLUE)
      fill = color([230, 241, 251])
      placed.each do |b|
        dx = b[:x] - b[:bx]
        dy = b[:y] - b[:by]
        s = [dx.abs > 1e-9 ? (lw / 2) / dx.abs : 1e9, dy.abs > 1e-9 ? (lh / 2) / dy.abs : 1e9].min
        s = [s, 1.0].min
        line(doc, layer, page, b[:x], b[:y], b[:bx] + dx * s, b[:by] + dy * s, blue, 0.3)
        ellipse(doc, layer, page, b[:x], b[:y], mm(0.8), blue)
        rect_in(doc, layer, page, b[:bx] - lw / 2, b[:by] - lh / 2, lw, lh, 0.3, fill, blue)
        text_in(doc, layer, page, texts[b[:i]], b[:bx], b[:by], 8.0, true)
      end
      true
    end

    # ---------- Bảng kê chi tiết (TCVN / ISO 7573) ----------
    PL_HEAD1 = ['Vị trí', 'ID', 'Tên chi tiết', 'Nhóm', 'SL', 'Vật liệu', 'Quy cách (mm)', '', '', 'Ghi chú'].freeze
    PL_HEAD2 = ['', '', '', '', '', '', 'Dài', 'Rộng', 'Dày', ''].freeze
    PL_FLEX = { 2 => 0.65, 9 => 0.35 }.freeze # chỗ thừa chia cho cột Tên chi tiết và Ghi chú
    # bề rộng tối thiểu theo tiêu đề (mm) – tiêu đề không xuống dòng
    PL_HEAD_MIN = ['Vị trí', 'ID', 'Tên chi tiết', 'Nhóm', 'SL', 'Vật liệu', 'Dài', 'Rộng', 'Dày', 'Ghi chú'].freeze

    # Ước lượng bề rộng chữ (mm) theo cỡ chữ pt, tính riêng từng loại ký tự (đơn vị em):
    # chữ HOA rộng hơn chữ thường nhiều (trước đây tính chung -> "BẾP DƯỚI" bị xuống dòng)
    def char_em(c)
      case c
      when ' ' then 0.28
      when /[0-9]/ then 0.56
      when /[.,:;'|!ilIjtf()\[\]]/ then 0.3
      when /[mwMW]/ then 0.85
      when /\p{Lu}/ then 0.70
      else 0.55
      end
    end

    # Bề rộng chữ (đơn vị em) chỉ phụ thuộc chuỗi -> nhớ lại. Trước đây mỗi lần thu nhỏ cỡ chữ
    # (0,25 pt / lần, tới ~20 lần cho 1 bảng kê) lại tính lại từng ký tự của cả bảng bằng regex.
    def text_em(str)
      @em_cache ||= {}
      @em_cache[str] ||= str.each_char.sum { |c| (@char_cache ||= {})[c] ||= char_em(c) }
    end

    def reset_text_cache
      @em_cache = {}
    end

    def text_w(str, fs, bold = false)
      text_em(str.to_s) * fs * 0.3528 * (bold ? 1.08 : 1.0)
    end

    # Tính bề rộng cột vừa nội dung; trả về nil nếu không vừa tổng bề rộng
    def fit_widths(body, fs, total)
      pad = 2.4
      widths = PL_HEAD_MIN.each_with_index.map do |h, ci|
        cells = body.map { |row| row[ci] }
        [text_w(h, fs, true), *cells.map { |c| text_w(c, fs, ci.zero? || ci == 1) }].max + pad
      end
      # "Quy cách (mm)" phủ 3 cột Dài/Rộng/Dày
      need = text_w('Quy cách (mm)', fs, true) + pad
      span = widths[6] + widths[7] + widths[8]
      if span < need
        add = (need - span) / 3.0
        (6..8).each { |i| widths[i] += add }
      end
      sum = widths.sum
      return nil if sum > total
      extra = total - sum
      PL_FLEX.each { |ci, k| widths[ci] += extra * k }
      widths
    end

    def bom_cells(r)
      [r.no.to_s, r.id.to_s.empty? ? '?' : r.id.to_s, r.name.to_s, r.group_name.to_s, r.qty.to_s, r.mat_code.to_s,
       SheetHtml.fmt(r.dims[0]), SheetHtml.fmt(r.dims[1]), SheetHtml.fmt(r.dims[2]), '']
    end

    # fit_rows: tính cỡ chữ / bề rộng cột theo danh sách này (2 bảng song song dùng chung -> cột thẳng hàng);
    # rh_fix: chiều cao dòng cố định (2 bảng song song cao dòng bằng nhau)
    def bom(doc, layer, page, rows, x0, y0, y1, total_w = RIGHT_W, fit_rows = nil, rh_fix = nil)
      return if rows.empty?
      Prof.time(:bom) { bom_raw(doc, layer, page, rows, x0, y0, y1, total_w, fit_rows, rh_fix) }
    end

    def bom_raw(doc, layer, page, rows, x0, y0, y1, total_w, fit_rows, rh_fix)
      up = Settings.bom_bottom_up
      n = rows.size + 2
      rh = rh_fix || [[(y1 - y0) / n, 7.5].min, 3.6].max
      fs = [[rh * 1.35, 10.0].min, 5.5].max
      th = rh * n
      ty = up ? y1 - th : y0
      list = up ? rows.reverse : rows
      body = list.map { |r| bom_cells(r) }
      fit_body = fit_rows ? fit_rows.map { |r| bom_cells(r) } : body
      widths = fit_widths(fit_body, fs, total_w)
      while widths.nil? && fs > 4.5
        fs -= 0.25
        widths = fit_widths(fit_body, fs, total_w)
      end
      widths ||= Array.new(10, total_w / 10.0)
      data = up ? body + [PL_HEAD1, PL_HEAD2] : [PL_HEAD1, PL_HEAD2] + body
      h1 = up ? n - 2 : 0

      tbl = Layout::Table.new(bounds(x0, ty, widths.sum, th), n, widths.size)
      begin
        widths.each_with_index { |wd, i| tbl.get_column(i).width = mm(wd) }
      rescue StandardError
        nil
      end
      data.each_with_index do |row, ri|
        is_head = ri == h1 || ri == h1 + 1
        row.each_with_index do |val, ci|
          next if val.to_s.empty?
          anchor = is_head || [0, 1, 4, 6, 7, 8].include?(ci) ? Layout::FormattedText::ANCHOR_TYPE_CENTER_CENTER : Layout::FormattedText::ANCHOR_TYPE_CENTER_LEFT
          ft = Layout::FormattedText.new(val.to_s, Geom::Point2d.new(0, 0), anchor)
          style_text(ft, fs, is_head || ci.zero? || ci == 1)
          begin
            tbl[ri, ci].data = ft
          rescue StandardError
            nil
          end
        end
      end
      begin
        [0, 1, 2, 3, 4, 5, 9].each { |c| tbl.merge(h1, c, h1 + 1, c) }
        tbl.merge(h1, 6, h1, 8)
      rescue StandardError
        nil
      end
      doc.add_entity(tbl, layer, page)

      rect(doc, layer, page, x0, ty, widths.sum, th, 0.5)
      sep = up ? ty + rh * (n - 2) : ty + rh * 2
      rect(doc, layer, page, x0, up ? sep : ty, widths.sum, rh * 2, 0.5)
      # nét đậm mỗi 5 dòng
      last_no = rows.map(&:no).max
      list.each_index do |i|
        no = list[i].no
        next unless (no % 5).zero? && no != last_no
        yy = up ? ty + rh * i : ty + rh * (i + 3)
        line_mm(doc, layer, page, x0, yy, x0 + widths.sum, yy, 0.35)
      end
      th
    end

    # ---------- Các loại trang ----------
    # sheet_nos: số tờ của từng nhóm (theo thứ tự nhóm)
    def draw_overview(doc, layer, page, model, skp, pj, pg, total, sheet_nos)
      ov = pj[:overview]
      vlabel = overview_view_of(pj) == 'front' ? 'HÌNH CHIẾU ĐỨNG TỔNG THỂ' : 'HÌNH TRỤC ĐO TỔNG THỂ'
      vp = place_view(doc, layer, page, skp, { scene: overview_scene(ov), slot: OV_SLOT, cap: pj[:ov_cap] })
      text(doc, layer, page, "#{vlabel} – #{ov.name}", OV_SLOT[0] + 2.0, OV_SLOT[1] + 1.5, 8.5, nil, true)
      ok = group_labels(doc, layer, page, vp, pj, OV_SLOT)

      text(doc, layer, page, 'GHI CHÚ NHÓM', RIGHT_X, 10.0, 9.0, nil, true)
      rows = [['Số', 'Tên nhóm', 'R × S × C (mm)', 'CT', 'Tờ']]
      pj[:assemblies].each_with_index do |a, i|
        s = a.overall_size
        name = Settings.label_style == 'plain' ? "nhóm #{i + 1} – #{a.name}" : a.name
        rows << [i + 1, name, "#{SheetHtml.fmt s[0]}×#{SheetHtml.fmt s[1]}×#{SheetHtml.fmt s[2]}", a.part_count, sheet_nos[i]]
      end
      n_avail = 120.0 / [rows.size, 1].max
      rh = [[n_avail, 5.5].min, 3.8].max
      th = simple_table(doc, layer, page, RIGHT_X, 15.0, [10.0, 58.0, 44.0, 14.0, 16.0], rows, rh, rh >= 4.5 ? 7.5 : 6.5, [0, 3, 4])

      my = 15.0 + th + 6.0
      text(doc, layer, page, 'TỔNG HỢP VẬT LIỆU', RIGHT_X, my, 9.0, nil, true)
      mats = [['Mã vật liệu', 'Dày (mm)', 'Số tấm', 'm²']]
      Bom.material_summary(pj[:assemblies]).each do |code, s|
        mats << [code, s[:thick].sort.map { |t| SheetHtml.fmt t }.join(', '), s[:qty], format('%.2f', s[:area])]
      end
      room = CY1 - (my + 5.0)
      mrh = [[room / [mats.size, 1].max, 5.0].min, 3.6].max
      simple_table(doc, layer, page, RIGHT_X, my + 5.0, [52.0, 40.0, 22.0, 28.0], mats, mrh, mrh >= 4.5 ? 7.0 : 6.0, [2, 3])

      parts = pj[:assemblies].sum(&:part_count)
      title_strip(doc, layer, page,
                  strip_cells('BẢN VẼ TỔNG THỂ', model.title.to_s, 'GROUP', ov.name, size_text(ov.overall_size),
                              'SỐ NHÓM', "#{pj[:assemblies].size} nhóm / #{parts} tấm",
                              format('TT-%02d', ov.index), pg[:no], total))
      ok
    end

    def draw_sheet(doc, layer, page, model, skp, asm, pg, total, views, sl)
      lay = layout_of(asm)
      vis = asm.vis || {
        views: [{ key: :main, scene: scene_name(asm, views.first), slot: OV_SLOT.dup,
                  entries: default_entries(asm), label: "#{VIEW_LABELS[views.first]} – #{asm.name}" }],
        extra: []
      }
      # mỗi hình: viewport + tiêu đề + tính vị trí số; đánh số nối tiếp giữa các hình
      groups = []
      all = []
      vis[:views].each do |v|
        vp = place_view(doc, layer, page, skp, v)
        text(doc, layer, page, v[:label], v[:slot][0] + 2.0, v[:slot][1] + 1.5, 8.5, nil, true)
        placed, r = place_balloons(vp, v[:entries], v[:slot], v[:cap], v[:corners])
        off = all.size
        placed.each { |b| b[:slot] += off }
        all.concat(placed)
        groups << [placed, r]
      end
      (vis[:extra] || []).each do |v|
        place_view(doc, layer, page, skp, v)
        text(doc, layer, page, v[:label], v[:slot][0] + 2.0, v[:slot][1] + 1.5, 8.0, nil, true)
      end
      if (v3 = vis[:v3d])
        vp3 = place_view(doc, layer, page, skp, v3)
        text(doc, layer, page, v3[:label], v3[:slot][0] + 2.0, v3[:slot][1] + 1.5, 8.5, nil, true)
        draw_dims(doc, layer, page, vp3, v3, v3[:cap], v3[:slot])
      end
      Bom.renumber(asm, all)
      groups.each { |placed, r| draw_balloons(doc, layer, page, placed, r) unless placed.empty? }
      ok = !all.empty?
      rows = asm.rows
      # bố cục 2 trang: tờ này chỉ có hình, bảng kê nằm ở tờ ngay sau
      unless lay[:mode] == :hai
        text(doc, layer, page, 'BẢNG KÊ CHI TIẾT', RIGHT_X, 10.0, 9.5, nil, true)
        if rows.size > MAIN_ROWS
          text(doc, layer, page, format('Vị trí %d–%d: xem tờ "Bảng kê (tiếp)"', MAIN_ROWS + 1, rows.size),
               RIGHT_X + 48.0, 10.5, 7.0)
        end
        bom(doc, layer, page, rows.first(MAIN_ROWS), RIGHT_X, 15.5, lay[:bom_y1] || CY1)
      end
      sheet_strip(doc, layer, page, model, asm, pg, total, 'BẢN VẼ LẮP RÁP')
      ok
    end

    # Tờ bảng kê riêng (bố cục 2 trang): bảng kê bên trái; bên phải hình 3D + tổng hợp vật liệu của nhóm
    def draw_bom_page(doc, layer, page, model, skp, asm, pg, total)
      rows = asm.rows
      text(doc, layer, page, "BẢNG KÊ CHI TIẾT – #{asm.name}", 10.0, 10.0, 9.5, nil, true)
      if rows.size > BOM2_CAP
        text(doc, layer, page, format('Vị trí %d–%d: xem tờ "Bảng kê (tiếp)"', BOM2_CAP + 1, rows.size),
             150.0, 10.5, 7.0)
      end
      list = rows.first(BOM2_CAP)
      if list.size <= BOM2_SPLIT
        bom(doc, layer, page, list, 10.0, 15.5, CY1, BOM2_W)
      else
        # nhiều chi tiết: 2 bảng song song (nửa đầu | nửa sau), cao dòng và cột như nhau -> chữ to hơn
        half = (list.size + 1) / 2
        tw = (BOM2_W - GAP) / 2.0
        rh = [[(CY1 - 15.5) / (half + 2), 7.5].min, 3.6].max
        bom(doc, layer, page, list.first(half), 10.0, 15.5, CY1, tw, list, rh)
        bom(doc, layer, page, list.drop(half), 10.0 + tw + GAP, 15.5, CY1, tw, list, rh)
      end
      rx = 10.0 + BOM2_W + 6.0
      rw = CX1 - rx
      y = 10.0
      v3 = asm.vis && asm.vis[:v3d]
      if v3
        slot = [rx, y, rw, 120.0]
        rc = recap(v3[:cap], slot)
        vp3 = place_view(doc, layer, page, skp, v3.merge(slot: slot, cap: rc))
        text(doc, layer, page, 'HÌNH 3D', rx + 2.0, y + 1.5, 8.5, nil, true)
        draw_dims(doc, layer, page, vp3, v3, rc, slot)
        y += 120.0 + 6.0
      end
      text(doc, layer, page, 'TỔNG HỢP VẬT LIỆU', rx, y, 9.0, nil, true)
      mats = [['Mã vật liệu', 'Dày (mm)', 'Số tấm', 'm²']]
      Bom.material_summary([asm]).each do |code, s|
        mats << [code, s[:thick].sort.map { |t| SheetHtml.fmt t }.join(', '), s[:qty], format('%.2f', s[:area])]
      end
      room = CY1 - (y + 5.0)
      mrh = [[room / [mats.size, 1].max, 6.0].min, 3.6].max
      simple_table(doc, layer, page, rx, y + 5.0, [50.0, 32.0, 22.0, rw - 104.0], mats, mrh,
                   mrh >= 4.5 ? 7.5 : 6.5, [1, 2, 3])
      sheet_strip(doc, layer, page, model, asm, pg, total, 'BẢNG KÊ CHI TIẾT')
    end

    def draw_cont(doc, layer, page, model, asm, pg, total)
      rest = asm.rows.drop(first_cap(layout_of(asm)))
      chunk = rest.each_slice(CONT_ROWS * 2).to_a[pg[:k]] || []
      text(doc, layer, page, format('BẢNG KÊ CHI TIẾT (TIẾP %d) – %s · LR-%02d', pg[:k] + 1, asm.name, asm.index),
           10.0, 9.0, 10.0, nil, true)
      chunk.each_slice(CONT_ROWS).with_index do |col_rows, cj|
        bom(doc, layer, page, col_rows, 10.0 + cj * 205.0, 16.0, CY1, 195.0)
      end
      sheet_strip(doc, layer, page, model, asm, pg, total, 'BẢNG KÊ (TIẾP)')
    end

    # ---------- Xuất ----------
    def temp_dir
      d = Sketchup.respond_to?(:temp_dir) ? Sketchup.temp_dir : (ENV['TEMP'] || ENV['TMP'] || Dir.home)
      File.directory?(d) ? d : Dir.home
    end

    def log_time(label, t0)
      Log.write(format('%-28s %6.1f s', label, Time.now - t0))
    end

    def pid_of(e)
      e.respond_to?(:persistent_id) ? e.persistent_id.to_i : 0
    end

    # Thu thập lại 1 group theo persistent_id (sau khi Undo, tham chiếu Ruby cũ không còn dùng được)
    def recollect(model, pid, pi, orig)
      root = model.find_entity_by_persistent_id(pid)
      raise "Không tìm lại được group \"#{orig[:name]}\"." unless root
      Collector.reset_cache
      pj = Collector.project_for(root, [], Settings.exclude_regex, orig[:overview].index,
                                 orig[:assemblies].first.index)
      unless pj && pj[:assemblies].size == orig[:assemblies].size
        raise "Dữ liệu group \"#{orig[:name]}\" thay đổi khi xuất."
      end
      pj
    end

    def export(model, projects, pdf_path)
      raise 'Cần SketchUp Pro (LayOut API) để xuất PDF.' unless available?
      t_all = Time.now
      reset_text_cache
      views = Settings.views
      sl = slots(views.size)
      pages = plan(projects)
      total = pages.size
      errors = []
      tmp_files = []
      img_dir = nil
      pids = projects.flat_map { |pj| (pj[:roots] || [pj[:overview].instance]).map { |e| pid_of(e) } }
      image_mode = Settings.engine == 'anh' && defined?(Layout::Image)
      # Viewport LayOut: 1 bản sao tạm cho TẤT CẢ group (trước đây mỗi group 1 lần xóa tạm +
      # dọn thư viện + hoàn tác -> với 13.896 định nghĩa mất ~10 s mỗi group)
      shrink = !image_mode && Settings.fast_copy && model.active_path.nil?
      batches = [projects.each_index.to_a]
      Log.write("Cách tạo hình: #{image_mode ? 'ảnh SketchUp' : 'viewport LayOut'}, #{projects.size} group, #{total} tờ")

      # số tờ của từng nhóm cho bảng trên trang tổng thể: "5" hoặc "5–6" (tờ hình + tờ bảng kê...)
      first_no = {}
      last_no = {}
      pages.each do |p|
        next unless p[:ai]
        k = [p[:pi], p[:ai]]
        first_no[k] ||= p[:no]
        last_no[k] = p[:no]
      end
      sheet_no = {}
      first_no.each { |k, f| sheet_no[k] = last_no[k] > f ? "#{f}–#{last_no[k]}" : f.to_s }
      n_two = pages.count { |p| p[:type] == :bom }
      Log.write("Bố cục tờ nhóm: #{Settings.page_layout}; #{n_two} nhóm tách 2 trang (hình + bảng kê)")

      doc = Layout::Document.new
      doc.page_info.width = mm(PAGE_W_MM)
      doc.page_info.height = mm(PAGE_H_MM)
      begin
        doc.page_info.display_resolution = Layout::PageInfo::RESOLUTION_LOW
        # Độ phân giải in theo Cài đặt (mặc định Cao: nét đen sắc)
        doc.page_info.output_resolution = Settings.dpi_high ? Layout::PageInfo::RESOLUTION_HIGH : Layout::PageInfo::RESOLUTION_MEDIUM
      rescue StandardError
        nil
      end
      layer = doc.layers.first
      drawn = 0

      begin
        batches.each_with_index do |idxs, bi|
          t0 = Time.now
          cur = {}
          idxs.each { |pi| cur[pi] = projects[pi] }
          tmp = nil
          if image_mode
            img_dir = File.join(temp_dir, "hpbv_img_#{Process.pid}_#{Time.now.to_i}")
            Dir.mkdir(img_dir) unless File.directory?(img_dir)
            n_img = capture_all(model, idxs.map { |pi| cur[pi] }, views, sl, img_dir)
            log_time("chụp #{n_img} hình", t0)
          else
            Sketchup.status_text = 'HP Bản vẽ: chuẩn bị bản sao tạm...'
            tmp = File.join(temp_dir, "hpbv_#{Process.pid}_#{Time.now.to_i}_#{bi}.skp")
            tmp_files << tmp
            keep = shrink ? idxs.flat_map { |pi| top_roots(cur[pi]) }.uniq : nil
            build_temp_copy(model, idxs.map { |pi| cur[pi] }, views, sl, tmp, keep)
            log_time('chuẩn bị + bản sao tạm', t0)
          end

          t1 = Time.now
          t_draw = Prof.now
          pages.select { |p| idxs.include?(p[:pi]) }.each do |pg|
            drawn += 1
            Sketchup.status_text = "HP Bản vẽ: đang dựng tờ #{drawn}/#{total}..."
            pj = cur[pg[:pi]]
            asm = pg[:ai] ? pj[:assemblies][pg[:ai]] : nil
            lpage = drawn == 1 ? doc.pages.first : doc.pages.add
            name = asm ? asm.name : pj[:name]
            suffix = { bom: ' – bảng kê', cont: ' – bảng kê tiếp' }[pg[:type]].to_s
            begin
              lpage.name = format('%02d %s%s', pg[:no], name, suffix)
            rescue StandardError
              nil
            end
            page_frame(doc, layer, lpage)
            begin
              case pg[:type]
              when :overview
                nos = pj[:assemblies].each_index.map { |ai| sheet_no[[pg[:pi], ai]] }
                draw_overview(doc, layer, lpage, model, tmp, pj, pg, total, nos)
              when :sheet
                draw_sheet(doc, layer, lpage, model, tmp, asm, pg, total, views, sl)
              when :bom
                draw_bom_page(doc, layer, lpage, model, tmp, asm, pg, total)
              else
                draw_cont(doc, layer, lpage, model, asm, pg, total)
              end
            rescue StandardError => e
              errors << "Tờ #{pg[:no]} (#{name}): #{e.message}"
              Log.error(e, "tờ #{pg[:no]}")
              text(doc, layer, lpage, "Không dựng được tờ này: #{e.message}", 20.0, 20.0, 10.0)
            end
          end
          Prof.add(:draw, Prof.now - t_draw)
          log_time("dựng #{drawn} trang", t1)
        end

        t2 = Time.now
        Sketchup.status_text = 'HP Bản vẽ: đang xuất PDF...'
        # thử tùy chọn dạng khóa chuỗi, rồi khóa symbol, cuối cùng xuất mặc định (khác nhau giữa các bản LayOut)
        exported = false
        # Ảnh chụp SketchUp là nét vẽ trên nền trắng: KHÔNG nén JPEG (JPEG làm nhòe nét mảnh,
        # đây là nguyên nhân bản in "hơi mờ"); nén không mất dữ liệu vẫn nhẹ vì nền trắng.
        jpeg = !image_mode
        [{ 'compress_images' => jpeg, 'compress_quality' => 0.85 },
         { compress_images: jpeg, compress_quality: 0.85 }].each do |opts|
          begin
            doc.export(pdf_path, opts)
            exported = true
            break
          rescue ArgumentError, TypeError => e
            Log.write("Tùy chọn xuất PDF không dùng được (#{e.message}), thử cách khác")
          end
        end
        doc.export(pdf_path) unless exported
        Prof.add(:pdf, Time.now - t2)
        log_time('render + ghi PDF', t2)
      ensure
        Sketchup.status_text = ''
        tmp_files.each do |tmp|
          [tmp, tmp.sub(/\.skp\z/i, '.skb'), tmp + '~'].each do |f|
            begin
              File.delete(f) if File.exist?(f)
            rescue StandardError
              nil
            end
          end
        end
        if img_dir && File.directory?(img_dir) && ENV['HPBV_KEEP_IMAGES'].to_s.empty?
          begin
            Dir.glob(File.join(img_dir, '*.png')).each { |f| File.delete(f) }
            Dir.rmdir(img_dir)
          rescue StandardError
            nil
          end
        end
        # ẩn/hiện hoặc xóa tạm có thể làm mất lựa chọn -> chọn lại các group đã xuất
        restore_selection(model, pids) if pids.all? { |x| x > 0 } && model.respond_to?(:find_entity_by_persistent_id)
        Prof.report
        log_time('TỔNG', t_all)
      end
      [total, errors]
    end

    def restore_selection(model, pids)
      ents = pids.map { |id| model.find_entity_by_persistent_id(id) }.compact
      model.selection.clear
      model.selection.add(ents) unless ents.empty?
    rescue StandardError
      nil
    end
  end
end
