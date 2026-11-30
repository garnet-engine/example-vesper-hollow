require "spec"
require "./play_layout"

describe Hollow::PlayLayout do
  it "fills the full playable height with two side-by-side views" do
    layout = Hollow::PlayLayout.new(961, 541, 2)
    left, right = layout.panes
    left.top.should eq(0)
    right.top.should eq(0)
    left.height.should eq(layout.footer.top)
    right.height.should eq(layout.footer.top)
    left.right.should eq(right.left)
    right.right.should eq(961)
    layout.footer.bottom.should eq(541)
    raster_width, raster_height = layout.view_size
    (raster_width / raster_height).should be_close(left.width / left.height, 0.005)
  end

  it "reserves the same footer and grid for mixed party sizes and window shapes" do
    [{960, 540}, {1001, 673}, {1920, 810}].each do |(width, height)|
      layouts = (1..4).map { |count| Hollow::PlayLayout.new(width, height, count) }
      layouts.map(&.footer).uniq.size.should eq(1)
      footer = layouts.first.footer
      footer.width.should eq(width)
      footer.bottom.should eq(height)
      layouts[0].panes.first.bottom.should eq(footer.top)
      layouts[2].panes.should eq(layouts[3].panes.first(3))
      layouts[3].panes[2].bottom.should eq(footer.top)
      layouts[3].panes[3].right.should eq(width)
    end
  end
end
