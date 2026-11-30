module Hollow
  struct PlayLayout
    FOOTER_WIDTH  = 960
    FOOTER_HEIGHT =  60
    VIEW_HEIGHT   = 222

    record Area, left : Int32, top : Int32, width : Int32, height : Int32 do
      def right : Int32
        left + width
      end

      def bottom : Int32
        top + height
      end
    end

    getter panes : Array(Area)
    getter footer : Area

    def initialize(width : Int32, height : Int32, players : Int32)
      raise ArgumentError.new("Invalid play layout") unless width >= 2 && height >= 3 && (1..4).includes?(players)

      footer_height = (width.to_i64 * FOOTER_HEIGHT / FOOTER_WIDTH).round.to_i.clamp(1, {1, height // 5}.max)
      world_height = height - footer_height
      @footer = Area.new(0, world_height, width, footer_height)
      columns = players == 1 ? 1 : 2
      rows = players <= 2 ? 1 : 2
      @panes = Array.new(players) do |seat|
        column, row = seat % columns, seat // columns
        left, right = width * column // columns, width * (column + 1) // columns
        top, bottom = world_height * row // rows, world_height * (row + 1) // rows
        Area.new(left, top, right - left, bottom - top)
      end
    end

    # Keep vertical field of view fixed and square pixels in the pane. Cap
    # the number of rays for unusually wide windows.
    def view_size : Tuple(Int32, Int32)
      pane = panes.first
      scale = {VIEW_HEIGHT / pane.height, FOOTER_WIDTH / pane.width}.min
      { {1, (pane.width * scale).round.to_i}.max, {1, (pane.height * scale).round.to_i}.max }
    end
  end
end
