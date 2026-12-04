# encoding: UTF-8
# Kiểm thử chia bản vẽ theo tên nhóm gắn trên tấm (HP_LINK3 > group_name) trên 1 model giả
# có cấu trúc giống file thật: TỦ 1 / TỦ 3 nằm lẫn trong 2 group con của 1 group lớn, các tấm
# "PT DIỀM" mỗi tấm 1 group riêng ở ngoài cùng, "PN LAM" vừa trong vách vừa đứng rời...
# Chạy: ruby -I test/stub test/collector_link_test.rb hp_ban_ve
require 'tmpdir'

PLUGIN = File.expand_path(ARGV[0] || 'hp_ban_ve')
ENV['USERPROFILE'] = Dir.mktmpdir('hpbv_home')
def file_loaded?(_f); true; end
def file_loaded(_f); end

# ---------- giả lập Geom (chỉ tịnh tiến, không xoay) ----------
module Geom
  class Vector3d
    attr_reader :x, :y, :z
    def initialize(x = 0, y = 0, z = 0); @x, @y, @z = x.to_f, y.to_f, z.to_f; end
    def length; Math.sqrt(x * x + y * y + z * z); end
    def normalize; l = length; l > 0 ? Vector3d.new(x / l, y / l, z / l) : self; end
    def reverse; Vector3d.new(-x, -y, -z); end
    def dot(o); x * o.x + y * o.y + z * o.z; end
    def cross(o); Vector3d.new(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x); end
    def +(o); Vector3d.new(x + o.x, y + o.y, z + o.z); end
    def transform(_t); self; end
    def axes; [Vector3d.new(1, 0, 0), Vector3d.new(0, 1, 0), self]; end
  end

  class Point3d
    attr_reader :x, :y, :z
    def initialize(x = 0, y = 0, z = 0); @x, @y, @z = x.to_f, y.to_f, z.to_f; end
    def -(o); Vector3d.new(x - o.x, y - o.y, z - o.z); end
    def transform(t); Point3d.new(x + t.dx, y + t.dy, z + t.dz); end
    def offset(v, l = 1.0); Point3d.new(x + v.x * l, y + v.y * l, z + v.z * l); end
  end

  class Transformation
    attr_reader :dx, :dy, :dz
    def initialize(dx = 0, dy = 0, dz = 0); @dx, @dy, @dz = dx.to_f, dy.to_f, dz.to_f; end
    def *(o)
      o.is_a?(Transformation) ? Transformation.new(dx + o.dx, dy + o.dy, dz + o.dz) : o.transform(self)
    end
    def xaxis; Vector3d.new(1, 0, 0); end
    def yaxis; Vector3d.new(0, 1, 0); end
    def zaxis; Vector3d.new(0, 0, 1); end
  end

  class BoundingBox
    attr_reader :min, :max
    def add(*pts)
      pts.flatten.each do |p|
        @min = @min ? Point3d.new([@min.x, p.x].min, [@min.y, p.y].min, [@min.z, p.z].min) : p
        @max = @max ? Point3d.new([@max.x, p.x].max, [@max.y, p.y].max, [@max.z, p.z].max) : p
      end
      self
    end
    def empty?; @min.nil?; end
    def width; max.x - min.x; end
    def height; max.y - min.y; end
    def depth; max.z - min.z; end
    def diagonal; Math.sqrt(width**2 + height**2 + depth**2); end
    def center; Point3d.new((min.x + max.x) / 2, (min.y + max.y) / 2, (min.z + max.z) / 2); end
    def corner(i)
      Point3d.new(i & 1 == 0 ? min.x : max.x, i & 2 == 0 ? min.y : max.y, i & 4 == 0 ? min.z : max.z)
    end
  end
end
X_AXIS = Geom::Vector3d.new(1, 0, 0)
Y_AXIS = Geom::Vector3d.new(0, 1, 0)
Z_AXIS = Geom::Vector3d.new(0, 0, 1)
class Numeric
  def to_mm; self * 25.4; end
end

# ---------- giả lập Sketchup ----------
module Sketchup
  def self.read_default(_k, _key, d); d; end
  def self.write_default(*); end
  def self.version; '24.0.0'; end
  class Color
    def initialize(*a); @a = a; end
  end
  class Face
    attr_reader :area, :normal, :material
    def initialize(area, normal); @area = area; @normal = normal; @material = nil; end
  end
  class Layer
    attr_reader :name
    def initialize(n); @name = n; end
    def visible?; true; end
  end
  class Definition
    attr_reader :entities, :name, :bounds
    def initialize(name, ents, bb = nil)
      @name = name
      @entities = ents
      @bounds = bb || begin
        b = Geom::BoundingBox.new
        ents.each { |e| b.add(e.bounds.min, e.bounds.max) if e.respond_to?(:bounds) && e.bounds && !e.bounds.empty? }
        b
      end
      @attrs = {}
    end
    def get_attribute(d, k); (@attrs[d] || {})[k]; end
    def attribute_dictionaries; nil; end
  end
  class Group
    attr_accessor :name, :definition, :transformation, :layer, :hidden
    def initialize(name, defn, tr = Geom::Transformation.new, attrs = {})
      @name = name
      @definition = defn
      @transformation = tr
      @attrs = attrs
      @hidden = false
      @layer = nil
    end
    def hidden?; @hidden; end
    def material; nil; end
    def get_attribute(d, k); (@attrs[d] || {})[k]; end
    def attribute_dictionaries; nil; end
    def bounds
      b = Geom::BoundingBox.new
      return b if definition.bounds.empty?
      (0..7).each { |i| b.add(definition.bounds.corner(i).transform(transformation)) }
      b
    end
    def persistent_id; object_id; end
    def inspect; "#<G #{name}>"; end
  end
  class ComponentInstance < Group; end
end

class FakeModel
  attr_reader :entities, :selection
  def initialize(ents, sel = []); @entities = ents; @selection = sel; end
  def active_entities; @entities; end
  def active_path; nil; end
end

module HPBanVe
  PLUGIN_ID = 'hp_ban_ve'.freeze
  PLUGIN_DIR = PLUGIN
  VERSION = 'test'.freeze
end
$LOAD_PATH.unshift(File.join(__dir__, 'stub'))
require File.join(PLUGIN, 'main')

# ---------- dựng model ----------
def panel(name, x, y, z, nhom = nil, w: 20, h: 0.7, d: 30)
  bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(w, h, d))
  faces = [[w * d, [0, 1, 0]], [w * d, [0, -1, 0]], [w * h, [0, 0, 1]], [w * h, [0, 0, -1]], [h * d, [1, 0, 0]],
           [h * d, [-1, 0, 0]]].map { |a, n| Sketchup::Face.new(a, Geom::Vector3d.new(*n)) }
  defn = Sketchup::Definition.new("Group##{rand(1000)}", faces, bb)
  attrs = nhom ? { 'HP_LINK3' => { 'group_name' => nhom } } : {}
  Sketchup::Group.new(name, defn, Geom::Transformation.new(x, y, z), attrs)
end

def group(name, kids, attrs = {}, x: 0)
  Sketchup::Group.new(name, Sketchup::Definition.new('Group#1', kids), Geom::Transformation.new(x, 0, 0), attrs)
end

khung_trai = group('KHUNG TRÁI', [panel('[1] Hồi trái', 0, 0, 0, 'TỦ 1'), panel('[2] Nóc', 1, 0, 30, 'TỦ 1'),
                                  panel('[3] Cánh', 2, 0, 0, 'TỦ 3')])
khung_phai = group('KHUNG PHẢI', [panel('[4] Cánh', 40, 0, 0, 'TỦ 3'), panel('[5] Hồi phải', 60, 0, 0, 'TỦ 3'),
                                  panel('[6] Đáy', 41, 0, 1, 'TỦ 1'), panel('[50] Đợt', 45, 0, 10)])
tu_bep = group('TỦ BẾP', [khung_trai, khung_phai])
diem = (1..3).map { |i| panel("[#{8 + i}] Group##{320 + i}", 200 + i * 30, 0, 0, 'PT DIỀM') }
vach = group('VÁCH', [panel('[20] Lam', 400, 0, 0, 'PN LAM'), panel('[21] Lam', 410, 0, 0, 'PN LAM'),
                      panel('[22] Tấm vách', 420, 0, 0, 'PN VÁCH')])
lam_roi = panel('[23] Lam', 900, 0, 0, 'PN LAM')
cum = group('CỤM', [group('', [panel('[30] Hồi', 600, 0, 0), panel('[31] Hồi', 620, 0, 0), panel('[32] Nóc', 600, 0, 30)],
                          { 'HP_LINK3' => { 'group_name' => 'TỦ 6' } })])
nhan = panel('Nhãn', 0, 0, 0)
nhan.layer = Sketchup::Layer.new('HP_NHAN')
all = [tu_bep, *diem, vach, lam_roi, cum, nhan]

$fail = 0
$pass = 0
def check(name, cond, info = nil)
  if cond
    $pass += 1
  else
    $fail += 1
    puts "FAIL: #{name} #{info}"
  end
end

C = HPBanVe::Collector
summary = lambda do |pjs|
  pjs.map { |pj| [pj[:name], pj[:assemblies].map { |a| [a.name, a.parts.map { |p| p.instance.name }.sort] }] }
end

# 1) chọn tất cả (Ctrl+A, cả nhãn)
pjs = C.projects(FakeModel.new(all, all))
s = summary.call(pjs)
names = s.flat_map { |_, as| as.map(&:first) }
puts s.inspect
check('nhãn HP_NHAN không thành bản vẽ', names.none? { |n| n =~ /Nhãn/ } && C.skipped.none? { |n| n =~ /Nhãn/ }, C.skipped)
tu = s.find { |n, _| n == 'TỦ BẾP' }
check('TỦ BẾP: chia theo TỦ 1 / TỦ 3 gắn trên tấm + nhóm KHUNG PHẢI còn lại',
      tu && tu[1] == [['KHUNG PHẢI', ['[50] Đợt']], ['TỦ 1', ['[1] Hồi trái', '[2] Nóc', '[6] Đáy']],
                      ['TỦ 3', ['[3] Cánh', '[4] Cánh', '[5] Hồi phải']]], tu.inspect)
tu1 = pjs.find { |pj| pj[:name] == 'TỦ BẾP' }[:assemblies].find { |a| a.name == 'TỦ 1' }
check('TỦ 1: gốc bản vẽ = group chung (TỦ BẾP)', tu1.instance.name == 'TỦ BẾP' && tu1.path.size == 1)
check('TỦ 1: cột Nhóm trong bảng kê', tu1.rows.all? { |r| r.group_name == 'TỦ 1' } && tu1.rows.size == 3)
check('PT DIỀM: 3 group rời -> 1 bản vẽ', s.count { |n, _| n == 'PT DIỀM' } == 1 &&
      s.find { |n, _| n == 'PT DIỀM' }[1] == [['PT DIỀM', ['[10] Group#322', '[11] Group#323', '[9] Group#321']]])
pd = pjs.find { |pj| pj[:name] == 'PT DIỀM' }
check('PT DIỀM: giữ hiện cả 3 group khi chụp', pd[:tops].size == 3 && pd[:roots].size == 3)
check('PN LAM: trong vách + tấm rời -> 1 bản vẽ', s.find { |n, _| n == 'PN LAM' }&.last == [['PN LAM', ['[20] Lam', '[21] Lam', '[23] Lam']]])
check('VÁCH: chỉ còn PN VÁCH', s.find { |n, _| n == 'VÁCH' }&.last == [['PN VÁCH', ['[22] Tấm vách']]])
check('TỦ 6: tên nhóm gắn trên group cha', s.find { |n, _| n == 'TỦ 6' }&.last&.map(&:first) == ['TỦ 6'])
check('mỗi nhóm đúng 1 bản vẽ', names.tally.values.all? { |v| v == 1 }, names.tally)
check('số LR liên tục', pjs.flat_map { |pj| pj[:assemblies].map(&:index) } == (1..names.size).to_a)
check('thứ tự tờ theo tên', s.map(&:first) == ['PN LAM', 'PT DIỀM', 'TỦ 6', 'TỦ BẾP', 'VÁCH'], s.map(&:first))

# 2) chỉ chọn 1 tấm PT DIỀM -> 1 bản vẽ tên PT DIỀM
pjs2 = C.projects(FakeModel.new(all, [diem[0]]))
check('1 tấm PT DIỀM', summary.call(pjs2) == [['PT DIỀM', [['PT DIỀM', ['[9] Group#321']]]]], summary.call(pjs2))

# 3) tắt (ô Tên nhóm gắn trên tấm để trống) -> như bản cũ, theo tên group
HPBanVe::Settings.set('group_attr', '')
s3 = summary.call(C.projects(FakeModel.new(all, [tu_bep])))
check('tắt -> theo tên group con', s3 == [['TỦ BẾP', [['KHUNG PHẢI', ['[4] Cánh', '[50] Đợt', '[5] Hồi phải', '[6] Đáy']],
                                                     ['KHUNG TRÁI', ['[1] Hồi trái', '[2] Nóc', '[3] Cánh']]]]], s3)
HPBanVe::Settings.set('group_attr', 'HP_LINK3:group_name')

# 4) kế hoạch trang chạy được với dữ liệu mới (bố cục, số tờ)
HPBanVe::Settings.set('split_views', false) # bố cục kiểu cũ: không cần ViewTools.direction đầy đủ
pages = HPBanVe::PdfExport.plan(C.projects(FakeModel.new(all, all)))
check('kế hoạch trang', pages.count { |p| p[:type] == :overview } == 1 && pages.count { |p| p[:type] == :sheet } == names.size,
      pages.map { |p| p[:type] }.tally)

# 5) model KHÔNG có tên nhóm gắn trên tấm: kết quả y hệt bản 3.6.0
module HPBanVeOld
  Settings = HPBanVe::Settings
  ViewTools = HPBanVe::ViewTools
  Log = HPBanVe::Log
end
src = File.read(File.join(__dir__, 'baseline_3.6.0', 'collector.rb'), encoding: 'UTF-8')
HPBanVeOld.module_eval(src.sub(/\A.*?module HPBanVe\n/m, '').sub(/end\s*\z/, ''), 'baseline_3.6.0/collector.rb')
strip = lambda do |ents|
  ents.each do |e|
    e.instance_variable_set(:@attrs, {})
    strip.call(e.definition.entities.grep(Sketchup::Group))
  end
end
plain = [tu_bep, *diem, vach, lam_roi, cum]
strip.call(plain)
[plain, [tu_bep], [vach, lam_roi], [diem[0]]].each_with_index do |sel, i|
  a = summary.call(C.projects(FakeModel.new(plain, sel)))
  b = summary.call(HPBanVeOld::Collector.projects(FakeModel.new(plain, sel)))
  check("không có nhóm trên tấm = bản 3.6.0 (#{i})", a == b, [a, b].inspect)
end

# 6) trang tổng thể bếp chữ L: phải nhìn từ PHÍA TRƯỚC dãy tủ chính (trước đây bị nhìn từ phía sau)
#    dãy 1: 3 tủ dọc trục x, lưng sát tường y = 24, cánh ở y = 0 quay ra -y (về phía người nhìn)
#    dãy 2: 2 tủ dọc trục y (từ y = 0 kéo về phía người nhìn), lưng sát tường x = 0, cánh quay ra +x
def tu(name, x, y, along_x)
  if along_x
    kids = [panel('[1] Hồi trái', x, y, 0, w: 0.7, h: 24, d: 30), panel('[2] Hồi phải', x + 23.3, y, 0, w: 0.7, h: 24, d: 30),
            panel('[3] Đáy', x, y, 0, w: 24, h: 24, d: 0.7), panel('[4] Hậu', x, y + 23.3, 0, w: 24, h: 0.7, d: 30),
            panel('[5] Cánh', x, y - 0.7, 0, w: 24, h: 0.7, d: 30)]
  else
    kids = [panel('[1] Hồi trái', x, y, 0, w: 24, h: 0.7, d: 30), panel('[2] Hồi phải', x, y + 23.3, 0, w: 24, h: 0.7, d: 30),
            panel('[3] Đáy', x, y, 0, w: 24, h: 24, d: 0.7), panel('[4] Hậu', x, y, 0, w: 0.7, h: 24, d: 30),
            panel('[5] Cánh', x + 24, y, 0, w: 0.7, h: 24, d: 30)]
  end
  group(name, kids)
end
bep_l = group('BẾP L', [tu('BD2', 24, 0, true), tu('BD3', 48, 0, true), tu('BD4', 72, 0, true),
                        tu('BD1', 0, -24, false), tu('TB2', 0, -48, false)])
pj_l = C.projects(FakeModel.new([bep_l], [bep_l])).first
f = pj_l[:overview].front
check('bếp chữ L: tổng thể nhìn từ phía trước dãy chính', f && f.y < -0.99, f && [f.x, f.y].inspect)
check('bếp chữ L: từng tủ vẫn đúng',
      pj_l[:assemblies].all? { |a| %w[BD1 TB2].include?(a.name) ? a.front.x > 0.99 : a.front.y < -0.99 })
thang = group('BẾP THẲNG', [tu('A1', 0, 0, true), tu('A2', 24, 0, true), tu('A3', 48, 0, true)])
pj_t = C.projects(FakeModel.new([thang], [thang])).first
old_t = HPBanVeOld::Collector.projects(FakeModel.new([thang], [thang])).first
check('bếp thẳng: như bản cũ', pj_t[:overview].front.y < -0.99 &&
      [pj_t[:overview].front.x, pj_t[:overview].front.y] == [old_t[:overview].front.x, old_t[:overview].front.y])

# 7) tờ nhóm có tấm đặt xa thân tủ (vd TỦ QA1: 1991.7 x 6522 x 2780): tâm cả nhóm rơi ra ngoài thân tủ
#    -> mặt trước bị ngược (hình KHUNG thấy tấm Hậu). Thân tủ quay mặt ra -y, lưng (Hậu) ở y = 23.3..24;
#    1 cánh + 1 tấm ngang rời đặt xa phía sau tủ (y = 250).
def than_tu(x, y)
  [panel('[88] Hồi trái', x, y, 0, w: 0.7, h: 24, d: 90), panel('[89] Hồi phải', x + 31.3, y, 0, w: 0.7, h: 24, d: 90),
   panel('[90] Tấm nóc', x, y, 89.3, w: 32, h: 24, d: 0.7), panel('[91] Tấm đáy', x, y, 0, w: 32, h: 24, d: 0.7),
   panel('[98] Hậu', x, y + 23.3, 0, w: 32, h: 0.3, d: 90)]
end
qa1 = group('TỦ QA1', than_tu(0, 0) + [panel('[217] Cánh', 0, 250, 40, w: 32, h: 0.7, d: 15),
                                        panel('[247] Tấm ngang', 0, 250, 60, w: 70, h: 1, d: 1)])
a_qa1 = C.projects(FakeModel.new([qa1], [qa1])).first[:assemblies].first
old_qa1 = HPBanVeOld::Collector.projects(FakeModel.new([qa1], [qa1])).first[:assemblies].first
check('TỦ QA1: bản cũ bị ngược (tái hiện lỗi)', old_qa1.front.y > 0.99, old_qa1.front.y)
check('TỦ QA1: nhìn từ phía trước thân tủ', a_qa1.front.y < -0.99, a_qa1.front.y)
# tủ liền 1 khối (không có tấm rời): y như bản cũ
lien = group('TỦ LIỀN', than_tu(0, 0) + [panel('[5] Cánh', 0, -0.7, 0, w: 32, h: 0.7, d: 90)])
a_l = C.projects(FakeModel.new([lien], [lien])).first[:assemblies].first
o_l = HPBanVeOld::Collector.projects(FakeModel.new([lien], [lien])).first[:assemblies].first
check('tủ liền khối: như bản cũ', [a_l.front.x, a_l.front.y] == [o_l.front.x, o_l.front.y] && a_l.front.y < -0.99)
# 2 tủ rời nhau cùng quay ra -y: như bản cũ
hai = group('TỦ ĐÔI', than_tu(0, 0) + than_tu(200, 0))
a_h = C.projects(FakeModel.new([hai], [hai])).first[:assemblies].first
o_h = HPBanVeOld::Collector.projects(FakeModel.new([hai], [hai])).first[:assemblies].first
check('2 tủ rời cùng hướng: như bản cũ', [a_h.front.x, a_h.front.y] == [o_h.front.x, o_h.front.y])

# 8) trang tổng thể bếp góc chữ L: vẽ trục đo nhìn vào góc (thấy cả 2 dãy); bếp thẳng: hình chiếu đứng như cũ
PE = HPBanVe::PdfExport
#    bep_l: dãy bên ở bên TRÁI, cánh quay sang phải (+x) -> mắt đặt phía trước-bên phải -> 'iso_r'
check('bếp chữ L (dãy bên trái) -> trục đo nhìn từ trước-phải',
      PE.overview_view_of(C.projects(FakeModel.new([bep_l], [bep_l])).first) == 'iso_r')
#    dãy bên ở bên PHẢI, cánh quay sang trái (-x) -> mắt phía trước-bên trái -> 'iso' (như ảnh bếp B1)
def tu_phai(name, x, y)
  group(name, [panel('[1] Hồi trái', x, y, 0, w: 24, h: 0.7, d: 30), panel('[2] Hồi phải', x, y + 23.3, 0, w: 24, h: 0.7, d: 30),
               panel('[3] Đáy', x, y, 0, w: 24, h: 24, d: 0.7), panel('[4] Hậu', x + 23.3, y, 0, w: 0.7, h: 24, d: 30),
               panel('[5] Cánh', x - 0.7, y, 0, w: 0.7, h: 24, d: 30)])
end
bep_l2 = group('B1', [tu('BK 1', 0, 0, true), tu('BK 2', 24, 0, true), tu('BK 3', 48, 0, true),
                      tu_phai('BT 1', 72, -24), tu_phai('BT 2', 72, -48)])
check('bếp chữ L (dãy bên phải) -> trục đo nhìn từ trước-trái',
      PE.overview_view_of(C.projects(FakeModel.new([bep_l2], [bep_l2])).first) == 'iso')
check('bếp thẳng -> hình chiếu đứng như cũ',
      PE.overview_view_of(C.projects(FakeModel.new([thang], [thang])).first) == 'front')
HPBanVe::Settings.set('ov_corner_iso', false)
check('tắt tùy chọn -> hình chiếu đứng như cũ',
      PE.overview_view_of(C.projects(FakeModel.new([bep_l2], [bep_l2])).first) == 'front')
HPBanVe::Settings.set('ov_corner_iso', true)
HPBanVe::Settings.set('overview_view', 'iso')
check('chọn trục đo trong Cài đặt -> trục đo như cũ',
      PE.overview_view_of(C.projects(FakeModel.new([thang], [thang])).first) == 'iso')
HPBanVe::Settings.set('overview_view', 'front')

puts "#{$pass} đạt, #{$fail} lỗi"
exit($fail.zero? ? 0 : 1)
