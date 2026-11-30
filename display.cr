{% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
  require "glfw"
{% end %}
require "./menu"

module Hollow
  # Offers the monitor's window sizes and full-screen modes for the
  # resolution setting. `App::Desktop` applies the chosen display settings.
  class Display
    private SIZES = [{960, 540}, {1280, 720}, {1600, 900}, {1920, 1080}, {2560, 1440}]

    private def closest(sizes, requested)
      sizes.min_by { |w, h| (w.to_i64 - requested[0]).abs + (h.to_i64 - requested[1]).abs }
    end

    # Steps through the standard windowed sizes when no GLFW monitor list is available.
    def step_size(current_size : Tuple(Int32, Int32), settings : Settings, direction : Int32) : Nil
      current = SIZES.index!(closest(SIZES, current_size))
      size = SIZES[(current + direction) % SIZES.size]
      if settings.fullscreen
        settings.fullscreen_resolution = size
      else
        settings.resolution = size
      end
    end

    {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
      private def monitor_for(window : GLFW::Window) : GLFW::Monitor?
        if monitor = window.monitor
          return monitor
        end
        x, y = window.position
        w, h = window.size
        GLFW.monitors.find do |monitor|
          left, top, width, height = monitor.workarea
          left <= x + w // 2 < left + width && top <= y + h // 2 < top + height
        end || GLFW.primary_monitor
      end

      private def window_sizes(monitor)
        return SIZES unless monitor
        _, _, width, height = monitor.workarea
        sizes = SIZES.select { |w, h| w <= width && h <= height - 40 }
        if sizes.empty?
          w = {width, (height - 40) * 16 // 9}.min.clamp(320, 960)
          sizes << {w, w * 9 // 16}
        end
        sizes
      end

      private def current_mode(monitor)
        mode = monitor.video_mode
        {mode.width, mode.height}
      end

      private def fullscreen_sizes(monitor)
        return [] of Tuple(Int32, Int32) unless monitor
        modes = monitor.video_modes.compact_map { |m| {m.width, m.height} if m.width >= 800 && m.height >= 450 }
        (modes << current_mode(monitor)).uniq.sort_by { |w, h| {w * h, w} }
      end

      def step(window : GLFW::Window, settings : Settings, direction : Int32) : Nil
        monitor = monitor_for(window)
        sizes = settings.fullscreen ? fullscreen_sizes(monitor) : window_sizes(monitor)
        return if sizes.empty?
        current = sizes.index!(closest(sizes, window.size))
        size = sizes[(current + direction) % sizes.size]
        if settings.fullscreen
          settings.fullscreen_resolution = size
        else
          settings.resolution = size
        end
      end
    {% end %}
  end
end
