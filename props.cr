module Hollow
  # One solid piece of a prop. Rendering, weapon traces and movement share these bounds.
  record PropBox, west : Float64, north : Float64, bottom : Float64,
    east : Float64, south : Float64, top : Float64, color : Int32, luminous : Bool do
    def self.span(origin, direction, low, high)
      if direction.zero?
        return {-Float64::INFINITY, Float64::INFINITY} if low <= origin <= high
        return nil
      end
      a, b = (low - origin) / direction, (high - origin) / direction
      a <= b ? {a, b} : {b, a}
    end

    def along_xy(x, y, dx, dy)
      return unless sx = PropBox.span(x, dx, west, east)
      return unless sy = PropBox.span(y, dy, north, south)
      near, far = {sx[0], sy[0]}.max, {sx[1], sy[1]}.min
      {near, far, sx[0] > sy[0]} if near <= far
    end

    def overlap?(x, y, bottom, top, radius)
      x + radius > west && x - radius < east && y + radius > north && y - radius < south &&
        top > self.bottom && bottom < self.top
    end
  end

  record Prop, name : String, x : Float64, y : Float64, z : Float64, boxes : Array(PropBox) do
    BELL_HINGE = 1.58

    def self.build(name : String, x, y, z, turns = 0)
      boxes = [] of PropBox
      # Colors are material albedos. Coordinates are local to the prop's anchor.
      add = ->(cx : Float64, cy : Float64, low : Float64, w : Float64, d : Float64, h : Float64, color : Int32, luminous : Bool) do
        turns.times { cx, cy = -cy, cx; w, d = d, w }
        boxes << PropBox.new(x + cx - w/2, y + cy - d/2, z + low, x + cx + w/2, y + cy + d/2, z + low + h, color, luminous)
        nil
      end
      wood, iron, stone = 0x875d4d, 0x51515d, 0x99909a
      case name
      when "bell_frame", "bell_canopy"
        outdoors = name == "bell_canopy"
        post = outdoors ? 0x8d8581 : 0x805846
        [-0.36, 0.36].each do |side|
          add.call(side, 0.29, 0.0, 0.22, 0.22, 0.16, stone, false)
          add.call(side, 0.29, 0.16, 0.14, 0.16, BELL_HINGE - 0.16, post, false)
          add.call(side, 0.29, 0.17, 0.17, 0.19, 0.07, iron, false)
          add.call(side, 0.29, 1.40, 0.19, 0.21, 0.09, iron, false)
        end
        add.call(0.0, 0.14, BELL_HINGE, 0.94, 0.54, 0.15, post, false)
        add.call(0.0, 0.0, BELL_HINGE - 0.043, 0.25, 0.10, 0.047, 0x93766a, false)
        if outdoors
          add.call(0.0, 0.11, 1.73, 0.98, 0.68, 0.12, 0x716e78, false)
          [0.79, 0.61, 0.43, 0.25].each_with_index do |width, step|
            add.call(0.0, 0.11, 1.85 + step*0.075, width, 0.62, 0.075, 0x8d8581, false)
          end
        end
      when "bench"
        [-0.29, 0.29].each do |x|
          add.call(x, 0.0, 0.0, 0.11, 0.33, 0.40, iron, false)
          add.call(x, 0.14, 0.34, 0.07, 0.08, 0.39, iron, false)
        end
        [-0.14, 0.0, 0.14].each { |y| add.call(0.0, y, 0.35, 0.86, 0.115, 0.065, wood, false) }
        [0.54, 0.66].each { |z| add.call(0.0, 0.16, z, 0.86, 0.062, 0.09, 0x9a7357, false) }
      when "street_lamp"
        add.call(0.0, 0.0, 0.0, 0.31, 0.31, 0.19, stone, false)
        add.call(0.0, 0.0, 0.19, 0.10, 0.10, 1.58, iron, false)
        add.call(0.0, 0.0, 1.75, 0.27, 0.27, 0.08, iron, false)
        add.call(0.0, 0.0, 1.83, 0.18, 0.18, 0.29, 0xe3b571, true)
        add.call(0.0, 0.0, 2.09, 0.31, 0.31, 0.10, iron, false)
        add.call(0.0, 0.0, 2.19, 0.18, 0.18, 0.09, iron, false)
      when "barrel"
        add.call(0.0, 0.0, 0.0, 0.47, 0.46, 0.68, wood, false)
        [0.12, 0.53].each { |z| add.call(0.0, 0.0, z, 0.49, 0.48, 0.065, iron, false) }
      when "planter"
        add.call(0.0, 0.0, 0.0, 0.73, 0.53, 0.23, stone, false)
        [-0.22, 0.0, 0.22].each do |x|
          add.call(x, 0.0, 0.23, 0.22, 0.30, 0.16, 0x526253, false)
          add.call(x, -0.04, 0.39, 0.09, 0.10, 0.06, 0xa9605b, false)
        end
      when "trail_marker"
        add.call(0.0, 0.0, 0.0, 0.23, 0.24, 0.79, stone, false)
        add.call(0.0, 0.0, 0.68, 0.30, 0.29, 0.11, 0xb19675, false)
      when "organ"
        add.call(0.0, 0.0, 0.0, 1.40, 0.55, 0.72, wood, false)
        add.call(0.0, -0.20, 0.66, 1.34, 0.20, 0.12, 0xe6cca2, false)
        add.call(0.0, 0.12, 0.73, 1.42, 0.26, 0.18, wood, false)
        (-4..4).each do |pipe|
          h = 1.38 - pipe.abs * 0.19
          add.call(pipe * 0.146, 0.14, 0.88, 0.103, 0.15, h, 0xc9a279, false)
        end
      when "fireplace"
        [-0.49, 0.49].each { |side| add.call(side, 0.0, 0.0, 0.29, 0.51, 0.87, 0x976b62, false) }
        add.call(0.0, 0.18, 0.0, 0.84, 0.16, 0.89, 0x68464b, false)
        add.call(0.0, -0.03, 0.87, 1.35, 0.60, 0.13, 0xbc9277, false)
        add.call(0.0, 0.11, 1.0, 0.71, 0.31, 0.53, 0x976b62, false)
        add.call(0.0, -0.07, 0.06, 0.36, 0.24, 0.10, wood, false)
        add.call(0.04, -0.09, 0.15, 0.14, 0.10, 0.32, 0xffa154, true)
        add.call(-0.06, -0.13, 0.15, 0.10, 0.11, 0.20, 0xdd6546, true)
        add.call(0.07, -0.15, 0.19, 0.065, 0.06, 0.17, 0xffd687, true)
      when "mausoleum"
        add.call(0.0, 0.0, 0.0, 1.55, 0.83, 0.13, stone, false)
        add.call(0.0, 0.10, 0.13, 1.32, 0.56, 1.62, 0x736f80, false)
        [-0.52, 0.52].each { |side| add.call(side, -0.28, 0.13, 0.18, 0.22, 1.58, stone, false) }
        add.call(0.0, -0.20, 0.13, 0.65, 0.05, 1.25, 0x454455, false)
        add.call(0.0, -0.20, 1.38, 0.43, 0.05, 0.17, 0x454455, false)
        add.call(0.0, -0.24, 0.77, 0.052, 0.04, 0.40, 0xb69e96, false)
        add.call(0.0, -0.24, 1.00, 0.24, 0.04, 0.052, 0xb69e96, false)
        add.call(0.0, 0.0, 1.71, 1.49, 0.82, 0.18, stone, false)
        add.call(0.0, 0.0, 1.89, 1.14, 0.61, 0.14, 0x827a89, false)
        add.call(0.0, 0.0, 2.03, 0.57, 0.42, 0.15, stone, false)
      when "signpost"
        add.call(0.0, 0.0, 0.0, 0.13, 0.13, 1.62, wood, false)
        add.call(-0.10, 0.0, 1.24, 0.78, 0.105, 0.19, 0xb98a65, false)
        add.call(0.12, 0.0, 0.93, 0.66, 0.105, 0.17, 0xb98a65, false)
      when "shrine", "ossuary"
        add.call(0.0, 0.0, 0.0, 0.75, 0.60, 0.15, stone, false)
        add.call(0.0, 0.16, 0.15, 0.61, 0.28, 0.91, 0x766575, false)
        [-0.27, 0.27].each { |side| add.call(side, -0.12, 0.15, 0.13, 0.26, 0.87, stone, false) }
        add.call(0.0, 0.0, 1.00, 0.74, 0.62, 0.18, stone, false)
        add.call(0.0, 0.0, 1.18, 0.42, 0.43, 0.15, stone, false)
        if name == "shrine"
          add.call(0.0, -0.12, 0.34, 0.12, 0.12, 0.39, 0xf8c373, true)
        else
          3.times do |shelf|
            [-0.13, 0.13].each { |side| add.call(side, -0.12, 0.29 + shelf * 0.23, 0.16, 0.15, 0.14, 0xd6c4a4, false) }
          end
        end
      when "lectern"
        add.call(0.0, 0.0, 0.0, 0.52, 0.42, 0.10, wood, false)
        add.call(0.0, 0.0, 0.1, 0.17, 0.17, 0.92, wood, false)
        add.call(0.0, 0.0, 1.02, 0.69, 0.43, 0.12, wood, false)
        add.call(0.0, 0.0, 1.14, 0.44, 0.30, 0.06, 0xe9cca3, false)
      when "altar"
        [-0.45, 0.45].each { |side| add.call(side, 0.0, 0.0, 0.19, 0.46, 0.80, stone, false) }
        add.call(0.0, 0.0, 0.80, 1.24, 0.61, 0.18, stone, false)
        add.call(0.0, -0.275, 0.48, 0.39, 0.045, 0.51, 0xa23e53, false)
        add.call(0.0, -0.302, 0.54, 0.044, 0.03, 0.23, 0xd7aa6e, false)
        add.call(0.0, -0.302, 0.674, 0.17, 0.03, 0.041, 0xd7aa6e, false)
        [-0.37, 0.37].each { |side| add.call(side, 0.0, 0.98, 0.08, 0.08, 0.28, 0xffd588, true) }
      when "well"
        [-0.38, 0.38].each do |side|
          add.call(side, 0.0, 0.0, 0.16, 0.92, 0.61, stone, false)
          add.call(0.0, side, 0.0, 0.60, 0.16, 0.61, stone, false)
          add.call(side, 0.0, 0.61, 0.10, 0.10, 0.92, wood, false)
        end
        add.call(0.0, 0.0, 0.08, 0.60, 0.60, 0.04, 0x44828a, false)
        add.call(0.0, 0.0, 1.53, 1.10, 0.87, 0.13, wood, false)
        add.call(0.0, 0.0, 1.66, 0.92, 0.49, 0.12, 0xa47e6c, false)
      when "grave"
        add.call(0.0, 0.0, 0.0, 0.67, 0.41, 0.12, stone, false)
        add.call(0.0, 0.04, 0.12, 0.47, 0.22, 0.81, stone, false)
        add.call(0.0, 0.04, 0.93, 0.33, 0.22, 0.18, stone, false)
        add.call(0.0, -0.09, 0.43, 0.05, 0.04, 0.30, iron, false)
        add.call(0.0, -0.09, 0.61, 0.22, 0.04, 0.05, iron, false)
      when "snag"
        add.call(0.0, 0.0, 0.0, 0.22, 0.27, 2.39, wood, false)
        add.call(0.0, 0.0, 2.34, 0.13, 0.18, 0.45, wood, false)
        add.call(-0.24, 0.02, 1.53, 0.46, 0.13, 0.17, wood, false)
        add.call(-0.42, 0.02, 1.65, 0.13, 0.12, 0.39, wood, false)
        add.call(0.23, 0.02, 1.94, 0.38, 0.13, 0.17, wood, false)
        add.call(0.37, 0.02, 2.07, 0.10, 0.11, 0.36, wood, false)
      when "coffin"
        add.call(0.0, 0.0, 0.0, 0.55, 0.88, 0.18, stone, false)
        add.call(0.0, 0.0, 0.18, 0.48, 0.80, 0.40, iron, false)
        add.call(0.0, 0.0, 0.58, 0.58, 0.85, 0.14, stone, false)
      when "lamp"
        add.call(0.0, 0.0, 0.0, 0.20, 0.20, 0.08, iron, false)
        add.call(0.0, 0.0, 0.08, 0.065, 0.065, 0.49, 0xa48253, false)
        add.call(0.0, 0.0, 0.57, 0.20, 0.20, 0.06, iron, false)
        add.call(0.0, 0.0, 0.63, 0.105, 0.105, 0.21, 0xffb957, true)
        add.call(0.0, 0.0, 0.84, 0.20, 0.20, 0.06, iron, false)
      end
      new(name, x, y, z, boxes)
    end
  end
end
