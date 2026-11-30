require "./intro"
require "./outro"
require "./victory_reel"
require "./menu"
require "./play_layout"
require "./destination_reel"
require "./waypoint_marker"

module Hollow
  class View
    W              =      480
    H              =      270
    F              =    266.0
    C              =      125
    GOLD           = 0xe4b578
    INK            = 0x191520
    PAPER          = 0xeee0c9
    HUD_TOP        = H - 48
    CHART_SCALE    = {(W - 24) // Level::WIDTH, (HUD_TOP - 44) // Level::HEIGHT}.min
    CHART_LEFT     = (W - Level::WIDTH * CHART_SCALE) // 2
    CHART_TOP      = (HUD_TOP - Level::HEIGHT * CHART_SCALE - 20) // 2
    private BELL_HINGE_ROW = 9.0 / 64.0

    private record Billboard, name : String, x : Float64, y : Float64, z : Float64, height : Float64,
      flash : Bool = false, opacity : Float64 = 1.0, aspect : Float64 = 0.75, source : Tuple(Int32, Int32) = {48, 64}, dim : Float64 = 1.0, swing : Float64 = 0.0, dissolve : Int32 = 0
    property screen_shake = true
    getter pixels : Bytes
    getter width : Int32, height : Int32
    @depth : Array(Float64)
    @focal : Float64
    @centre : Int32
    @world_bottom : Int32
    @eye = 0.6
    @camera = Camera.new(0.0, 0.0, 0.6, 0.0, 0.0)
    @horizon : Float64 = C.to_f64
    @flicker = 1.0
    @daylight = 0.0
    @dawn_skyline : Array(Int32)?
    @relay_light : RelayLight?
    @relay_occlusion = {} of Tuple(Int32, Int32, Int32) => Bool
    @art = {} of String => Bytes

    @overlay : Menu?
    @overlay_settings : Settings?

    def initialize(@width : Int32 = W, @height : Int32 = H, *, @embedded_hud = true)
      @world_bottom = @embedded_hud ? @height - (H - HUD_TOP) : @height
      @centre = @embedded_hud ? C : @height // 2
      @focal = F * @world_bottom / HUD_TOP
      @pixels = Bytes.new(@width * @height * 4, 255_u8)
      @depth = Array.new(@width * @height, 100.0)
      {% for name in %w(abbey yard crypt pillar cantor wolf marrow veil zombie heart ward relic relay_lantern bell gun0 gun1 gun2 gun3 letters wordmark remains candles horizon flare cantor_strike wolf_strike marrow_strike veil_strike zombie_strike shutter timber ivy facade_stone facade_timber coping) %}
        @art[{{name}}] = {{read_file("#{__DIR__}/assets/#{name.id}.rgba")}}.to_slice
      {% end %}
      @art["horizon_day"] = {{read_file("#{__DIR__}/assets/horizon_day.rgba")}}.to_slice
      {% for name in %w(antlered cinder widow) %}
        {% for suffix in ["", "_step1", "_step2", "_ready", "_strike", "_fallen"] %}
          @art[{{name + suffix}}] = {{read_file("#{__DIR__}/assets/#{name.id}#{suffix.id}.rgba")}}.to_slice
        {% end %}
      {% end %}
      {% for name in %w(cantor wolf marrow veil zombie) %}
        {% for frame in %w(step1 step2 step3 step4 recover ready) %}
          {% if frame.id != "ready" || name.id == "wolf" || name.id == "zombie" %}
            @art["{{name.id}}_{{frame.id}}"] = {{read_file("#{__DIR__}/assets/#{name.id}_#{frame.id}.rgba")}}.to_slice
          {% end %}
        {% end %}
      {% end %}
    end

    def rgb(x, y, r, g, b)
      k = (y*@width + x)*4
      @pixels[k] = r.to_u8
      @pixels[k + 1] = g.to_u8
      @pixels[k + 2] = b.to_u8
    end

    def rect(x, y, w, h, col)
      (y.clamp(0, @height)...(y + h).clamp(0, @height)).each do |j|
        (x.clamp(0, @width)...(x + w).clamp(0, @width)).each { |i| rgb(i, j, col >> 16, (col >> 8) & 255, col & 255) }
      end
    end

    def text(x, y, str, col = PAPER, *, scale = 1)
      atlas = @art["letters"]
      str.to_slice.each_with_index do |c, n|
        next unless 32 <= c <= 126
        u = (c.to_i - 32) % 16*8
        v = (c.to_i - 32)//16*13
        13.times do |j|
          8.times do |i|
            next unless atlas[((v + j)*128 + u + i)*4 + 3] > 56
            xx = x + (n*8 + i) * scale
            yy = y + j * scale
            rect(xx, yy, scale, scale, col)
          end
        end
      end
    end

    def sprite(name, sw, sh, left, top, width, height, light = 1.0, depth = 0.0, red = false, opacity = 1.0, *, sway = 0.0, dissolve = 0)
      return if width < 1 || height < 1
      ally = name.starts_with?("hunter") ? name[-1].to_i : nil
      art = @art[ally ? "cantor" : name]
      (top.clamp(0, @height)...(top + height).clamp(0, @height)).each do |y|
        v = (y - top)*sh//height
        # Only the bell shears, keeping its yoke fixed as the body swings.
        shift = sway.zero? ? 0 : (((y - top) / height - BELL_HINGE_ROW) * sway).round.to_i
        row_left = left + shift
        (row_left.clamp(0, @width)...(row_left + width).clamp(0, @width)).each do |x|
          u = (x - row_left)*sw//width
          next if depth > @depth[y*@width + x]
          next if dissolve > 0 && ((u*97 ^ v*57 ^ u*v*23) & 255) < dissolve
          k = (v*sw + u)*4
          next if art[k + 3] < 70
          r = red ? (130 + art[k]*0.48).to_i : (art[k]*light).to_i
          g = (art[k + 1]*light*(red ? 0.45 : 1)).to_i
          b = (art[k + 2]*light*(red ? 0.45 : 1)).to_i
          if slot = ally
            color = COLORS[slot]
            glow = (0.48 + (r + g + b)/1480.0).clamp(0.0, 1.0)
            r, g, b = {(color >> 16)*glow, ((color >> 8) & 255)*glow, (color & 255)*glow}.map(&.to_i)
          end
          if opacity < 1.0
            p = (y*@width + x)*4
            blend = opacity * art[k + 3] / 255
            r = (@pixels[p] + (r - @pixels[p])*blend).round.to_i
            g = (@pixels[p + 1] + (g - @pixels[p + 1])*blend).round.to_i
            b = (@pixels[p + 2] + (b - @pixels[p + 2])*blend).round.to_i
          end
          rgb(x, y, r, g, b)
        end
      end
    end

    private def draw_arrow(bolt, dx, dy) : Nil
      speed = Math.hypot(bolt.dx, bolt.dy)
      return if speed.zero?
      fx, fy, rise = bolt.dx / speed, bolt.dy / speed, bolt.dz / speed
      # The point, shaft and fletching share the actual direction of flight.
      stroke = ->(from : Float64, to : Float64, across_a : Float64, across_b : Float64, height_a : Float64, height_b : Float64, color : Int32) do
        25.times do |i|
          t = i / 24.0
          along = from + (to - from)*t
          across = across_a + (across_b - across_a)*t
          height = height_a + (height_b - height_a)*t
          x = bolt.x + fx*along - fy*across - @camera.x
          y = bolt.y + fy*along + fx*across - @camera.y
          depth = x*dx + y*dy
          next if depth < 0.10
          screen_x = (@width/2 + @focal*(y*dx - x*dy)/depth).round.to_i
          screen_y = (@horizon + (@eye - bolt.z - rise*along - height)*@focal/depth).round.to_i
          width = (@focal*0.022/depth).round.to_i.clamp(1, 5)
          (screen_y...screen_y + width).each do |py|
            (screen_x...screen_x + width).each do |px|
              prop_pixel(px, py, depth, color, 1.0) if (0...@width).includes?(px) && (0...@world_bottom).includes?(py)
            end
          end
        end
      end
      if bolt.kind != 's'
        case bolt.kind
        when 'm'
          stroke.call(-0.42, 0.19, -0.19, 0.21, -0.15, 0.09, 0xb66c49)
          stroke.call(-0.30, 0.15, 0.21, -0.15, -0.18, 0.12, 0xecb17f)
        when 'd'
          stroke.call(-0.44, 0.25, 0.0, 0.0, 0.0, 0.08, 0xeb7232)
          stroke.call(-0.20, 0.15, -0.06, 0.12, -0.05, 0.19, 0xfce6a8)
          stroke.call(-0.18, 0.21, 0.14, 0.0, -0.17, 0.08, 0xff9b42)
        else
          stroke.call(-0.51, 0.17, -0.15, 0.0, 0.19, 0.0, 0xb9a9d8)
          stroke.call(-0.51, 0.17, 0.15, 0.0, -0.19, 0.0, 0xdbd0ec)
          stroke.call(-0.42, 0.17, 0.17, 0.0, 0.03, 0.0, 0xe7d5e9)
        end
        return
      end
      stroke.call(-0.36, 0.11, 0.0, 0.0, 0.0, 0.0, 0xc39863)
      [-1.0, 1.0].each do |side|
        stroke.call(0.14, 0.02, 0.0, side*0.038, 0.0, side*0.047, 0xd6d7d4)
        stroke.call(0.02, 0.02, 0.0, side*0.038, 0.0, side*0.047, 0xd6d7d4)
        stroke.call(-0.22, -0.36, 0.0, side*0.048, 0.0, side*0.062, 0xc6b3d7)
        stroke.call(-0.32, -0.36, 0.0, side*0.048, 0.0, side*0.062, 0xc6b3d7)
      end
    end

    def illumination(g, wx, wy, height, district)
      ambient_light(g, wx, wy, height, district) + relay_glow(g.level, wx, wy, height)
    end

    private def ambient_light(g, wx, wy, height, district)
      return 0.86 + @daylight*0.47 unless g.level.indoor?(district)
      base = 0.33 + @daylight*0.15
      g.level.lamps_in(district).each do |lamp|
        next if (lamp.z / Level::UPPER).to_i != ((height + 0.1) / Level::UPPER).to_i
        r2 = (wx - lamp.x)**2 + (wy - lamp.y)**2
        base += (1 - r2/13.0)**2 * @flicker if r2 < 13
      end
      base.clamp(0.20, 1.15)
    end

    private def relay_glow(level, wx, wy, height) : Float64
      return 0.0 unless light = @relay_light
      r2 = ((wx - light.x)**2 + (wy - light.y)**2) / RelayLight::RADIUS**2
      return 0.0 if r2 >= 1.0 || (height - light.floor).abs >= 0.85
      # A shadow ray per quarter tile keeps moving light affordable in split-screen.
      ix, iy, iz = (wx*4).floor.to_i, (wy*4).floor.to_i, (height*4).floor.to_i
      clear = @relay_occlusion.fetch({ix, iy, iz}) do
        @relay_occlusion[{ix, iy, iz}] = light.reaches?(level, (ix + 0.5)/4, (iy + 0.5)/4, (iz + 0.5)/4)
      end
      clear ? 0.22 + 0.58*(1 - r2) : 0.0
    end

    def plane(g, x, rx, ry, near, far, height, roof, district, balcony = false, path = false)
      offset = (@eye - height)*@focal
      return if offset.abs < 0.001
      a, b = @horizon + offset/near, @horizon + offset/far
      lo, hi = a < b ? {a, b} : {b, a}
      (lo.clamp(0, @height).ceil.to_i...hi.clamp(0, @height).ceil.to_i).each do |y|
        next if (y - @horizon).abs < 1e-7
        d = offset/(y - @horizon)
        k = y*@width + x
        next unless d > 0 && d < @depth[k]
        wx, wy = @camera.x + rx*d, @camera.y + ry*d
        u, v = (wx*48).floor.to_i, (wy*48).floor.to_i
        seam = v % 24 < 2 || (u + (v//24 % 2)*24) % 48 < 2
        rib = roof && ((u + v) % 80 < 4 || (u - v) % 80 < 4)
        if balcony
          seam = u % 13 < 2 || (v + (u // 13 % 2)*9) % 37 < 2
        elsif district == :forest
          seam = false
        elsif path
          seam = v % 16 < 2 || (u + (v // 16 % 2)*12) % 25 < 2
        elsif district == :street
          seam = v % 11 < 2 || (u + v//11 % 2*8) % 17 < 2
        end
        tread = !roof && height % Level::UPPER > 0
        value = (rib ? 95 : (seam ? 32 : (tread ? 90 : 61) + (u*13 ^ v*7) % 12))
        sample = roof ? height - 0.5 : height
        glow = relay_glow(g.level, wx, wy, sample)
        l = (ambient_light(g, wx, wy, sample, district) + glow)/(1 + d*0.033)
        value -= 15 if district == :forest
        runner = district == :abbey && !roof && (wy - 5.5).abs < 0.62
        red, green, blue = if path
                             edge = {u % 48, v % 48, 47 - u % 48, 47 - v % 48}.min
                             value -= 5 if edge < 3
                             {value + 34, value + 19, value + (district == :forest ? 2 : 20)}
                           elsif !roof && !balcony && {:forest, :yard, :court}.includes?(district)
                             moss = (u // 11 * 17 ^ v // 13 * 29) % 9
                             {value - 14 - moss, value + 6, value - 12 + moss}
                           else
                             {value + (runner ? 47 : (balcony ? 27 : 7)), runner ? value//2 : value, value + (balcony ? -4 : 9)}
                           end
        rgb(x, y, (red*l).to_i.clamp(0, 255), (green*l + 40*glow).to_i.clamp(0, 255), (blue*l + 64*glow).to_i.clamp(0, 255))
        @depth[k] = d
      end
    end

    # Texture rows grow downward, with one complete bay per story.
    def self.wall_texture_row(z : Float64) : Int32
      95 - ((z % Level::UPPER) * 48).floor.to_i
    end

    def face(g, x, d, hitx, hity, u, low, high, texture, side, district, outside = false, detail = 0)
      top = @horizon + (@eye - high)*@focal/d
      bottom = @horizon + (@eye - low)*@focal/d
      art = @art[texture]
      shade = (side ? 1.0 : 0.82)/(1 + d*0.035)
      # Sample the visible side so the wall receiving light doesn't occlude itself.
      dx, dy = (@camera.x - hitx) * 0.001, (@camera.y - hity) * 0.001
      daylight = @daylight*0.24
      ground = ((outside ? 0.94 + daylight : ambient_light(g, hitx, hity, 0.0, district)) + relay_glow(g.level, hitx + dx, hity + dy, 0.0))*shade
      upper = ((outside ? 1.03 + daylight : ambient_light(g, hitx, hity, Level::UPPER, district)) + relay_glow(g.level, hitx + dx, hity + dy, Level::UPPER))*shade
      if high > Level::THIRD
        high_story = ((outside ? 1.03 + daylight : ambient_light(g, hitx, hity, Level::THIRD, district)) + relay_glow(g.level, hitx + dx, hity + dy, Level::THIRD))*shade
      end
      (top.clamp(0, @height).ceil.to_i...bottom.clamp(0, @height).ceil.to_i).each do |y|
        k = y*@width + x
        next unless d < @depth[k]
        z = @eye - (y - @horizon)*d/@focal
        # One carved bay spans a story; narrow risers sample its moulding.
        light = z >= Level::THIRD ? (high_story || upper) : (z >= Level::UPPER ? upper : ground)
        v = texture == "abbey" ? View.wall_texture_row(z) : ((Level::ROOF_CAP - z)*50).floor.to_i % 96
        i = (v*64 + u)*4
        if detail != 0 && (color = wall_detail(detail, u, z))
          rgb(x, y, ((color >> 16)*light).to_i.clamp(0, 255), (((color >> 8) & 255)*light).to_i.clamp(0, 255), ((color & 255)*light).to_i.clamp(0, 255))
        else
          rgb(x, y, (art[i]*light).to_i.clamp(0, 255), (art[i + 1]*light).to_i.clamp(0, 255), (art[i + 2]*light).to_i.clamp(0, 255))
        end
        @depth[k] = d
      end
    end

    private def wall_detail(detail, u, z) : Int32?
      v = ((z % 2.0) * 64).to_i
      case detail
      when 1, 4 # Gilt-framed paintings alternate between portraits and landscapes.
        return unless (10..53).includes?(u) && (46..105).includes?(v)
        return 0xb18a53 unless (14..49).includes?(u) && (50..101).includes?(v)
        if (detail == 1) == (z >= Level::UPPER)
          return 0xe8c989 if (u - 41)**2 + (v - 90)**2 < 21
          return 0x565a67 if v < 72 - (u - 22).abs
          return 0x3d4b52 if v < 76 - (u - 38).abs
          return 0x333a4e + (v % 4)*0x020102
        end
        return 0xdfbda2 if ((u - 32)*2)**2 + (v - 82)**2 < 115
        return 0x834050 if 50 <= v <= 72 && (u - 32).abs < (78 - v) * 0.67
        0x372937 + ((u*7 ^ v*3) % 8) * 0x010101
      when 2 # Embroidered banner with a forked hem.
        return unless (12..51).includes?(u) && (28..113).includes?(v) && v >= 45 - (u - 32).abs
        return 0xa98055 if v > 108 || u < 15 || u > 48 || ((u - 32).abs < 2 && (59..95).includes?(v)) || ((76..79).includes?(v) && (22..42).includes?(u))
        0x713346 + u % 4 * 0x020101
      when 3 # Nameplate on a burial wall.
        return unless (9..54).includes?(u) && (59..92).includes?(v)
        return 0xb19a78 unless (12..51).includes?(u) && (62..89).includes?(v)
        (v % 7 < 2 && (17..46).includes?(u) && u % 6 < 4) ? 0xa48b78 : 0x544957
      end
    end

    private def prop_column(g, box : PropBox, x, rx, ry, near, far, district) : Nil
      return unless span = box.along_xy(@camera.x, @camera.y, rx, ry)
      front, back, side = span
      a, b = {near, front}.max, {far, back}.min
      return if b <= a
      height = (box.bottom + box.top)/2
      light = box.luminous ? 0.9 + @flicker * 0.20 : illumination(g, (box.west + box.east)/2, (box.north + box.south)/2, height, district)
      if front >= near && front < far
        top = @horizon + (@eye - box.top)*@focal/front
        bottom = @horizon + (@eye - box.bottom)*@focal/front
        shade = light * (side ? 0.85 : 0.69)/(1 + front * 0.07)
        u = ((side ? @camera.y + ry*front : @camera.x + rx*front)*61).floor.to_i
        (top.clamp(0, @height).ceil.to_i...bottom.clamp(0, @height).ceil.to_i).each do |y|
          v = ((@eye - (y - @horizon)*front/@focal)*61).floor.to_i
          grain = box.luminous ? 1.0 : surface_grain(u, v)
          prop_pixel(x, y, front, box.color, shade * grain)
        end
      end
      surface = @eye >= box.top ? box.top : box.bottom
      return if box.bottom <= @eye <= box.top
      offset = (@eye - surface)*@focal
      y0, y1 = {@horizon + offset/a, @horizon + offset/b}.minmax
      (y0.clamp(0, @height).ceil.to_i...y1.clamp(0, @height).ceil.to_i).each do |y|
        next if (y - @horizon).abs < 1e-7
        d = offset/(y - @horizon)
        shade = light * (@eye > surface ? 1.04 : 0.44)/(1 + d * 0.07)
        grain = box.luminous ? 1.0 : surface_grain(((@camera.x + rx*d)*61).floor.to_i, ((@camera.y + ry*d)*61).floor.to_i)
        prop_pixel(x, y, d, box.color, shade * grain)
      end
    end

    private def surface_grain(u, v)
      0.95 + ((u*13 ^ v*37) % 17) * 0.006
    end

    private def prop_pixel(x, y, depth, color, shade) : Nil
      k = y*@width + x
      return unless depth < @depth[k]
      rgb(x, y, ((color >> 16)*shade).to_i.clamp(0, 255), (((color >> 8) & 255)*shade).to_i.clamp(0, 255), ((color & 255)*shade).to_i.clamp(0, 255))
      @depth[k] = depth
    end

    private def dawn_skyline : Array(Int32)
      @dawn_skyline ||= begin
        art = @art["horizon_day"]
        Array.new(1024) do |column|
          # Match the painted ridges, firs and towers in the daylight backdrop.
          (35..100).find do |row|
            i = (row*1024 + column)*4
            { {75, 60, 82}, {56, 47, 67}, {48, 43, 64}, {42, 38, 57} }.includes?({art[i], art[i + 1], art[i + 2]})
          end || 79
        end
      end
    end

    private def paint_dawn_sky(x, y, row, ridge, red, green, blue, sun_distance) : Nil
      if row < ridge && sun_distance < 12**2
        rgb(x, y, 255, 237, 180)
      else
        light = @daylight
        warm = {0.0, 1.0 - (row - 78).abs / (61.0 + light*34)}.max
        glare = {0.0, 1.0 - sun_distance / 5200.0}.max * light
        rgb(x, y, (red + (24 + 153*warm)*light + 82*glare).to_i.clamp(0, 255),
          (green + (28 + 92*warm)*light + 52*glare).to_i.clamp(0, 255),
          (blue + (36 + 21*warm)*light + 20*glare).to_i.clamp(0, 255))
      end
    end

    private def draw_world(g, camera : Camera, actors, intro_time : Float64? = nil, *,
                           preview_site : ObjectiveSite? = nil, daylight = 0.0, sun_rise : Float64? = nil)
      @camera = camera
      dx, dy = Math.cos(camera.angle), Math.sin(camera.angle)
      @eye = camera.eye
      @horizon = @centre + Math.tan(camera.pitch)*@focal
      @daylight = daylight
      @relay_light = g.state == :playing && !intro_time && !preview_site ? g.relay_light : nil
      @relay_occlusion.clear
      yaw_column = camera.angle/(Math::PI*2)*1024
      sky_scale_squared = (F/@focal)**2
      if sun_rise
        skyline = dawn_skyline
        sun_x = @width/2 + @focal*Math.tan(VictoryReel::SUN_OFFSET)
        sun_column = (yaw_column + VictoryReel::SUN_OFFSET*163 + 256).to_i % 1024
        # The center stays below the ridge. Only the top edge climbs into view.
        sun_row = skyline[sun_column] + 15.0 - 12*sun_rise
        sun_y = @horizon + (sun_row - C)*@focal/F
      end
      dark = @art["horizon"]
      clear = @art["horizon_day"]
      moonlight = (1.0 - daylight*4.0).clamp(0.0, 1.0)
      time = intro_time || g.clock
      @flicker = 0.69 + 0.10*Math.sin(time*13) + 0.065*Math.sin(time*23)
      @depth.fill(100.0)
      @width.times do |x|
        lateral = (x - @width/2)/@focal
        rx, ry = dx - dy*lateral, dy + dx*lateral
        sky = ((yaw_column + Math.atan(lateral)*163 + 256).to_i % 1024)
        ridge = skyline.try(&.[sky]) || 79
        @height.times do |y|
          row = ((y - @horizon) * F / @focal + C).to_i.clamp(0, C)
          i = (row*1024 + sky)*4
          if daylight > 0.0
            distance = sun_x && sun_y ? ((x - sun_x)**2 + (y - sun_y)**2)*sky_scale_squared : Float64::INFINITY
            paint_dawn_sky(x, y, row, ridge, clear[i] + (dark[i].to_i - clear[i])*moonlight,
              clear[i + 1] + (dark[i + 1].to_i - clear[i + 1])*moonlight,
              clear[i + 2] + (dark[i + 2].to_i - clear[i + 2])*moonlight, distance)
          else
            rgb(x, y, dark[i], dark[i + 1], dark[i + 2])
          end
        end
        ix, iy = camera.x.to_i, camera.y.to_i
        level = g.level
        sx, sy = rx < 0 ? -1 : 1, ry < 0 ? -1 : 1
        ddx, ddy = 1.0/{rx.abs, 1e-9}.max, 1.0/{ry.abs, 1e-9}.max
        ax = (sx < 0 ? camera.x - ix : ix + 1 - camera.x)*ddx
        ay = (sy < 0 ? camera.y - iy : iy + 1 - camera.y)*ddy
        near = 0.001
        loop do
          side = ax < ay
          far = side ? ax : ay
          district = level.district_at(ix, iy)
          floor = level.base(ix, iy)
          roof = level.ceiling(ix, iy)
          deck = level.platform?(ix, iy)
          balcony = level.balcony?(ix, iy)
          high_floor = level.high_floor(ix, iy)
          plane(g, x, rx, ry, near, far, floor, false, district, path: level.path_tile?(ix, iy))
          plane(g, x, rx, ry, near, far, roof, true, district) if roof < Level::OPEN_AIR
          level.slabs(ix, iy) do |low, high|
            if @eye >= high
              plane(g, x, rx, ry, near, far, high, false, district, balcony)
            elsif @eye < low
              plane(g, x, rx, ry, near, far, low, true, district, balcony)
            end
          end
          level.boxes_at(ix, iy).each { |box| prop_column(g, box, x, rx, ry, near, far, district) }
          if side
            ix += sx; ax += ddx
          else
            iy += sy; ay += ddy
          end
          break unless level.inside?(ix, iy)
          wx, wy = camera.x + rx*far, camera.y + ry*far
          u = ((side ? wy : wx)*64).floor.to_i % 64
          tile = g.tile(ix, iy)
          theme = level.district_at(ix, iy)
          next_roof = level.ceiling(ix, iy)
          exterior = roof == Level::OPEN_AIR && next_roof < Level::OPEN_AIR
          texture = if exterior
                      theme == :house ? "facade_timber" : "facade_stone"
                    else
                      case tile
                      when 'P'      then "pillar"
                      when 'W', 'w' then theme == :house ? "facade_timber" : "facade_stone"
                      else
                        case theme
                        when :abbey, :chapel then "abbey"
                        when :yard           then "yard"
                        when :street         then "shutter"
                        when :house          then "timber"
                        when :court          then "ivy"
                        else                      "crypt"
                        end
                      end
                    end
          detail = 0
          if !exterior && "#H".includes?(tile) && next_roof < Level::OPEN_AIR
            bay = (ix*17 + iy*11 + (side ? 3 : 0)) % 7
            if theme == :house
              detail = bay.zero? ? 1 : 4 if bay < 2
              texture = "facade_timber" if bay == 6
            elsif theme == :abbey || theme == :chapel
              detail = 2 if bay == 0
              texture = "facade_stone" if bay < 4
            elsif theme == :crypt || theme == :vault
              detail = 3 if bay == 0
              texture = "facade_stone" unless bay == 6
            end
          end
          level.walls(ix, iy) do |low, high|
            face(g, x, far, wx, wy, u, low, high, texture, side, theme, exterior, detail)
            if exterior && high >= Level::ROOF_CAP
              face(g, x, far - 0.002, wx, wy, u, high - 0.25, high, "coping", side, theme, true)
            end
          end
          if next_roof < Level::OPEN_AIR && "=^".includes?(tile)
            if tile == '=' || level.platform?(ix, iy)
              lintel = Level::DOOR_TOP + (tile == '^' ? Level::UPPER : 0.0)
              face(g, x, far - 0.002, wx, wy, u, lintel, lintel + 0.16, "coping", side, theme, exterior)
            end
            if tile == '^' && level.high_floor(ix, iy) == Level::THIRD
              lintel = Level::THIRD + Level::DOOR_TOP
              face(g, x, far - 0.002, wx, wy, u, lintel, lintel + 0.16, "coping", side, theme, exterior)
            end
          end
          if tile == 'W' || tile == 'w'
            sill, head = tile == 'W' ? {Level::WINDOW_SILL, Level::WINDOW_HEAD} : {Level::LOW_WINDOW_SILL, Level::LOW_WINDOW_HEAD}
            face(g, x, far - 0.002, wx, wy, u, sill - 0.12, sill, "coping", side, theme, exterior)
            face(g, x, far - 0.002, wx, wy, u, head, head + 0.12, "coping", side, theme, exterior)
          end
          break if roof < Level::OPEN_AIR && next_roof == roof &&
                   (tile == '#' || ("PH".includes?(tile) && !level.platform?(ix, iy) && !level.high_floor(ix, iy)))
          step = level.base(ix, iy)
          face(g, x, far, wx, wy, u, floor, step, "coping", side, theme) if step > floor
          if !deck && level.platform?(ix, iy)
            face(g, x, far, wx, wy, u, Level::SLAB, Level::UPPER, "coping", side, theme, exterior)
          end
          if deck && !level.platform?(ix, iy)
            face(g, x, far, wx, wy, u, Level::SLAB, Level::UPPER, "coping", side, district)
          end
          next_high_floor = level.high_floor(ix, iy)
          if next_high_floor != high_floor
            if height = next_high_floor
              face(g, x, far, wx, wy, u, height - (Level::UPPER - Level::SLAB), height, "coping", side, theme)
            end
            if height = high_floor
              face(g, x, far, wx, wy, u, height - (Level::UPPER - Level::SLAB), height, "coping", side, district)
            end
          end
          near = far
        end
      end
      objects = [] of Billboard
      if preview_site
        if g.state == :banishing
          draw_sealing_circle(preview_site, g.banishment_elapsed, dx, dy)
        else
          draw_objective_ring(preview_site, g.objective.not_nil!.radius, dx, dy)
        end
      elsif g.state == :playing && !intro_time && (objective = g.objective)
        objective.active_sites.each do |site|
          draw_objective_ring(site, objective.radius, dx, dy, color: objective_marker_color(g, objective, site))
        end
        name = g.mode.lantern_relay? ? "relay_lantern" : "relic"
        if site = objective.item
          objects << Billboard.new(name, site.center_x, site.center_y, site.floor + 0.17, 1.0, dim: 1.6)
        elsif (owner = objective.carrier) && owner != g.hunter
          if g.mode.lantern_relay?
            sx, sy = Math.cos(owner.angle), Math.sin(owner.angle)
            objects << Billboard.new(name, owner.x + sx*0.30 - sy*0.30, owner.y + sy*0.30 + sx*0.30,
              owner.z + 0.24, 0.56, dim: 1.6)
          else
            objects << Billboard.new(name, owner.x, owner.y, owner.z + 0.52, 0.68, dim: 1.6)
          end
        end
      end
      actors.each do |m|
        if g.state == :awakening && m.boss? && !intro_time
          objects << emerging_boss(m, g.awakening_elapsed)
          next
        end
        if g.state == :banishing && m.banished && !intro_time
          if body = banishing_actor(m, g.banishment_elapsed)
            objects << body
          end
          next
        end
        alive = m.hp > 0
        height = alive ? m.height : (m.boss? ? 0.95 : 0.57)
        opacity = intro_time ? 1.0 : m.opacity_at(camera.x, camera.y, camera.eye - Game::EYE_HEIGHT)
        next unless opacity > 0
        if m.boss?
          objects << Billboard.new(m.pose, m.x, m.y, m.visual_base, height, m.flash > 0 && alive, opacity,
            alive ? m.profile.aspect : m.profile.aspect * 1.9, {112, 88})
        else
          dim = m.pursuer? ? 0.67 : 1.0
          objects << Billboard.new(m.pose, m.x, m.y, m.visual_base, height, m.flash > 0 && alive, opacity, dim: dim)
        end
      end
      g.level.bells.each do |x, y|
        dim = 1.35
        swing = 0.0
        if age = g.bell_swing_age({x, y})
          swing = Math.sin(age * 7) * (1 - age / Game::BELL_COOLDOWN) * 0.24
          dim = 0.95
        end
        height = 1.08
        bottom = g.level.surface_height(x, y) + Prop::BELL_HINGE - height * (1.0 - BELL_HINGE_ROW)
        objects << Billboard.new("bell", x + 0.5, y + 0.5, bottom, height, dim: dim, swing: swing)
      end
      unless intro_time
        g.hunters.each do |player|
          next if player == g.hunter || Math.hypot(player.x - camera.x, player.y - camera.y) < 0.45
          objects << Billboard.new("hunter#{player.number - 1}", player.x, player.y, player.z, player.health.zero? ? 0.36 : 1.2)
        end
        g.items.each do |(x, y), c|
          name = {'h' => "heart", 'u' => "ward", '1' => "gun1", '2' => "gun2", '3' => "gun3"}[c]
          objects << Billboard.new(name, x + 0.5, y + 0.5, g.level.surface_height(x, y) + 0.10 + Math.sin(g.clock*3)*0.035, 0.93)
        end
        g.stains.each do |s|
          objects << Billboard.new("remains", s.x + Math.sin(s.seed*1.7)*0.32, s.y + Math.cos(s.seed)*0.33, s.z, 0.46)
        end
        g.bolts.each { |b| draw_arrow(b, dx, dy) }
      end
      objects.sort_by! { |o| -((o.x - camera.x)*dx + (o.y - camera.y)*dy) }
      objects.each do |o|
        name, wx, wy, size, bottom, flash = o.name, o.x, o.y, o.height, o.z, o.flash
        ex, ey = wx - camera.x, wy - camera.y
        d = ex*dx + ey*dy
        next if d < 0.12
        mid = (@width/2 + @focal*(ey*dx - ex*dy)/d).to_i
        h = (size*@focal/d).to_i
        w = (h * o.aspect).to_i
        foot = (@horizon + (@eye - bottom)*@focal/d).to_i
        weapon = name.starts_with?("gun")
        w = h*3//2 if weapon
        light = (illumination(g, wx, wy, bottom, g.level.district_at(wx, wy)).clamp(0.48, 1.0) * o.dim).clamp(0.0, 1.0)
        sw, sh = weapon ? {120, 80} : o.source
        sprite(name, sw, sh, mid - w//2, foot - h, w, h, light, d, flash, o.opacity, sway: o.swing*@focal/d, dissolve: o.dissolve)
        if flash
          18.times do |i|
            k = (i*53) % 19
            xx = mid + (Math.cos(i*5)*h*k/39).to_i
            yy = foot - h//2 + (Math.sin(i*3)*h*k/38).to_i
            rect(xx, yy, (h//24).clamp(1, 8), (h//35).clamp(1, 5), i.even? ? 0xe14d54 : 0x81243c) if 0 <= xx < @width && (0...@height).includes?(yy) && d < @depth[yy*@width + xx]
          end
        end
      end
      return if intro_time
      if g.state == :awakening && (boss = g.boss)
        spirit_motes(boss, g.awakening_elapsed * 1.25, dx, dy)
      elsif g.state == :banishing
        age = g.banishment_elapsed - 1.02
        actors.each { |actor| spirit_motes(actor, age, dx, dy) if actor.banished } if 0 < age < 2.08
      end
      g.impacts.each_with_index do |p, i|
        t = g.clock - p.born
        ex, ey = p.x + p.dx*t - camera.x, p.y + p.dy*t - camera.y
        d = dx*ex + dy*ey
        next if d < 0.08
        xx = (@width/2 + @focal*(dx*ey - dy*ex)/d).to_i
        next unless 0 <= xx < @width
        height = {0.02, p.height + p.lift*t - 4.1*t*t}.max
        yy = (@horizon + (@eye - height)*@focal/d).to_i
        next unless (0...@height).includes?(yy) && d <= @depth[yy*@width + xx] + 0.04
        col = p.blood ? {0x942a42, 0xb33946, 0xeb7766, 0x702038}[i % 4] : GOLD
        size = (@focal*0.035/d).to_i.clamp(1, 9)
        rect(xx, yy, size, size + 1, col)
      end
    end

    private def objective_marker_color(game, objective, site) : Int32
      return 0x9be8cf unless game.mode.consecration?
      case objective.circle_status(site)
      when :held      then 0xffdb8a
      when :contested then 0xff8e76
      else                 0x9be8cf
      end
    end

    private def draw_objective_ring(site, radius, dx, dy, *, color = 0x9be8cf, lift = 0.025) : Nil
      108.times do |i|
        angle = Math::TAU * i / 108
        ex = site.center_x + Math.cos(angle) * radius - @camera.x
        ey = site.center_y + Math.sin(angle) * radius - @camera.y
        d = ex*dx + ey*dy
        next if d < 0.15
        x = (@width/2 + @focal*(dx*ey - dy*ex)/d).to_i
        y = (@horizon + (@eye - site.floor - lift)*@focal/d).to_i
        next unless 0 <= x < @width && 0 <= y < @world_bottom && d < @depth[y*@width + x]
        rect(x, y, 2, 2, color)
      end
    end

    private def draw_sealing_circle(site, elapsed, dx, dy) : Nil
      draw_objective_ring(site, Objective::CAPTURE_RADIUS, dx, dy, color: 0xffdb8a)
      4.times do |index|
        age = (elapsed - index*0.15) / 1.1
        next unless 0.0 <= age < 1.0
        draw_objective_ring(site, Objective::CAPTURE_RADIUS * (1 - age*0.72), dx, dy,
          color: index.even? ? 0xfff3bc : 0xffbe66, lift: 0.05 + age*1.65)
      end
    end

    private def banishing_actor(actor, elapsed) : Billboard?
      fade = ((elapsed - 1.04) / 1.67).clamp(0.0, 1.0)
      return if fade >= 1.0
      boss = actor if actor.boss?
      phase = elapsed*43.0 + actor.x*1.7 + actor.y
      shake = (0.03 + 0.10 * (1 - fade)) * Math.sin(Math::PI * {elapsed / 2.7, 1.0}.min)
      shake *= 1.8 if boss
      Billboard.new(actor.banishment_pose, actor.x + Math.sin(phase)*shake, actor.y + Math.cos(phase*1.25)*shake,
        actor.z + fade*(boss ? 0.58 : 0.28), actor.height * (1 - 0.28*fade), opacity: 1 - 0.36*fade,
        aspect: boss ? boss.profile.aspect : 0.75, source: boss ? {112, 88} : {48, 64}, dim: 1.32, dissolve: (fade*256).to_i)
    end

    private def spirit_motes(actor, elapsed, dx, dy) : Nil
      return if elapsed >= 2.8
      boss = actor.boss?
      count = boss ? 42 : 14
      count.times do |i|
        age = elapsed - (i % 7)*0.13
        next unless 0 < age < 1.9
        theta = i*2.39996 + elapsed*2
        radius = (0.18 + age*0.72) * (boss ? 1.55 : 0.85)
        px = actor.x + Math.cos(theta)*radius - @camera.x
        py = actor.y + Math.sin(theta)*radius - @camera.y
        distance = px*dx + py*dy
        next if distance < 0.13
        height = actor.z + actor.height * (0.25 + (i % 5)*0.12) + age*0.85
        x = (@width/2 + @focal*(dx*py - dy*px)/distance).to_i
        y = (@horizon + (@eye - height)*@focal/distance).to_i
        next unless 0 <= x < @width && 0 <= y < @height && distance < @depth[y*@width + x]
        size = (@focal * (boss ? 0.11 : 0.06) * (1 - age/2) / distance).to_i.clamp(1, 11)
        rect(x, y, size, size + 1, age < 0.75 ? 0xffd19a : 0x9f584f)
      end
    end

    private def boss_camera(game, boss : Actor, fallback : Camera, push : Float64) : Camera
      bearing = Math.atan2(fallback.y - boss.y, fallback.x - boss.x)
      preferred_radius = boss.height * 1.46 + 1.05
      eye = boss.z + 1.05
      look_at = boss.z + boss.height * 0.58
      half_width = boss.height * boss.profile.aspect * 0.38
      bounds = { {0.0, look_at}, {-half_width, look_at}, {half_width, look_at},
                {0.0, boss.z + 0.15}, {0.0, boss.z + boss.height + 0.42} }
      # Fit the silhouette in a clear shot within the arena. A narrow gap
      # may have been enough for the finishing bullet while hiding the body.
      {preferred_radius, preferred_radius * 0.85, preferred_radius * 0.72}.each do |radius|
        {0.0, 0.36, -0.36, 0.75, -0.75, 1.25, -1.25, 1.85, -1.85, 2.45, -2.45, Math::PI}.each do |offset|
          angle = bearing + offset
          dx, dy = Math.cos(angle), Math.sin(angle)
          x, y = boss.x + radius*dx, boss.y + radius*dy
          next unless game.level.inside?(x.floor.to_i, y.floor.to_i) && game.level.district_at(x, y) == boss.district
          visible = bounds.all? do |across, height|
            !game.level.obstruction(x, y, eye, -dx*radius - dy*across, -dy*radius + dx*across, height - eye, 1.0)
          end
          next unless visible
          return Camera.new(x - dx*push, y - dy*push, eye, angle + Math::PI,
            Math.atan2(look_at - eye, radius - push))
        end
      end
      fallback
    end

    def boss_scene_camera(game) : Camera?
      return unless boss = game.boss
      case game.state
      when :awakening
        angle = Math.atan2(boss.y - game.y, boss.x - game.x)
        fallback = Camera.new(boss.x - 2.4*Math.cos(angle), boss.y - 2.4*Math.sin(angle), boss.z + 1.05, angle, 0.18)
        push = 0.55 * (game.awakening_elapsed / Game::BOSS_REVEAL_DURATION)
        boss_camera(game, boss, fallback, push)
      when :banishing
        finisher = game.finisher || game.hunter
        fallback = Camera.new(finisher.x, finisher.y, finisher.z + Game::EYE_HEIGHT, finisher.angle, finisher.pitch)
        push = 0.48 * (game.banishment_elapsed / 2.2).clamp(0.0, 1.0)
        boss_camera(game, boss, fallback, push)
      end
    end

    def draw_banishment(game, reel : VictoryReel, camera = reel.camera(game.banishment_elapsed)) : Nil
      elapsed = game.banishment_elapsed
      light = reel.light(elapsed)
      circle = reel.circle(elapsed)
      draw_world(game, camera, game.actors, preview_site: circle, daylight: light, sun_rise: reel.sun_rise(elapsed))
      if light > 0
        tint_dawn(light)
      elsif circle
        glow = Math.sin(Math::PI * (elapsed / 1.5).clamp(0.0, 1.0))
        tint(1.0 + 0.10*glow, 1.0 + 0.05*glow, 1.0, (glow*12).to_i, (glow*7).to_i, 0) if glow > 0
      end
      if elapsed > 2.75
        rect(0, @height - 34, @width, 34, INK)
        label = game.mode.dawn? ? "DAWN BREAKS" : (game.mode.consecration? ? "ALL CIRCLES SEALED" : "THE CURSE BREAKS")
        centered(label, @height - 26, GOLD, 2)
      end
    end

    private def emerging_boss(boss : Actor, elapsed) : Billboard
      rise = (elapsed / Game::BOSS_ROAR_AT).clamp(0.0, 1.0)
      rise = rise*rise*(3.0 - 2.0*rise)
      roaring = 0 <= elapsed - Game::BOSS_ROAR_AT < 0.85
      pose = if roaring
               boss.profile.sprite + "_strike"
             elsif rise < 1
               boss.profile.sprite + "_ready"
             else
               boss.profile.sprite
             end
      tremor = roaring ? Math.sin(elapsed*44) * 0.045 : 0.0
      Billboard.new(pose, boss.x + tremor, boss.y - tremor, boss.z,
        boss.height * (0.16 + 0.84*rise), opacity: 0.46 + 0.54*rise,
        aspect: boss.profile.aspect * (1.0 + 0.5*(1.0 - rise)), source: {112, 88},
        dim: 0.76 + 0.40*rise)
    end

    def draw_boss_reveal(game, camera = boss_scene_camera(game).not_nil!) : Nil
      boss = game.boss.not_nil!
      draw_world(game, camera, game.actors)
      rect(0, 0, @width, 13, INK)
      rect(0, @height - 47, @width, 47, INK)
      rect(0, @height - 47, @width, 1, 0x916c55)
      centered(boss.name, @height - 39, GOLD, 2)
      centered(Level::NAMES[boss.district], @height - 17, PAPER)
    end

    def draw_destination(game, reel : DestinationReel, camera = reel.camera, *, controller = false) : Nil
      draw_world(game, camera, game.actors, reel.elapsed, preview_site: reel.site)
      rect(0, 0, @width, 13, INK)
      rect(0, @height - 48, @width, 48, INK)
      rect(0, @height - 48, @width, 1, 0x916c55)
      centered(reel.label, @height - 43, 0x9be8cf, 2)
      district = game.level.district_at(reel.site.x, reel.site.y)
      centered("#{Level::NAMES[district]}  /  #{controller ? "A" : "ENTER"} SKIPS", @height - 17, PAPER)
    end

    def draw_intro(game, intro : Intro, *, controller = false) : Nil
      draw_world(game, intro.camera, intro.actors, intro.elapsed)
      action = game.mode.relic_hunt? ? (intro.riddle_pending? ? "SEE RIDDLE" : "BEGIN") : "SKIP"
      cinematic_caption(intro.line, intro.caption, controller, action)
    end

    def draw_outro(game, outro : Outro, *, controller = false) : Nil
      draw_world(game, outro.camera, [] of Actor, outro.elapsed, daylight: game.mode.dawn? ? VictoryReel::DAWN_LIGHT : 0.0)
      if game.mode.dawn?
        tint_dawn(VictoryReel::DAWN_LIGHT)
      else
        tint(0.96, 0.88, 0.80, (outro.dawn * 72).to_i, (outro.dawn * 41).to_i, (outro.dawn * 14).to_i)
      end
      cinematic_caption(outro.line, outro.caption, controller)
    end

    private def tint_dawn(light) : Nil
      tint(1.0 + 0.22*light, 1.0 + 0.08*light, 1.0, (light*15).to_i, (light*5).to_i, 0)
    end

    private def cinematic_caption(line, caption, controller, action = "SKIP") : Nil
      rect(0, 0, @width, 20, INK)
      rect(0, @height - 25, @width, 25, INK)
      lines = line.split('\n')
      width = lines.max_of(&.size) * 8
      left = (@width - width) // 2
      rect(left - 12, @height // 2 + 17, width + 24, 27 + (lines.size - 1)*13, INK)
      rect(left - 12, @height // 2 + 17, width + 24, 1, 0x916c55)
      caption.split('\n').each_with_index { |part, index| text(left, @height // 2 + 24 + index*13, part, PAPER) }
      hint = controller ? "A / CROSS TO #{action}" : "ENTER / SPACE TO #{action}"
      text((@width - hint.size * 8) // 2, @height - 18, hint, 0xab9ea6)
    end

    def party(classes, *, primary : Symbol?)
      classes.each_with_index do |id, i|
        text(8 + i*118, 12, "P#{i + 1} #{CLASSES[id]}", COLORS[i])
      end
      hint = primary ? "START / + JOINS   P1 CONTROLS THE MENU" : "PRESS START / + OR USE KEYBOARD FOR P1"
      centered(hint, 252, PAPER)
    end

    def draw(g, menu = false, map = false, *, controller = false, chart_story : Int32? = nil)
      if !menu && g.state == :awakening
        draw_boss_reveal(g)
        return
      end
      if !menu && g.state == :banishing
        draw_banishment(g, VictoryReel.new(g, boss_scene_camera(g)))
        return
      end
      if menu || g.state != :playing
        overlay = @overlay ||= Menu.new
        overlay.show(g.state == :won ? :score : :death) unless menu
        draw_menu(g, overlay, @overlay_settings ||= Settings.new, controller: controller)
        return
      end
      camera = Camera.new(g.x, g.y, g.z + Game::EYE_HEIGHT, g.angle, g.pitch)
      draw_world(g, camera, g.actors)
      if g.carrying_lantern?
        scale = {1.0, @width / 340.0, @world_bottom / HUD_TOP}.min
        sway = (Math.sin((g.x + g.y)*5)*4*scale).round.to_i
        sprite("relay_lantern", 48, 64, @width - (107*scale).to_i + sway,
          @world_bottom - (129*scale).to_i, (84*scale).to_i, (112*scale).to_i)
      else
        draw_weapon(g)
      end
      damage(g) if g.wound > 0
      hud(g) if @embedded_hud
      prompts(g, controller)
      if g.hunters.size > 1
        text(10, 8, "P#{g.hunter.number}", COLORS[g.hunter.number - 1], scale: 2)
        centered("DOWN / ALLY CAN REVIVE", 100, PAPER) if g.health.zero?
      end
      if !map && (site = g.objective.try(&.guidance(g, g.hunter)))
        destination_pointer(g.hunter, site)
      end
      chart(g, chart_story || g.story, controller) if map
    end

    private def draw_weapon(g) : Nil
      sway = (Math.sin((g.x + g.y)*5)*3).round.to_i
      kick = (g.recoil*g.recoil*14).to_i
      weapon_scale = {1.0, @width / 340.0, @world_bottom / HUD_TOP}.min
      weapon_width = {1, (180 * weapon_scale).round.to_i}.max
      weapon_height = {1, (128 * weapon_scale).round.to_i}.max
      hand_x = @width // 2 - weapon_width // 2 + sway
      hand_y = @world_bottom - (101 * weapon_scale).round.to_i + kick // 2
      phase = reload_progress(g)
      if phase
        dip = Math.sin(Math::PI * phase)
        hand_x += (dip * (g.gun == 2 ? -17 : 30) * weapon_scale).round.to_i
        hand_y += (dip * (g.gun == 2 ? 36 : 62) * weapon_scale).round.to_i
      end
      if g.recoil > 0.78
        muzzle_y = hand_y + ({26, 18, 9, 15}[g.gun] * 1.5 * weapon_scale).round.to_i
        muzzle_x = hand_x + weapon_width // 2
        if g.gun == 3
          sprite("flare", 48, 50, muzzle_x - 31, muzzle_y - 32, 38, 37)
          sprite("flare", 48, 50, muzzle_x - 7, muzzle_y - 35, 38, 40)
        else
          sprite("flare", 48, 50, muzzle_x - 23, muzzle_y - 39, 46, 45)
        end
      end
      sprite("gun#{g.gun}", 120, 80, hand_x, hand_y, weapon_width, weapon_height)
      reload_hand(g.gun, phase) if phase
      col = g.hit > 0 ? 0xff735e : PAPER
      rect(@width//2 - 7, @centre, 4, 1, col); rect(@width//2 + 4, @centre, 4, 1, col); rect(@width//2, @centre - 7, 1, 4, col); rect(@width//2, @centre + 4, 1, 4, col)
    end

    private def reload_progress(game) : Float64?
      return if game.carrying_lantern?
      left = game.hunter.reload_left
      return unless left > 0 && game.health > 0
      (1.0 - left / GUNS[game.gun].reload_time).clamp(0.0, 1.0)
    end

    # A fresh magazine or shell moves up to the lowered weapon before it
    # returns to the firing position. The pump repeats this for every shell.
    private def reload_hand(gun : Int32, phase : Float64) : Nil
      return unless 0.25 < phase < 0.75
      travel = Math.sin(Math::PI * (phase - 0.25) / 0.50)
      x = @width//2 - 49 + (travel * 48).round.to_i
      y = @world_bottom + 4 - (travel * 38).round.to_i
      shell = gun >= 2
      width = shell ? 9 : 16
      rect(x - 17, y + 15, 35, 35, 0x2c1f28)
      rect(x - 9, y + 10, 27, 23, 0x7b4b43)
      rect(x - 5, y + 12, 18, 4, 0xa16c57)
      rect(x, y, width, 23, shell ? 0x874b43 : 0x354350)
      rect(x, y, width, 4, 0xc0a477)
      rect(x + width - 3, y + 4, 3, 16, shell ? 0xbb7763 : 0x66727c)
    end

    private def hud(game) : Nil
      top = @world_bottom
      rect(0, top, @width, @height - top, INK)
      rect(0, top, @width, 1, 0x916c55)
      rect(151, top + 6, 1, 37, 0x493541)

      red = game.health < 35 ? 0xff7974 : 0xc06866
      rect(13, top + 11, 4, 2, red)
      rect(19, top + 11, 4, 2, red)
      rect(12, top + 13, 12, 4, red)
      rect(14, top + 17, 8, 2, red)
      rect(16, top + 19, 4, 2, red)
      rect(30, top + 12, 109, 8, 0x59343e)
      rect(30, top + 12, game.health*109//100, 8, red)
      if game.ward > 0
        text(12, top + 30, "WARD #{game.ward.ceil.to_i}", 0x9bdfd0)
      end

      if game.carrying_lantern?
        text(165, top + 14, "CARRYING LANTERN", 0x9be8cf)
        return
      end

      game.owned.each_with_index do |owned, i|
        x = 165 + i * 76
        equipped = i == game.gun
        color = equipped ? GOLD : (owned ? PAPER : 0x978a97)
        rect(x, top + 7, 70, 21, equipped ? 0x3b2b36 : 0x27212c)
        text(x + 5, top + 14, (i + 1).to_s, color)
        if owned
          count = game.ammo[i]
          rounds = "#{count}/#{GUNS[i].capacity}"
          text(x + 65 - rounds.size*8, top + 14, rounds, count.zero? ? 0xff7974 : color)
        end
        rect(x, top + 27, 70, 1, GOLD) if equipped
      end
      if phase = reload_progress(game)
        x = 165 + game.gun * 76
        rect(x, top + 30, 70, 3, 0x493541)
        rect(x, top + 30, (70 * phase).to_i, 3, GOLD)
        centered_at = 317 - "RELOADING".size*4
        text(centered_at, top + 36, "RELOADING", GOLD)
      end

      if (boss = game.boss) && boss.hp > 0
        boss_meter(boss, 96, top - 10, 288)
      end
    end

    # Draws the one footer shared by all gameplay views. Each player's
    # status occupies a fixed quarter, including when there are open seats.
    def draw_status(game : Game) : Nil
      rect(0, 0, @width, @height, INK)
      rect(0, 0, @width, 1, 0x916c55)
      if (boss = game.boss) && boss.hp > 0
        width = @width // 2
        boss_meter(boss, (@width - width) // 2, 3, width)
      end

      (0...4).each do |seat|
        left = seat * (@width // 4)
        rect(left, 10, 1, @height - 10, 0x493541) if seat > 0
        if player = game.hunters[seat]?
          game.as_hunter(player) { draw_status_segment(game, left, @width // 4) }
        end
      end
    end

    private def boss_meter(boss, left, top, width) : Nil
      rect(left - 2, top - 1, width + 4, 7, INK)
      rect(left, top, width, 5, 0x59343e)
      rect(left, top, boss.hp * width // boss.profile.health, 5, 0xd0664f)
    end

    private def draw_status_segment(game, left, width) : Nil
      phase = reload_progress(game)
      color = COLORS[game.hunter.number - 1]
      rect(left + 8, 10, width - 16, 2, color)
      text(left + 9, 17, "P#{game.hunter.number}", color)
      red = game.health < 35 ? 0xff7974 : 0xc06866
      pickup_icon('h', left + 34, 20, red)
      track = width - 111
      rect(left + 43, 20, track, 6, 0x59343e)
      rect(left + 43, 20, game.health * track // 100, 6, red)
      if game.ward > 0
        text(left + width - 62, 17, "WARD #{game.ward.ceil.to_i}", 0x9bdfd0)
      elsif game.health.zero?
        text(left + width - 62, 17, "DOWN", red)
      elsif phase
        text(left + width - 62, 17, "RELOAD", GOLD)
      end

      if game.carrying_lantern?
        text(left + 9, 36, "CARRYING LANTERN", 0x9be8cf)
        return
      end

      cell = (width - 16) // 4
      game.owned.each_with_index do |owned, i|
        x = left + 8 + i * cell
        equipped = i == game.gun
        ink = equipped ? GOLD : (owned ? PAPER : 0x978a97)
        rect(x, 33, cell - 2, 18, equipped ? 0x3b2b36 : 0x27212c)
        text(x + 3, 36, (i + 1).to_s, ink)
        if owned
          count = game.ammo[i]
          rounds = "#{count}/#{GUNS[i].capacity}"
          text(x + cell - 4 - rounds.size * 8, 36, rounds, count.zero? ? 0xff7974 : ink)
        end
        rect(x, 50, cell - 2, 1, GOLD) if equipped
      end
      if phase
        x = left + 8 + game.gun * cell
        rect(x, 53, cell - 2, 3, 0x493541)
        rect(x, 53, ((cell - 2) * phase).to_i, 3, GOLD)
      end
    end

    private def prompts(game, controller) : Nil
      label = if bell = game.bell_at_hand
                if age = game.bell_swing_age(bell)
                  "BELL SETTLES IN #{(Game::BELL_COOLDOWN - age).ceil.to_i}S"
                else
                  controller ? "[ X / SQUARE ] RING BELL" : "[ E ] RING BELL"
                end
              elsif game.notice_time > 0
                game.notice
              end
      bottom = @world_bottom - 13
      if label
        bottom = paint_prompt(label, bottom, GOLD) - 4
      end
      if objective_label = game.objective.try(&.prompt(game))
        paint_prompt(objective_label, game.mode.lantern_relay? ? 57 : bottom, 0x9be8cf)
      end
    end

    private def paint_prompt(label : String, bottom : Int32, color : Int32) : Int32
      lines = wrap_text(label, {1, (@width - 14) // 8}.max)
      width = (lines.max_of?(&.size) || 0) * 8 + 14
      height = lines.size * 13 + 4
      top = bottom - height
      rect((@width - width) // 2, top, width, height, INK)
      lines.each_with_index { |text, i| centered(text, top + 2 + i * 13, color) }
      top
    end

    private def wrap_text(label : String, limit : Int32) : Array(String)
      lines = [] of String
      line = ""
      label.split.each do |word|
        if !line.empty? && line.size + 1 + word.size > limit
          lines << line
          line = ""
        end
        line = line.empty? ? word : "#{line} #{word}"
      end
      lines << line unless line.empty?
      lines
    end

    private def destination_pointer(hunter, site) : Nil
      centre = @width // 2
      y = 14
      WaypointMarker.draw(@camera, site, centre, y) do |px, py, color|
        rgb(px, py, color >> 16, (color >> 8) & 255, color & 255) if (0...@width).includes?(px) && (0...@height).includes?(py)
      end
      if site.story != hunter.story
        direction = site.story > hunter.story ? "UP" : "DOWN"
        text(centre + 12, y - 5, direction, INK)
        text(centre + 11, y - 6, direction, PAPER)
      end
    end

    private def readiness_color(fraction, ready_color) : Int32
      return ready_color if fraction >= 1.0
      fraction >= 0.75 ? 0xf2a04d : 0x9b91a6
    end

    private def pickup_icon(kind, x, y, color) : Nil
      case kind
      when 'h'
        rect(x, y, 1, 1, color)
        rect(x + 2, y, 1, 1, color)
        rect(x, y + 1, 3, 1, color)
        rect(x + 1, y + 2, 1, 1, color)
      when 'u'
        rect(x + 1, y, 1, 3, color)
        rect(x, y + 1, 3, 1, color)
      else
        rect(x, y, 3, 1, color)
        rect(x, y + 1, 1, 2, color)
      end
    end

    private def chart(game, story, controller) : Nil
      level = game.level
      max_width = (@width - 24) // Level::WIDTH
      scale = { {max_width, (@world_bottom - 44) // Level::HEIGHT}.min, 1 }.max
      compact = (@width - Level::WIDTH * scale) // 2 < 126
      scale = { {scale, (@world_bottom - 83) // Level::HEIGHT}.min, 1 }.max if compact
      left = (@width - Level::WIDTH * scale) // 2
      top = (@world_bottom - Level::HEIGHT * scale - (compact ? 66 : 20)) // 2
      rect(left - 5, top - 21, Level::WIDTH * scale + 10, Level::HEIGHT * scale + 51, INK)
      floor = story * Level::UPPER
      seen_passage = false
      seen_stairs = false
      explored = false
      level.rows.each_with_index do |row, y|
        row.each_with_index do |tile, x|
          next unless game.discovered?(x, y, story)
          explored = true
          up, down = level.stair_directions(x, y, story)
          surface = level.chart_height(x, y, story)
          passage = (tile == '^' && story > 0 && surface == floor) || (story == 1 && level.balcony?(x, y))
          color = if passage
                    seen_passage = true
                    0x8ac8d6
                  elsif up || down
                    0x775343
                  elsif story > 0
                    surface && level.clear_column?(x, y, surface) ? 0x637786 : 0xa18f96
                  elsif level.solid?(x, y)
                    0x796d75
                  elsif tile == '=' || level.path_tile?(x, y)
                    0x9a7859
                  else
                    case level.district_at(x, y)
                    when :forest, :court then 0x43564b
                    when :yard, :chapel  then 0x514851
                    when :street         then 0x544751
                    else                      0x463540
                    end
                  end
          px, py = left + x * scale, top + y * scale
          rect(px, py, scale, scale, color)
          if up || down
            seen_stairs = true
            mark = 0xf3ac66
            # Stems and arrowheads fit inside one chart tile.
            rect(px + 1, py + 1, 2, 2, mark)
            rect(px, py + (up ? 1 : 2), scale, 1, mark)
            rect(px + 1, py, 2, 1, mark) if up
            rect(px + 1, py + scale - 1, 2, 1, mark) if down
          end
        end
      end
      if (boss = game.boss) && boss.hp > 0
        if story == 0
          index = level.districts.index!(boss.district)
          size = Level::SPAN * scale
          bx = left + index % Level::GRID * size
          by = top + index // Level::GRID * size
          rect(bx, by, size, 1, 0xff8e76)
          rect(bx, by + size - 1, size, 1, 0xff8e76)
          rect(bx, by, 1, size, 0xff8e76)
          rect(bx + size - 1, by, 1, size, 0xff8e76)
        end
        unless compact
          text(18, top + 11, "BOSS / GROUND", 0xff8e76)
          text(18, top + 25, Level::NAMES[boss.district], PAPER)
        end
      end
      level.loot.each do |cell, kind|
        x, y = cell
        next unless game.discovered?(x, y, story) && level.surface_height(x, y) == floor
        ready = kind == 'h' ? 0xe995a0 : (kind == 'u' ? 0x9bdfd0 : PAPER)
        color = readiness_color(game.pickup_readiness(cell), ready)
        pickup_icon(kind, left + x * scale, top + y * scale, color)
      end
      level.bells.each do |x, y|
        next unless game.discovered?(x, y, story) && level.surface_height(x, y) == floor
        age = game.bell_swing_age({x, y})
        color = readiness_color(age ? age / Game::BELL_COOLDOWN : 1.0, GOLD)
        mark = {scale - 1, 1}.max
        rect(left + x * scale, top + y * scale, mark, mark, color)
      end
      if game.hunters.size > 1
        game.hunters.each do |player|
          next if player == game.hunter || player.story != story
          px = left + player.x.to_i * scale
          py = top + player.y.to_i * scale
          color = COLORS[player.number - 1]
          if player.health.zero?
            rect(px + 1, py, 1, scale, color)
            rect(px, py + 1, scale, 1, color)
          else
            rect(px, py, scale, scale, color)
          end
        end
      end
      if objective = game.objective
        targets = objective.map_sites
        if (item = objective.item) && (game.mode.lantern_relay? || game.discovered?(item.x, item.y, (item.floor / Level::UPPER).floor.to_i))
          targets = targets + [item]
        end
        targets.each do |site|
          next unless site.story == story
          px = left + site.x * scale + 1
          py = top + site.y * scale + 1
          color = objective_marker_color(game, objective, site)
          rect(px - 2, py, 5, 1, color)
          rect(px, py - 2, 1, 5, color)
        end
        text(18, top + 11, "OBJECTIVE / +", 0x9be8cf) unless compact || targets.empty?
      end
      if story == game.story
        rect(left + game.x.to_i * scale, top + game.y.to_i * scale, scale, scale, 0x91eee4)
      end
      name = {"GROUND", "SECOND", "THIRD"}[story]
      title = "#{name} FLOOR #{story + 1}/#{Level::STORY_COUNT}"
      text(left + (Level::WIDTH * scale - 80) // 2, top + Level::HEIGHT * scale // 2 - 4, "UNEXPLORED", 0x978a97) unless explored
      legend = top + Level::HEIGHT * scale + 5
      floors = controller ? "DPAD UP/DOWN FLOORS" : "[ / ] CHANGE FLOOR"
      if compact
        rect(0, top - 20, @width, 15, INK)
        centered(title, top - 16, GOLD)
        rect(0, legend - 2, @width, 54, INK)
        centered(floors, legend, PAPER)
        key_x = (@width - 168) // 2
        text(key_x, legend + 13, "HEART", 0xe995a0)
        text(key_x + 48, legend + 13, "WARD", 0x9bdfd0)
        text(key_x + 88, legend + 13, "LOOT", PAPER)
        text(key_x + 136, legend + 13, "BELL", GOLD)
        centered("PURPLE: WAIT  GOLD: SOON", legend + 26, PAPER)
        text(left, legend + 39, "STAIRS", 0xf3ac66) if seen_stairs
        text(left + 56, legend + 39, "PASSAGE", 0x8ac8d6) if seen_passage
      else
        text(left, top - 16, title, GOLD)
        text(left, legend, "STAIRS", 0xf3ac66) if seen_stairs
        text(left + 80, legend, "PASSAGE", 0x8ac8d6) if seen_passage
        text(left, legend + 13, floors, PAPER)
        chart_key(top, left)
      end
    end

    private def chart_key(top, map_left) : Nil
      rect(9, top + 42, {137, map_left - 9}.min, 108, INK)
      {'h' => {"HEART", 0xe995a0}, 'u' => {"WARD", 0x9bdfd0}, '1' => {"WEAPON", PAPER}}.each_with_index do |(kind, (label, color)), index|
        y = top + 51 + index * 14
        pickup_icon(kind, 20, y + 2, color)
        text(31, y, label, PAPER)
      end
      rect(20, top + 94, 2, 2, GOLD)
      text(31, top + 92, "BELL", PAPER)
      rect(20, top + 111, 3, 3, 0x9b91a6)
      text(31, top + 109, "RECHARGING", PAPER)
      rect(20, top + 125, 3, 3, 0xf2a04d)
      text(31, top + 123, "READY SOON", PAPER)
    end

    def damage(g)
      t = (g.wound/("va".includes?(g.source) ? 0.85 : 0.42)).clamp(0.0, 1.0)
      frame = pixels.dup
      shake = screen_shake && "gmz".includes?(g.source) ? (Math.sin(g.clock*94)*6*t).round.to_i : 0
      (0...@world_bottom).each do |y|
        @width.times do |x|
          k = (y*@width + (x + shake).clamp(0, @width - 1))*4
          r, green, b = frame[k].to_i, frame[k + 1].to_i, frame[k + 2].to_i
          case g.source
          when 'w'
            slash = ((x + y*0.74 + 5*Math.sin(y*0.06)).to_i % 90 < 5 && (x + y) % 220 < 145)
            r += ((slash ? 195 : 66)*t).to_i
            green = (green*(1 - 0.48*t)).to_i
          when 'v'
            r = (r*(1 - 0.53*t) + 14*t).to_i
            green = (green*(1 - 0.75*t)).to_i
            b = (b*(1 - 0.72*t)).to_i
          when 'g'
            r += ((255 - r)*0.56*t).to_i
            green += ((255 - green)*0.56*t).to_i
            b += ((255 - b)*0.60*t).to_i
          when 'z'
            edge = (x - @width / 2).abs / (@width / 2) + (y - @world_bottom / 2).abs / @world_bottom
            r = (r * (1 - 0.4*t) + 70*t).to_i
            green = (green * (1 - t * (0.45 + 0.35*edge))).to_i
            b = (b * (1 - t * (0.35 + 0.25*edge))).to_i
          when 'm'
            r += (90 * t).to_i
            green += (23 * t).to_i
            b = (b * (1 - 0.38 * t)).to_i
          when 'd'
            r += ((90 + (x - @width / 2).abs * 0.28) * t).to_i
            green = (green * (1 - 0.43 * t)).to_i
            b = (b * (1 - 0.78 * t)).to_i
          when 'a'
            web = ((x + y * 0.7).to_i % 79 < 2 || (x - y * 1.1).to_i % 93 < 2)
            r += (t * (web ? 130 : 19)).to_i
            green = (green * (1 - (web ? 0.0 : 0.50) * t)).to_i
            b += (t * (web ? 180 : 50)).to_i
          else
            j = (y*@width + (x + 3).clamp(0, @width - 1))*4
            r += ((frame[j].to_i - r)*0.43*t + 58*t).to_i
            green += ((frame[j + 1].to_i - green)*0.43*t).to_i
            b += ((frame[j + 2].to_i - b)*0.43*t).to_i
          end
          rgb(x, y, r.clamp(0, 255), green.clamp(0, 255), b.clamp(0, 255))
        end
      end
    end

    def brightness(percent : Int32) : Nil
      return if percent == 100
      gain = percent / 100.0
      tint(gain, gain, gain, 0, 0, 0)
    end

    private def tint(red, green, blue, add_r, add_g, add_b) : Nil
      (@width * @height).times do |i|
        p = i * 4
        pixels[p] = (pixels[p] * red + add_r).to_i.clamp(0, 255).to_u8
        pixels[p + 1] = (pixels[p + 1] * green + add_g).to_i.clamp(0, 255).to_u8
        pixels[p + 2] = (pixels[p + 2] * blue + add_b).to_i.clamp(0, 255).to_u8
      end
    end

    def draw_menu(game, menu : Menu, settings : Settings, *, controller = false, backdrop : Camera? = nil, output_size : Tuple(Int32, Int32)? = nil) : Nil
      death = menu.screen == :death
      if death
        camera = Camera.new(game.x, game.y, game.z + 0.26, game.angle, -0.18)
        draw_world(game, camera, game.actors)
        damage(game)
        tint(0.55, 0.15, 0.20, 16, 0, 4)
        40.times do |i|
          x = (i * 67 + 11) % @width
          length = 12 + i * 103 % 92
          length.times { |y| rect(x + y // 13 * (i.even? ? 1 : -1), y, 1 + i % 3, 1, i.even? ? 0x460e1e : 0x2c0c17) }
        end
      elsif backdrop
        draw_world(game, backdrop, [] of Actor, 0.0, daylight: game.mode.dawn? ? VictoryReel::DAWN_LIGHT : 0.0)
        tint(0.48, 0.44, 0.42, 31, 19, 6)
      else
        camera = Camera.new(game.x, game.y, game.z + Game::EYE_HEIGHT, game.angle, game.pitch)
        draw_world(game, camera, game.actors)
        tint(0.48, 0.44, 0.54, 0, 0, 0)
      end

      accent = death ? 0xb74752 : GOLD
      if menu.screen == :score
        rect(48, 18, 384, 229, 0x171721)
        rect(48, 18, 384, 2, accent)
      elsif menu.screen == :modes
        rect(64, 26, 368, 222, INK)
        rect(64, 26, 368, 2, accent)
      else
        rect(64, 26, 352, death ? 218 : 222, death ? 0x1e0c13 : INK)
        rect(64, 26, 352, 2, accent)
      end
      case menu.screen
      when :title
        sprite("wordmark", 320, 58, 80, 48, 320, 58)
        rect(80, 116, 320, 1, 0x65505a)
      when :modes
        centered("GAME MODE", 40, accent, 2)
        if description = menu.mode_description
          left = Menu::LEFT + Menu::MODE_LIST_WIDTH + 12
          width = 416 - left
          rect(left, menu.top, 1, 6*Menu::ROW - 2, 0x65505a)
          wrap_text(description, (width - 16) // 8).each_with_index do |line, index|
            text(left + 12, menu.top + 6 + index*14, line, PAPER)
          end
        end
      when :launch
        centered(menu.mode.label, 46, accent, 2)
        centered("CHOOSE A SEED", 91, PAPER)
      when :seed
        centered("CUSTOM SEED", 40, accent, 2)
        rect(Menu::LEFT, 68, Menu::WIDTH, 25, 0x27212c)
        centered(menu.seed_text.empty? ? "UP TO 16 HEX DIGITS" : "0X#{menu.seed_text}", 77, PAPER)
        centered("ENTER AT LEAST ONE HEX DIGIT", 205, 0xff8e76) if menu.seed_error
      when :pause
        centered("PAUSED", 74, accent, 2)
      when :settings
        centered("SETTINGS", 41, accent, 2)
        Menu::TABS.each_with_index do |label, i|
          x = Menu::LEFT + i * Menu::TAB_WIDTH
          active = i == menu.tab
          rect(x, Menu::TAB_TOP, Menu::TAB_WIDTH - 2, Menu::ROW, active ? 0x433241 : 0x27212c)
          rect(x, Menu::TAB_TOP + Menu::ROW - 2, Menu::TAB_WIDTH - 2, 2, accent) if active
          text(x + (Menu::TAB_WIDTH - label.size * 8) // 2, Menu::TAB_TOP + 5, label, active ? accent : PAPER)
        end
      when :death
        centered("GAME OVER", 61, accent, 3)
        centered(game.mode.label, 102, 0xce9396)
        centered("#{game.kills} BANISHED", 126, 0xab7780)
        centered("SEED  #{Menu.format_seed(game.seed)}", 151, PAPER)
      when :score
        title = game.mode.boss_hunt? ? "VESPER HOLLOW SAVED" : "EXPEDITION COMPLETE"
        centered(title, 32, accent, 2)
        centered(game.mode.label, 54, PAPER)
        tally = game.tally
        seconds = tally.seconds.floor.to_i
        duration = "#{seconds // 60}:#{(seconds % 60).to_s.rjust(2, '0')}"
        values = {
          {game.mode.boss_hunt? ? "BOSS DEFEATED" : "OBJECTIVE COMPLETE", "+#{tally.victory_points}"},
          {"HORDE KILLS  #{tally.scored_kills}/#{tally.horde_kills} SCORED", "+#{tally.kill_points}"},
          {"DAMAGE TAKEN  #{tally.damage}", "-#{tally.damage_penalty}"},
          {"TIME  #{duration}", "-#{tally.time_penalty}"},
          {"FINAL SCORE", tally.total.to_s},
        }
        values.each_with_index do |(label, value), i|
          y = 71 + i * 18
          color = i == values.size - 1 ? GOLD : PAPER
          text(84, y, label, color)
          text(396 - value.size * 8, y, value, color)
        end
        centered("SEED  #{Menu.format_seed(game.seed)}", 166, PAPER)
        rect(80, 179, 320, 1, 0x65505a)
      end

      menu.entries.each_with_index do |label, i|
        if menu.screen == :seed
          width = Menu::WIDTH // Menu::SEED_COLUMNS
          left = Menu::LEFT + (i % Menu::SEED_COLUMNS) * width
          y = menu.top + i // Menu::SEED_COLUMNS * Menu::ROW
          label_x = left + (width - label.size * 8) // 2
        else
          width, left = menu.screen == :modes ? Menu::MODE_LIST_WIDTH : Menu::WIDTH, Menu::LEFT
          y = menu.top + i * Menu::ROW
          label_x = left + 13
        end
        selected = i == menu.selected
        rect(left, y, width - 1, Menu::ROW - 2, selected ? (death ? 0x4b1e2b : 0x3b2b36) : 0x27212c)
        rect(left, y, 2, Menu::ROW - 2, accent) if selected
        label_color = selected ? (death ? 0xf6b1b4 : accent) : PAPER
        text(label_x, y + 5, label, label_color)
        if menu.screen == :settings && (value = settings.value(menu.setting_key(i), output_size))
          text(Menu::LEFT + Menu::WIDTH - 13 - value.size * 8, y + 5, value, selected ? accent : PAPER)
        end
      end
      unless menu.screen == :score || death
        hint = if menu.screen == :settings
                 controller ? "LB/RB TABS / DPAD ADJUST" : "TAB SWITCHES / LEFT-RIGHT ADJUSTS"
               elsif menu.screen == :seed
                 controller ? "D-PAD + A / OR TYPE 0-9 A-F" : "TYPE 0-9 A-F / ENTER TO PLAY"
               else
                 controller ? "DPAD TO SELECT / A TO CONFIRM" : "ARROWS TO SELECT / ENTER TO CONFIRM"
               end
        centered(hint, 229, 0xab9ea6)
      end
    end

    private def centered(label, y, color, scale = 1) : Nil
      text((@width - label.size * 8 * scale) // 2, y, label, color, scale: scale)
    end
  end
end
