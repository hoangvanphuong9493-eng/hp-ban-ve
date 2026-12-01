# encoding: UTF-8
require 'sketchup.rb'

module HPBanVe
  %w[log state settings collector view_tools sheet_html pdf_export inspector].each do |f|
    require File.join(PLUGIN_DIR, f)
  end

  ICON_DIR = File.join(PLUGIN_DIR, 'icons')

  module_function

  def report_error(e, context = nil)
    Log.error(e, context)
    Log.show_report("Lỗi khi #{context || 'chạy lệnh'}")
  end

  def collect_projects(model)
    t0 = Prof.now
    projects = Collector.projects(model)
    Prof.add(:collect, Prof.now - t0)
    if projects.empty?
      UI.messagebox('Không tìm thấy tấm nào. Hãy chọn 1 hoặc nhiều group cần lập bản vẽ.')
      return nil
    end
    projects
  end

  def file_url(path)
    'file:///' + path.tr('\\', '/').gsub(' ', '%20')
  end

  # Thư mục mặc định: lần lưu gần nhất -> thư mục file .skp -> Documents
  def default_dir(model)
    last = State.last_dir
    return last if last
    return File.dirname(model.path) unless model.path.to_s.empty?
    docs = File.join(Dir.home, 'Documents')
    File.directory?(docs) ? docs : Dir.home
  end

  def safe_name(s)
    n = s.to_s.gsub(%r{[\\/:*?"<>|]}, '_').gsub(/[[:cntrl:]]/, ' ').strip
    n = n[0, 80].strip if n.length > 80
    n = n.sub(/[. ]+\z/, '') # Windows không cho tên file kết thúc bằng dấu chấm / dấu cách
    n.empty? ? 'BanVeLapRap' : n
  end

  # Tên group dùng để đặt tên bản vẽ; group chưa đặt tên (tên tự sinh "Group 3") -> nil
  def group_title(pj)
    n = pj[:name].to_s.strip
    n.empty? || n =~ /\AGroup \d+\z/ ? nil : n
  end

  # Tên bản vẽ (tên file PDF gợi ý "<tên> BV <n>.pdf"), theo Cài đặt "Tên file PDF":
  #  - theo tên file SketchUp (mặc định, như bản cũ)
  #  - theo tên group: 1 group -> tên group đó; 2-3 group -> ghép tên "TỦ 1 + TỦ 2";
  #    nhiều hơn (xuất cả dự án) hoặc group chưa đặt tên -> tên file SketchUp
  def drawing_base(model, projects)
    title = model.title.to_s.strip
    return safe_name(title) unless Settings.file_name_mode == 'nhom'
    names = projects.map { |pj| group_title(pj) }.compact.uniq
    return safe_name(title) if names.empty?
    return safe_name(names.join(' + ')) if names.size <= 3
    safe_name(title.empty? ? names.first(3).join(' + ') : title)
  end

  # "<tên> BV <n>.pdf": n = số đầu tiên chưa có file trong thư mục.
  # Kiểm tra trực tiếp bằng File.exist? (đọc danh sách thư mục bị sai mã ký tự với tên tiếng Việt).
  def next_bv_name(dir, base)
    d = dir.to_s.dup.force_encoding('UTF-8')
    b = base.to_s.dup.force_encoding('UTF-8')
    # lớn hơn số BV đã xuất (bộ đếm) và không trùng file đã có trong thư mục
    last = State.bv_count(b)
    n = last + 1
    n += 1 while n < 10_000 && File.exist?(File.join(d, "#{b} BV #{n}.pdf"))
    Log.write("Tên file gợi ý: #{b} BV #{n}.pdf (bộ đếm: #{last}, thư mục: #{d})")
    "#{b} BV #{n}.pdf"
  rescue StandardError => e
    Log.error(e, 'đặt tên file BV')
    "#{base} BV 1.pdf"
  end

  def cmd_pdf
    model = Sketchup.active_model
    unless PdfExport.available?
      UI.messagebox('Xuất PDF cần SketchUp Pro (có LayOut).')
      return
    end
    Log.begin_run
    projects = collect_projects(model) or return
    pages = PdfExport.plan(projects)
    n_groups = projects.size
    n_sheets = projects.sum { |p| p[:assemblies].size }
    n_ov = projects.count { |p| PdfExport.has_overview?(p) }
    n_two = pages.count { |p| p[:type] == :bom }
    skipped = Collector.skipped
    Log.write("Chọn #{n_groups} group, #{n_sheets} nhóm, #{pages.size} tờ")
    Log.write("Bản vẽ nhóm: #{projects.flat_map { |p| p[:assemblies].map(&:name) }.join(', ')}")
    Log.write("Bỏ qua #{skipped.size} nhóm không có tấm có ID: #{skipped.join(', ')}") unless skipped.empty?
    skip_note = skipped.empty? ? '' : "  • bỏ qua #{skipped.size} mục không có tấm có ID hoặc đang ẩn (vd: #{skipped.first(3).join(', ')})\n"
    two_note = n_two.zero? ? '' : "  • #{n_two} nhóm tách 2 tờ (tờ hình + tờ bảng kê)\n"
    names = projects.flat_map { |p| p[:assemblies].map(&:name) }
    more = names.size > 12 ? ", … (+#{names.size - 12})" : ''
    names_note = "  • nhóm: #{names.first(12).join(', ')}#{more}\n"
    base = drawing_base(model, projects)
    msg = "Tên file PDF: #{base}\n" \
          "Sẽ xuất #{pages.size} tờ:\n" \
          "  • #{n_groups} group, #{n_ov} trang tổng thể\n" \
          "  • #{n_sheets} bản vẽ nhóm (bố cục: #{Settings::PAGE_LABELS[Settings.page_layout]})\n" \
          "#{names_note}" \
          "#{two_note}" \
          "#{skip_note}\n" \
          "File đang mở sẽ KHÔNG bị thay đổi.\nTiếp tục và chọn nơi lưu PDF?"
    return unless UI.messagebox(msg, MB_YESNO) == IDYES

    dir0 = default_dir(model)
    path = UI.savepanel('Lưu bản vẽ lắp ráp (PDF)', dir0, next_bv_name(dir0, base))
    return unless path
    path = path.dup.force_encoding('UTF-8')
    path += '.pdf' unless path =~ /\.pdf\z/i
    State.remember(path, base)
    Log.write("Lưu vào: #{path}")

    t0 = Time.now
    total, errors = PdfExport.export(model, projects, path)
    secs = (Time.now - t0).round
    Log.write("Xong: #{total} tờ, #{secs} s, #{errors.size} lỗi -> #{path}")
    if errors.empty?
      if UI.messagebox("Đã xuất #{total} tờ trong #{secs} giây:\n#{path}\n\nMở file PDF?", MB_YESNO) == IDYES
        UI.openURL(file_url(path))
      end
    else
      saved = Log.save_beside(path)
      UI.messagebox("Đã xuất #{total} tờ trong #{secs} giây, có #{errors.size} tờ lỗi.\n\n" \
                    "Nhật ký đã lưu cạnh file PDF:\n#{saved}\n\nCửa sổ chi tiết lỗi sẽ mở ra.")
      Log.show_report("Nhật ký xuất PDF – #{errors.size} lỗi")
    end
  rescue StandardError => e
    Log.save_beside(path) if defined?(path) && path
    report_error(e, 'xuất PDF')
  end

  def cmd_preview
    model = Sketchup.active_model
    projects = collect_projects(model) or return
    asms = projects.flat_map { |p| p[:assemblies] }
    dlg = UI::HtmlDialog.new(dialog_title: 'Xem trước bảng kê', preferences_key: 'HPBanVe_Preview',
                             width: 1000, height: 700, style: UI::HtmlDialog::STYLE_DIALOG)
    dlg.set_html(SheetHtml.preview_html(asms))
    dlg.show
  rescue StandardError => e
    report_error(e, 'xem trước')
  end

  def cmd_inspect
    Inspector.show(Sketchup.active_model)
  rescue StandardError => e
    report_error(e, 'kiểm tra thuộc tính')
  end

  def cmd_settings
    Settings.dialog
  rescue StandardError => e
    report_error(e, 'cài đặt')
  end

  def cmd_console
    Log.show_console
  end

  # Hiện nhật ký lần chạy gần nhất (có nút sao chép); chưa chạy lần nào thì mở file nhật ký chung
  def cmd_open_log
    if Log.lines.empty?
      p = Log.path
      File.open(p, 'a:UTF-8') {} unless File.exist?(p)
      UI.openURL(file_url(p))
    else
      Log.show_report
    end
  rescue StandardError => e
    report_error(e, 'mở nhật ký')
  end

  def make_cmd(title, tip, icon, &blk)
    cmd = UI::Command.new(title, &blk)
    cmd.tooltip = title
    cmd.status_bar_text = tip
    # Windows: dùng SVG (nét ở mọi độ phân giải, màn hình 2K/4K); máy khác: PNG
    svg = File.join(ICON_DIR, "#{icon}.svg")
    win = Sketchup.respond_to?(:platform) && Sketchup.platform == :platform_win
    small = win && File.exist?(svg) ? svg : File.join(ICON_DIR, "#{icon}_16.png")
    large = win && File.exist?(svg) ? svg : File.join(ICON_DIR, "#{icon}_24.png")
    cmd.small_icon = small if File.exist?(small)
    cmd.large_icon = large if File.exist?(large)
    cmd
  end

  unless file_loaded?(__FILE__)
    c_pdf = make_cmd('Xuất PDF bản vẽ lắp ráp', 'Chọn group rồi xuất 1 file PDF bản vẽ lắp ráp theo nhóm', 'pdf') { cmd_pdf }
    c_prev = make_cmd('Xem trước bảng kê', 'Xem nhanh bảng kê chi tiết của các group đang chọn', 'preview') { cmd_preview }
    c_id = make_cmd('Kiểm tra thuộc tính tấm (ID)', 'Xem ID, tên, vật liệu và thuộc tính của tấm đang chọn', 'id') { cmd_inspect }
    c_set = make_cmd('Cài đặt HP Bản vẽ', 'Thay đổi kiểu bản vẽ, bảng kê, nguồn ID...', 'settings') { cmd_settings }
    c_con = make_cmd('Mở Ruby Console', 'Xem lỗi và thời gian xuất (để gửi khi cần sửa lỗi)', 'console') { cmd_console }
    c_log = UI::Command.new('Xem nhật ký lỗi (sao chép để gửi)') { cmd_open_log }

    menu = UI.menu('Extensions').add_submenu(PLUGIN_NAME)
    menu.add_item(c_pdf)
    menu.add_item(c_prev)
    menu.add_separator
    menu.add_item(c_id)
    menu.add_item(c_set)
    menu.add_separator
    menu.add_item(c_con)
    menu.add_item(c_log)

    tb = UI::Toolbar.new(PLUGIN_NAME)
    [c_pdf, c_prev, c_id, c_set].each { |c| tb.add_item(c) }
    tb.add_separator
    tb.add_item(c_con)
    state = tb.respond_to?(:get_last_state) ? tb.get_last_state : TB_NEVER_SHOWN
    state == TB_NEVER_SHOWN ? tb.show : tb.restore

    UI.add_context_menu_handler do |cm|
      sel = Sketchup.active_model.selection
      next unless sel.any? { |e| Collector.instance?(e) }
      sub = cm.add_submenu(PLUGIN_NAME)
      sub.add_item(c_pdf)
      sub.add_item(c_prev)
      sub.add_item(c_id)
    end
    file_loaded(__FILE__)
  end
end
