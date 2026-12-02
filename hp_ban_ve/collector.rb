# encoding: UTF-8
module HPBanVe
  # Một tấm / chi tiết (lá của cây group)
  class Part
    attr_accessor :instance, :path, :transformation, :id, :id_source, :name,
                  :dims, :material, :mat_code, :mat_color, :tag, :group_name, :id_ok

    def world_center
      instance.definition.bounds.center.transform(transformation)
    end

    # 8 góc khối (toạ độ thế giới) – nhớ lại vì được dùng rất nhiều lần (khung hình, tia, kích thước)
    def world_corners
      @corners ||= begin
        bb = instance.definition.bounds
        (0..7).map { |i| bb.corner(i).transform(transformation) }
      end
    end

    # Điểm trỏ: tâm mặt của tấm hướng về phía người nhìn (dir = hướng nhìn mắt -> vật)
    def anchor_toward(dir)
      bb = instance.definition.bounds
      c = bb.center
      hx = bb.width.to_f / 2.0
      hy = bb.height.to_f / 2.0
      hz = bb.depth.to_f / 2.0
      offs = [[0, 0, 0], [hx, 0, 0], [-hx, 0, 0], [0, hy, 0], [0, -hy, 0], [0, 0, hz], [0, 0, -hz]]
      pts = offs.map { |o| Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation) }
      pts.min_by { |p| p.x * dir.x + p.y * dir.y + p.z * dir.z }
    end

    # Mặt dùng để trỏ: mặt LỚN (vuông góc chiều dày) quay về người nhìn.
    # Nếu tấm gần như song song hướng nhìn (chỉ thấy cạnh) thì dùng mặt cạnh gần nhất.
    # Trả về [trục pháp tuyến (0..2), dấu (+1/-1)]
    def view_face(dir)
      bb = instance.definition.bounds
      ext = [bb.width.to_f, bb.height.to_f, bb.depth.to_f]
      axes = [transformation.xaxis, transformation.yaxis, transformation.zaxis]
      sizes = ext.each_with_index.map { |e, i| e * axes[i].length.to_f }
      thin = sizes.index(sizes.min)
      n = axes[thin]
      if n.length > 1e-9
        n = n.normalize
        facing = n.x * dir.x + n.y * dir.y + n.z * dir.z
        return [thin, facing > 0 ? -1 : 1] if facing.abs >= 0.2
      end
      # chỉ thấy cạnh: mặt cạnh gần người nhìn nhất (trong 2 trục còn lại)
      c = bb.center
      half = ext.map { |e| e / 2.0 }
      best = nil
      bd = nil
      ([0, 1, 2] - [thin]).each do |ax|
        [-1, 1].each do |sg|
          o = [0.0, 0.0, 0.0]
          o[ax] = sg * half[ax]
          wp = Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation)
          dd = wp.x * dir.x + wp.y * dir.y + wp.z * dir.z
          if bd.nil? || dd < bd
            bd = dd
            best = [ax, sg]
          end
        end
      end
      best
    end

    # Điểm trên mặt trỏ: tâm trước, rồi lưới 3x3 lệch dần ra (depth = 1.0 nằm đúng trên mặt,
    # 0.9 = hơi lẫn vào trong tấm để bắn tia chắc chắn trúng tấm này)
    def face_points(dir, depth = 1.0)
      ax, sg = view_face(dir)
      bb = instance.definition.bounds
      c = bb.center
      half = [bb.width.to_f / 2.0, bb.height.to_f / 2.0, bb.depth.to_f / 2.0]
      b1, b2 = [0, 1, 2] - [ax]
      grid = [[0, 0], [-0.2, 0], [0.2, 0], [0, -0.2], [0, 0.2],
              [-0.35, -0.35], [0.35, -0.35], [-0.35, 0.35], [0.35, 0.35]]
      grid.map do |u, v|
        o = [0.0, 0.0, 0.0]
        o[ax] = sg * half[ax] * depth
        o[b1] = u * 2.0 * half[b1]
        o[b2] = v * 2.0 * half[b2]
        Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation)
      end
    end

    # Diện tích mặt lớn nhìn thấy theo hướng dir (mm² quy đổi × độ quay ra người nhìn)
    def facing_area(dir)
      bb = instance.definition.bounds
      ext = [bb.width.to_f, bb.height.to_f, bb.depth.to_f]
      axes = [transformation.xaxis, transformation.yaxis, transformation.zaxis]
      sizes = ext.each_with_index.map { |e, i| e * axes[i].length.to_f }
      thin = sizes.index(sizes.min)
      others = [0, 1, 2] - [thin]
      area = sizes[others[0]] * sizes[others[1]]
      n = axes[thin]
      return 0.0 if n.length < 1e-9
      n = n.normalize
      area * (n.x * dir.x + n.y * dir.y + n.z * dir.z).abs
    rescue StandardError
      0.0
    end

    # Lưới điểm có thể trỏ trên mặt nhìn thấy của tấm: rải dọc trục DÀI (9 điểm) và trục ngắn
    # (3 điểm, tấm mảnh chỉ 1). Tâm đứng đầu, rồi lan dần ra 2 đầu tấm. depth 0.9 = hơi lẫn vào tấm
    # (bắn tia chắc trúng), 1.0 = nằm đúng trên mặt.
    GRID_U = [0.0, -0.2, 0.2, -0.4, 0.4, -0.3, 0.3, -0.1, 0.1].freeze

    def face_grid(dir, depth = 1.0)
      ax, sg = view_face(dir)
      bb = instance.definition.bounds
      c = bb.center
      half = [bb.width.to_f / 2.0, bb.height.to_f / 2.0, bb.depth.to_f / 2.0]
      axv = [transformation.xaxis, transformation.yaxis, transformation.zaxis]
      scaled = half.each_with_index.map { |hh, i| hh * axv[i].length.to_f }
      b1, b2 = [0, 1, 2] - [ax]
      b1, b2 = b2, b1 if scaled[b2] > scaled[b1] # b1 = trục dài
      ratio = scaled[b2] / [scaled[b1], 1e-9].max
      vs = ratio < 0.15 ? [0.0] : [0.0, -0.3, 0.3]
      pts = []
      GRID_U.each do |u|
        vs.each do |v|
          o = [0.0, 0.0, 0.0]
          o[ax] = sg * half[ax] * depth
          o[b1] = u * 2.0 * half[b1]
          o[b2] = v * 2.0 * half[b2]
          pts << Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation)
        end
      end
      pts
    end

    # Điểm trỏ chuẩn: tâm mặt lớn quay về người nhìn
    def face_anchor(dir)
      face_points(dir, 1.0).first
    end

    # (giữ tên cũ) điểm mẫu để bắn tia
    def face_samples(dir)
      face_points(dir, 0.9)
    end

    # cũ – không dùng nữa
    def face_samples_old(dir)
      bb = instance.definition.bounds
      c = bb.center
      half = [bb.width.to_f / 2.0, bb.height.to_f / 2.0, bb.depth.to_f / 2.0]
      best = nil
      bd = nil
      3.times do |ax|
        [-1, 1].each do |sg|
          o = [0.0, 0.0, 0.0]
          o[ax] = sg * half[ax]
          wp = Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation)
          dd = wp.x * dir.x + wp.y * dir.y + wp.z * dir.z
          if bd.nil? || dd < bd
            bd = dd
            best = [ax, sg]
          end
        end
      end
      ax, sg = best
      b1, b2 = [0, 1, 2] - [ax]
      [[0, 0], [-0.35, -0.35], [0.35, -0.35], [-0.35, 0.35], [0.35, 0.35]].map do |u, v|
        o = [0.0, 0.0, 0.0]
        o[ax] = sg * half[ax] * 0.9
        o[b1] = u * 2.0 * half[b1]
        o[b2] = v * 2.0 * half[b2]
        Geom::Point3d.new(c.x + o[0], c.y + o[1], c.z + o[2]).transform(transformation)
      end
    end
  end

  # Một dòng trong bảng chi tiết (gộp các tấm giống nhau)
  class BomRow
    attr_accessor :no, :parts

    def initialize(parts)
      @parts = parts
    end

    def rep;        parts.first;          end
    def id;         rep.id;               end
    def id_source;  rep.id_source;        end
    def name;       rep.name;             end
    def dims;       rep.dims;             end
    def mat_code;   rep.mat_code;         end
    def mat_color;  rep.mat_color;        end
    def tag;        rep.tag;              end
    def group_name; rep.group_name;       end
    def qty;        parts.size;           end
    # Mọi điểm có thể trỏ của dòng này (tối đa 3 tấm giống nhau), nằm đúng trên mặt tấm
    def candidate_points(dir)
      parts.first(3).flat_map { |p| p.face_grid(dir, 1.0) }
    end

    # Với nhiều tấm giống nhau: chọn tấm gần người nhìn nhất
    def anchor_point(dir = nil)
      return rep.world_center unless dir
      parts.map { |p| p.face_anchor(dir) }.min_by { |p| p.x * dir.x + p.y * dir.y + p.z * dir.z }
    end
  end

  # Một cụm = một bản vẽ
  class Assembly
    attr_accessor :index, :instance, :path, :transformation, :name, :parts, :rows, :images, :vis, :front, :layout,
                  :raw_front, :link # link = nhóm lấy theo tên gắn trên tấm (vd HP_LINK3 > group_name)
    attr_writer :keep_paths

    # Các đường dẫn cần giữ hiển thị khi chụp hình (các tấm thuộc nhóm)
    def keep_paths
      @keep_paths || [path]
    end

    def world_corners
      @corners_for = nil unless @corners_n == parts.size
      @corners_n = parts.size
      @corners_for ||= begin
        pts = parts.flat_map(&:world_corners)
        if pts.empty?
          bb = instance.definition.bounds
          pts = (0..7).map { |i| bb.corner(i).transform(transformation) }
        end
        pts
      end
    end

    # Kích thước tổng theo trục cụm [Rộng(x), Sâu(y), Cao(z)] - mm
    def overall_size
      pts = world_corners
      ViewTools.axes(self).map do |a|
        vals = pts.map { |p| Geom::Vector3d.new(p.x, p.y, p.z).dot(a) }
        (vals.max - vals.min).to_mm.round(1)
      end
    end

    # số tấm có trong bảng kê (khớp với bảng)
    def part_count
      rows ? rows.sum(&:qty) : parts.size
    end
  end

  module Collector
    UNNAMED_MIN_PANELS = 3

    # Tên tự sinh: "Group#12", "Group1032#6", "Nhóm#3", "Component#5"...
    AUTO_NAME = /\A(Group|Nhóm|Nhom|Component|Thành phần|Thanh phan)\s*\d*\s*#\d+\z/i

    module_function

    def instance?(e)
      e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
    end

    # Tag hiện? (kể cả thư mục tag) – nhớ theo từng tag trong 1 lần chạy
    def tag_visible?(layer)
      return true unless layer
      @tag_vis ||= {}
      return @tag_vis[layer] if @tag_vis.key?(layer)
      @tag_vis[layer] = begin
        ok = layer.visible?
        f = ok && layer.respond_to?(:folder) ? layer.folder : nil
        while ok && f
          ok = false if f.respond_to?(:visible?) && !f.visible?
          f = f.respond_to?(:folder) ? f.folder : nil
        end
        ok
      end
    end

    def visible_entity?(e)
      !e.hidden? && tag_visible?(e.layer)
    end

    # Tag bị loại trừ (DIM, NOTE, rãnh CNC...) – nhớ theo từng tag
    def excluded?(e, re = Settings.exclude_regex)
      return false unless re
      l = e.layer
      return false unless l
      @tag_excl ||= {}
      return @tag_excl[l] if @tag_excl.key?(l)
      @tag_excl[l] = (l.name =~ re) ? true : false
    end

    def usable_child?(e, re)
      instance?(e) && visible_entity?(e) && !excluded?(e, re)
    end

    # Các group/component con dùng được của 1 định nghĩa – nhớ theo định nghĩa trong 1 lần chạy.
    # Trước đây mỗi lần hỏi (walk, leaf_node?, panel_count, leaf_stats) đều duyệt lại toàn bộ
    # mặt + cạnh của định nghĩa; 1 tấm có thể bị hỏi nhiều lần, component dùng lại nhiều lần càng nhiều.
    def kids_of(defn, re)
      @kids_memo ||= {}
      @kids_memo[defn] ||= defn.entities.select { |e| usable_child?(e, re) }
    end

    def display_name(inst)
      n = inst.name.to_s.strip
      if n.empty?
        dn = inst.definition.name.to_s.strip
        n = dn unless dn =~ AUTO_NAME
      end
      n.empty? ? nil : n
    end

    def natural_key(s)
      s.to_s.scan(/\d+|\D+/).map { |t| t =~ /\A\d+\z/ ? [0, t.to_i, ''] : [1, 0, t.downcase] }
    end

    # ---------- Phân loại chi tiết: :khung / :canh / :keo / :trong ----------
    def category_of(part, asm)
      @cat_cache ||= {}
      key = [part.object_id, asm.path.size]
      return @cat_cache[key] if @cat_cache.key?(key)
      @cat_cache[key] = category_of_raw(part, asm)
    end

    def category_of_raw(part, asm)
      name = part.name.to_s.strip
      base = asm.path.size
      mids = part.path[base...-1] || []
      kg = Settings.regex('cat_keo_group')
      if kg
        mids.each do |g|
          return :keo if display_name(g).to_s =~ kg
        end
      end
      r = Settings.regex('cat_canh')
      return :canh if r && name =~ r
      r = Settings.regex('cat_keo')
      return :keo if r && name =~ r
      r = Settings.regex('cat_khung')
      return :khung if r && name =~ r
      :trong
    end

    # Pháp tuyến theo chiều dày của tấm (trục ngắn nhất), hướng ra xa điểm c
    def outward_normal(part, c)
      bb = part.instance.definition.bounds
      tr = part.transformation
      ext = [bb.width.to_f, bb.height.to_f, bb.depth.to_f]
      axes = [tr.xaxis, tr.yaxis, tr.zaxis]
      sizes = ext.each_with_index.map { |e, i| e * axes[i].length.to_f }
      i = sizes.index(sizes.min)
      n = axes[i]
      return nil if n.length < 1e-9
      n = n.normalize
      v = part.world_center - c
      v.dot(n) < 0 ? n.reverse : n
    end

    # Trang tổng thể: pháp tuyến tấm hướng ra xa tâm của NHÓM chứa tấm (từng tủ), không phải tâm cả group.
    # Bếp chữ L / chữ U: tâm cả group nằm phía trước dãy tủ chính -> mọi cánh bị coi là quay vào trong
    # -> trang tổng thể nhìn từ phía sau (ngược). Tấm nằm gần như qua tâm nhóm (nhóm chỉ toàn tấm phẳng)
    # thì vẫn theo tâm cả group như cũ.
    FRONT_MIN_OFF = 30.0 / 25.4

    def outward_normal_in(part, c, centers)
      cc = centers && centers[part]
      if cc
        n = outward_normal(part, cc)
        return n if n && (part.world_center - cc).dot(n) > FRONT_MIN_OFF
      end
      outward_normal(part, c)
    end

    # Hướng mặt trước theo CỤM TẤM LIỀN NHAU LỚN NHẤT của nhóm (thân tủ chính): cánh quay ra; không có
    # cánh thì ngược hướng tấm hậu – xét theo tâm của chính cụm đó. nil = nhóm liền 1 khối, cụm chính quá
    # nhỏ hoặc không có tấm nào đủ chắc chắn.
    CLUSTER_TOL = 50.0 / 25.4

    def main_cluster_dir(asm)
      groups = part_clusters(asm.parts)
      return nil if groups.size < 2
      main = groups.max_by(&:size)
      return nil if main.size < 3
      bb = Geom::BoundingBox.new
      main.each { |p| p.world_corners.each { |q| bb.add(q) } }
      c = bb.center
      doors = main.select { |p| category_of(p, asm) == :canh }
      hau = main.select { |p| p.name.to_s =~ /\A\s*(tấm\s+)?hậu|\A\s*hau/i }
      [[doors, false], [hau, true]].each do |list, rev|
        sum = Geom::Vector3d.new(0, 0, 0)
        list.each do |p|
          n = outward_normal(p, c)
          next unless n && (p.world_center - c).dot(n) > FRONT_MIN_OFF
          sum += rev ? n.reverse : n
        end
        h = Geom::Vector3d.new(sum.x, sum.y, 0)
        return h.normalize if h.length > 1e-6
      end
      nil
    end

    # Các cụm tấm liền nhau (khối bao chạm nhau, cách nhau <= 50 mm)
    def part_clusters(parts)
      boxes = parts.map do |p|
        cs = p.world_corners
        [cs.map(&:x).minmax, cs.map(&:y).minmax, cs.map(&:z).minmax]
      end
      parent = (0...parts.size).to_a
      find = lambda do |i|
        i = parent[i] while parent[i] != i
        i
      end
      boxes.each_index do |i|
        ((i + 1)...boxes.size).each do |j|
          near = (0..2).all? do |k|
            boxes[i][k][0] - CLUSTER_TOL <= boxes[j][k][1] && boxes[j][k][0] - CLUSTER_TOL <= boxes[i][k][1]
          end
          next unless near
          ri = find.call(i)
          rj = find.call(j)
          parent[ri] = rj if ri != rj
        end
      end
      parts.each_index.group_by { |i| find.call(i) }.values.map { |g| g.map { |i| parts[i] } }
    end

    # { tấm => tâm khối bao của nhóm chứa tấm }; group chỉ có 1 nhóm -> nil (như cũ)
    def group_centers(asms)
      return nil if asms.size < 2
      h = {}
      asms.each do |a|
        bb = Geom::BoundingBox.new
        a.world_corners.each { |p| bb.add(p) }
        cc = bb.center
        a.parts.each { |p| h[p] = cc }
      end
      h
    end

    # Hướng mặt trước (nằm ngang): theo cánh quay ra; không có cánh thì ngược hướng tấm hậu;
    # không có cả hai thì theo mặt trước của group. Sau đó BÁM theo hướng các tấm: chỉ được là 1 trong
    # 4 hướng vuông góc với tấm (cánh quay nhiều phía cộng lại ra hướng chéo -> trục lệch -> kích thước,
    # hình chiếu sai). Tủ đặt xoay chéo trong model vẫn ra đúng trục.
    # centers (chỉ dùng cho trang tổng thể): { tấm => tâm của nhóm chứa tấm }
    def compute_front(asm, centers = nil)
      bb = Geom::BoundingBox.new
      asm.world_corners.each { |p| bb.add(p) }
      c = bb.center
      sum = Geom::Vector3d.new(0, 0, 0)
      doors = asm.parts.select { |p| category_of(p, asm) == :canh }
      if doors.any?
        doors.each do |p|
          n = outward_normal_in(p, c, centers)
          sum += n if n
        end
      else
        hau = asm.parts.select { |p| p.name.to_s =~ /\A\s*(tấm\s+)?hậu|\A\s*hau/i }
        hau.each do |p|
          n = outward_normal_in(p, c, centers)
          sum += n.reverse if n
        end
      end
      h = Geom::Vector3d.new(sum.x, sum.y, 0)
      # tờ nhóm có tấm đặt xa thân tủ: tâm cả nhóm rơi ra ngoài thân tủ -> có thể bị ngược. Hướng theo
      # thân tủ chính NGƯỢC hẳn hướng vừa tính thì lấy hướng thân tủ (cùng hướng / vuông góc: giữ nguyên)
      if centers.nil? && h.length > 1e-6
        alt = main_cluster_dir(asm)
        h = alt if alt && alt.x * h.x + alt.y * h.y < 0
      end
      yaw = panel_yaw(asm)
      if h.length <= 1e-6
        return asm.front = nil unless yaw # không đủ dữ liệu: giữ cách cũ (trục group / trục model)
        g = Settings.use_group_axes && asm.transformation ? asm.transformation.yaxis.reverse : Geom::Vector3d.new(0, -1, 0)
        h = Geom::Vector3d.new(g.x, g.y, 0)
        h = Geom::Vector3d.new(0, -1, 0) if h.length <= 1e-6
      end
      asm.raw_front = h.normalize
      asm.front = yaw ? snap_dir(asm.raw_front, yaw) : asm.raw_front
    rescue StandardError
      asm.front = nil
    end

    # Góc xoay (quanh trục đứng) của lưới tấm, mod 90°: trung bình các trục nằm ngang của mọi tấm
    # (tấm đứng và tấm nằm đều có trục ngang song song cạnh tủ). nil = không xác định được.
    def panel_yaw(asm)
      cs = 0.0
      sn = 0.0
      asm.parts.each do |p|
        t = p.transformation
        [t.xaxis, t.yaxis, t.zaxis].each do |v|
          next if v.length < 1e-9
          v = v.normalize
          hz = Math.hypot(v.x, v.y)
          next if hz < 0.5 # trục gần thẳng đứng
          a = Math.atan2(v.y, v.x) * 4.0
          cs += Math.cos(a) * hz
          sn += Math.sin(a) * hz
        end
      end
      Math.hypot(cs, sn) < 1e-6 ? nil : Math.atan2(sn, cs) / 4.0
    end

    # Hướng gần v nhất trong 4 hướng của lưới tấm
    def snap_dir(v, yaw)
      (0..3).map { |k| a = yaw + k * Math::PI / 2.0; Geom::Vector3d.new(Math.cos(a), Math.sin(a), 0) }
            .max_by { |u| u.x * v.x + u.y * v.y }
    end

    # ---------- Dự án: mỗi group được chọn -> các nhóm (bản vẽ) ----------
    # Trả về [{ name:, overview: Assembly (cả group), assemblies: [Assembly của từng nhóm] }]
    def reset_cache
      @kids_memo = {}
      @link_memo = {}
      @face_cache = {}
      @face_count = {}
      @tag_vis = {}
      @tag_excl = {}
      @attr_map = {}
      @id_cache = {}
      @cat_cache = {}
      @pc_memo = {}
      @cand_memo = {}
      @skipped = []
    end

    # Nhóm bị bỏ qua lần thu thập gần nhất (không có tấm nào có ID)
    def skipped
      @skipped || []
    end

    def projects(model)
      reset_cache # quét lại mỗi lần chạy lệnh (dữ liệu luôn mới)
      re = Settings.exclude_regex
      # bỏ các thực thể trên tag bị loại trừ (nhãn HP_NHAN, kích thước...) khi chọn tất cả (Ctrl+A)
      sel = model.selection.select { |e| instance?(e) && !excluded?(e, re) }
      base = sel.empty? ? model.active_entities.select { |e| usable_child?(e, re) } : sel
      # group được chọn nhưng đang ẩn / nằm trên tag tắt (chọn qua Outliner): SketchUp không vẽ -> tờ trắng.
      # Bỏ qua và báo lại (Ctrl+A vốn chỉ chọn đồ đang hiện nên thường không gặp)
      off = base.reject { |e| visible_entity?(e) }
      unless off.empty?
        @skipped.concat(off.map { |e| "#{display_name(e) || raw_name(e)} (đang ẩn / tag tắt)" })
        base -= off
      end
      prefix = model.active_path || []
      # theo tên; trùng tên (vd 3 group "BẾP TRÊN") thì theo vị trí trái -> phải -> thứ tự tờ luôn cố định
      roots = base.each_with_index.sort_by do |r, i|
        c = r.bounds.center
        [natural_key(display_name(r) || 'zzz'), c.x.to_f.round(1), c.y.to_f.round(1), c.z.to_f.round(1), i]
      end.map(&:first)
      out = []
      roots.each do |root|
        pj = project_for(root, prefix, re, out.size + 1, 1)
        out << pj if pj
      end
      out = merge_links(out, prefix)
      out = merge_singles(out, prefix)
      # đánh lại số thứ tự group (TT-..) và số bản vẽ nhóm (LR-..) sau khi gộp
      idx = 0
      out.each_with_index do |pj, i|
        pj[:overview].index = i + 1
        pj[:assemblies].each { |a| a.index = (idx += 1) }
      end
      out
    end

    # Nhóm gắn trên tấm nằm rải ở nhiều group được chọn (vd 15 tấm "PT DIỀM", mỗi tấm là 1 group riêng ở
    # ngoài cùng; hay "PN LAM": 6 tấm trong vách + 10 tấm rời): gộp lại thành 1 bản vẽ duy nhất, đặt ngay
    # sau group đầu tiên có nhóm đó. Group gốc chỉ còn các nhóm khác (hết nhóm thì bỏ).
    def merge_links(list, prefix)
      where = {}
      list.each do |pj|
        pj[:assemblies].each { |a| (where[a.name] ||= []) << pj if a.link }
      end
      multi = where.select { |_, pjs| pjs.uniq.size > 1 }
      return sort_projects(list) if multi.empty?
      out = []
      emitted = {}
      list.each do |pj|
        moved = pj[:assemblies].select { |a| a.link && multi.key?(a.name) }
        rest = pj[:assemblies] - moved
        unless rest.empty?
          unless moved.empty?
            pj[:assemblies] = rest
            pj[:overview].parts = rest.flat_map(&:parts)
            compute_front(pj[:overview], group_centers(rest))
          end
          out << pj
        end
        moved.each do |a|
          next if emitted[a.name]
          emitted[a.name] = true
          asms = multi[a.name].uniq.flat_map { |q| q[:assemblies_all].select { |b| b.link && b.name == a.name } }
          out << link_project(a.name, asms, prefix)
        end
      end
      sort_projects(out)
    end

    # Thứ tự tờ: theo tên (như cách sắp group được chọn); bản vẽ theo tên nhóm trên tấm xếp theo tên
    # nhóm đó. Trùng tên thì giữ thứ tự cũ (vị trí trái -> phải). Không có nhóm trên tấm: thứ tự không đổi.
    def sort_projects(list)
      list.each_with_index.sort_by { |pj, i| [natural_key(pj[:sort] || pj[:name]), i] }.map(&:first)
    end

    def link_project(name, asms, prefix)
      parts = asms.flat_map(&:parts)
      first = asms.first
      a = Assembly.new
      a.index = 1
      a.instance = first.instance
      a.path = first.path
      a.transformation = first.transformation
      a.name = name
      a.link = true
      a.parts = parts
      a.keep_paths = parts.map(&:path)
      Bom.number(a)
      roots = parts.map { |p| p.path[prefix.size] }.uniq
      ov = Assembly.new
      ov.index = 1
      ov.instance = roots.first
      ov.path = prefix + [roots.first]
      ov.transformation = roots.first.transformation
      ov.name = name
      ov.parts = parts
      ov.rows = []
      compute_front(a)
      compute_front(ov)
      { name: name, overview: ov, assemblies: [a], assemblies_all: [a], roots: roots,
        tops: parts.map { |p| p.path.first }.uniq, sort: name }
    end

    MERGE_GAP = 1500.0 / 25.4 # tấm rời cùng tên cách nhau xa hơn (phòng khác) thì không gộp

    # Tấm rời cùng tên đặt riêng lẻ ở cấp ngoài (vd 37 tấm "BM LAM" xếp dọc tường): mỗi tấm vốn thành
    # 1 group -> 1 tờ. Gộp các group CHỈ CÓ 1 TẤM cùng tên (bỏ ID [..]) VÀ NẰM GẦN NHAU thành 1 nhóm / 1 tờ.
    def merge_singles(list, prefix)
      single = ->(pj) { pj[:assemblies].size == 1 && pj[:assemblies][0].parts.size == 1 && !pj[:assemblies][0].link }
      key = lambda do |pj|
        b = split_bracket(pj[:name])
        (b && !b[1].to_s.strip.empty? ? b[1] : pj[:name]).to_s.strip.downcase
      end
      groups = {}
      list.each { |pj| (groups[key.call(pj)] ||= []) << pj if single.call(pj) }
      cluster_of = {}
      clusters = {}
      groups.each do |k, pjs|
        next if pjs.size < 2
        boxes = pjs.map do |pj|
          bb = Geom::BoundingBox.new
          pj[:assemblies][0].world_corners.each { |p| bb.add(p) }
          bb
        end
        parent = (0...pjs.size).to_a
        find = lambda do |i|
          i = parent[i] while parent[i] != i
          i
        end
        pjs.size.times do |i|
          ((i + 1)...pjs.size).each do |j|
            next unless near_boxes?(boxes[i], boxes[j], MERGE_GAP)
            ri = find.call(i)
            rj = find.call(j)
            parent[ri] = rj if ri != rj
          end
        end
        pjs.each_index.group_by { |i| find.call(i) }.each_value do |idxs|
          next if idxs.size < 2
          cid = "#{k}##{idxs.first}"
          clusters[cid] = idxs.map { |i| pjs[i] }
          idxs.each { |i| cluster_of[pjs[i].object_id] = cid }
        end
      end
      out = []
      emitted = {}
      list.each do |pj|
        cid = cluster_of[pj.object_id]
        if cid.nil?
          out << pj
        elsif !emitted[cid]
          emitted[cid] = true
          out << merged_project(clusters[cid], prefix)
        end
      end
      out
    end

    def near_boxes?(a, b, gap)
      a.min.x - gap <= b.max.x && b.min.x - gap <= a.max.x &&
        a.min.y - gap <= b.max.y && b.min.y - gap <= a.max.y &&
        a.min.z - gap <= b.max.z && b.min.z - gap <= a.max.z
    end

    def merged_project(members, prefix)
      first = members.first
      b = split_bracket(first[:name])
      name = b && !b[1].to_s.strip.empty? ? b[1].strip : first[:name]
      parts = members.flat_map { |pj| pj[:assemblies][0].parts }
      parts.each { |p| p.group_name = name }
      roots = members.map { |pj| pj[:overview].path.last }
      a = Assembly.new
      a.index = 1
      a.instance = roots.first
      a.path = prefix + [roots.first]
      a.transformation = roots.first.transformation
      a.name = name
      a.parts = parts
      a.keep_paths = parts.map(&:path)
      Bom.number(a)
      ov = Assembly.new
      ov.index = 1
      ov.instance = roots.first
      ov.path = prefix + [roots.first]
      ov.transformation = roots.first.transformation
      ov.name = name
      ov.parts = parts
      ov.rows = []
      compute_front(a)
      compute_front(ov)
      { name: name, overview: ov, assemblies: [a], roots: roots, tops: members.map { |m| m[:overview].path.first }.uniq }
    end

    # Group cấp ngoài mà bản thân là 1 tấm có ID dạng [146] (dù bên trong còn group con: bản lề, rãnh...)
    def root_panel?(root)
      split_bracket(root.name) || split_bracket(root.definition.name) ? true : false
    end

    # Tổng số tấm trong 1 group (mọi cấp), nhớ theo định nghĩa
    def panel_count(inst, re)
      (@pc_memo ||= {})[inst.definition] ||=
        if leaf_node?(inst, re)
          1
        else
          kids_of(inst.definition, re).sum { |k| panel_count(k, re) }
        end
    end

    # Group CÓ TÊN mà không chứa tấm trực tiếp: là NHÓM nếu phần lớn tấm nằm trong các group con CHƯA đặt
    # tên (vd "VÁCH DG": mỗi tấm bọc trong 1 group riêng); là group TỔ CHỨC nếu phần lớn tấm nằm trong các
    # group con CÓ TÊN (vd "Tầng 1" chứa "TỦ 1", "TỦ 2") -> khi đó các group con có tên mới là nhóm.
    def nhom_wrapper?(inst, re)
      (@cand_memo ||= {}).fetch(inst.definition) do
        named = 0
        unnamed = 0
        kids_of(inst.definition, re).each do |c|
          next if leaf_node?(c, re)
          n = panel_count(c, re)
          display_name(c) ? named += n : unnamed += n
        end
        @cand_memo[inst.definition] = unnamed > 0 && unnamed >= named
      end
    end

    # Một dự án cho 1 group. ov_index = số thứ tự group, start = số LR của nhóm đầu tiên.
    # Kết quả luôn giống nhau với cùng 1 group (dùng để thu thập lại sau khi Undo).
    def project_for(root, prefix, re, ov_index, start)
      rpath = prefix + [root]
      asms =
        if Settings.split_mode == 'nhom'
          by_group([root], prefix, re)
        else
          a = build_assembly(root, rpath, root.transformation, 1, re)
          [a]
        end
      asms = asms.reject { |a| a.parts.empty? }
      # Bỏ qua nhóm không có tấm nào có ID (người mẫu Heather, ghi chú, đồ trang trí...)
      # -> khi "chọn tất cả" không sinh ra hàng loạt tờ rác, xuất nhanh hơn nhiều
      if Settings.id_only && Settings.skip_no_id
        keep, drop = asms.partition { |a| a.parts.any?(&:id_ok) }
        unless drop.empty?
          (@skipped ||= []).concat(drop.map { |a| "#{display_name(root) || raw_name(root)} › #{a.name}" })
        end
        asms = keep
      end
      return nil if asms.empty?
      asms.each_with_index { |a, i| a.index = start + i }
      ov = Assembly.new
      ov.index = ov_index
      ov.instance = root
      ov.path = rpath
      ov.transformation = root.transformation
      ov.name = asms.size == 1 && asms[0].link ? asms[0].name : (display_name(root) || "Group #{ov_index}")
      ov.parts = asms.flat_map(&:parts)
      ov.rows = []
      asms.each { |a| compute_front(a) }
      compute_front(ov, group_centers(asms))
      sort = asms.size == 1 && asms[0].link ? ov.name : (display_name(root) || 'zzz') # như cách sắp group
      { name: ov.name, overview: ov, assemblies: asms, assemblies_all: asms.dup, sort: sort }
    end

    def assemblies(model)
      projects(model).flat_map { |p| p[:assemblies] }
    end

    # ---------- Cụm (kiểu cũ, theo cấp) ----------
    def legacy_assemblies(model)
      re = Settings.exclude_regex
      sel = model.selection.select { |e| instance?(e) }
      base = sel.empty? ? model.active_entities.select { |e| usable_child?(e, re) } : sel
      prefix = model.active_path || []
      return by_group(base, prefix, re) if Settings.split_mode == 'nhom'

      pairs = base.map { |i| [i, prefix + [i], i.transformation] }
      Settings.assembly_level.times do
        pairs = pairs.flat_map do |inst, path, tr|
          kids = inst.definition.entities.select { |e| usable_child?(e, re) }
          kids.empty? ? [[inst, path, tr]] : kids.map { |k| [k, path + [k], tr * k.transformation] }
        end
      end

      pairs = pairs.each_with_index.sort_by do |(inst, _, tr), i|
        c = tr * inst.definition.bounds.center
        [natural_key(display_name(inst) || 'zzz'), c.x.to_f.round(1), c.y.to_f.round(1), c.z.to_f.round(1), i]
      end.map(&:first)
      list = []
      pairs.each do |inst, path, tr|
        a = build_assembly(inst, path, tr, list.size + 1, re)
        list << a unless a.parts.empty?
      end
      list
    end

    # Tấm lá: không còn nhóm con hợp lệ, hoặc có ID dạng thuộc tính
    # Tấm thật: có ID dạng [146] trong tên, có ID thuộc tính, hoặc tự có >= 6 mặt (khối tấm).
    # Tấm thật luôn là 1 chi tiết, kể cả khi bên trong có group con (rãnh, soi, ốc...).
    def panel_like?(inst)
      return true if split_bracket(inst.name) || split_bracket(inst.definition.name)
      # đếm mặt trước (rẻ, nhớ theo định nghĩa), đọc thuộc tính sau cùng (đắt)
      @face_count ||= {}
      n = (@face_count[inst.definition] ||= inst.definition.entities.grep(Sketchup::Face).size)
      return true if n >= 6
      attr_id, = read_id(inst, true)
      attr_id && Settings.stop_at_id ? true : false
    end

    def leaf_node?(inst, re)
      has_kids = !kids_of(inst.definition, re).empty?
      !has_kids || panel_like?(inst) ? true : false
    end

    # Tên hiển thị kể cả khi là tên tự sinh (dùng cho nhóm chưa đặt tên)
    def raw_name(inst)
      n = inst.name.to_s.strip
      n = inst.definition.name.to_s.strip if n.empty?
      n.empty? ? 'Nhóm chưa đặt tên' : n
    end

    # [số tấm lá trực tiếp, số nhóm con trực tiếp]
    def leaf_stats(inst, re, memo)
      memo[inst.definition] ||= begin
        kids = kids_of(inst.definition, re)
        leaves = kids.count { |k| leaf_node?(k, re) }
        [leaves, kids.size - leaves]
      end
    end

    # Chia bản vẽ theo TÊN NHÓM: chọn group tổng -> mỗi nhóm con có tên (chứa tấm) = 1 bản vẽ.
    # Nhóm của tấm = group có tên ở cấp ngoài cùng (dưới group được chọn) chứa trực tiếp tấm,
    # nên hộc kéo bên trong "TỦ 2" vẫn nằm trong bản vẽ "TỦ 2".
    def by_group(base, prefix, re)
      memo = {}
      buckets = {}
      base.each_with_index do |root, ri|
        rpath = prefix + [root]
        parts = []
        if root_panel?(root)
          # bản thân group được chọn là 1 tấm có ID (vd "[149] Cánh" bọc thêm bản lề) -> 1 chi tiết
          parts << make_part(root, root.transformation, nil, rpath)
        else
          root.definition.entities.each do |c|
            next unless usable_child?(c, re)
            walk(c, root.transformation * c.transformation, root.material, rpath + [c], parts, re, 0)
          end
          if parts.empty? && root.definition.entities.grep(Sketchup::Face).any?
            parts << make_part(root, root.transformation, nil, rpath)
          end
        end
        root_name = display_name(root) || "Cụm #{ri + 1}"
        leaves, groups = leaf_stats(root, re, memo)
        root_is_group = leaves > 0 && leaves >= groups

        parts.each do |p|
          # tên nhóm gắn trên tấm (HP LINK 3: "Nhóm: TỦ 1") được ưu tiên hơn cấu trúc group
          lname = link_name(p.path, prefix.size)
          if lname
            p.group_name = lname
            b = (buckets[lname] ||= { anchor: nil, parts: [] })
            b[:link] = true
            b[:parts] << p
            next
          end
          k = nil
          unless root_is_group
            range = (prefix.size + 1...p.path.size - 1)
            # ưu tiên group CÓ TÊN chứa trực tiếp tấm, hoặc chứa tấm bọc trong các group con chưa đặt
            # tên (vd "VÁCH DG"); không có thì lấy group chưa đặt tên
            range.each do |i|
              a = p.path[i]
              next unless display_name(a) && (leaf_stats(a, re, memo)[0] > 0 || nhom_wrapper?(a, re))
              k = i
              break
            end
            # group CHƯA ĐẶT TÊN chỉ thành tờ riêng khi chứa >= 3 tấm (một cụm thật);
            # ít hơn (vd vòm CONG ghép từ nhiều group 1 tấm) thì gộp vào tờ của group cha
            if k.nil?
              range.each do |i|
                next unless leaf_stats(p.path[i], re, memo)[0] >= UNNAMED_MIN_PANELS
                k = i
                break
              end
            end
          end
          if k
            inst = p.path[k]
            name = display_name(inst) || raw_name(inst)
            tr = p.path[prefix.size..k].inject(Geom::Transformation.new) { |t, e| t * e.transformation }
            anchor = [inst, p.path[0..k], tr]
          else
            name = root_name
            anchor = [root, rpath, root.transformation]
          end
          p.group_name = name
          b = (buckets[name] ||= { anchor: anchor, parts: [] })
          b[:anchor] ||= anchor
          b[:parts] << p
        end
      end
      # nhóm theo tên trên tấm: gốc bản vẽ = group chung gần nhất chứa mọi tấm của nhóm
      buckets.each_value do |b|
        next unless b[:link]
        b[:anchor] = common_anchor(b[:parts], prefix.size)
      end

      list = []
      buckets.keys.sort_by { |n| natural_key(n) }.each do |name|
        b = buckets[name]
        a = Assembly.new
        a.index = list.size + 1
        a.instance, a.path, a.transformation = b[:anchor]
        a.name = name
        a.link = b[:link] ? true : false
        a.parts = b[:parts]
        a.keep_paths = b[:parts].map(&:path)
        Bom.number(a)
        list << a
      end
      list
    end

    # Tên nhóm gắn trên tấm: xét chính tấm rồi các group cha từ gần tới xa, không ra ngoài group được
    # chọn (chỉ số base); trên instance trước, định nghĩa sau. nil = không có.
    def link_name(path, base)
      srcs = Settings.group_attrs
      return nil if srcs.empty? || Settings.split_mode != 'nhom'
      (path.size - 1).downto(base) do |i|
        e = path[i]
        next unless e
        n = link_attr(e, srcs)
        return n if n
      end
      nil
    end

    def link_attr(inst, srcs)
      @link_memo ||= {}
      return @link_memo[inst] if @link_memo.key?(inst)
      @link_memo[inst] = begin
        v = nil
        srcs.each do |d, k|
          v = inst.get_attribute(d, k)
          v = inst.definition.get_attribute(d, k) if v.to_s.strip.empty? && inst.respond_to?(:definition)
          break unless v.to_s.strip.empty?
        end
        s = v.to_s.strip
        s.empty? ? nil : s
      rescue StandardError
        nil
      end
    end

    # [instance, đường dẫn, transformation] của group chung gần nhất chứa mọi tấm (nhóm 1 tấm: group cha)
    def common_anchor(parts, base)
      paths = parts.map(&:path)
      cp = paths.first
      paths.drop(1).each do |pa|
        n = 0
        n += 1 while n < cp.size && n < pa.size && cp[n] == pa[n]
        cp = cp[0, n]
      end
      cp = paths.first[0..base] if cp.size <= base
      k = cp.size - 1
      k -= 1 if k > base && paths.any? { |pa| pa.size == cp.size }
      path = cp[0..k]
      tr = path[base..k].inject(Geom::Transformation.new) { |t, e| t * e.transformation }
      [path[k], path, tr]
    end

    def build_assembly(inst, path, tr, index, re)
      a = Assembly.new
      a.index = index
      a.instance = inst
      a.path = path
      a.transformation = tr
      a.name = display_name(inst) || "Cụm #{index}"
      a.parts = []
      inst.definition.entities.each do |c|
        next unless usable_child?(c, re)
        walk(c, tr * c.transformation, inst.material, path + [c], a.parts, re, 0)
      end
      if a.parts.empty? && inst.definition.entities.grep(Sketchup::Face).any?
        a.parts << make_part(inst, tr, nil, path)
      end
      Bom.number(a)
      a
    end

    def walk(inst, tr, inherited, path, out, re, depth)
      kids = kids_of(inst.definition, re)
      if kids.empty? || depth > 25 || panel_like?(inst)
        # tấm rỗng (component không có hình, kích thước 0) -> bỏ qua: không phải tấm thật, lại làm
        # sai kích thước tổng và khung hình nếu nằm xa tủ
        bb = inst.definition.bounds
        return if bb.empty? || bb.diagonal.to_f < 0.004
        out << make_part(inst, tr, inherited, path)
      else
        mat = inst.material || inherited
        kids.each { |k| walk(k, tr * k.transformation, mat, path + [k], out, re, depth + 1) }
      end
    end

    # ---------- Tấm ----------
    def make_part(inst, tr, inherited, path)
      p = Part.new
      p.instance = inst
      p.transformation = tr
      p.path = path
      p.id, p.id_source = read_id(inst)
      # ID "thật": dạng [146] trong tên, hoặc lấy từ thuộc tính (dict:key)
      p.id_ok =
        if p.id.nil?
          false
        elsif p.id_source == 'name'
          !split_bracket(inst.name).nil?
        elsif p.id_source == 'definition'
          !split_bracket(inst.definition.name).nil?
        else
          true
        end
      p.name = part_name(inst, p.id_source)
      p.dims = dims_of(inst, tr)
      mats = visible_materials(inst, inherited)
      p.material = mats.first
      p.mat_code = mats.empty? ? '(Chưa gán)' : mats.map { |m| material_code(m) }.uniq.join(' / ')
      p.mat_color = color_hex(mats.first)
      p.tag = inst.layer ? inst.layer.name : ''
      p.group_name = group_name_of(path)
      p
    end

    # Tên nhóm = tên group/component gần nhất (phía trên tấm) có đặt tên, vd "TỦ 2"
    def group_name_of(path)
      ancestors = path[0..-2] || []
      ancestors.reverse_each do |a|
        n = display_name(a)
        return n if n
      end
      ''
    end

    # Tên dạng "[146]   Cánh" -> ["146", "Cánh"]
    BRACKET_NAME = /\A\s*\[\s*([^\]]+?)\s*\]\s*(.*)\z/m

    def split_bracket(s)
      m = s.to_s.match(BRACKET_NAME)
      m ? [m[1], m[2].strip] : nil
    end

    def part_name(inst, id_source)
      n = inst.name.to_s.strip
      dn = inst.definition.name.to_s.strip
      dn = '' if dn =~ AUTO_NAME
      bn = split_bracket(n)
      return bn[1] if bn
      bd = split_bracket(dn)
      return bd[1] if bd && (n.empty? || id_source == 'definition')
      case id_source
      when 'name' then dn
      when 'definition' then n
      else n.empty? ? dn : n
      end
    end

    # Đọc ID theo danh sách nguồn. attrs_only = chỉ xét nguồn dạng thuộc tính.
    # Kết quả nhớ theo từng instance trong 1 lần chạy (trước đây đọc lại nhiều lần cho cùng 1 tấm).
    def read_id(inst, attrs_only = false)
      @id_cache ||= {}
      key = [inst, attrs_only]
      return @id_cache[key] if @id_cache.key?(key)
      @id_cache[key] = read_id_raw(inst, attrs_only)
    end

    def read_id_raw(inst, attrs_only)
      Settings.id_sources.each do |src|
        next if attrs_only && !src.include?(':')
        v =
          if src == 'name'
            inst.name
          elsif src == 'definition'
            dn = inst.definition.name.to_s
            dn =~ AUTO_NAME ? nil : dn
          elsif (m = src.match(/\A\*:(.+)\z/))
            any_attr(inst, m[1].strip)
          elsif (m = src.match(/\A([^:]+):(.+)\z/))
            d = m[1].strip
            k = m[2].strip
            inst.get_attribute(d, k) || inst.definition.get_attribute(d, k)
          end
        s = v.to_s.strip
        if (src == 'name' || src == 'definition') && (b = split_bracket(s))
          s = b[0]
        end
        return [s, src] unless s.empty?
      end
      [nil, nil]
    end

    # Bảng khóa (chữ thường) -> giá trị của mọi attribute dictionary trên 1 đối tượng.
    # Tạo 1 lần cho mỗi đối tượng: các plugin ABF/Fuji gắn hàng trăm khóa lên mỗi tấm,
    # trước đây mỗi nguồn ID (*:id, *:ma, *:code, *:label) đều duyệt lại toàn bộ.
    def attr_map(obj)
      @attr_map ||= {}
      @attr_map[obj] ||= begin
        h = {}
        dicts = obj.attribute_dictionaries
        if dicts
          dicts.each do |d|
            d.each_pair do |k, v|
              kk = k.to_s.downcase
              h[kk] = v if !h.key?(kk) && !v.to_s.strip.empty?
            end
          end
        end
        h
      end
    end

    def any_attr(inst, key)
      k = key.to_s.downcase
      [inst, inst.definition].each do |o|
        v = attr_map(o)[k]
        return v unless v.nil?
      end
      nil
    end

    # Kích thước tấm (mm) theo hệ trục riêng của tấm, sắp xếp Dài >= Rộng >= Dày
    def dims_of(inst, tr)
      bb = inst.definition.bounds
      sx = X_AXIS.transform(tr).length.to_f
      sy = Y_AXIS.transform(tr).length.to_f
      sz = Z_AXIS.transform(tr).length.to_f
      [bb.width.to_f * sx, bb.height.to_f * sy, bb.depth.to_f * sz]
        .map { |v| v.to_mm.round(1) }.sort.reverse
    end

    # Vật liệu hiển thị thực tế: màu của mặt (nếu mặt được tô) ưu tiên hơn màu gán cho group,
    # sau đó tới màu kế thừa từ group cha. Trả về các vật liệu chiếm >= 20% diện tích.
    def visible_materials(inst, inherited)
      inh = inst.material || inherited
      @face_cache ||= {}
      # Chỉ tính 2 MẶT LỚN (vuông góc chiều dày): bỏ qua cạnh dán chỉ (ví dụ #70FFFF)
      raw = (@face_cache[inst.definition] ||= begin
        d = inst.definition
        bb = d.bounds
        ext = [bb.width.to_f, bb.height.to_f, bb.depth.to_f]
        thin = ext.index(ext.min)
        big = Hash.new(0.0)
        all = Hash.new(0.0)
        d.entities.grep(Sketchup::Face).each do |f|
          a = f.area
          all[f.material] += a
          n = f.normal
          comp = [n.x, n.y, n.z][thin].abs
          big[f.material] += a if comp > 0.9
        end
        big.empty? ? all : big
      end)
      areas = Hash.new(0.0)
      raw.each { |m, a| areas[m || inh || :none] += a }
      return(inh ? [inh] : []) if areas.empty?
      total = areas.values.sum
      list = areas.sort_by { |_, a| -a }
                  .select { |_, a| total <= 0 || a / total >= 0.2 }
                  .map(&:first)
                  .reject { |m| m == :none }
      list = [areas.max_by { |_, a| a }[0]].reject { |m| m == :none } if list.empty?
      list
    end

    def material_code(m)
      return '(Chưa gán)' unless m
      name = m.respond_to?(:display_name) ? m.display_name : m.name
      re = Settings.mat_regex
      if re && (md = name.match(re))
        return (md[1] || md[0]).to_s
      end
      name
    end

    def color_hex(m)
      return '#FFFFFF' unless m
      c = m.color
      format('#%02X%02X%02X', c.red, c.green, c.blue)
    end
  end

  module Bom
    module_function

    def number(asm)
      groups = {}
      list = asm.parts
      if Settings.id_only
        with_id = list.select(&:id_ok)
        list = with_id unless with_id.empty? # nhóm không có tấm nào có ID -> vẫn liệt kê hết
      end
      list.each do |p|
        key = if Settings.merge_same
                [p.group_name, p.id || p.name, p.mat_code, p.dims.map(&:round)]
              else
                p.object_id
              end
        (groups[key] ||= []) << p
      end
      rows = groups.values.map { |ps| BomRow.new(ps) }
      rows = rows.sort_by do |r|
        Collector.natural_key(r.group_name) + [[9, 0, '']] +
          Collector.natural_key(r.id.to_s.empty? ? "~#{r.name}" : r.id)
      end
      rows.each_with_index { |r, i| r.no = i + 1 }
      asm.rows = rows
    end

    # Đánh số lại theo vị trí số chỉ dẫn (chiều kim đồng hồ, bắt đầu góc trên trái)
    # 'khung': mỗi hình theo chiều kim đồng hồ, nối tiếp giữa các hình (slot đã cộng dồn theo hình)
    def renumber(asm, placed)
      return unless %w[vitri khung].include?(Settings.number_mode)
      placed.sort_by { |b| b[:slot] }.each_with_index { |b, i| b[:row].no = i + 1 }
      n = placed.size
      asm.rows.each { |r| r.no = (n += 1) unless placed.any? { |b| b[:row].equal?(r) } }
      asm.rows.sort_by!(&:no)
      placed.each { |b| b[:no] = b[:row].no }
    end

    def material_summary(assemblies)
      sum = {}
      assemblies.each do |a|
        a.rows.each do |r|
          s = (sum[r.mat_code] ||= { color: r.mat_color, qty: 0, area: 0.0, thick: [] })
          s[:qty] += r.qty
          s[:area] += r.dims[0] * r.dims[1] / 1_000_000.0 * r.qty
          s[:thick] << r.dims[2] unless s[:thick].include?(r.dims[2])
        end
      end
      sum.sort_by { |k, _| k.to_s }
    end

    def csv_cell(v)
      s = v.to_s
      s =~ /[",;\n]/ ? '"' + s.gsub('"', '""') + '"' : s
    end

    def write_csv(path, assemblies)
      File.open(path, 'w:UTF-8') do |f|
        f.write("﻿")
        head = ['Cụm', 'STT', 'Nhóm', 'ID', 'Tên chi tiết', 'Dài (mm)', 'Rộng (mm)', 'Dày (mm)',
                'Mã vật liệu', 'Màu', 'SL', 'Tag', 'Nguồn ID']
        f.puts head.map { |c| csv_cell(c) }.join(',')
        assemblies.each do |a|
          a.rows.each do |r|
            f.puts [a.name, r.no, r.group_name, r.id, r.name, r.dims[0], r.dims[1], r.dims[2],
                    r.mat_code, r.mat_color, r.qty, r.tag, r.id_source].map { |c| csv_cell(c) }.join(',')
          end
        end
      end
      path
    end
  end
end
