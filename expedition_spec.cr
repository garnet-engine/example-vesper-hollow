require "spec"
require "./view"

describe "generated districts" do
  it "branches and reconnects across both map axes while keeping alternate routes to the vault" do
    layouts = Set(Array(Hollow::Cell)).new
    32.times do |seed|
      g = Hollow::Game.new(seed.to_i64)
      exits = Hash(Symbol, Set(Symbol)).new { |hash, district| hash[district] = Set(Symbol).new }
      directions = Set(Hollow::Cell).new
      links = Set(Hollow::Cell).new
      g.open_cells.each do |x, y|
        { {1, 0}, {0, 1} }.each do |dx, dy|
          next if g.level.solid?(x + dx, y + dy)
          a, b = g.level.district_at(x, y), g.level.district_at(x + dx, y + dy)
          next if a == b
          exits[a] << b
          exits[b] << a
          directions << {dx, dy}
          span = Hollow::Level::SPAN
          cols = Hollow::Level::GRID
          links << {y // span * cols + x // span, (y + dy) // span * cols + (x + dx) // span}
        end
      end
      g.level.upper_links.each do |a, b|
        above, beyond = g.level.district_at(*a), g.level.district_at(*b)
        exits[above] << beyond
        exits[beyond] << above
        directions << {b[0] - a[0], b[1] - a[1]}
        span = Hollow::Level::SPAN
        cols = Hollow::Level::GRID
        links << {a[1] // span * cols + a[0] // span, b[1] // span * cols + b[0] // span}
      end
      directions.size.should eq(2)
      exits.values.any? { |neighbors| neighbors.size >= 3 }.should be_true
      edges = exits.flat_map { |from, neighbors| neighbors.map { |to| {from, to} } }.sort
      layouts << links.to_a.sort
      edges.each do |closed|
        visited = Set{:abbey}
        pending = Deque{:abbey}
        until pending.empty?
          from = pending.shift
          exits[from].each do |to|
            next if {from, to} == closed || {to, from} == closed
            pending << to if visited.add?(to)
          end
        end
        visited.should contain(:vault)
      end
    end
    layouts.size.should be > 8
  end

  it "lets the hunter fall off a gallery lip and land on the lower floor" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0/4.2)
    g.move(1, 0, 8.0/4.2)
    g.z.should eq(2)
    g.move(0, 1, 3.0/4.2)
    g.y.should be > 4.0
    heights = Array.new(50) { g.tick(1.0/60); g.z }
    heights.any? { |height| 0 < height < 2 }.should be_true
    g.z.should eq(0)
    g.health.should eq(100)
  end

  it "replays the same layout and connects every objective, loot drop and story across 32 seeds" do
    seen = Set(Symbol).new
    32.times do |seed|
      g = Hollow::Game.new(seed.to_i64)
      replay = Hollow::Game.new(seed.to_i64)
      replay.level.rows.should eq(g.level.rows)
      replay.items.should eq(g.items)
      g.level.districts.each { |theme| seen << theme }
      g.actors.all? { |m| Math.hypot(m.x - g.x, m.y - g.y) > 6 }.should be_true
      g.items.each_key { |cell| g.route(cell).should_not be_empty }
      g.level.bells.size.should eq(4)
      g.level.bells.each do |cell|
        g.route(cell).should_not be_empty
        x, y = cell
        floor = g.level.surface_height(x, y)
        # The bell hangs from a solid overhead beam with an open approach below.
        g.level.obstruction(x + 0.5, y + 0.5, floor + 1.6, 0.0, 0.0, 0.0, 0.0).should eq(0.0)
        Hollow::Level::DIRECTIONS.each do |dx, dy|
          g.level.obstruction(x + 0.5 - dx*0.48, y + 0.5 - dy*0.48,
            floor + Hollow::Game::EYE_HEIGHT, dx*0.48, dy*0.48, 0.0, 1.0).should be_nil
        end
      end
    end
    seen.should eq(Hollow::Level::NAMES.keys.to_set)
  end

  it "walks up and down the gallery stairs and underneath the same deck" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0/4.2)
    g.move(1, 0, 7.0/4.2)
    g.z.should eq(2)
    g.level.ceiling(g.x.to_i, g.y.to_i).should be > g.z
    g.blocked?(g.x, g.y, 1.9).should be_true
    g.visible?(g.x, g.y, g.x + 0.8, g.y, 2.0, 0.0).should be_false
    enemy = Hollow::Actor.new('v', g.x + 0.5, g.y)
    g.actors << enemy
    g.fire
    enemy.hp.should eq(65)
    g.tick(0.01)
    g.health.should eq(100)
    g.actors.clear
    g.move(-1, 0, 7.0/4.2)
    g.z.should eq(0)
    g.move(0, 1, 4.0/4.2)
    g.move(1, 0, 7.0/4.2)
    g.move(0, -1, 3.0/4.2)
    g.z.should eq(0)
    g.level.platform?(g.x.to_i, g.y.to_i).should be_true
  end

  it "renders four distinct damage responses only after health loss and restores movement speed" do
    frames = Set(UInt64).new
    "wvgs".each_char do |kind|
      g = Hollow::Game.new(701_i64)
      g.actors.clear
      g.hurt(0, kind).should be_false
      g.wound.should eq(0)
      g.hurt(8, kind).should be_true
      g.source.should eq(kind)
      view = Hollow::View.new
      view.draw(g)
      frames << view.pixels.hash
      x = g.x
      g.move(1, 0, 0.1)
      (g.x - x).should be_close(kind == 'v' ? 0.2268 : 0.42, 0.001)
      60.times { g.tick(0.02) }
      g.wound.should be <= 0
      x = g.x
      g.move(1, 0, 0.1)
      (g.x - x).should be_close(0.42, 0.001)
      g.collect('u')
      g.hurt(8, kind).should be_false
      g.wound.should be <= 0
    end
    frames.size.should eq(4)
  end
end

describe "gallery pursuit" do
  it "follows the hunter around the stair return and onto the upper floor" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0/4.2)
    g.move(1, 0, 8.0/4.2)
    g.move(0, 1, 1.0/4.2)
    monster = Hollow::Actor.new('w', 8.5, 3.5)
    g.actors << monster
    1800.times { g.tick(1.0/60); break if g.health < 100 }
    monster.z.should eq(2)
    g.health.should be < 100
  end
end

describe "stacked-floor encounters" do
  it "routes a creature directly below the hunter around to the staircase" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0/4.2)
    g.move(1, 0, 8.0/4.2)
    g.move(0, 1, 1.0/4.2)
    wolf = Hollow::Actor.new('w', g.x, g.y)
    g.actors << wolf
    1800.times { g.tick(1.0/60); break if g.health < 100 }
    wolf.z.should eq(2)
    g.source.should eq('w')
  end

  it "intercepts an upward projectile at the gallery slab" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0/4.2)
    g.move(1, 0, 8.0/4.2)
    g.bolts << Hollow::Bolt.new(g.x - 0.6, g.y, 1.0, 0.0, 0.55, 3.3)
    g.tick(0.6)
    g.bolts.should be_empty
    g.health.should eq(100)
  end
end

describe "multi-seed traversal" do
  it "connects every traversable cell on all three stories in 128 expeditions" do
    128.times do |seed|
      g = Hollow::Game.new(seed.to_i64)
      start = {g.x.to_i, g.y.to_i, g.z}
      reached = Set{start}
      pending = Deque{start}
      until pending.empty?
        x, y, z = pending.shift
        Hollow::Level::DIRECTIONS.each do |dx, dy|
          nx, ny = x + dx, y + dy
          next unless height = g.level.standing(nx, ny, z)
          p = {nx, ny, height}
          pending << p if reached.add?(p)
        end
      end
      l = g.level
      missing = [] of Tuple(Int32, Int32, Float64)
      Hollow::Level::HEIGHT.times do |y|
        Hollow::Level::WIDTH.times do |x|
          {l.base(x, y), Hollow::Level::UPPER, l.high_floor(x, y)}.each do |floor|
            next unless floor
            cell = {x, y, floor}
            missing << cell if l.standing(x, y, floor) == floor && !reached.includes?(cell)
          end
        end
      end
      {seed.to_i64, missing}.should eq({seed.to_i64, [] of Tuple(Int32, Int32, Float64)})
    end
  end
end

describe "district architecture" do
  it "expands each district and joins ground gates to themed paths and furnishings outdoors" do
    level = Hollow::Level.new(701_i64)
    Hollow::Level::SPAN.should be > 13
    paths = [] of Hollow::Cell
    level.rows.each_with_index do |row, y|
      row.each_with_index do |tile, x|
        next if level.indoor?(level.district_at(x, y))
        level.path_tile?(x, y).should be_true if tile == '='
        paths << {x, y} if level.path_tile?(x, y)
      end
    end
    paths.group_by { |x, y| level.district_at(x, y) }.keys.to_set.should eq(Set{:court, :street, :forest, :yard})
    level.props.map(&.name).should contain("bench")
    level.props.map(&.name).should contain("street_lamp")
  end

  it "leaves a sightline through a ground-floor window without making it a doorway" do
    level = Hollow::Level.new(701_i64)
    y = level.rows.index! { |row| row.includes?('w') }
    x = level.rows[y].index!('w')
    level.blocked?(x, y, Hollow::Level::LOW_WINDOW_SILL - 0.02).should be_true
    level.blocked?(x, y, 1.0).should be_false
    level.blocked?(x, y, Hollow::Level::LOW_WINDOW_HEAD + 0.02).should be_true
    level.standing(x, y, 0.0).should be_nil
  end

  it "gives outdoor approaches a full building facade and a low door opening" do
    level = Hollow::Level.new(701_i64)
    door = nil
    level.rows.each_with_index do |row, y|
      row.each_with_index do |tile, x|
        next unless tile == '=' && level.indoor?(level.district_at(x, y))
        outside = Hollow::Level::DIRECTIONS.any? do |dx, dy|
          nx, ny = x + dx, y + dy
          !level.indoor?(level.district_at(nx, ny)) && level.tile(nx, ny) == '='
        end
        door ||= {x, y} if outside
      end
    end
    x, y = door.not_nil!
    level.standing(x, y, 0.0).should eq(0)
    g = Hollow::Game.new(701_i64)
    g.blocked?(x + 0.5, y + 0.5, 0.9).should be_false
    g.blocked?(x + 0.5, y + 0.5, 1.65).should be_true
    g.blocked?(x + 0.5, y + 0.5, 3.7).should be_true
  end

  it "varies upper plans, adds openable sightlines and keeps the high crossing off the ground route" do
    32.times do |seed|
      g = Hollow::Game.new(seed.to_i64)
      l = g.level
      l.upper_links.should_not be_empty
      l.upper_links.each do |a, b|
        l.district_at(*a).should_not eq(l.district_at(*b))
        l.standing(*a, 0.0).should be_nil
        l.standing(*b, 0.0).should be_nil
        l.standing(*a, 2.0).should eq(2.0)
        l.standing(*b, 2.0).should eq(2.0)
        g.path({1, 5, 0.0}, {a[0], a[1], 2.0}).should_not be_empty
      end
      {"organ", "fireplace", "mausoleum"}.each { |name| l.props.map(&.name).should contain(name) }
      l.props.count { |p| l.indoor?(l.district_at(p.x, p.y)) }.should eq(5)
      l.rows.any? { |row| row.includes?('W') }.should be_true
    end
  end

  it "walks across the actual upper threshold on normal movement and can return" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    a, b = g.level.upper_links.first
    start = {g.x.to_i, g.y.to_i, g.z}
    path = g.path(start, {b[0], b[1], Hollow::Level::UPPER})
    path.should contain({a[0], a[1], Hollow::Level::UPPER})
    (path + path.reverse.skip(1)).each_cons_pair do |p, q|
      g.move(q[0] - p[0], q[1] - p[1], 1.0/4.2)
      {g.x.to_i, g.y.to_i, g.z}.should eq(q)
    end
  end

  it "keeps the sill and lintel solid around a real upper window opening" do
    level = Hollow::Level.new(701_i64)
    level.rows.each_with_index do |row, y|
      row.each_with_index do |tile, x|
        next unless tile == 'W'
        level.blocked?(x, y, Hollow::Level::WINDOW_SILL - 0.05).should be_true
        level.blocked?(x, y, (Hollow::Level::WINDOW_SILL + Hollow::Level::WINDOW_HEAD) / 2).should be_false
        level.blocked?(x, y, Hollow::Level::WINDOW_HEAD + 0.05).should be_true
        level.standing(x, y, Hollow::Level::UPPER, drop: true).should be_nil
      end
    end
  end
end

describe "stair movement" do
  it "can walk away after straddling two risers at a stair corner" do
    g = Hollow::Game.new(0_i64)
    g.actors.clear
    g.move(0, -1, (g.y - 1.3743090163355522) / 4.2)
    g.move(1, 0, (2.69888859467628 - g.x) / 4.2)
    g.z.should eq(0.36)

    g.move(0, 1, 5.0 / 60)
    g.tick(5.0 / 60)
    g.move(1, 1, 7.0 / 60)
    g.tick(7.0 / 60)
    g.move(0, 1, 0.20)

    g.y.should be > 2.5
    g.z.should eq(0.0)
    g.fits?(g.x, g.y).should be_true
  end

  it "waits to drop until the lower floor has clearance for the whole player" do
    g = Hollow::Game.new(0_i64)
    g.actors.clear
    g.move(0, -1, (g.y - 1.5600779083686676) / 4.2)
    g.move(1, 0, (4.688054843977191 - g.x) / 4.2)
    g.z.should eq(1.08)

    [{1, 0, 8}, {-1, -1, 3}, {0, 1, 8}, {1, 1, 3}, {0, 1, 6}, {1, 0, 7}, {-1, 0, 4}, {0, -1, 3}].each do |dx, dy, frames|
      dt = frames / 60.0
      g.move(dx, dy, dt)
      g.tick(dt)
    end
    60.times { g.tick(1.0 / 60) }
    g.move(0, 1, 0.20)
    60.times { g.tick(1.0 / 60) }

    g.y.should be > 2.5
    g.z.should eq(0.0)
    g.fits?(g.x, g.y).should be_true
  end
end

describe "third-story routes" do
  it "can build a third-floor chapel loft over a nave with no second story" do
    level = Hollow::Level.new(0_i64)
    _, destination = level.third_links.first
    level.district_at(*destination).should eq(:chapel)
    level.standing(*destination, 2.0).should be_nil
    level.standing(*destination, 4.0).should eq(4.0)
    level.rows.each_with_index do |row, y|
      row.each_index do |x|
        level.platform?(x, y).should be_false if level.district_at(x, y) == :chapel
      end
    end
  end

  it "reaches an adjoining third story directly from a third-story doorway" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    level = game.level
    source, destination = level.third_links.first
    route = game.path({1, 5, 0.0}, {destination[0], destination[1], 4.0})
    route.should contain({source[0], source[1], 4.0})
    route.each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
      {game.x.to_i, game.y.to_i, game.z}.should eq(to)
    end
    game.story.should eq(2)
    game.discovered?(*destination, 2).should be_true
    route.should_not contain({destination[0], destination[1], 2.0})
  end

  it "blocks walking off a railed gallery and lets a moving jump land below it" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    level = game.level
    a, b = level.third_links.first
    dx, dy = b[0] - a[0], b[1] - a[1]
    inside = {b[0] + dx, b[1] + dy}
    route = game.path({1, 5, 0.0}, {inside[0], inside[1], 4.0})
    landing = nil
    3.times do
      x, y, z = route.last
      landing = Hollow::Level::DIRECTIONS.find do |step_x, step_y|
        nx, ny = x + step_x, y + step_y
        level.railing_between?({x, y}, {nx, ny}, z) && level.standing(nx, ny, z, drop: true)
      end
      break if landing
      nx, ny = x + dx, y + dy
      route << {nx, ny, 4.0}
    end
    jump_x, jump_y = landing.not_nil!
    route.each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
    end
    x, y, _ = route.last
    game.move(jump_x, jump_y, 1.0 / 4.2)
    {game.x.to_i, game.y.to_i, game.z}.should eq({x, y, 4.0})
    game.jump
    game.tick(0.22)
    game.move(jump_x, jump_y, 1.0 / 4.2)
    game.tick(0.24)
    {game.x.to_i, game.y.to_i}.should eq({x + jump_x, y + jump_y})
    game.z.should be > 4.57
    game.tick(1.5)
    game.z.should be < 4
    game.falling?.should be_false
  end

  it "jumps from the ground, stops under a gallery, and lands again" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.jump
    heights = Array.new(75) { game.tick(1.0 / 60); game.z }
    heights.max.should be > 0.8
    heights.last.should eq(0)
    game.move(1, 0, 7.0 / 4.2)
    game.move(0, -1, 3.0 / 4.2)
    game.level.platform?(game.x.to_i, game.y.to_i).should be_true
    game.jump
    heights = Array.new(75) { game.tick(1.0 / 60); game.z }
    heights.max.should be < 1.12
    heights.last.should eq(0)
  end
end
