# encoding: UTF-8
require 'cgi'

module HPBanVe
  # Xuất bộ bản vẽ dạng HTML khổ A3 ngang (in ra PDF từ trình duyệt)
  module SheetHtml
    MAIN_ROWS = 50 # số dòng tối đa của bảng trên tờ chính
    CONT_ROWS = 62 # số dòng mỗi cột trên tờ "bảng chi tiết (tiếp)"
    LEFT_W_MM = 250.0
    LEFT_H_MM = 274.0

    module_function

    def h(s)
      CGI.escapeHTML(s.to_s)
    end

    def fmt(v)
      f = v.to_f
      (f - f.round).abs < 0.05 ? f.round.to_s : format('%.1f', f)
    end

    # ---------- Chụp ảnh các hình chiếu ----------
    def capture(model, assemblies, img_dir)
      view = model.active_view
      cam0 = ViewTools.backup_camera(view)
      vw = view.vpwidth.to_f
      vh = view.vpheight.to_f
      aspect = vw / vh
      iw = Settings.image_width
      ih = (iw / aspect).round
      k = iw / vw
      views = Settings.views
      main = views.first

      model.start_operation('Xuất bản vẽ lắp ráp', true)
      disp = ViewTools.prepare_display(model)
      begin
        assemblies.each do |asm|
          hidden = ViewTools.isolate(model, asm)
          asm.images = {}
          views.each do |vname|
            dir, up = ViewTools.direction(asm, vname)
            corners = asm.world_corners
            ViewTools.fit_camera(view, corners, dir, up, aspect, vname == main ? 1.03 : 1.12)
            view.invalidate
            fname = format('cum_%02d_%s.png', asm.index, vname)
            view.write_image(filename: File.join(img_dir, fname), width: iw, height: ih,
                             antialias: true, compression: 0.9, transparent: false)
            info = { file: "images/#{fname}" }
            if vname == main
              d = dir.normalize
              info[:anchors] = asm.rows.map do |r|
                sp = view.screen_coords(r.anchor_point(d))
                { row: r, x: sp.x.to_f * k, y: sp.y.to_f * k }
              end
              sc = corners.map { |p| s = view.screen_coords(p); [s.x.to_f * k, s.y.to_f * k] }
              xs = sc.map(&:first)
              ys = sc.map(&:last)
              info[:bbox] = [[xs.min, 0].max, [ys.min, 0].max, [xs.max, iw].min, [ys.max, ih].min]
            end
            asm.images[vname] = info
          end
          ViewTools.restore(hidden)
        end
      ensure
        ViewTools.restore_display(model, disp)
        model.abort_operation
        view.camera = cam0
      end
      [iw, ih]
    end

    def export(model, assemblies, out_dir)
      img_dir = File.join(out_dir, 'images')
      Dir.mkdir(img_dir) unless File.directory?(img_dir)
      iw, ih = capture(model, assemblies, img_dir)
      html = document(model, assemblies, iw, ih)
      path = File.join(out_dir, 'ban_ve_lap_rap.html')
      File.open(path, 'w:UTF-8') { |f| f.write(html) }
      path
    end

    # ---------- SVG hình chính + số chỉ dẫn quanh 4 cạnh ----------
    # Cắt ảnh sát mô hình (viewBox) theo tỉ lệ khung trên tờ, chừa viền cho số chỉ dẫn.
    def balloon_svg(asm, img, iw, ih, frame_aspect)
      anchors = img[:anchors] || []
      bx0, by0, bx1, by1 = img[:bbox] || [0, 0, iw, ih]
      cw = [bx1 - bx0, 10].max
      ch = [by1 - by0, 10].max
      m = [cw, ch].max * 0.13 + 30
      vx0 = bx0 - m
      vy0 = by0 - m
      vw = cw + 2 * m
      vh = ch + 2 * m
      if vw / vh > frame_aspect
        nh = vw / frame_aspect
        vy0 -= (nh - vh) / 2.0
        vh = nh
      else
        nw = vh * frame_aspect
        vx0 -= (nw - vw) / 2.0
        vw = nw
      end
      r0 = vh / 75.0
      inset = r0 * 1.6
      placed, r = ViewTools.perimeter_balloons(anchors, vx0 + inset, vy0 + inset,
                                               vx0 + vw - inset, vy0 + vh - inset, r0)
      Bom.renumber(asm, placed)
      fs = (r * 1.1).round(1)
      sw = (vh / 900.0).round(2)
      parts = placed.map do |b|
        ex, ey = ViewTools.leader_end(b, r)
        no = b[:row].no
        %(<line x1="#{b[:x].round(1)}" y1="#{b[:y].round(1)}" x2="#{ex.round(1)}" y2="#{ey.round(1)}" stroke="#1a56db" stroke-width="#{sw}"/>) +
          %(<circle cx="#{b[:x].round(1)}" cy="#{b[:y].round(1)}" r="#{(r * 0.2).round(1)}" fill="#1a56db"/>) +
          %(<circle cx="#{b[:bx].round(1)}" cy="#{b[:by].round(1)}" r="#{r.round(1)}" fill="#fff" stroke="#1a56db" stroke-width="#{(sw * 1.4).round(2)}"/>) +
          %(<text x="#{b[:bx].round(1)}" y="#{b[:by].round(1)}" font-size="#{fs}" text-anchor="middle" dominant-baseline="central" fill="#111">#{no}</text>)
      end.join
      vb = [vx0, vy0, vw, vh].map { |v| v.round(1) }.join(' ')
      %(<svg class="img" viewBox="#{vb}" preserveAspectRatio="xMidYMid meet" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink">) +
        %(<rect x="#{vx0.round(1)}" y="#{vy0.round(1)}" width="#{vw.round(1)}" height="#{vh.round(1)}" fill="#fff"/>) +
        %(<image x="0" y="0" width="#{iw}" height="#{ih}" href="#{h img[:file]}" xlink:href="#{h img[:file]}"/>#{parts}</svg>)
    end

    # ---------- Bảng chi tiết ----------
    def density(n)
      return 'd3' if n > 40
      return 'd2' if n > 28
      'd1'
    end

    def colgroup(extra)
      w = extra ? %w[7 18 12 auto 11 11 8 24 7 18 16] : %w[7 18 12 auto 11 11 8 24 7]
      '<colgroup>' + w.map { |x| x == 'auto' ? '<col>' : %(<col style="width:#{x}mm">) }.join + '</colgroup>'
    end

    def bom_table(rows, extra_cols = false, cls = nil)
      head = %w[STT Nhóm ID Tên\ chi\ tiết Dài Rộng Dày Vật\ liệu SL]
      head += %w[Tag Nguồn\ ID] if extra_cols
      body = rows.map do |r|
        id = r.id.to_s.empty? ? '<em class="miss">chưa có</em>' : h(r.id)
        cells = ["<td class=\"c\">#{r.no}</td>", %(<td>#{h r.group_name}</td>),
                 %(<td class="id">#{id}</td>), "<td>#{h r.name}</td>",
                 "<td class=\"n\">#{fmt r.dims[0]}</td>", "<td class=\"n\">#{fmt r.dims[1]}</td>",
                 "<td class=\"n\">#{fmt r.dims[2]}</td>",
                 %(<td><span class="sw" style="background:#{h r.mat_color}"></span>#{h r.mat_code}</td>),
                 "<td class=\"n\">#{r.qty}</td>"]
        cells += ["<td>#{h r.tag}</td>", "<td>#{h r.id_source}</td>"] if extra_cols
        "<tr>#{cells.join}</tr>"
      end.join
      cls ||= density(rows.size)
      %(<table class="bom #{cls}">#{extra_cols ? '' : colgroup(false)}<thead><tr>#{head.map { |c| "<th>#{c}</th>" }.join}</tr></thead><tbody>#{body}</tbody></table>)
    end

    # Bảng kê chi tiết kiểu bản vẽ kỹ thuật (TCVN/ISO 7573):
    # tiêu đề 2 tầng, nét viền ngoài đậm, đặt sát trên khung tên, đánh số từ dưới lên.
    PL_COLS = [9, 13, nil, 17, 8, 22, 11, 11, 8, 15].freeze # mm, nil = cột co giãn (Tên)

    def parts_list(rows, cls, bottom_up)
      cg = '<colgroup>' + PL_COLS.map { |x| x ? %(<col style="width:#{x}mm">) : '<col>' }.join + '</colgroup>'
      head = '<tr class="h1"><th rowspan="2">Vị trí</th><th rowspan="2">ID</th><th rowspan="2">Tên chi tiết</th>' \
             '<th rowspan="2">Nhóm</th><th rowspan="2">SL</th><th rowspan="2">Vật liệu</th>' \
             '<th colspan="3">Quy cách (mm)</th><th rowspan="2">Ghi chú</th></tr>' \
             '<tr class="h2"><th>Dài</th><th>Rộng</th><th>Dày</th></tr>'
      list = bottom_up ? rows.reverse : rows
      body = list.map do |r|
        id = r.id.to_s.empty? ? '<em class="miss">?</em>' : h(r.id)
        %(<tr><td class="c b">#{r.no}</td><td class="c id">#{id}</td><td>#{h r.name}</td>) +
          %(<td>#{h r.group_name}</td><td class="c">#{r.qty}</td>) +
          %(<td><span class="sw" style="background:#{h r.mat_color}"></span>#{h r.mat_code}</td>) +
          %(<td class="n">#{fmt r.dims[0]}</td><td class="n">#{fmt r.dims[1]}</td><td class="n">#{fmt r.dims[2]}</td><td></td></tr>)
      end.join
      if bottom_up
        %(<table class="pl #{cls} up">#{cg}<tbody class="bd">#{body}</tbody><tbody class="hd">#{head}</tbody></table>)
      else
        %(<table class="pl #{cls}">#{cg}<tbody class="hd">#{head}</tbody><tbody class="bd">#{body}</tbody></table>)
      end
    end

    def material_table(assemblies)
      rows = Bom.material_summary(assemblies).map do |code, s|
        %(<tr><td><span class="sw" style="background:#{h s[:color]}"></span>#{h code}</td>) +
          %(<td class="n">#{s[:thick].sort.map { |t| fmt t }.join(', ')}</td><td class="n">#{s[:qty]}</td>) +
          %(<td class="n">#{format('%.2f', s[:area])}</td></tr>)
      end.join
      %(<table class="bom d1 free"><thead><tr><th>Mã vật liệu</th><th>Độ dày (mm)</th><th>Số tấm</th><th>Diện tích (m²)</th></tr></thead><tbody>#{rows}</tbody></table>)
    end

    # ---------- Trang ----------
    def cover(model, assemblies, title, date)
      list = assemblies.each_with_index.map do |a, i|
        s = a.overall_size
        %(<tr><td>#{i + 1}</td><td>LR-#{format('%02d', i + 1)}</td><td>#{h a.name}</td>) +
          %(<td class="n">#{fmt s[0]} × #{fmt s[1]} × #{fmt s[2]}</td><td class="n">#{a.rows.size}</td><td class="n">#{a.part_count}</td></tr>)
      end.join
      <<~HTML
        <section class="sheet cover">
          <h1>BỘ BẢN VẼ LẮP RÁP</h1>
          <h2>#{h title}</h2>
          <p class="meta">Ngày xuất: #{h date} · Số nhóm: #{assemblies.size}</p>
          <div class="cols">
            <div><h3>Danh mục bản vẽ</h3>
              <table class="bom d1 free"><thead><tr><th>#</th><th>Mã BV</th><th>Tên nhóm</th><th>R × S × C (mm)</th><th>Loại CT</th><th>Tổng tấm</th></tr></thead><tbody>#{list}</tbody></table>
            </div>
            <div><h3>Tổng hợp vật liệu</h3>#{material_table(assemblies)}
              <p class="note">Mã vật liệu lấy theo vật liệu (màu) đang gán thực tế trên tấm; ID lấy theo: #{h Settings.id_sources.join(' → ')}.</p>
            </div>
          </div>
        </section>
      HTML
    end

    def title_block(asm, no, total, title, date, cont = nil)
      s = asm.overall_size
      sheet_label = cont ? "#{no}/#{total} · tiếp #{cont}" : "#{no}/#{total}"
      <<~HTML
        <table class="tb">
          <tr><th>Dự án</th><td colspan="3">#{h title}</td></tr>
          <tr><th>Tên nhóm</th><td colspan="3" class="big">#{h asm.name}</td></tr>
          <tr><th>Kích thước</th><td colspan="3">#{fmt s[0]} × #{fmt s[1]} × #{fmt s[2]} mm (R × S × C)</td></tr>
          <tr><th>Mã BV</th><td>LR-#{format('%02d', no)}</td><th>Tờ</th><td>#{sheet_label}</td></tr>
          <tr><th>Số CT</th><td>#{asm.rows.size} loại / #{asm.part_count} tấm</td><th>Ngày</th><td>#{h date}</td></tr>
          <tr><th>Thiết kế</th><td></td><th>Kiểm tra</th><td></td></tr>
        </table>
      HTML
    end

    def sheet(asm, no, total, title, date, iw, ih)
      views = Settings.views
      main = views.first
      side = views[1..-1] || []
      main_h = side.empty? ? LEFT_H_MM : LEFT_H_MM * 0.62
      # SVG trước (để đánh số lại theo vị trí), rồi mới tới bảng
      svg = balloon_svg(asm, asm.images[main], iw, ih, LEFT_W_MM / main_h)
      rows = asm.rows
      first = rows.first(MAIN_ROWS)
      rest = rows.drop(MAIN_ROWS)
      up = Settings.bom_bottom_up
      more = rest.empty? ? '' : %(<p class="more">Vị trí #{MAIN_ROWS + 1}–#{rows.size}: xem tờ "Bảng kê chi tiết (tiếp)".</p>)
      side_html = side.map do |v|
        %(<figure class="v"><figcaption>#{h VIEW_LABELS[v]}</figcaption><img class="img" src="#{h asm.images[v][:file]}"></figure>)
      end.join
      side_div = side.empty? ? '' : %(<div class="side" style="grid-template-columns:repeat(#{side.size},1fr)">#{side_html}</div>)
      html = <<~HTML
        <section class="sheet">
          <div class="views#{side.empty? ? ' single' : ''}">
            <figure class="v main"><figcaption>#{h VIEW_LABELS[main]} – #{h asm.name}</figcaption>#{svg}</figure>
            #{side_div}
          </div>
          <aside class="right">
            <div class="bomwrap#{up ? ' up' : ''}"><h3>BẢNG KÊ CHI TIẾT</h3>#{more}#{parts_list(first, density(first.size), up)}</div>
            #{title_block(asm, no, total, title, date)}
          </aside>
        </section>
      HTML
      rest.each_slice(CONT_ROWS * 2).with_index do |chunk, ci|
        cols = chunk.each_slice(CONT_ROWS).map { |c| %(<div class="bomwrap#{up ? ' up' : ''}">#{parts_list(c, 'd3', up)}</div>) }.join
        html << <<~HTML
          <section class="sheet cont">
            <div class="conthead"><b>BẢNG KÊ CHI TIẾT (TIẾP #{ci + 1})</b> – #{h asm.name} · LR-#{format('%02d', no)}</div>
            <div class="contcols">#{cols}</div>
          </section>
        HTML
      end
      html
    end

    def document(model, assemblies, iw, ih)
      title = model.title.to_s.empty? ? 'Mô hình chưa lưu' : model.title
      date = Time.now.strftime('%d/%m/%Y')
      total = assemblies.size
      sheets = assemblies.each_with_index.map { |a, i| sheet(a, i + 1, total, title, date, iw, ih) }.join("\n")
      <<~HTML
        <!doctype html>
        <html lang="vi"><head><meta charset="utf-8">
        <title>Bản vẽ lắp ráp - #{h title}</title>
        <style>
        @page { size: A3 landscape; margin: 0; }
        * { box-sizing: border-box; }
        body { margin: 0; background: #888; font-family: "Segoe UI", Arial, sans-serif; color: #111; }
        .bar { position: sticky; top: 0; background: #222; color: #fff; padding: 8px 16px; z-index: 5; }
        .bar button { font-size: 14px; padding: 4px 14px; }
        .sheet { width: 420mm; height: 297mm; margin: 10mm auto; background: #fff; padding: 8mm;
                 display: grid; grid-template-columns: 1fr 150mm; gap: 4mm; page-break-after: always;
                 border: 0.6mm solid #000; outline: 8mm solid #fff; overflow: hidden; }
        .views { display: grid; grid-template-rows: 62% 1fr; gap: 3mm; min-height: 0; }
        .views.single { grid-template-rows: 1fr; }
        .side { display: grid; gap: 3mm; min-height: 0; }
        figure.v { margin: 0; border: 0.3mm solid #000; display: flex; flex-direction: column; min-height: 0; min-width: 0; }
        figcaption { font-size: 9pt; font-weight: 600; padding: 1mm 2mm; border-bottom: 0.2mm solid #999; }
        .img { flex: 1; width: 100%; min-height: 0; object-fit: contain; display: block; }
        .right { display: flex; flex-direction: column; gap: 3mm; min-height: 0; }
        .bomwrap { flex: 1; overflow: hidden; min-height: 0; display: flex; flex-direction: column; }
        .bomwrap.up { justify-content: flex-end; }
        table.pl { width: 100%; border-collapse: collapse; table-layout: fixed; border: 0.5mm solid #000; }
        table.pl td, table.pl th { border: 0.18mm solid #555; padding: 0 1mm; vertical-align: middle;
                                   white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        table.pl th { font-weight: 600; text-align: center; border-color: #000; border-width: 0.3mm; background: #fff; }
        table.pl tbody.hd { border: 0.5mm solid #000; }
        table.pl.up tbody.bd tr:nth-last-child(5n+6) td { border-top-width: 0.35mm; border-top-color: #000; }
        table.pl:not(.up) tbody.bd tr:nth-child(5n) td { border-bottom-width: 0.35mm; border-bottom-color: #000; }
        table.pl td.b { font-weight: 600; }
        table.pl.d1 { font-size: 8pt; }  table.pl.d1 td, table.pl.d1 th { height: 5.6mm; }
        table.pl.d2 { font-size: 7pt; }  table.pl.d2 td, table.pl.d2 th { height: 4.6mm; }
        table.pl.d3 { font-size: 6.3pt; } table.pl.d3 td, table.pl.d3 th { height: 3.9mm; }
        h3 { font-size: 10pt; margin: 0 0 1.5mm; }
        table.bom { width: 100%; border-collapse: collapse; table-layout: fixed; }
        table.bom.free { table-layout: auto; }
        table.bom th, table.bom td { border: 0.2mm solid #555; padding: 0 1mm; text-align: left; vertical-align: middle;
                                     white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        table.bom th { background: #e8eef9; font-weight: 600; }
        table.bom.d1 { font-size: 8pt; }  table.bom.d1 td, table.bom.d1 th { height: 5.6mm; }
        table.bom.d2 { font-size: 7pt; }  table.bom.d2 td, table.bom.d2 th { height: 4.6mm; }
        table.bom.d3 { font-size: 6.3pt; } table.bom.d3 td, table.bom.d3 th { height: 3.9mm; }
        td.n { text-align: right; } td.c { text-align: center; }
        td.id { font-weight: 600; }
        .sw { display: inline-block; width: 2.6mm; height: 2.6mm; border: 0.2mm solid #000; margin-right: 1mm; vertical-align: -0.3mm; }
        .miss { color: #c00; }
        .more { font-size: 7.5pt; color: #c00; margin: 1mm 0 0; }
        table.tb { width: 100%; border-collapse: collapse; font-size: 8.5pt; border: 0.5mm solid #000; }
        table.tb th, table.tb td { border: 0.2mm solid #000; padding: 1mm 1.5mm; text-align: left; }
        table.tb th { width: 22mm; background: #f3f3f3; font-weight: 600; }
        table.tb td.big { font-size: 12pt; font-weight: 700; }
        .sheet.cont { display: flex; flex-direction: column; gap: 3mm; }
        .conthead { font-size: 10pt; border-bottom: 0.4mm solid #000; padding-bottom: 1.5mm; }
        .contcols { display: grid; grid-template-columns: 1fr 1fr; gap: 6mm; min-height: 0; flex: 1; }
        .right h3 { margin-bottom: 1mm; }
        .more { order: 0; }
        .cover { display: block; padding: 16mm; }
        .cover h1 { font-size: 26pt; margin: 0; }
        .cover h2 { font-size: 16pt; margin: 2mm 0; font-weight: 500; }
        .cover .meta { color: #555; }
        .cover .cols { display: grid; grid-template-columns: 1.3fr 1fr; gap: 10mm; margin-top: 8mm; }
        .cover table.bom { font-size: 9.5pt; }
        .note { font-size: 8.5pt; color: #555; }
        @media print {
          body { background: #fff; }
          .bar { display: none; }
          .sheet { margin: 0; outline: none; }
        }
        </style></head>
        <body>
        <div class="bar"><button onclick="window.print()">In / Lưu PDF (A3 ngang)</button>
          &nbsp; #{h title} · #{total} bản vẽ</div>
        #{cover(model, assemblies, title, date)}
        #{sheets}
        </body></html>
      HTML
    end

    # ---------- Xem trước (không chụp ảnh) ----------
    def preview_html(assemblies)
      blocks = assemblies.map do |a|
        s = a.overall_size
        %(<h3>#{a.index}. #{h a.name} <small>(#{fmt s[0]} × #{fmt s[1]} × #{fmt s[2]} mm · #{a.part_count} tấm)</small></h3>#{bom_table(a.rows, true, 'd1 free')})
      end.join
      <<~HTML
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font-family: "Segoe UI", Arial, sans-serif; font-size: 13px; margin: 12px; }
        h3 { margin: 18px 0 6px; } small { color: #666; font-weight: 400; }
        table.bom { width: 100%; border-collapse: collapse; }
        table.bom th, table.bom td { border: 1px solid #bbb; padding: 3px 6px; }
        table.bom th { background: #e8eef9; text-align: left; }
        td.n { text-align: right; } td.id { font-weight: 600; } .miss { color: #c00; }
        .sw { display: inline-block; width: 12px; height: 12px; border: 1px solid #000; margin-right: 5px; vertical-align: -2px; }
        </style></head><body>
        <p>Tìm thấy <b>#{assemblies.size}</b> nhóm. Tấm có ID màu đỏ "chưa có" = không đọc được ID → dùng
        <i>Kiểm tra thuộc tính tấm</i> để biết ID nằm ở đâu, rồi sửa "Nguồn ID" trong Cài đặt.</p>
        #{blocks}
        <h3>Tổng hợp vật liệu</h3>#{material_table(assemblies)}
        </body></html>
      HTML
    end
  end
end
