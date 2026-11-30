# encoding: UTF-8
module HPBanVe
  VIEW_LABELS = {
    'iso'   => 'HÌNH CHIẾU TRỤC ĐO',
    'iso_r' => 'HÌNH CHIẾU TRỤC ĐO (PHẢI)',
    'front' => 'HÌNH CHIẾU ĐỨNG',
    'back'  => 'HÌNH CHIẾU SAU',
    'left'  => 'HÌNH CHIẾU CẠNH TRÁI',
    'right' => 'HÌNH CHIẾU CẠNH PHẢI',
    'top'   => 'HÌNH CHIẾU BẰNG'
  }.freeze

  module ViewTools
    module_function

    def vscale(v, s)
      Geom::Vector3d.new(v.x * s, v.y * s, v.z * s)
    end

    def vsum(*vs)
      Geom::Vector3d.new(vs.sum(&:x), vs.sum(&:y), vs.sum(&:z))
    end

    def axes(asm)
      # mặt trước đã xác định (theo cánh): trục y hướng vào trong tủ, z thẳng đứng
      if asm.respond_to?(:front) && asm.front
        y = asm.front.reverse
        z = Geom::Vector3d.new(0, 0, 1)
        x = y.cross(z).normalize
        return [x, y, z]
      end
      if Settings.use_group_axes
        t = asm.transformation
        [t.xaxis, t.yaxis, t.zaxis].map { |v| v.length > 0 ? v.normalize : v }
      else
        [Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 1, 0), Geom::Vector3d.new(0, 0, 1)]
      end
    end

    # Trả về [hướng nhìn (mắt -> mục tiêu), vector up]
    def direction(asm, name)
      x, y, z = axes(asm)
      case name
      when 'front' then [y, z]
      when 'back'  then [y.reverse, z]
      when 'left'  then [x, z]
      when 'right' then [x.reverse, z]
      when 'top'   then [z.reverse, y]
      when 'iso_r' then [vsum(x.reverse, y, z.reverse), z]
      else              [vsum(x, y, z.reverse), z] # iso: nhìn từ trước - trái - trên
      end
    end

    # Đặt camera song song (orthographic) bao trọn các điểm, theo tỉ lệ khung aspect = w/h
    def fit_camera(view, pts, dir, up, aspect, margin = 1.12)
      bb = Geom::BoundingBox.new
      pts.each { |p| bb.add(p) }
      c = bb.center
      d = dir.normalize
      right = d.cross(up)
      right = d.axes[0] if right.length < 1e-9
      right = right.normalize
      upv = right.cross(d).normalize
      xs = pts.map { |p| (p - c).dot(right) }
      ys = pts.map { |p| (p - c).dot(upv) }
      cx = (xs.min + xs.max) / 2.0
      cy = (ys.min + ys.max) / 2.0
      w = xs.max - xs.min
      h = ys.max - ys.min
      target = c + vscale(right, cx) + vscale(upv, cy)
      dist = bb.diagonal.to_f * 3.0 + 100.0
      eye = target - vscale(d, dist)
      cam = Sketchup::Camera.new(eye, target, upv)
      cam.perspective = false
      cam.height = [[h, w / aspect].max * margin, 1.0].max
      view.camera = cam
      cam
    end

    # Tỉ lệ rộng/cao của khối khi nhìn theo hướng dir
    def projected_aspect(pts, dir, up)
      d = dir.normalize
      right = d.cross(up)
      right = d.axes[0] if right.length < 1e-9
      right = right.normalize
      upv = right.cross(d).normalize
      o = pts.first
      xs = pts.map { |p| (p - o).dot(right) }
      ys = pts.map { |p| (p - o).dot(upv) }
      h = ys.max - ys.min
      h > 1e-9 ? (xs.max - xs.min) / h : 1.0
    end

    # Khung bao [rộng, cao] (đơn vị model) của khối khi nhìn theo hướng dir – để xếp ô hình theo tỉ lệ vẽ
    def projected_extent(pts, dir, up)
      d = dir.normalize
      right = d.cross(up)
      right = d.axes[0] if right.length < 1e-9
      right = right.normalize
      upv = right.cross(d).normalize
      o = pts.first
      xs = pts.map { |p| (p - o).dot(right) }
      ys = pts.map { |p| (p - o).dot(upv) }
      [[xs.max - xs.min, 1e-3].max, [ys.max - ys.min, 1e-3].max]
    end

    def backup_camera(view)
      c = view.camera
      persp = c.perspective?
      fov = persp ? c.fov : 35.0
      cam = Sketchup::Camera.new(c.eye, c.target, c.up, persp, fov)
      cam.height = c.height unless persp
      cam
    end

    # Ẩn mọi thứ ngoài cụm (anh em ở từng cấp của đường dẫn). Trả về danh sách đã ẩn.
    # Hỗ trợ nhiều đường dẫn (mọi tấm của 1 nhóm): chỉ giữ các thực thể nằm trên đường dẫn.
    def isolate(model, asm)
      Prof.time(:isolate) { isolate_raw(model, asm) }
    end

    def isolate_raw(model, asm)
      keep = {}
      terminal = {}
      asm.keep_paths.each do |p|
        p.each { |e| keep[e] = true }
        terminal[p.last] = true
      end
      hidden = []
      seen = {}
      stack = [[:model, model.entities]]
      until stack.empty?
        key, ents = stack.pop
        next if seen[key]
        seen[key] = true
        ents.each do |e|
          if keep[e]
            if !terminal[e] && Collector.instance?(e)
              stack << [e.definition, e.definition.entities]
            end
          elsif e.respond_to?(:hidden=) && !e.hidden?
            e.hidden = true
            hidden << e
          end
        end
      end
      hidden
    end

    def restore(hidden)
      Prof.time(:isolate) { hidden.each { |e| e.hidden = false if e.valid? } }
    end

    # Tắt các tag bị loại trừ (DIM, NOTE, rãnh CNC...) + tắt trục. Trả về trạng thái để khôi phục.
    def prepare_display(model, fast = false)
      state = { layers: [], ro: {}, sh: {} }
      if true
        # Luôn nền trắng, nét đen, viền ngoài đậm, không bóng/sương mù.
        # Kiểu "tấm trắng": Hidden Line; kiểu "giữ màu": Shaded theo màu vật liệu.
        ro = model.rendering_options
        keys = ro.keys
        white = Sketchup::Color.new(255, 255, 255)
        black = Sketchup::Color.new(0, 0, 0)
        {
          'RenderMode' => (Settings.white_style ? 1 : 2), 'BackgroundColor' => white, 'ForegroundColor' => black,
          # EdgeColorMode: 0 = theo vật liệu (nét nhạt, mờ!), 1 = tất cả cùng màu (ForegroundColor đen), 2 = theo trục
          'EdgeColorMode' => 1, 'DisplayColorByLayer' => false, 'Texture' => false,
          'DrawGround' => false, 'DrawHorizon' => false, 'DisplayFog' => false,
          'DrawSilhouettes' => true, 'SilhouetteWidth' => 3, 'DrawDepthQue' => false,
          'ExtendLines' => false, 'DrawLineEnds' => false, 'JitterEdges' => false
        }.each do |k, v|
          next unless keys.include?(k)
          state[:ro][k] = ro[k]
          safe_set(ro, k, v)
        end
        # nhớ trạng thái X-ray ban đầu để khôi phục (bật/tắt theo từng scene)
        if keys.include?('ModelTransparency') && !state[:ro].key?('ModelTransparency')
          state[:ro]['ModelTransparency'] = ro['ModelTransparency']
        end
        # tắt bầu trời / mặt đất / đường chân trời (hình chiếu đứng nhìn ngang sẽ thấy nền xám)
        keys.each do |k|
          next unless k =~ /Sky|Ground|Horizon/i
          next unless ro[k] == true
          state[:ro][k] = ro[k] unless state[:ro].key?(k)
          safe_set(ro, k, false)
        end
        fast = false # đã đặt RenderMode ở trên
        begin
          si = model.shadow_info
          state[:sh]['DisplayShadows'] = si['DisplayShadows']
          si['DisplayShadows'] = false
        rescue StandardError
          nil
        end
      end
      if fast
        # Nhanh: tô màu vật liệu (không texture), tắt bóng đổ và sương mù
        ro = model.rendering_options
        keys = ro.keys
        { 'RenderMode' => 2, 'DisplayFog' => false }.each do |k, v|
          next unless keys.include?(k)
          state[:ro][k] = ro[k]
          safe_set(ro, k, v)
        end
        begin
          si = model.shadow_info
          state[:sh]['DisplayShadows'] = si['DisplayShadows']
          si['DisplayShadows'] = false
        rescue StandardError
          nil
        end
      end
      re = Settings.exclude_regex
      layer0 = model.layers[0]
      if re
        model.layers.each do |l|
          next if l == layer0
          next unless l.visible? && l.name =~ re
          l.visible = false
          state[:layers] << l
        end
      end
      ro = model.rendering_options
      keys = ro.keys
      %w[DisplaySketchAxes DisplayInstanceAxes].each do |k|
        next unless keys.include?(k)
        state[:ro][k] = ro[k]
        safe_set(ro, k, false)
      end
      state
    end

    # Từ SketchUp 2024: gán giá trị không hợp lệ sẽ báo ArgumentError -> gán từng cái, lỗi thì bỏ qua.
    # Giá trị không đổi thì KHÔNG gán lại: mỗi lần gán SketchUp báo cho mọi observer (của các plugin
    # khác) và làm mới trạng thái vẽ – trước đây X-ray / RenderMode bị gán lại 2-3 lần cho mỗi nhóm.
    def safe_set(opts, key, val)
      cur = begin
        opts[key]
      rescue StandardError
        :unknown
      end
      return if !cur.nil? && cur == val
      opts[key] = val
    rescue StandardError => e
      Log.write("Bỏ qua thiết lập #{key}=#{val.inspect}: #{e.message}")
    end

    def set_xray(model, on)
      ro = model.rendering_options
      safe_set(ro, 'ModelTransparency', on ? true : false) if ro.keys.include?('ModelTransparency')
    rescue StandardError
      nil
    end

    # 1 = Hidden Line (tấm trắng), 2 = Shaded (màu vật liệu) – dùng khi chụp hình 3D nhóm
    def set_render_mode(model, mode)
      ro = model.rendering_options
      safe_set(ro, 'RenderMode', mode) if ro.keys.include?('RenderMode')
    rescue StandardError
      nil
    end

    def restore_display(model, state)
      state[:layers].each { |l| l.visible = true if l.valid? }
      ro = model.rendering_options
      state[:ro].each { |k, v| safe_set(ro, k, v) }
      begin
        si = model.shadow_info
        (state[:sh] || {}).each { |k, v| safe_set(si, k, v) }
      rescue StandardError
        nil
      end
    end

    # Bố trí số chỉ dẫn (balloon) thành 2 cột trái/phải, tránh chồng lấn.
    # anchors: [{no:, x:, y:}] -> thêm :bx, :by
    def layout_balloons(anchors, top, bottom, left_x, right_x, mid_x, r)
      left, right = anchors.partition { |a| a[:x] < mid_x }
      res = []
      [[left, left_x], [right, right_x]].each do |list, bx|
        next if list.empty?
        list = list.sort_by { |a| a[:y] }
        gap = [r * 2.4, (bottom - top) / list.size.to_f].min
        ys = list.map { |a| a[:y].to_f.clamp(top + r, bottom - r) }
        (1...ys.size).each { |i| ys[i] = [ys[i], ys[i - 1] + gap].max }
        if ys.last > bottom - r
          ys[-1] = bottom - r
          (ys.size - 2).downto(0) { |i| ys[i] = [ys[i], ys[i + 1] - gap].min }
        end
        list.each_with_index { |a, i| res << a.merge(bx: bx, by: ys[i]) }
      end
      res
    end

    def perimeter_point(x0, y0, w, h, t)
      per = 2 * (w + h)
      t %= per
      return [x0 + t, y0] if t < w
      return [x0 + w, y0 + (t - w)] if t < w + h
      return [x0 + w - (t - w - h), y0 + h] if t < 2 * w + h
      [x0, y0 + h - (t - 2 * w - h)]
    end

    # Tham số t trên chu vi của giao điểm tia (tâm -> điểm trỏ) với khung
    def radial_t(a, x0, y0, w, h)
      cx = x0 + w / 2.0
      cy = y0 + h / 2.0
      dx = a[:x] - cx
      dy = a[:y] - cy
      return 0.0 if dx.abs < 1e-9 && dy.abs < 1e-9
      s = [dx.abs > 1e-9 ? (w / 2.0) / dx.abs : 1e18, dy.abs > 1e-9 ? (h / 2.0) / dy.abs : 1e18].min
      qx = cx + dx * s
      qy = cy + dy * s
      eps = 1e-6 * (w + h)
      return qx - x0 if (qy - y0).abs < eps
      return w + (qy - y0) if (qx - (x0 + w)).abs < eps
      return w + h + (x0 + w - qx) if (qy - (y0 + h)).abs < eps
      2 * w + h + (y0 + h - qy)
    end

    # Hồi quy đơn điệu (Pool Adjacent Violators): dãy không giảm gần u nhất
    def pava(u)
      blocks = []
      u.each do |v|
        blocks << [v.to_f, 1]
        while blocks.size > 1 && blocks[-2][0] / blocks[-2][1] > blocks[-1][0] / blocks[-1][1]
          b = blocks.pop
          blocks[-1][0] += b[0]
          blocks[-1][1] += b[1]
        end
      end
      blocks.flat_map { |s, c| Array.new(c, s / c) }
    end

    def seg_cross?(p1, p2, p3, p4)
      cross4?(p1[0], p1[1], p2[0], p2[1], p3[0], p3[1], p4[0], p4[1])
    end

    # Đoạn (x1,y1)-(x2,y2) cắt đoạn (x3,y3)-(x4,y4)? Cùng công thức seg_cross? nhưng không tạo
    # lambda / mảng mới mỗi lần gọi (được gọi hàng chục nghìn lần khi gỡ đường dẫn cắt nhau)
    def cross4?(x1, y1, x2, y2, x3, y3, x4, y4)
      ax = x4 - x3
      ay = y4 - y3
      d1 = ax * (y1 - y3) - ay * (x1 - x3)
      d2 = ax * (y2 - y3) - ay * (x2 - x3)
      return false unless d1 * d2 < 0
      bx = x2 - x1
      by = y2 - y1
      d3 = bx * (y3 - y1) - by * (x3 - x1)
      d4 = bx * (y4 - y1) - by * (x4 - x1)
      d3 * d4 < 0
    end

    # Xếp số chỉ dẫn quanh 4 cạnh khung [x0,y0,x1,y1] (trục y hướng xuống):
    # 1) mỗi số đặt tại giao điểm tia tâm -> điểm trỏ với khung (đường dẫn tỏa ra, ngắn);
    # 2) giãn cách tối thiểu dọc chu vi, giữ đúng thứ tự (PAVA, dịch chuyển ít nhất);
    # 3) gỡ cắt: cặp đường nào cắt nhau thì đổi chỗ số cho nhau (luôn làm tổng độ dài giảm).
    # anchors: [{x:, y:, row:}] -> [placed (thêm :bx, :by, :slot), r]
    def perimeter_balloons(anchors, x0, y0, x1, y1, r0)
      n = anchors.size
      return [[], r0] if n.zero?
      w = x1 - x0
      h = y1 - y0
      per = 2.0 * (w + h)
      r = [r0, per / n / 2.4].min
      gap = [2.5 * r, per / n].min

      items = anchors.map { |a| { a: a, t: radial_t(a, x0, y0, w, h) } }.sort_by { |e| e[:t] }
      # cắt vòng tại khe trống lớn nhất giữa hai vị trí mong muốn
      gi = 0
      gmax = -1.0
      n.times do |i|
        nxt = i + 1 < n ? items[i + 1][:t] : items[0][:t] + per
        if nxt - items[i][:t] > gmax
          gmax = nxt - items[i][:t]
          gi = i
        end
      end
      ord = (1..n).map do |k|
        e = items[(gi + k) % n]
        { a: e[:a], t: e[:t] + ((gi + k) >= n ? per : 0.0) }
      end
      v = pava(ord.each_with_index.map { |e, i| e[:t] - i * gap })
      ord.each_with_index { |e, i| e[:p] = v[i] + i * gap }
      if ord[-1][:p] - ord[0][:p] > per - gap
        st = per / n
        off = ord.each_with_index.sum { |e, i| e[:t] - i * st } / n
        ord.each_with_index { |e, i| e[:p] = off + i * st }
      end
      list = ord.map do |e|
        pp = e[:p] % per
        bx, by = perimeter_point(x0, y0, w, h, pp)
        { a: e[:a], p: pp, bx: bx, by: by }
      end

      # gỡ các đường cắt nhau
      60.times do
        changed = false
        (0...n).each do |i|
          ((i + 1)...n).each do |j|
            li = list[i]
            lj = list[j]
            next unless cross4?(li[:a][:x], li[:a][:y], li[:bx], li[:by], lj[:a][:x], lj[:a][:y], lj[:bx], lj[:by])
            li[:p], lj[:p] = lj[:p], li[:p]
            li[:bx], lj[:bx] = lj[:bx], li[:bx]
            li[:by], lj[:by] = lj[:by], li[:by]
            changed = true
          end
        end
        break unless changed
      end

      slot_of = {}
      list.sort_by { |e| e[:p] }.each_with_index { |e, i| slot_of[e.object_id] = i }
      placed = list.map { |e| e[:a].merge(bx: e[:bx], by: e[:by], slot: slot_of[e.object_id]) }
      [placed, r]
    end

    # Gỡ đường dẫn cắt nhau: cặp nào cắt thì đổi vị trí số (và thứ tự slot) cho nhau.
    # Mỗi lần đổi tổng độ dài đường dẫn giảm nên chắc chắn dừng; giới hạn số vòng cho nhanh.
    def uncross!(placed, rounds = 40)
      n = placed.size
      rounds.times do
        changed = false
        (0...n).each do |i|
          ((i + 1)...n).each do |j|
            a = placed[i]
            b = placed[j]
            next unless cross4?(a[:x], a[:y], a[:bx], a[:by], b[:x], b[:y], b[:bx], b[:by])
            a[:bx], b[:bx] = b[:bx], a[:bx]
            a[:by], b[:by] = b[:by], a[:by]
            a[:slot], b[:slot] = b[:slot], a[:slot]
            changed = true
          end
        end
        break unless changed
      end
      placed
    end

    # Khoảng cách từ điểm p tới đoạn thẳng a-b (toạ độ giấy)
    def point_seg_dist(p, a, b)
      dx = b[0] - a[0]
      dy = b[1] - a[1]
      l2 = dx * dx + dy * dy
      t = l2 > 1e-12 ? ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l2 : 0.0
      t = 0.0 if t < 0.0
      t = 1.0 if t > 1.0
      Math.hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dy))
    end

    # Bao lồi của các điểm 2D (thuật toán chuỗi đơn điệu) – vùng hình của 1 tấm trên giấy
    def convex_hull(pts)
      ps = pts.compact.uniq.sort
      return ps if ps.size <= 2
      cross = ->(o, a, b) { (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]) }
      lower = []
      ps.each do |p|
        lower.pop while lower.size >= 2 && cross.call(lower[-2], lower[-1], p) <= 0
        lower << p
      end
      upper = []
      ps.reverse_each do |p|
        upper.pop while upper.size >= 2 && cross.call(upper[-2], upper[-1], p) <= 0
        upper << p
      end
      lower[0...-1] + upper[0...-1]
    end

    # Điểm p có nằm trong vùng hình (bao lồi) không; bb = [xmin, ymin, xmax, ymax] để loại nhanh
    def in_hull?(p, hull, bb)
      return false if hull.size < 3
      return false if p[0] < bb[0] || p[0] > bb[2] || p[1] < bb[1] || p[1] > bb[3]
      sign = nil
      n = hull.size
      n.times do |i|
        a = hull[i]
        b = hull[(i + 1) % n]
        c = (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0])
        next if c.abs < 1e-12
        s = c > 0
        sign = s if sign.nil?
        return false if s != sign
      end
      true
    end

    # Số tấm KHÁC chồng lên điểm p trên hình (trừ chính tấm chứa điểm đó)
    def overlap_count(p, hulls)
      n = 0
      hulls.each { |h, bb| n += 1 if in_hull?(p, h, bb) }
      n > 0 ? n - 1 : 0
    end

    # "Khoảng trống" quanh 1 điểm = khoảng cách tới đường nét gần nhất trên hình (cạnh của chính
    # tấm và của các tấm khác), tối đa = cap. Nét được chia vào lưới ô cỡ cap -> chỉ xét 9 ô quanh
    # điểm, nên nhanh kể cả khi hình có hàng trăm tấm.
    class Clearance
      def initialize(segs, cap)
        @segs = segs || []
        @cap = cap > 1e-9 ? cap : 1e-9
        @grid = {}
        @segs.each_with_index do |(a, b), i|
          gx0 = ([a[0], b[0]].min / @cap).floor
          gx1 = ([a[0], b[0]].max / @cap).floor
          gy0 = ([a[1], b[1]].min / @cap).floor
          gy1 = ([a[1], b[1]].max / @cap).floor
          next if (gx1 - gx0 + 1) * (gy1 - gy0 + 1) > 20_000
          (gx0..gx1).each { |gx| (gy0..gy1).each { |gy| (@grid[[gx, gy]] ||= []) << i } }
        end
      end

      def at(p)
        gx = (p[0] / @cap).floor
        gy = (p[1] / @cap).floor
        best = @cap
        seen = {}
        (-1..1).each do |ix|
          (-1..1).each do |iy|
            list = @grid[[gx + ix, gy + iy]]
            next unless list
            list.each do |i|
              next if seen[i]
              seen[i] = true
              a, b = @segs[i]
              d = ViewTools.point_seg_dist(p, a, b)
              best = d if d < best
            end
          end
        end
        best
      end
    end

    # Mật độ chấm "dự kiến" quanh từng điểm ứng viên: mỗi dòng (tấm) sẽ có đúng 1 chấm, nên mỗi điểm
    # ứng viên của nó mang 1/n. Chỗ có nhiều tấm nhỏ chỉ đặt được chấm ở đó (thanh chân, len chân...)
    # là chỗ ĐÔNG -> tấm lớn có nhiều chỗ khác nên tránh. Tính bằng lưới ô (ô = cell, xét 3x3 ô) nên nhanh.
    def crowd!(sets, cell)
      cell = 1e-6 if cell < 1e-6
      key = ->(p) { [(p[0] / cell).floor, (p[1] / cell).floor] }
      tot = Hash.new(0.0)
      own = sets.map do |s|
        w = 1.0 / [s[:cands].size, 1].max
        h = Hash.new(0.0)
        s[:cands].each do |p|
          k = key.call(p)
          h[k] += w
          tot[k] += w
        end
        h
      end
      sets.each_with_index do |s, si|
        mine = own[si]
        s[:crowd] = s[:cands].map do |p|
          gx, gy = key.call(p)
          c = 0.0
          (-1..1).each { |ix| (-1..1).each { |iy| k = [gx + ix, gy + iy]; c += tot[k] - mine[k] } }
          c > 0.0 ? c : 0.0
        end
      end
    end

    # Đặt số chỉ dẫn: mỗi tấm có nhiều điểm có thể trỏ (rải trên mặt tấm, đã lọc điểm nhìn thấy).
    # Ưu tiên chấm nằm ở KHOẢNG TRỐNG của mặt tấm (xa mọi đường nét: không đè lên mép, góc hay nét
    # của tấm khác; X-ray: không nằm trong vùng hình của tấm khác) -> nhìn là biết chấm thuộc tấm nào.
    #  Lượt 1: tấm ít chỗ đặt nhất chọn trước; điểm trống + hơi về phía ngoài + cách xa các chấm đã
    #          chọn + tránh chỗ đông; xếp số quanh 4 cạnh theo hướng tỏa ra của các chấm.
    #  Lượt 2: với vị trí số đã có, chọn lại điểm trống nhất, cách xa MỌI chấm khác, không quá xa số;
    #          cuối cùng gỡ các đường cắt nhau.
    # sets: [{row:, hidden:, cands: [[x, y], ...]}] (toạ độ giấy, y hướng xuống); segs: đường nét
    def smart_balloons(sets, x0, y0, x1, y1, r0, segs = [], hulls = [])
      return [[], r0] if sets.empty?
      cx = (x0 + x1) / 2.0
      cy = (y0 + y1) / 2.0
      size = [x1 - x0, y1 - y0].min
      diag = Math.hypot(x1 - x0, y1 - y0)
      dist_c = ->(p) { Math.hypot(p[0] - cx, p[1] - cy) }
      rmax = sets.flat_map { |s| s[:cands] }.map { |p| dist_c.call(p) }.max.to_f
      rmax = 1e-6 if rmax < 1e-6
      d0 = size * 0.09 # khoảng cách mong muốn giữa 2 chấm (~1 cm trên tờ A3)
      d0 = 1e-6 if d0 < 1e-6
      cap = size * 0.04 # trống từ mức này trở lên coi như "đủ thoáng"
      cl = Clearance.new(segs, cap)
      # vùng hình của từng tấm (bao lồi + hộp bao để loại nhanh)
      hb = (hulls || []).reject { |h| h.size < 3 }.map do |h|
        xs = h.map(&:first)
        ys = h.map(&:last)
        [h, [xs.min, ys.min, xs.max, ys.max]]
      end
      # điểm tốt = trống (xa nét) và KHÔNG bị tấm khác chồng lên (X-ray: tấm sau bị tấm trước đè)
      sets.each do |s|
        s[:clear] = s[:cands].map do |p|
          ov = hb.empty? ? 0 : [overlap_count(p, hb), 2].min
          cl.at(p) / cl_cap(cap) - 0.8 * ov
        end
      end
      crowd!(sets, size * 0.065)
      # khoảng cách tới chấm gần nhất (vòng lặp thường: không tạo mảng mới cho mỗi điểm ứng viên)
      dmin = lambda do |p, chosen|
        next d0 * 2 if chosen.empty?
        px = p[0]
        py = p[1]
        best = Float::INFINITY
        chosen.each do |q|
          d = Math.hypot(px - q[0], py - q[1])
          best = d if d < best
        end
        best
      end
      # cách xa chấm khác: thưởng dần tới d0; phạt nặng khi gần hơn ~d0/3 (2 chấm gần như trùng nhau,
      # vd 2 tấm xếp chồng) – mạnh hơn cả phạt "bị tấm khác chồng hình" để 2 chấm luôn tách ra
      near = d0 * 0.35
      spacing = lambda do |d, w|
        w * [d / d0, 1.0].min - [1.0 - d / near, 0.0].max
      end

      # lượt 1: tấm ít chỗ trống nhất (thanh nhỏ, tấm bị che nhiều) chọn trước; tấm lớn nhiều chỗ trống
      # chọn sau, tránh các chấm đã có và chỗ đông -> chấm của tấm lớn ra giữa phần trống của nó
      chosen = []
      order = sets.each_with_index.sort_by do |s, i|
        [s[:clear].count { |c| c >= 0.5 }, s[:clear].max || 0.0, i]
      end.map(&:first)
      order.each do |s|
        i = (0...s[:cands].size).max_by do |k|
          p = s[:cands][k]
          1.0 * s[:clear][k] + 0.3 * dist_c.call(p) / rmax + spacing.call(dmin.call(p, chosen), 0.6) -
            0.2 * [s[:crowd][k], 3.0].min
        end
        s[:a] = s[:cands][i]
        chosen << s[:a]
      end
      anchors = sets.map do |s|
        { row: s[:row], hidden: s[:hidden], x: s[:a][0], y: s[:a][1], cands: s[:cands], clear: s[:clear],
          crowd: s[:crowd] }
      end
      placed, r = perimeter_balloons(anchors, x0, y0, x1, y1, r0)

      # lượt 2: điểm trống, cách xa MỌI chấm khác (vị trí hiện tại), tránh chỗ đông, đường dẫn không quá
      # dài; đường dài xử lý trước
      placed.sort_by { |b| -Math.hypot(b[:x] - b[:bx], b[:y] - b[:by]) }.each do |b|
        others = placed.reject { |o| o.equal?(b) }.map { |o| [o[:x], o[:y]] }
        i = (0...b[:cands].size).max_by do |k|
          p = b[:cands][k]
          1.0 * b[:clear][k] + spacing.call(dmin.call(p, others), 0.5) - 0.15 * [b[:crowd][k], 3.0].min -
            0.6 * Math.hypot(p[0] - b[:bx], p[1] - b[:by]) / diag
        end
        b[:x], b[:y] = b[:cands][i]
      end
      uncross!(placed)
      [placed, r]
    end

    def cl_cap(cap)
      cap > 1e-9 ? cap : 1e-9
    end

    def count_crossings(placed)
      c = 0
      placed.each_with_index do |a, i|
        placed[(i + 1)..-1].each do |b|
          c += 1 if cross4?(a[:x], a[:y], a[:bx], a[:by], b[:x], b[:y], b[:bx], b[:by])
        end
      end
      c
    end

    # Điểm trên viền vòng tròn số, hướng về điểm trỏ
    def leader_end(b, r)
      dx = b[:x] - b[:bx]
      dy = b[:y] - b[:by]
      d = Math.hypot(dx, dy)
      d = 1.0 if d < 1e-9
      [b[:bx] + dx / d * r, b[:by] + dy / d * r]
    end

    def balloon_radius(anchors, top, bottom, mid_x, r)
      left, right = anchors.partition { |a| a[:x] < mid_x }
      n = [left.size, right.size, 1].max
      [r, (bottom - top) / (n * 2.4)].min
    end
  end
end
