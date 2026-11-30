# encoding: UTF-8
module HPBanVe
  # Nhật ký:
  #  - in ra Ruby Console,
  #  - giữ toàn bộ dòng của lần chạy hiện tại trong bộ nhớ (để hiện cửa sổ báo lỗi / sao chép),
  #  - ghi file nhật ký chung + khi có lỗi lưu thêm 1 file cạnh file PDF.
  module Log
    MAX_BYTES = 2_000_000

    module_function

    def dir
      base = ENV['USERPROFILE'] || Dir.home
      d = File.join(base, 'Documents', 'HP Ban ve')
      d = File.join(base, 'HP Ban ve') unless File.directory?(File.join(base, 'Documents'))
      Dir.mkdir(d) unless File.directory?(d)
      d
    rescue StandardError
      Dir.home
    end

    def path
      File.join(dir, 'nhat_ky.txt')
    end

    def last_file
      @last_file
    end

    def begin_run
      @run = []
      @errors = 0
      Prof.reset
      header
    end

    def lines
      @run || []
    end

    def error_count
      @errors || 0
    end

    def write(msg)
      line = "[#{Time.now.strftime('%H:%M:%S')}] #{msg}"
      puts "[HP Ban ve] #{line}"
      (@run ||= []) << line
      begin
        p = path
        File.delete(p) if File.exist?(p) && File.size(p) > MAX_BYTES
        File.open(p, 'a:UTF-8') { |f| f.puts(line) }
        @last_file = p
      rescue StandardError
        nil
      end
    end

    def error(e, context = nil)
      @errors = error_count + 1
      write("LỖI #{context ? "(#{context}) " : ''}#{e.class}: #{e.message}")
      (e.backtrace || []).first(10).each { |b| write("    #{b}") }
    end

    def header
      write('=' * 60)
      write("SketchUp #{Sketchup.version} | Ruby #{RUBY_VERSION} | HP Bản vẽ #{VERSION}")
    end

    # Lưu nhật ký lần chạy này cạnh file PDF: "<tên>_nhat_ky.txt"
    def save_beside(pdf_path)
      p = pdf_path.sub(/\.pdf\z/i, '') + '_nhat_ky.txt'
      File.open(p, 'w:UTF-8') { |f| f.puts(lines) }
      @last_file = p
      p
    rescue StandardError
      nil
    end

    def show_console
      SKETCHUP_CONSOLE.show if defined?(SKETCHUP_CONSOLE)
    rescue StandardError
      nil
    end

    # Cửa sổ hiện nhật ký lần chạy + nút sao chép
    def show_report(title = 'Nhật ký HP Bản vẽ')
      text = lines.empty? ? '(Chưa có dữ liệu)' : lines.join("\n")
      esc = text.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
      file = @last_file ? "File: #{@last_file.gsub('&', '&amp;').gsub('<', '&lt;')}" : ''
      html = <<~HTML
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font-family: "Segoe UI", Arial, sans-serif; font-size: 13px; margin: 10px; }
        pre { background: #111; color: #e5e5e5; padding: 10px; height: 440px; overflow: auto;
              font-family: Consolas, monospace; font-size: 12px; white-space: pre-wrap; }
        button { font-size: 13px; padding: 5px 14px; margin-right: 8px; }
        .ok { color: #16a34a; margin-left: 8px; }
        </style></head><body>
        <div><button onclick="copyAll()">Sao chép toàn bộ</button>
        <button onclick="sketchup.console()">Mở Ruby Console</button><span id="m" class="ok"></span></div>
        <p>Bấm <b>Sao chép toàn bộ</b> rồi dán gửi để sửa lỗi. #{file}</p>
        <pre id="t">#{esc}</pre>
        <script>
        function done(){ document.getElementById('m').innerText='Đã sao chép'; }
        function oldCopy(t){
          var a=document.createElement('textarea'); a.value=t; document.body.appendChild(a);
          a.select(); try { document.execCommand('copy'); } catch(e) {} document.body.removeChild(a); done();
        }
        function copyAll(){
          var t=document.getElementById('t').innerText;
          if (navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(t).then(done, function(){ oldCopy(t); });
          } else { oldCopy(t); }
        }
        </script></body></html>
      HTML
      dlg = UI::HtmlDialog.new(dialog_title: title, preferences_key: 'HPBanVe_Log',
                               width: 820, height: 620, style: UI::HtmlDialog::STYLE_DIALOG)
      dlg.add_action_callback('console') { |_ctx| show_console }
      dlg.set_html(html)
      dlg.show
    rescue StandardError => e
      puts "[HP Ban ve] Không mở được cửa sổ nhật ký: #{e.message}"
      show_console
    end
  end

  # Đo thời gian từng phần của 1 lần xuất (bắn tia, chụp ảnh, bảng kê, ghi PDF...) và in 1 bảng
  # tổng hợp vào nhật ký -> biết chính xác phần nào chậm trên máy người dùng.
  # Chi phí đo rất nhỏ (đồng hồ đơn điệu, cộng dồn vào Hash).
  module Prof
    LABELS = [
      [:collect, 'Thu thập tấm / nhóm'],
      [:capture, 'Chụp hình (tổng)'],
      [:isolate, '  ẩn / hiện tấm'],
      [:raytest, '  bắn tia tìm điểm nhìn thấy'],
      [:write_image, '  write_image (ảnh PNG)'],
      [:draw, 'Dựng trang LayOut (tổng)'],
      [:place_image, '  đặt ảnh'],
      [:balloons_calc, '  tính vị trí số chỉ dẫn'],
      [:balloons_draw, '  vẽ số chỉ dẫn'],
      [:bom, '  bảng kê'],
      [:dims, '  kích thước hình 3D'],
      [:strip, '  khung tên'],
      [:pdf, 'LayOut render + ghi PDF']
    ].freeze

    module_function

    def reset
      @t = Hash.new(0.0)
      @n = Hash.new(0)
      @x = Hash.new(0.0)
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # Prof.time(:bom) { ... } -> trả về kết quả của khối lệnh
    def time(key, extra = 0.0)
      t0 = now
      yield
    ensure
      add(key, now - t0, extra)
    end

    def add(key, secs, extra = 0.0)
      reset unless @t
      @t[key] += secs
      @n[key] += 1
      @x[key] += extra
    end

    def count(key)
      @n ? @n[key] : 0
    end

    def report
      return if @t.nil? || @t.empty?
      Log.write('--- Thời gian từng phần ---')
      LABELS.each do |key, label|
        next unless @n[key] > 0
        more = case key
               when :raytest then format('  (%d tia)', @n[key])
               when :write_image then format('  (%d ảnh, %.0f triệu điểm ảnh)', @n[key], @x[key])
               when :bom then format('  (%d bảng)', @n[key])
               else ''
               end
        Log.write(format('%-34s %7.1f s%s', label, @t[key], more))
      end
    rescue StandardError
      nil
    end
  end
end
