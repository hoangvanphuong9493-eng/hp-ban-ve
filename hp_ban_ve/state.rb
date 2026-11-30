# encoding: UTF-8
require 'json'

module HPBanVe
  # Trạng thái lưu trong file UTF-8 (Documents\HP Ban ve\trang_thai.json):
  #  - last_dir: thư mục lưu PDF lần gần nhất
  #  - bv: { "<tên file SketchUp>" => số BV lớn nhất đã xuất }
  # Không dùng Sketchup.write_default vì nó làm hỏng ký tự tiếng Việt (vd "Máy tính").
  module State
    module_function

    def path
      File.join(Log.dir, 'trang_thai.json')
    end

    def load
      return {} unless File.exist?(path)
      data = JSON.parse(File.read(path, encoding: 'UTF-8'))
      data.is_a?(Hash) ? data : {}
    rescue StandardError => e
      Log.write("Không đọc được trạng thái: #{e.message}")
      {}
    end

    def save(data)
      File.open(path, 'w:UTF-8') { |f| f.write(JSON.pretty_generate(data)) }
    rescue StandardError => e
      Log.write("Không ghi được trạng thái: #{e.message}")
    end

    def utf8(s)
      s.to_s.dup.force_encoding('UTF-8')
    end

    def last_dir
      d = utf8(load['last_dir'])
      !d.empty? && File.directory?(d) ? d : nil
    end

    def bv_count(base)
      (load['bv'] || {})[utf8(base)].to_i
    end

    # Ghi lại sau khi người dùng bấm Lưu
    def remember(pdf_path, base)
      data = load
      data['last_dir'] = utf8(File.dirname(pdf_path))
      name = utf8(File.basename(pdf_path, '.*'))
      m = name.match(/\bBV\s*(\d+)\s*\z/i)
      if m
        data['bv'] ||= {}
        k = utf8(base)
        data['bv'][k] = [data['bv'][k].to_i, m[1].to_i].max
      end
      save(data)
    end
  end
end
