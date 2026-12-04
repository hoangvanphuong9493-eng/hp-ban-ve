# encoding: UTF-8
# Bản vẽ lắp ráp nội thất (Furniture Assembly Drawing) - loader
# SketchUp 2023 – 2026
require 'sketchup.rb'
require 'extensions.rb'

module HPBanVe
  PLUGIN_ID  = 'hp_ban_ve'.freeze
  PLUGIN_NAME = 'HP Bản vẽ'.freeze
  PLUGIN_DIR = File.join(File.dirname(__FILE__), PLUGIN_ID)
  VERSION    = '3.9.0'.freeze

  unless file_loaded?(__FILE__)
    ext = SketchupExtension.new(PLUGIN_NAME, File.join(PLUGIN_DIR, 'main'))
    ext.description = 'Xuất PDF bản vẽ lắp ráp nội thất theo nhóm (tên nhóm gắn trên tấm hoặc tên group): ' \
                      'trang tổng thể, số chỉ dẫn, bảng kê (ID, kích thước, mã vật liệu). ' \
                      'Không thay đổi file đang mở.'
    ext.version   = VERSION
    ext.creator   = 'HP'
    Sketchup.register_extension(ext, true)
    file_loaded(__FILE__)
  end
end
