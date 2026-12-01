# encoding: UTF-8
module HPBanVe
  # Xem toàn bộ thuộc tính của tấm được chọn để biết ID nằm ở đâu
  module Inspector
    module_function

    def dict_rows(obj, owner)
      out = []
      dicts = obj.attribute_dictionaries
      return out unless dicts
      dicts.each do |d|
        d.each_pair do |k, v|
          out << [owner, d.name, k.to_s, v.to_s[0, 200], "#{d.name}:#{k}"]
        end
      end
      out
    end

    def show(model)
      Collector.reset_cache # đọc dữ liệu mới nhất (tên/thuộc tính có thể vừa sửa)
      inst = model.selection.find { |e| Collector.instance?(e) }
      unless inst
        UI.messagebox('Hãy chọn 1 tấm (group/component) – có thể vào trong group (double click) rồi chọn tấm.')
        return
      end
      h = ->(s) { SheetHtml.h(s) }
      id, src = Collector.read_id(inst)
      mats = Collector.visible_materials(inst, nil)
      dims = Collector.dims_of(inst, inst.transformation)
      info = [
        ['Loại', inst.is_a?(Sketchup::Group) ? 'Group' : 'Component'],
        ['Nhóm gắn trên tấm (dùng để chia bản vẽ)',
         Collector.link_name((model.active_path || []) + [inst], 0) || '(không có – chia theo tên group)'],
        ['Nhóm (group cha gần nhất)', Collector.group_name_of((model.active_path || []) + [inst])],
        ['Tên instance (name)', inst.name],
        ['Tên định nghĩa (definition)', inst.definition.name],
        ['Tag', inst.layer ? inst.layer.name : ''],
        ['Vật liệu gán cho nhóm', inst.material ? inst.material.display_name : '(không)'],
        ['Vật liệu hiển thị (mã)', mats.map { |m| Collector.material_code(m) }.join(' / ')],
        ['Kích thước (mm)', dims.map { |d| SheetHtml.fmt(d) }.join(' × ')],
        ['ID đọc được', id ? "#{id}   (nguồn: #{src})" : 'KHÔNG ĐỌC ĐƯỢC'],
        ['Số nhóm con', inst.definition.entities.count { |e| Collector.instance?(e) }.to_s]
      ]
      rows = dict_rows(inst, 'instance') + dict_rows(inst.definition, 'definition')
      info_html = info.map { |k, v| "<tr><th>#{h.call(k)}</th><td>#{h.call(v)}</td></tr>" }.join
      attr_html = rows.map do |o, d, k, v, spec|
        %(<tr><td>#{h.call(o)}</td><td>#{h.call(d)}</td><td>#{h.call(k)}</td><td>#{h.call(v)}</td><td><code>#{h.call(spec)}</code></td></tr>)
      end.join
      attr_html = '<tr><td colspan="5"><i>Không có attribute dictionary nào.</i></td></tr>' if attr_html.empty?
      html = <<~HTML
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font-family: "Segoe UI", Arial, sans-serif; font-size: 13px; margin: 12px; }
        table { border-collapse: collapse; width: 100%; margin-bottom: 14px; }
        th, td { border: 1px solid #bbb; padding: 3px 6px; text-align: left; vertical-align: top; }
        th { background: #f1f1f1; width: 210px; } code { background: #eef; padding: 1px 4px; }
        </style></head><body>
        <h3>Thông tin tấm</h3><table>#{info_html}</table>
        <h3>Attribute dictionaries</h3>
        <p>Nếu ID nằm trong bảng dưới, chép giá trị cột cuối (vd <code>ABF:id</code>) vào đầu ô
        <b>Nguồn ID</b> trong Cài đặt.</p>
        <table><tr><th>Của</th><th>Dictionary</th><th>Khóa</th><th>Giá trị</th><th>Nguồn ID</th></tr>#{attr_html}</table>
        </body></html>
      HTML
      dlg = UI::HtmlDialog.new(dialog_title: 'Kiểm tra thuộc tính tấm', preferences_key: 'HPBanVe_Inspector',
                               width: 760, height: 640, style: UI::HtmlDialog::STYLE_DIALOG)
      dlg.set_html(html)
      dlg.show
    end
  end
end
