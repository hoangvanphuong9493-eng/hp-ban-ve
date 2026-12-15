# encoding: UTF-8
# Kiểm thử ngoài SketchUp: giả lập tối thiểu API, so sánh hàm mới với bản gốc v3.6.0.
# Chạy: ruby -I test/stub test/run_tests.rb hp_ban_ve
require 'tmpdir'

PLUGIN = File.expand_path(ARGV[0] || 'hp_ban_ve')
TEST_DIR = __dir__
ENV['USERPROFILE'] = Dir.mktmpdir('hpbv_home')

# ---------- giả lập SketchUp ----------
$counts = Hash.new(0)
def file_loaded?(_f); true; end      # bỏ qua phần tạo menu / toolbar trong main.rb
def file_loaded(_f); end

module Sketchup
  def self.read_default(_k, _key, d); d; end
  def self.write_default(*); end
  def self.version; '24.0.0'; end
  class Color
    attr_reader :rgb
    def initialize(*a); @rgb = a; end
    def ==(o); o.is_a?(Color) && o.rgb == rgb; end
  end
  class Group
    attr_accessor :hidden, :layer, :definition, :name
    def initialize(defn, hidden = false); @definition = defn; @hidden = hidden; @name = ''; end
    def hidden?; @hidden; end
  end
  class ComponentInstance < Group; end
  class Face; end
end

class FakeDef
  attr_reader :entities, :name
  def initialize(ents, name = 'Def'); @entities = ents; @name = name; end
end

class V3
  attr_reader :x, :y, :z
  def initialize(x, y, z); @x, @y, @z = x.to_f, y.to_f, z.to_f; end
  def reverse; V3.new(-x, -y, -z); end
  def offset(v, len); V3.new(x + v.x * len, y + v.y * len, z + v.z * len); end
end

module HPBanVe
  PLUGIN_ID = 'hp_ban_ve'.freeze
  PLUGIN_DIR = PLUGIN
  VERSION = 'test'.freeze
end

$LOAD_PATH.unshift(File.join(TEST_DIR, 'stub'))
require File.join(PLUGIN, 'main')

# bản gốc: đổi tên module để nạp song song
module HPBanVeOld
  Log = HPBanVe::Log
  Settings = HPBanVe::Settings
end
%w[view_tools pdf_export].each do |f|
  src = File.read(File.join(TEST_DIR, 'baseline_3.6.0', "#{f}.rb"), encoding: 'UTF-8').sub('module HPBanVe', 'module HPBanVeOld')
  HPBanVeOld.module_eval(src.sub(/\A.*?module HPBanVeOld\n/m, '').sub(/end\s*\z/, ''), "baseline_3.6.0/#{f}.rb")
end

$fail = 0
$pass = 0
def check(name, cond)
  if cond
    $pass += 1
  else
    $fail += 1
    puts "FAIL: #{name}"
  end
end

srand(1234)
New = HPBanVe
Old = HPBanVeOld

# 1) bề rộng chữ: kết quả y hệt bản gốc
chars = ('a'..'z').to_a + ('A'..'Z').to_a + %w[Đ đ Ư ư Ơ ơ Ấ ầ Ế ể Ọ ộ 0 1 9 . , : ( ) [ ] | ! ' ; × –] + [' ']
2000.times do
  s = Array.new(rand(0..40)) { chars.sample }.join
  fs = [4.5, 5.75, 7.0, 9.5, 11.5].sample
  b = [true, false].sample
  check("text_w #{s.inspect}", New::PdfExport.text_w(s, fs, b) == Old::PdfExport.text_w(s, fs, b))
end
check('text_w nil', New::PdfExport.text_w(nil, 8.0) == Old::PdfExport.text_w(nil, 8.0))

# 2) cắt đoạn thẳng: y hệt bản gốc
20_000.times do
  pts = Array.new(4) { [rand * 10 - 5, rand * 10 - 5] }
  pts[2] = pts[0].dup if rand < 0.05 # trường hợp chạm đầu mút
  check('seg_cross', New::ViewTools.seg_cross?(*pts) == Old::ViewTools.seg_cross?(*pts))
end

# 3) xếp số chỉ dẫn: kết quả y hệt bản gốc
def rand_sets(n)
  Array.new(n) do |i|
    cx = rand * 8 + 1
    cy = rand * 8 + 1
    { row: "r#{i}", hidden: rand < 0.2, cands: Array.new(rand(1..30)) { [cx + rand - 0.5, cy + rand - 0.5] } }
  end
end

def deep(o)
  Marshal.load(Marshal.dump(o))
end

def norm(placed)
  placed.map { |b| [b[:row], b[:x], b[:y], b[:bx], b[:by], b[:slot], b[:hidden]] }
end

60.times do |k|
  sets = rand_sets(rand(1..45))
  segs = Array.new(rand(0..200)) { [[rand * 10, rand * 10], [rand * 10, rand * 10]] }
  hulls = k.even? ? [] : Array.new(5) { Array.new(6) { [rand * 10, rand * 10] } }.map { |h| New::ViewTools.convex_hull(h) }
  a, ra = New::ViewTools.smart_balloons(deep(sets), 0.5, 0.5, 9.5, 9.5, 0.12, segs, hulls)
  b, rb = Old::ViewTools.smart_balloons(deep(sets), 0.5, 0.5, 9.5, 9.5, 0.12, segs, hulls)
  check("smart_balloons #{k}", norm(a) == norm(b) && ra == rb)
  anchors = sets.map { |s| { row: s[:row], x: s[:cands][0][0], y: s[:cands][0][1] } }
  pa, = New::ViewTools.perimeter_balloons(deep(anchors), 0.5, 0.5, 9.5, 9.5, 0.12)
  pb, = Old::ViewTools.perimeter_balloons(deep(anchors), 0.5, 0.5, 9.5, 9.5, 0.12)
  check("perimeter_balloons #{k}", norm(pa) == norm(pb))
end

# 4) rendering options: giá trị không đổi thì không gán lại
class CountingOpts < Hash
  attr_reader :writes
  def []=(k, v); (@writes ||= []) << k; super; end
end
ro = CountingOpts.new
ro['RenderMode'] = 2
ro['BackgroundColor'] = Sketchup::Color.new(255, 255, 255)
ro.writes.clear
New::ViewTools.safe_set(ro, 'RenderMode', 2)
New::ViewTools.safe_set(ro, 'BackgroundColor', Sketchup::Color.new(255, 255, 255))
check('safe_set bỏ gán trùng', ro.writes.empty?)
New::ViewTools.safe_set(ro, 'RenderMode', 1)
New::ViewTools.safe_set(ro, 'NewKey', false)
check('safe_set vẫn gán khi khác', ro.writes == %w[RenderMode NewKey] && ro['RenderMode'] == 1)

# 5) bắn tia: dòng nhiều tấm -> tấm gần trước, tấm 2 chỉ khi tấm đầu bị che
class FakePart
  attr_reader :instance, :wc, :vis
  def initialize(z, vis); @instance = Object.new; @wc = V3.new(0, 0, z); @vis = vis; end
  def world_center; @wc; end
  def face_grid(_d, _depth); Array.new(27) { |i| V3.new(i, 0, @wc.z) }; end
end
class FakeRow
  attr_reader :parts
  def initialize(parts); @parts = parts; end
end
d = V3.new(0, 0, -1) # nhìn từ trên xuống: z lớn = gần người nhìn
near = FakePart.new(10, true)
far = FakePart.new(0, true)
far2 = FakePart.new(-5, true)
m = Class.new do
  attr_reader :rays
  def initialize; @rays = 0; end
  def raytest(r, _w)
    @rays += 1
    [r[0], [$owner]]
  end
end
mdl = m.new
$owner = near.instance
out = New::PdfExport.visible_candidates(mdl, FakeRow.new([far, far2, near]), d, d.reverse, 100.0)
check('tấm gần nhất được xét, 27 tia thay vì 54', mdl.rays == 27 && out.size == 27)
mdl2 = m.new
$owner = far.instance # tấm gần bị che hoàn toàn -> phải xét thêm tấm thứ 2
out2 = New::PdfExport.visible_candidates(mdl2, FakeRow.new([far2, near, far]), d, d.reverse, 100.0)
check('tấm gần bị che -> xét tấm thứ 2', mdl2.rays == 54 && out2.size == 27)
mdl3 = m.new
$owner = near.instance
New::PdfExport.visible_candidates(mdl3, FakeRow.new([near]), d, d.reverse, 100.0)
check('dòng 1 tấm: 27 tia', mdl3.rays == 27)
check('đếm tia vào bảng đo', HPBanVe::Prof.count(:raytest) == 27 + 54 + 27)

# 6) ảnh nằm gọn trong ô -> không cần clip
check('inside_slot? trong', New::PdfExport.inside_slot?([12, 12, 50, 50], [10, 10, 60, 60], 0.2))
check('inside_slot? tràn', !New::PdfExport.inside_slot?([9, 12, 50, 50], [10, 10, 60, 60], 0.2))

# 7) tên file PDF: mặc định theo tên file SketchUp (như bản cũ); tùy chọn theo tên group
FakeModelT = Struct.new(:title)
pj = ->(n) { { name: n } }
check('mặc định theo tên file', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('TỦ BẾP')]) == 'Nha A')
HPBanVe::Settings.set('file_name', 'nhom')
check('1 group', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('TỦ BẾP')]) == 'TỦ BẾP')
check('2 group', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('TỦ 1'), pj.call('TỦ 2')]) == 'TỦ 1 + TỦ 2')
check('trùng tên', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('TỦ 1'), pj.call('TỦ 1')]) == 'TỦ 1')
check('>3 group -> tên file', New.drawing_base(FakeModelT.new('Nha A'), %w[A B C D].map(&pj)) == 'Nha A')
check('>3 group, model chưa lưu', New.drawing_base(FakeModelT.new(''), %w[A B C D].map(&pj)) == 'A + B + C')
check('group chưa đặt tên', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('Group 3')]) == 'Nha A')
check('ký tự cấm', New.drawing_base(FakeModelT.new('x'), [pj.call('TỦ 1/2: "A"')]) == 'TỦ 1_2_ _A_')
check('chưa lưu + chưa tên', New.drawing_base(FakeModelT.new(''), [pj.call('Group 1')]) == 'BanVeLapRap')
check('dấu chấm cuối', New.drawing_base(FakeModelT.new('x'), [pj.call('TỦ.')]) == 'TỦ')
HPBanVe::Settings.set('file_name', 'model')
check('cài đặt theo tên file', New.drawing_base(FakeModelT.new('Nha A'), [pj.call('TỦ BẾP')]) == 'Nha A')

# 8) collector: nhớ danh sách con theo định nghĩa, kết quả như cũ
leaf_def = FakeDef.new(Array.new(6) { Sketchup::Face.new })
leaf = Sketchup::Group.new(leaf_def)
hid = Sketchup::Group.new(leaf_def, true)
box_def = FakeDef.new([leaf, hid, Sketchup::Face.new])
box = Sketchup::Group.new(box_def)
C = HPBanVe::Collector
C.reset_cache
def C.read_id(*); [nil, nil]; end
check('kids_of bỏ tấm ẩn', C.kids_of(box_def, nil) == [leaf])
check('kids_of nhớ lại', C.kids_of(box_def, nil).equal?(C.kids_of(box_def, nil)))
check('leaf_node? tấm', C.leaf_node?(leaf, nil))
check('leaf_node? hộp', !C.leaf_node?(box, nil))
check('panel_count', C.panel_count(box, nil) == 1)
C.reset_cache
check('reset_cache xóa nhớ', C.instance_variable_get(:@kids_memo).empty?)

# 9) bảng đo thời gian in ra được
HPBanVe::Prof.time(:bom) { 1 + 1 }
r = HPBanVe::Prof.time(:pdf) { 42 }
check('Prof.time trả về kết quả khối lệnh', r == 42)
HPBanVe::Log.begin_run
HPBanVe::Prof.add(:write_image, 0.5, 3.2)
HPBanVe::Prof.add(:raytest, 0.25)
HPBanVe::Prof.report
txt = HPBanVe::Log.lines.join("\n")
check('báo cáo có write_image', txt.include?('write_image') && txt.include?('3 triệu điểm ảnh'))

# 10) đường dài 0 (nhãn tên nhóm đè đúng lên điểm nó trỏ, trang tổng thể): không được làm hỏng cả trang
module Geom
  class Point2d
    attr_reader :x, :y
    def initialize(x, y); @x, @y = x.to_f, y.to_f; end
  end
end
module Layout
  class Path
    def initialize(a, b)
      raise ArgumentError, 'The length between start point and end point must be non-zero' if a.x == b.x && a.y == b.y
    end
    def style; Object.new.tap { |o| def o.method_missing(*); end; def o.respond_to_missing?(*); true; end }; end
    def style=(_s); end
  end
end
class FakeDoc
  attr_reader :added
  def initialize; @added = []; end
  def add_entity(e, *_); @added << e; end
end
doc = FakeDoc.new
ok = begin
  New::PdfExport.line(doc, nil, nil, 1.5, 2.5, 1.5, 2.5, nil, 0.3)
  true
rescue ArgumentError
  false
end
check('đường dài 0: bỏ qua, không báo lỗi', ok && doc.added.empty?)
New::PdfExport.line(doc, nil, nil, 1.0, 1.0, 2.0, 1.5, nil, 0.3)
check('đường bình thường vẫn vẽ', doc.added.size == 1)

puts "#{$pass} đạt, #{$fail} lỗi"
exit($fail.zero? ? 0 : 1)
