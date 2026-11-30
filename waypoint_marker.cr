require "garnet-math"
require "./intro"

module Hollow::WaypointMarker
  extend self

  private alias Vector = Garnet::Math::Vec3
  private alias Point = Tuple(Float32, Float32)
  private HULL = {
    Vector.new(0_f32, 0_f32, 1.24_f32),
    Vector.new(-0.65_f32, 0_f32, -0.70_f32),
    Vector.new(0.65_f32, 0_f32, -0.70_f32),
    Vector.new(0_f32, 0.43_f32, -0.30_f32),
    Vector.new(0_f32, -0.37_f32, -0.32_f32),
  }
  private FACES = {
    {0, 3, 1, 0x82c3b8}, {0, 2, 3, 0xc2f6dd}, {1, 3, 2, 0x79c2b1},
    {0, 1, 4, 0x69a99e}, {0, 4, 2, 0x96d8c4}, {1, 2, 4, 0x70b1a3},
  }
  private OUTLINE = 0x151d23

  # The camera-space vector from the hunter's eye to the objective's center.
  def direction(camera : Camera, site : ObjectiveSite) : Vector?
    dx, dy, dz = site.center_x - camera.x, site.center_y - camera.y, site.floor - camera.eye
    return if dx*dx + dy*dy + dz*dz < 1e-10

    sine, cosine = Math.sin(camera.angle), Math.cos(camera.angle)
    advance = cosine*dx + sine*dy
    pitch_sine, pitch_cosine = Math.sin(camera.pitch), Math.cos(camera.pitch)
    Vector.new((cosine*dy - sine*dx).to_f32, (pitch_cosine*dz - pitch_sine*advance).to_f32,
      (pitch_cosine*advance + pitch_sine*dz).to_f32).normalized
  end

  def draw(camera : Camera, site : ObjectiveSite, x : Int32, y : Int32, &plot : Int32, Int32, Int32 ->) : Nil
    return unless forward = direction(camera, site)

    vertical = forward.y.abs < 0.999_f32 ? Vector.new(0_f32, 1_f32, 0_f32) : Vector.new(0_f32, 0_f32, 1_f32)
    right = vertical.cross(forward).normalized
    up = forward.cross(right)
    points = HULL.map do |vertex|
      project(right * vertex.x + up * vertex.y + forward * vertex.z, x, y)
    end
    faces = FACES.compact_map do |a, b, c, color|
      triangle = {points[a], points[b], points[c]}
      {triangle, color} if edge(*triangle) > 0
    end
    faces.each do |triangle, _|
      rasterize(triangle) do |px, py|
        plot.call(px - 1, py, OUTLINE)
        plot.call(px + 1, py, OUTLINE)
        plot.call(px, py - 1, OUTLINE)
        plot.call(px, py + 1, OUTLINE)
      end
    end
    faces.each do |triangle, color|
      rasterize(triangle) { |px, py| plot.call(px, py, color) }
    end
  end

  # View the model from slightly above so a straight-ahead arrow recedes
  # into the scene and still has a readable silhouette.
  private def project(point : Vector, x : Int32, y : Int32) : Point
    tilt_sine, tilt_cosine = 0.50_f32, 0.8660254_f32
    height = tilt_cosine*point.y + tilt_sine*point.z
    depth = tilt_cosine*point.z - tilt_sine*point.y
    scale = 36_f32 / (5.7_f32 + depth)
    {x + point.x*scale, y - height*scale}
  end

  private def edge(a : Point, b : Point, p : Point) : Float32
    (b[0] - a[0])*(p[1] - a[1]) - (b[1] - a[1])*(p[0] - a[0])
  end

  private def rasterize(triangle : Tuple(Point, Point, Point), &plot : Int32, Int32 ->) : Nil
    a, b, c = triangle
    left, right = {a[0], b[0], c[0]}.minmax
    top, bottom = {a[1], b[1], c[1]}.minmax
    (top.floor.to_i...bottom.ceil.to_i).each do |y|
      (left.floor.to_i...right.ceil.to_i).each do |x|
        sample = {x + 0.5_f32, y + 0.5_f32}
        plot.call(x, y) if edge(a, b, sample) >= 0 && edge(b, c, sample) >= 0 && edge(c, a, sample) >= 0
      end
    end
  end
end
