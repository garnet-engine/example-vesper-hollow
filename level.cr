require "./props"

module Hollow
  alias Cell = Tuple(Int32, Int32)
  record Lamp, x : Float64, y : Float64, z : Float64

  class Level
    SPAN            = 17
    private INNER           = 1..(SPAN - 2)
    GRID            = 3
    WIDTH           = SPAN * GRID
    HEIGHT          = SPAN * GRID
    DIRECTIONS      = [{1, 0}, {-1, 0}, {0, 1}, {0, -1}]
    UPPER           =   2.0
    THIRD           =   4.0
    STORY_COUNT     =     3
    SLAB            =  1.78
    ROOF            =   4.0
    ROOF_CAP        =  4.28
    OPEN_AIR        = 100.0
    BODY_HEIGHT     =  0.68
    STEP_HEIGHT     = 0.401
    DOOR_TOP        =  1.55
    WINDOW_SILL     =  2.43
    WINDOW_HEAD     =   3.5
    LOW_WINDOW_SILL =  0.72
    LOW_WINDOW_HEAD =  1.68

    private record District, theme : Symbol, left : Int32, top : Int32, turns : Int32 do
      def cell(x : Int32, y : Int32) : Cell
        rx, ry = rotate(x, y, turns)
        {left + rx, top + ry}
      end

      def local(x : Int32, y : Int32) : Cell
        rotate(x - left, y - top, (-turns) % 4)
      end

      private def rotate(x, y, count) : Cell
        count.times { x, y = SPAN - 1 - y, x }
        {x, y}
      end
    end

    getter rows : Array(Array(Char))
    getter loot = {} of Cell => Char
    getter bells = [] of Cell
    getter creatures = {} of Cell => Char
    getter lamps = [] of Lamp
    getter props = [] of Prop
    getter upper_links = [] of Tuple(Cell, Cell)
    getter third_links = [] of Tuple(Cell, Cell)
    getter balconies = [] of Array(Cell)
    getter districts : Array(Symbol)
    @regions : Array(District)
    @steps = {} of Cell => Float64
    @decks = Set(Cell).new
    @high_floors = {} of Cell => Float64
    @tall_districts = Set(Symbol).new
    @rail_edges = Set(Tuple(Cell, Cell, Float64)).new
    @balcony_cells = Set(Cell).new
    @paths = Set(Cell).new
    @upper_walls = Set(Cell).new
    @upper_items = Set(Cell).new
    @prop_boxes = {} of Cell => Array(PropBox)
    private NO_BOXES = [] of PropBox
    @roof_tops : Array(Float64)
    @district_lamps = {} of Symbol => Array(Lamp)
    private NO_LAMPS = [] of Lamp

    NAMES            = {:abbey => "THE SUNDERED NAVE", :yard => "WIDOW'S ACRE", :crypt => "LANTERN CRYPT", :vault => "MARROW VAULT", :forest => "THE CROOKED WOOD", :street => "MOURNING ROW", :house => "THE SEXTON'S HOUSE", :chapel => "CHAPEL OF ASH", :court => "THE THORN CLOSE"}
    private WEAPON_DISTRICTS = {:abbey => '1', :street => '2', :crypt => '3'}

    def indoor?(theme)
      {:abbey, :crypt, :house, :vault, :chapel}.includes?(theme)
    end

    def initialize(seed)
      rng = Random.new(seed.to_u64!)
      @rows = Array.new(HEIGHT) { Array.new(WIDTH, '#') }
      themes = [:yard, :crypt, :forest, :street, :house, :chapel, :court]
      edges = connections(rng)
      @districts = [:abbey] + themes.shuffle(random: rng) + [:vault]
      until edges.any? { |a, b| multistory?(@districts[a]) && multistory?(@districts[b]) }
        @districts = [:abbey] + themes.shuffle(random: rng) + [:vault]
      end
      @regions = districts.map_with_index do |theme, index|
        District.new(theme, (index % GRID) * SPAN, (index // GRID) * SPAN, index == 0 ? 0 : rng.rand(4))
      end
      @roof_tops = Array.new(WIDTH * HEIGHT) do |i|
        x, y = i % WIDTH, i // WIDTH
        region = region_at(x, y)
        if indoor?(region.theme)
          lx, _ = region.local(x, y)
          {:house, :chapel}.includes?(region.theme) ? ROOF_CAP + (SPAN // 2 - (lx - SPAN // 2).abs) * 0.19 : ROOF_CAP
        else
          100.0
        end
      end
      @regions.each { |region| build_floor_plan(region, rng) }
      build_exteriors
      edges.shuffle(random: rng).each do |edge|
        a, b = edge
        from, to = @regions[a], @regions[b]
        if upper_links.empty? && multistory?(from.theme) && multistory?(to.theme)
          open_upper_gate(from, to, rng)
          next
        end
        open_gates(from, to, rng)
      end
      link = (chapel_threshold(edges) if seed.even?) || upper_links.first
      build_third_stories(*link)
      @regions.each { |region| furnish(region, rng) }
      rows.each_with_index do |row, y|
        row.each_with_index do |tile, x|
          name = {'T' => "grave", 'D' => "snag", 'B' => "coffin"}[tile]?
          if name
            place_prop(Prop.build(name, x + 0.5, y + 0.5, base(x, y), region_at(x, y).turns))
          end
        end
      end
      build_balcony
      build_railings
      @regions.each { |region| furnish_outdoors(region, rng) unless indoor?(region.theme) }
    end

    private record BalconyEnd, district : District, door : Cell, outside : Cell, approach : Array(Cell)

    private def build_balcony : Nil
      ends = balcony_ends
      best = nil.as(Tuple(BalconyEnd, BalconyEnd, Array(Cell))?)
      cost = Int32::MAX
      ends.each_with_index do |from, index|
        paths = balcony_paths(from.outside)
        ends.skip(index + 1).each do |to|
          separation = (from.district.left - to.district.left).abs + (from.district.top - to.district.top).abs
          next if separation <= SPAN || !paths.has_key?(to.outside)
          route = [to.outside]
          until route.last == from.outside
            route << paths[route.last]
          end
          across = route.map { |cell| district_at(*cell) }.uniq.size
          candidate_cost = across * WIDTH + route.size + from.approach.size + to.approach.size
          next if candidate_cost >= cost
          cost = candidate_cost
          best = {from, to, route.reverse!}
        end
      end
      return unless plan = best
      from, to, walk = plan
      @decks.concat(from.approach).concat(to.approach).concat(walk)
      @balcony_cells.concat(walk)
      {from.door, to.door}.each { |door| @decks << door; put(door, '^') }
      walk.each_cons_pair.with_index do |(a, b), index|
        next unless index % 3 == 0
        x, y = a
        across_x, across_y = a[0] == b[0] ? {0.5, 0.11} : {0.11, 0.5}
        index_box(PropBox.new(x + 0.5 - across_x, y + 0.5 - across_y, SLAB - 0.20,
          x + 0.5 + across_x, y + 0.5 + across_y, SLAB, 0x594e4b, false))
      end
      balconies << [from.door] + walk + [to.door]
    end

    private def balcony_ends : Array(BalconyEnd)
      @regions.flat_map do |inside|
        next [] of BalconyEnd unless multistory?(inside.theme)
        @regions.compact_map do |outside|
          separation = (inside.left - outside.left).abs + (inside.top - outside.top).abs
          next unless separation == SPAN && !indoor?(outside.theme)
          near, far = {inside, outside}.to_a.sort_by { |r| {r.top, r.left} }
          (2..SPAN - 3).compact_map do |offset|
            a, b, inner_a, inner_b = threshold(near, far, offset)
            door, landing, hall = inside == near ? {a, b, inner_a} : {b, a, inner_b}
            next unless tile(*door) == '#' && balcony_space?(landing)
            next unless approach = upper_approach(inside, hall)
            next unless approach.all? { |x, y| clear_column?(x, y, UPPER) && !prop_overlap?(x + 0.5, y + 0.5, UPPER, 0.16) }
            BalconyEnd.new(inside, door, landing, approach)
          end.min_by?(&.approach.size)
        end
      end
    end

    private def balcony_paths(start : Cell) : Hash(Cell, Cell)
      pending = Deque{start}
      parent = {start => start}
      until pending.empty?
        x, y = cell = pending.shift
        DIRECTIONS.each do |dx, dy|
          next_cell = {x + dx, y + dy}
          next if parent.has_key?(next_cell) || !balcony_space?(next_cell)
          parent[next_cell] = cell
          pending << next_cell
        end
      end
      parent
    end

    private def balcony_space?(cell : Cell) : Bool
      x, y = cell
      inside?(x, y) && !indoor?(district_at(x, y)) && clear_column?(x, y, UPPER) &&
        !prop_overlap?(x + 0.5, y + 0.5, UPPER, 0.23)
    end

    def balcony?(x, y) : Bool
      @balcony_cells.includes?({x, y})
    end

    # Some chapels have a high loft overlooking a double-height nave. Reserve a
    # separate threshold so the existing ground-level doorway stays clear.
    private def chapel_threshold(edges : Array(Cell)) : Tuple(Cell, Cell)?
      edges.each do |a, b|
        first, second = @regions[a], @regions[b]
        from, to = if first.theme == :chapel && multistory?(second.theme)
                     {second, first}
                   elsif second.theme == :chapel && multistory?(first.theme)
                     {first, second}
                   else
                     next
                   end
        candidates = (2..SPAN - 3).compact_map do |offset|
          left, right, _, _ = threshold(first, second, offset)
          next unless tile(*left) == '#' && tile(*right) == '#'
          from == first ? {left, right} : {right, left}
        end
        decks = @decks.select { |cell| region_at(*cell) == from }
        if link = candidates.min_by? { |(x, y), _| decks.min_of { |px, py| (x - px).abs + (y - py).abs } }
          return link
        end
      end
      nil
    end

    # The high doorway reaches a gallery in the next building directly.
    private def build_third_stories(source : Cell, destination : Cell) : Nil
      from, to = region_at(*source), region_at(*destination)
      @tall_districts << from.theme << to.theme
      entrance = inside_threshold(source, destination)
      arrival = inside_threshold(destination, source)
      starts = @decks.select do |cell|
        region_at(*cell) == from && !@upper_walls.includes?(cell) && interior?(from, cell)
      end
      starts.sort_by { |x, y| -(x - entrance[0]).abs - (y - entrance[1]).abs }.each do |start|
        if flight = high_flight(from, [start], entrance)
          flight[1, 5].each_with_index { |cell, index| @high_floors[cell] = UPPER + (index + 1) * 0.36 }
          landing = flight.last
          grow_high_gallery(from, landing, 6)
          join_high_gallery(from, entrance, landing)
          grow_high_gallery(to, arrival, 10)
          @high_floors[source] = @high_floors[destination] = THIRD
          put(source, '^')
          put(destination, '^')
          third_links << {source, destination}
          return
        end
      end
      raise "No room for a third-story stair in #{from.theme}"
    end

    private def inside_threshold(cell, opposite) : Cell
      {2 * cell[0] - opposite[0], 2 * cell[1] - opposite[1]}
    end

    private def interior?(region, cell) : Bool
      x, y = region.local(*cell)
      INNER.includes?(x) && INNER.includes?(y)
    end

    private def high_flight(region, route : Array(Cell), entrance : Cell) : Array(Cell)?
      return route if route.size == 7
      x, y = route.last
      directions = DIRECTIONS
      if route.size >= 2
        px, py = route[-2]
        forward = {x - px, y - py}
        # The crypt favors tight turning stairs; longer flights suit larger halls.
        directions = DIRECTIONS.sort_by { |dir| (dir == forward) == (region.theme != :crypt) ? 0 : 1 }
      end
      directions.each do |dx, dy|
        cell = {x + dx, y + dy}
        next unless interior?(region, cell) && cell != entrance && !route.includes?(cell)
        next if route.size <= 2 && (@decks.includes?(cell) || @upper_walls.includes?(cell))
        next if route.size < 6 && base(*cell) > 1.3
        next if route.size < 6 && @upper_walls.includes?(cell)
        if flight = high_flight(region, route + [cell], entrance)
          return flight
        end
      end
      nil
    end

    private def grow_high_gallery(region, start : Cell, size : Int32) : Nil
      pending = Deque{start}
      @high_floors[start] = THIRD
      size.times do
        break if pending.empty? || @high_floors.count { |cell, h| h == THIRD && region_at(*cell) == region } >= size
        x, y = pending.shift
        DIRECTIONS.each do |dx, dy|
          cell = {x + dx, y + dy}
          next unless interior?(region, cell) && !@high_floors.has_key?(cell)
          @high_floors[cell] = THIRD
          pending << cell
        end
      end
    end

    private def join_high_gallery(region, start : Cell, landing : Cell) : Nil
      pending = Deque{start}
      parent = {start => start}
      until pending.empty?
        cell = pending.shift
        if @high_floors[cell]? == THIRD
          until cell == start
            cell = parent[cell]
            @high_floors[cell] = THIRD
          end
          return
        end
        DIRECTIONS.each do |dx, dy|
          next_cell = {cell[0] + dx, cell[1] + dy}
          next unless interior?(region, next_cell) && !parent.has_key?(next_cell)
          next if (@high_floors[next_cell]? || THIRD) < THIRD
          parent[next_cell] = cell
          pending << next_cell
        end
      end
      raise "Third-story landing #{landing} is too far from the door at #{start}"
    end

    private def multistory?(theme) : Bool
      {:abbey, :crypt, :house, :vault}.includes?(theme)
    end

    private def build_floor_plan(region : District, rng : Random) : Nil
      theme = region.theme
      INNER.each { |y| INNER.each { |x| put(region.cell(x, y), '.') } }
      case theme
      when :abbey
        # An open nave, flanked by paired columns and a choir loft.
        [3, 9, 13].each { |x| [6, 8, 10].each { |y| put(region.cell(x, y), 'P') } }
        put(region.cell(3, 4), 'P')
        stair(region, (2..6).map { |x| {x, 1} })
        deck(region, 7..11, 1..3)
        deck(region, 5..7, 2..3)
        partition(region, [{10, 2}])
      when :yard
        [3, 5, 8, 10, 13].each do |x|
          [rng.rand(3..5), rng.rand(8..10)].each { |y| put(region.cell(x, y), 'T') }
        end
      when :forest
        [3, 6, 9, 12].each_with_index do |x, index|
          gap = index.even? ? rng.rand(2..4) : rng.rand(7..9)
          (2..10).each do |y|
            put(region.cell(x + (y // 3 + index) % 2, y), 'D') unless (gap..gap + 1).includes?(y)
          end
          [12, 14].each { |y| put(region.cell(x + rng.rand(2), y), 'D') if rng.rand < 0.75 }
        end
      when :street
        # Shallow shopfronts frame a wide public street and its crosswalks.
        [2, 12].each do |x|
          [2, 8, 12].each { |y| 2.times { |i| rng.rand(2..3).times { |j| put(region.cell(x + i, y + j), 'S') } } }
        end
      when :house
        # The two broad flights sweep out from the entrance hall to the side galleries.
        [{9, 4..5}, {8, 3..5}, {7, 2..4}, {6, 2..3}, {5, 2..3}, {4, 2..3}].each_with_index do |(y, xs), index|
          xs.each do |x|
            height = (index + 1) * 0.32
            @steps[region.cell(x, y)] = height
            @steps[region.cell(12 - x, y)] = height
          end
        end
        deck(region, 1..4, 1..3)
        deck(region, 8..11, 1..3)
        deck(region, 5..7, 1..2)
        [4, 8].each { |x| partition(region, [{x, 2}, {x, 3}, {x, 4}]) }
        partition(region, [{1, 3}, {3, 3}, {9, 3}, {11, 3}])
        [4, 8].each do |x|
          door = rng.rand(3..4)
          (2..5).each { |y| put(region.cell(x, y), 'H') unless y == door }
        end
        # A side wing wraps around a hallway with two openings into the main house.
        door = rng.rand(5..7)
        (3..11).each { |y| put(region.cell(12, y), 'H') unless y == door || y == 10 }
        [13, 14].each { |x| put(region.cell(x, 8), 'H') }
      when :crypt
        # A tightly wound stair climbs around a solid newel between burial aisles.
        turn = rng.rand(-1..1)
        flight = [{6, 8}, {7, 8}, {8, 8}, {8, 7}, {8, 6}, {7, 6}, {6, 6}].map { |x, y| {x + turn, y} }
        stair(region, flight, 0.26)
        deck(region, (5 + turn)..(7 + turn), 4..5)
        deck(region, 2..10, 1..3)
        put(region.cell(7 + turn, 7), 'P')
        [3, 9].each do |x|
          (2..5).each { |y| put(region.cell(x, y), 'H') unless y == 4 }
          [3, 5, 6].each { |dx| put(region.cell(dx, 10), 'B') }
        end
        [4, 8].each { |x| partition(region, [{x, 1}, {x, 2}]) }
        [3, 6, 9, 12].each { |x| put(region.cell(x, 13), 'B') }
        (3..12).each { |y| put(region.cell(13, y), 'H') unless (6..8).includes?(y) }
      when :vault
        # A straight processional stair leads to the vaulted landing.
        (5..7).each { |x| stair(region, (5..9).to_a.reverse.map { |y| {x, y} }) }
        deck(region, 1..4, 1..6)
        deck(region, 8..11, 1..6)
        deck(region, 5..7, 1..4)
        [4, 8].each { |x| partition(region, [{x, 2}, {x, 3}, {x, 4}]) }
        partition(region, [{1, 4}, {2, 4}, {10, 4}, {11, 4}])
        [3, 9].each { |x| [4, 9].each { |y| put(region.cell(x, y), 'P') } }
      when :court
        opening = rng.rand(5..7)
        (3..9).each { |x| put(region.cell(x, 4), 'I') unless x == opening }
        [3, 9].each { |x| (5..7).each { |y| put(region.cell(x, y), 'I') } }
      when :chapel
        [3, 9].each { |x| [3, 6, 9].each { |y| put(region.cell(x, y), 'P') } }
        (3..9).each { |x| put(region.cell(x, 2), 'H') unless (5..7).includes?(x) }
      end
    end

    private def stair(region, flight, rise = 0.36)
      flight.each_with_index { |(x, y), i| @steps[region.cell(x, y)] = (i + 1) * rise }
    end

    private def deck(region, xs, ys)
      ys.each { |y| xs.each { |x| @decks << region.cell(x, y) } }
    end

    private def partition(region, cells)
      cells.each { |x, y| @upper_walls << region.cell(x, y) }
    end

    private def furnish(region : District, rng : Random) : Nil
      theme = region.theme
      name, anchors = case theme
                      when :abbey  then {"organ", [{6, 4}, {6, 10}]}
                      when :house  then {"fireplace", [{5, 5}, {7, 5}]}
                      when :yard   then {"mausoleum", [{6, 3}, {6, 8}]}
                      when :street then {"signpost", [{4, 6}, {8, 6}]}
                      when :forest then {"shrine", [{2, 7}, {10, 5}]}
                      when :crypt  then {"ossuary", [{2, 4}, {10, 4}]}
                      when :vault  then {"lectern", [{6, 3}, {6, 5}]}
                      when :chapel then {"altar", [{6, 3}, {6, 4}]}
                      else              {"well", [{5, 7}, {7, 7}]}
                      end
      x, y = region.cell(*anchors.sample(random: rng))
      prop = Prop.build(name, x + 0.5, y + 0.5, 0.0, region.turns)
      props << prop
      place_prop(prop)

      cells = (6..10).flat_map { |y| (2..11).map { |x| region.cell(x, y) } }
      cells.select! { |x, y| tile(x, y) == '.' && base(x, y).zero? && !prop_at?(x, y) }
      cells.shuffle!(random: rng)
      loot[cells.pop] = 'h'
      loot[cells.pop] = 'u'
      if weapon = WEAPON_DISTRICTS[theme]?
        loot[cells.pop] = weapon
      end
      case theme
      when :abbey then place_bell(region.cell(rng.rand(8..9), 2), upstairs: true)
      when :house then place_bell(region.cell(rng.rand(9..11), 2), upstairs: true)
      when :yard  then place_bell(cells.pop)
      when :vault then place_bell(region.cell(10, 2), upstairs: true)
      end
      spawn = cells.find { |cell| theme != :abbey || cell[0] >= 9 }.not_nil!
      creatures[spawn] = {:abbey => 's', :yard => 'z', :crypt => 'g', :vault => 'v', :forest => 'w',
                          :street => 'w', :house => 'v', :chapel => 'g', :court => 'w'}[theme]
      if indoor?(theme)
        upper = theme == :abbey ? {9, 2, UPPER} : {10, 2, UPPER}
        anchors = [{5, 4, 0.0}, {9, 2, 0.0}]
        anchors << upper if multistory?(theme)
        if @tall_districts.includes?(theme)
          high_lamp = @high_floors.keys.find! { |cell| region_at(*cell) == region && interior?(region, cell) && high_floor(*cell) == THIRD }
          lx, ly = region.local(*high_lamp)
          anchors << {lx, ly, THIRD}
        end
        lights = anchors.map do |x, y, z|
          wx, wy = region.cell(x, y)
          lamp = Lamp.new(wx + 0.21, wy + 0.20, z)
          place_prop(Prop.build("lamp", lamp.x, lamp.y, lamp.z))
          lamp
        end
        @district_lamps[theme] = lights
        lamps.concat(lights)
      end
    end

    def path_tile?(x : Int32, y : Int32) : Bool
      @paths.includes?({x, y})
    end

    private def furnish_outdoors(region, rng) : Nil
      cells = (0...SPAN).flat_map { |y| (0...SPAN).map { |x| region.cell(x, y) } }
      hub = region.cell(8, 8)
      hub = cells.select { |cell| !solid?(*cell) }.min_by { |x, y| (x - hub[0]).abs + (y - hub[1]).abs } if solid?(*hub)
      directions = DIRECTIONS.shuffle(random: rng)
      pending = Deque{hub}
      parent = {hub => hub}
      until pending.empty?
        x, y = cell = pending.shift
        directions.each do |dx, dy|
          neighbor = {x + dx, y + dy}
          next if parent.has_key?(neighbor) || !inside?(*neighbor) || region_at(*neighbor) != region || solid?(*neighbor)
          parent[neighbor] = cell
          pending << neighbor
        end
      end
      entries = cells.select { |cell| tile(*cell) == '=' }
      # Include an interior destination even if this district is a cul-de-sac.
      entries << region.cell(14, 12)
      entries.each do |cell|
        while (previous = parent[cell]?) && @paths.add?(cell) && cell != hub
          cell = previous
        end
      end

      names = case region.theme
              when :street then {"street_lamp", "bench", "barrel", "street_lamp"}
              when :court  then {"bench", "planter", "street_lamp"}
              when :yard   then {"bench", "planter", "bench"}
              else              {"bench", "trail_marker"}
              end
      spots = cells.select do |x, y|
        lx, ly = region.local(x, y)
        next false unless (2..SPAN - 3).includes?(lx) && (2..SPAN - 3).includes?(ly)
        next false if solid?(x, y) || platform?(x, y) || path_tile?(x, y) || loot.has_key?({x, y}) || bells.includes?({x, y}) || creatures.has_key?({x, y})
        DIRECTIONS.count { |dx, dy| !solid?(x + dx, y + dy) } == DIRECTIONS.size &&
          DIRECTIONS.any? { |dx, dy| path_tile?(x + dx, y + dy) }
      end
      spots.shuffle!(random: rng)
      names.each do |name|
        break unless cell = spots.pop?
        x, y = cell
        dx, dy = DIRECTIONS.find! { |dx, dy| path_tile?(x + dx, y + dy) }
        turns = dy.zero? ? (dx > 0 ? 1 : 3) : (dy > 0 ? 2 : 0)
        prop = Prop.build(name, x + 0.5, y + 0.5, 0.0, turns)
        props << prop
        place_prop(prop)
        spots.reject! { |sx, sy| (x - sx).abs + (y - sy).abs < 3 }
      end
    end

    private def place_bell(cell : Cell, *, upstairs = false) : Nil
      @upper_items << cell if upstairs
      bells << cell
      x, y = cell
      region = region_at(x, y)
      name = indoor?(region.theme) ? "bell_frame" : "bell_canopy"
      place_prop(Prop.build(name, x + 0.5, y + 0.5, surface_height(x, y), region.turns))
    end

    private def prop_at?(x, y)
      props.any? { |p| p.x.to_i == x && p.y.to_i == y }
    end

    private def put(cell : Cell, tile : Char) : Nil
      x, y = cell
      rows[y][x] = tile
    end

    private def connections(rng : Random) : Array(Cell)
      edges = [] of Cell
      (GRID * GRID).times do |index|
        edges << {index, index + 1} unless index % GRID == GRID - 1
        edges << {index, index + GRID} if index // GRID < GRID - 1
      end
      count = rng.rand(9..10)
      edges.shuffle(random: rng).each do |edge|
        break if edges.size <= count
        candidate = edges.reject(&.==(edge))
        next unless reached(candidate).size == GRID * GRID
        # The nave and vault must stay connected even if any one gate link is closed.
        next unless candidate.all? { |closed| reached(candidate, closed).includes?(GRID * GRID - 1) }
        edges = candidate
      end
      edges
    end

    private def reached(edges : Array(Cell), closed : Cell? = nil) : Set(Int32)
      visited = Set{0}
      pending = Deque{0}
      until pending.empty?
        node = pending.shift
        edges.each do |edge|
          next if edge == closed
          a, b = edge
          other = node == a ? b : (node == b ? a : nil)
          pending << other if other && visited.add?(other)
        end
      end
      visited
    end

    private def open_gates(from : District, to : District, rng : Random) : Nil
      offsets = INNER.select do |offset|
        a, b, near_a, near_b = threshold(from, to, offset)
        tile(*a) != '^' && tile(*b) != '^' && !solid?(*near_a) && !solid?(*near_b) &&
          base(*near_a).zero? && base(*near_b).zero?
      end
      offset = offsets.sample(random: rng)
      gate = [offset]
      gate << offset + 1 if rng.rand(2).zero? && offsets.includes?(offset + 1)
      gate.each do |p|
        a, b, _, _ = threshold(from, to, p)
        put(a, '=')
        put(b, '=')
      end
    end

    private def threshold(from, to, offset)
      if from.top == to.top
        y = from.top + offset
        { {to.left - 1, y}, {to.left, y}, {to.left - 2, y}, {to.left + 1, y} }
      else
        x = from.left + offset
        { {x, to.top - 1}, {x, to.top}, {x, to.top - 2}, {x, to.top + 1} }
      end
    end

    private def build_exteriors : Nil
      @regions.each do |region|
        next unless indoor?(region.theme)
        INNER.each do |i|
          [{i, 0, 0, -1}, {i, SPAN - 1, 0, 1}, {0, i, -1, 0}, {SPAN - 1, i, 1, 0}].each do |lx, ly, dx, dy|
            x, y = cell = {region.left + lx, region.top + ly}
            ox, oy = x + dx, y + dy
            outside = 0 <= ox < WIDTH && 0 <= oy < HEIGHT
            next if outside && indoor?(district_at(ox, oy))
            # Pull the outdoor boundary back across the whole facade so it is visible from the approach.
            put({ox, oy}, '-') if outside
            approach = {x - dx, y - dy}
            next if i % 3 == 0
            if platform?(*approach) && !@upper_walls.includes?(approach)
              put(cell, 'W')
            elsif i.even? && {:abbey, :house, :chapel}.includes?(region.theme) && tile(*approach) == '.' && base(*approach).zero?
              put(cell, 'w')
            end
          end
        end
      end
    end

    private def open_upper_gate(from, to, rng) : Nil
      candidates = (2..SPAN - 3).to_a.shuffle(random: rng).compact_map do |offset|
        a, b, near_a, near_b = threshold(from, to, offset)
        path_a = upper_approach(from, near_a)
        path_b = upper_approach(to, near_b)
        {a, b, path_a, path_b} if path_a && path_b
      end
      a, b, path_a, path_b = candidates.min_by { |_, _, first, second| first.size + second.size }
      @decks.concat(path_a)
      @decks.concat(path_b)
      @decks << a << b
      put(a, '^')
      put(b, '^')
      upper_links << {a, b}
    end

    private def upper_approach(region, start : Cell) : Array(Cell)?
      queue = Deque{start}
      parent = {start => start}
      until queue.empty?
        c = queue.shift
        next if @upper_walls.includes?(c) || @steps.has_key?(c)
        if @decks.includes?(c)
          path = [c]
          until c == start
            c = parent[c]
            path << c
          end
          return path
        end
        DIRECTIONS.each do |dx, dy|
          x, y = next_cell = {c[0] + dx, c[1] + dy}
          next unless INNER.includes?(x - region.left) && INNER.includes?(y - region.top)
          next if parent.has_key?(next_cell)
          parent[next_cell] = c
          queue << next_cell
        end
      end
    end

    private def region_at(x : Int32, y : Int32) : District
      @regions[(y // SPAN).clamp(0, GRID - 1) * GRID + (x // SPAN).clamp(0, GRID - 1)]
    end

    def district_at(x, y) : Symbol
      region_at(x.floor.to_i, y.floor.to_i).theme
    end

    def lamps_in(district : Symbol) : Array(Lamp)
      @district_lamps[district]? || NO_LAMPS
    end

    def tile(x, y)
      inside?(x, y) ? rows[y][x] : '#'
    end

    def inside?(x, y)
      0 <= x < WIDTH && 0 <= y < HEIGHT
    end

    def solid?(x, y)
      structural_solid?(x, y) || prop_overlap?(x + 0.5, y + 0.5, base(x, y), 0.16)
    end

    private def structural_solid?(x, y)
      "#PSHIWw^".includes?(tile(x, y))
    end

    private def place_prop(prop)
      prop.boxes.each { |box| index_box(box) }
    end

    private def index_box(box : PropBox) : Nil
      (box.north.floor.to_i..box.south.floor.to_i).each do |y|
        (box.west.floor.to_i..box.east.floor.to_i).each do |x|
          (@prop_boxes[{x, y}] ||= [] of PropBox) << box
        end
      end
    end

    private def build_railings : Nil
      { {@decks, UPPER}, {@high_floors.select { |_, height| height == THIRD }.keys, THIRD} }.each do |cells, floor|
        cells.each do |x, y|
          next unless standing(x, y, floor) == floor && tile(x, y) != '^'
          DIRECTIONS.each do |dx, dy|
            nx, ny = x + dx, y + dy
            next unless inside?(nx, ny) && clear_column?(nx, ny, floor)
            # Keep stair access and occasional gaps for dropping without jumping.
            next if (floor_at(nx, ny, floor) - floor).abs <= STEP_HEIGHT
            next if floor == UPPER && !balcony?(x, y) && (district_at(x, y) == :abbey || (x + y) % 3 == 0)
            add_railing(x, y, dx, dy, floor)
          end
        end
      end
    end

    private def add_railing(x, y, dx, dy, floor) : Nil
      @rail_edges << { {x, y}, {x + dx, y + dy}, floor }
      cx, cy = x + 0.5 + 0.5 * dx, y + 0.5 + 0.5 * dy
      half_x, half_y = dx.zero? ? {0.50, 0.045} : {0.045, 0.50}
      index_box(PropBox.new(cx - half_x, cy - half_y, floor + 0.49,
        cx + half_x, cy + half_y, floor + 0.57, 0x967c63, false))
      [-0.39, -0.13, 0.13, 0.39].each do |offset|
        px, py = cx + offset * dy, cy + offset * dx
        index_box(PropBox.new(px - 0.026, py - 0.026, floor,
          px + 0.026, py + 0.026, floor + 0.49, 0x716778, false))
      end
    end

    def railing_between?(a : Cell, b : Cell, floor : Float64) : Bool
      @rail_edges.includes?({a, b, floor}) || @rail_edges.includes?({b, a, floor})
    end

    def boxes_at(x, y)
      @prop_boxes.fetch({x, y}, NO_BOXES)
    end

    def prop_overlap?(x, y, floor, radius, height = BODY_HEIGHT)
      ((y - radius).floor.to_i..(y + radius).floor.to_i).any? do |iy|
        ((x - radius).floor.to_i..(x + radius).floor.to_i).any? do |ix|
          boxes_at(ix, iy).any? { |box| box.overlap?(x, y, floor, floor + height, radius) }
        end
      end
    end

    def platform?(x, y)
      @decks.includes?({x, y})
    end

    def base(x, y)
      @steps.fetch({x, y}, 0.0)
    end

    def high_floor(x, y) : Float64?
      @high_floors[{x, y}]?
    end

    def slabs(x, y, & : Float64, Float64 ->) : Nil
      yield SLAB, UPPER if platform?(x, y)
      if height = high_floor(x, y)
        yield height - (UPPER - SLAB), height
      end
    end

    def ceiling(x, y)
      return OPEN_AIR unless inside?(x, y) && indoor?(district_at(x, y))
      @tall_districts.includes?(district_at(x, y)) ? ROOF + UPPER : ROOF
    end

    # Vertical solids at a tile edge. A window and a door have actual gaps in this profile.
    def walls(x, y, & : Float64, Float64 ->)
      room_ceiling = ceiling(x, y)
      roof = room_ceiling < OPEN_AIR
      top = roof ? @roof_tops[y * WIDTH + x] + room_ceiling - ROOF : 0.0
      case tile(x, y)
      when '#'
        yield 0.0, roof ? top : outdoor_wall(x, y)
      when 'W'
        yield 0.0, WINDOW_SILL
        yield WINDOW_HEAD, top
      when 'w'
        yield 0.0, LOW_WINDOW_SILL
        yield LOW_WINDOW_HEAD, top
      when '^'
        middle = platform?(x, y)
        yield 0.0, middle ? UPPER : THIRD
        if high_floor(x, y) == THIRD
          yield UPPER + DOOR_TOP, THIRD if middle
          yield THIRD + DOOR_TOP, top
        else
          yield UPPER + DOOR_TOP, top
        end
      when '='
        yield DOOR_TOP, top if roof
      when 'P', 'H'
        low = roof ? room_ceiling : 3.8
        slabs(x, y) { |bottom, _| low = {low, bottom}.min }
        yield 0.0, low
      when 'S'
        yield 0.0, 3.6
      when 'I'
        yield 0.0, 1.4
      end
      yield UPPER, ROOF if @upper_walls.includes?({x, y})
    end

    private def outdoor_wall(x, y)
      case district_at(x, y)
      when :forest       then 0.7
      when :court, :yard then 1.4
      else                    2.2
      end
    end

    def blocked?(x : Int32, y : Int32, height)
      !obstruction(x + 0.5, y + 0.5, height, 0.0, 0.0, 0.0, 0.0).nil?
    end

    # Returns the first solid intersection along a finite 3D ray.
    def obstruction(x, y, z, dx, dy, dz, limit)
      ix, iy = x.floor.to_i, y.floor.to_i
      sx, sy = dx < 0 ? -1 : 1, dy < 0 ? -1 : 1
      tx = dx.zero? ? Float64::INFINITY : (ix + (sx > 0 ? 1 : 0) - x) / dx
      ty = dy.zero? ? Float64::INFINITY : (iy + (sy > 0 ? 1 : 0) - y) / dy
      near = 0.0
      loop do
        return near unless inside?(ix, iy)
        far = {tx, ty, limit}.min
        hit = Float64::INFINITY
        clip = ->(low : Float64, high : Float64, entry : Float64, exit : Float64) do
          if span = PropBox.span(z, dz, low, high)
            first = {span[0], entry}.max
            hit = {hit, first}.min if first <= {span[1], exit}.min
          end
          nil
        end
        clip.call(-Float64::INFINITY, base(ix, iy) - 1e-7, near, far)
        clip.call(ceiling(ix, iy) + 1e-7, Float64::INFINITY, near, far)
        slabs(ix, iy) { |low, high| clip.call(low, high, near, far) }
        walls(ix, iy) { |low, high| clip.call(low, high, near, far) }
        boxes_at(ix, iy).each do |box|
          next unless span = box.along_xy(x, y, dx, dy)
          entry, exit = {near, span[0]}.max, {far, span[1]}.min
          clip.call(box.bottom, box.top, entry, exit) if entry <= exit
        end
        return hit if hit.finite?
        return nil if far >= limit
        if tx <= ty
          ix += sx
          tx += 1 / dx.abs
        else
          iy += sy
          ty += 1 / dy.abs
        end
        near = far
      end
    end

    def floor_at(x, y, z)
      if (height = high_floor(x, y)) && z >= height - STEP_HEIGHT
        return height
      end
      platform?(x, y) && z >= 1.65 ? UPPER : base(x, y)
    end

    def clear_column?(x, y, floor, height = BODY_HEIGHT) : Bool
      return false unless inside?(x, y)
      head = floor + height
      return false if floor < base(x, y) - 1e-7 || head > ceiling(x, y)
      slabs(x, y) { |low, high| return false if floor < high - 1e-7 && head > low }
      walls(x, y) { |low, high| return false if floor < high - 1e-7 && head > low }
      true
    end

    # Descending feet meet the highest surface crossed by the whole footprint.
    # An overhang already above the feet cannot interrupt a drop from a stair.
    def landing_height(x, y, previous, target, radius) : Float64?
      landing = nil.as(Float64?)
      ((y - radius).floor.to_i..(y + radius).floor.to_i).each do |iy|
        ((x - radius).floor.to_i..(x + radius).floor.to_i).each do |ix|
          ground = base(ix, iy)
          if target <= ground <= previous
            landing = {landing || ground, ground}.max
          end
          slabs(ix, iy) do |_, high|
            landing = {landing || high, high}.max if target <= high <= previous
          end
          walls(ix, iy) do |_, high|
            landing = {landing || high, high}.max if target <= high <= previous
          end
          boxes_at(ix, iy).each do |box|
            next unless target <= box.top <= previous && box.overlap?(x, y, box.bottom, box.top, radius)
            landing = {landing || box.top, box.top}.max
          end
        end
      end
      landing
    end

    def standing(x, y, z, *, drop = false, props = true)
      h = floor_at(x, y, z)
      if h > UPPER
        return nil unless clear_column?(x, y, h)
      elsif h == UPPER
        return nil if @upper_walls.includes?({x, y})
        return nil unless platform?(x, y) && clear_column?(x, y, h)
      else
        return nil if structural_solid?(x, y)
        return nil unless clear_column?(x, y, h)
      end
      return nil if props && prop_overlap?(x + 0.5, y + 0.5, h, 0.16)
      h if h - z <= STEP_HEIGHT && (drop || z - h <= STEP_HEIGHT)
    end

    def surface_height(x, y)
      @upper_items.includes?({x, y}) ? UPPER : base(x, y)
    end

    # Stairs belong to the floor where their ascent begins.
    def chart_height(x, y, story : Int32) : Float64?
      return unless inside?(x, y)
      return base(x, y) if story.zero?
      height = high_floor(x, y)
      floor = story * UPPER
      return height if height && floor <= height < floor + UPPER
      UPPER if story == 1 && platform?(x, y)
    end

    def stair_directions(x, y, story : Int32) : Tuple(Bool, Bool)
      floor = story * UPPER
      height = chart_height(x, y, story)
      up = !height.nil? && height > floor
      down = story > 0 && standing(x, y, floor, props: false) == floor && DIRECTIONS.any? do |dx, dy|
        tread = chart_height(x + dx, y + dy, story - 1)
        tread && 0 < floor - tread <= STEP_HEIGHT && standing(x + dx, y + dy, floor, props: false) == tread
      end
      {up, down}
    end
  end
end
