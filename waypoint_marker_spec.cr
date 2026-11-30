require "spec"
require "./waypoint_marker"

describe Hollow::WaypointMarker do
  it "aims at the exact center in camera space, including elevation" do
    site = Hollow::ObjectiveSite.new(8, 1, 0.6)
    ahead = Hollow::Camera.new(1.5, 1.5, 0.6, 0.0, 0.0)
    marker = Hollow::WaypointMarker.direction(ahead, site).not_nil!
    marker.x.should be_close(0_f32, 0.001_f32)
    marker.y.should be_close(0_f32, 0.001_f32)
    marker.z.should be_close(1_f32, 0.001_f32)

    higher = Hollow::ObjectiveSite.new(8, 1, 4.6)
    pitch = Math.atan2(4.0, 7.0)
    marker = Hollow::WaypointMarker.direction(ahead, higher).not_nil!
    (marker.y / marker.z).should be_close(4_f32 / 7_f32, 0.001_f32)
    looking_up = Hollow::Camera.new(1.5, 1.5, 0.6, 0.0, pitch)
    Hollow::WaypointMarker.direction(looking_up, higher).not_nil!.y.should be_close(0_f32, 0.001_f32)
  end

  it "renders a compact faceted arrow that changes with the destination direction" do
    site = Hollow::ObjectiveSite.new(8, 1, 0.6)
    forward = Hollow::Camera.new(1.5, 1.5, 0.6, 0.0, 0.0)
    away = Hollow::Camera.new(1.5, 1.5, 0.6, Math::PI, 0.0)
    side = Hollow::Camera.new(1.5, 1.5, 0.6, -Math::PI / 2, 0.0)
    markers = {forward, away, side}.map do |camera|
      pixels = {} of Tuple(Int32, Int32) => Int32
      Hollow::WaypointMarker.draw(camera, site, 40, 14) { |x, y, color| pixels[{x, y}] = color }
      pixels.should_not be_empty
      pixels.values.uniq.size.should be >= 3
      pixels.keys.all? { |x, y| (x - 40).abs <= 9 && (y - 14).abs <= 9 }.should be_true
      pixels
    end
    markers[0].should_not eq(markers[1])
    markers[1].should_not eq(markers[2])
  end

  it "keeps a visible face when a nearby lower destination is directly in line with the projection" do
    site = Hollow::ObjectiveSite.new(8, 1, 0.6)
    eye = site.floor + 7.0 * Math.tan(Math::PI / 6)
    camera = Hollow::Camera.new(1.5, 1.5, eye, 0.0, 0.0)
    pixels = {} of Tuple(Int32, Int32) => Int32
    Hollow::WaypointMarker.draw(camera, site, 40, 14) { |x, y, color| pixels[{x, y}] = color }
    pixels.values.count { |color| (color & 255) >= 0x99 }.should be >= 12
  end
end
