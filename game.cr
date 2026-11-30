require "./level"
require "./entities"

module Hollow
  record Gun, name : String, delay : Float64, pellets : Int32, damage : Int32, spread : Float64,
    capacity : Int32, reload_time : Float64, range : Float64
  GUNS = [Gun.new("VIGIL NINE", 0.18, 1, 13, 0.0, 12, 1.0, 22.0),
          Gun.new("SAINT'S WRIT", 0.42, 1, 33, 0.0, 6, 1.5, 55.0),
          Gun.new("CHOIR PUMP", 0.65, 6, 11, 0.095, 4, 0.55, 14.0),
          Gun.new("WAKE TWINS", 0.95, 10, 10, 0.17, 2, 1.7, 9.0)]
  CLASSES = {"WARDEN", "MARKSMAN", "SEXTON", "BREACHER"}
  COLORS  = {0x71d7cf, 0xf8b366, 0xc39cf2, 0xa5df75}

  # A positioned effect (gunfire, bells, chimes, wind, roars). The game emits
  # it as a World event and the `Soundscape` plays it.
  record EffectSound, kind : Symbol, x : Float64, y : Float64, z : Float64, delay : Float64 = 0.0, range : Float64 = 18.0

  # A creature's voice, emitted as a World event: a cry (struck by a bell,
  # banished, a zombie winding up) or, with *call*, an idle call.
  record CreatureSound, kind : Char, x : Float64, y : Float64, z : Float64, delay : Float64 = 0.0,
    range : Float64 = 18.0, call : Bool = false

  record Tally, kills : Int32, damage : Int32, seconds : Float64, victorious : Bool, kill_limit : Int32, boss_defeated : Bool = true do
    private POINTS_PER_SECOND = 15

    def horde_kills : Int32
      victorious && boss_defeated ? kills - 1 : kills
    end

    def scored_kills : Int32
      {horde_kills, kill_limit}.min
    end

    def victory_points : Int32
      victorious ? 4_000 : 0
    end

    def kill_points : Int32
      scored_kills * (4 * POINTS_PER_SECOND)
    end

    def damage_penalty : Int32
      damage * 15
    end

    def time_penalty : Int32
      (seconds * POINTS_PER_SECOND).floor.to_i
    end

    def total : Int32
      return 0 unless victorious
      {victory_points + kill_points - time_penalty - damage_penalty, 0}.max
    end
  end

  class Game
    private HULL_CORNERS        = {-0.16, 0.16}
    EYE_HEIGHT          = 0.60
    private ARROW_SPEED         =  7.8
    private MAX_CORPSES         =   32
    private MAX_STAINS          =  128
    BOSS_KILLS          =   12
    BELL_COOLDOWN       =  8.0
    BELL_RANGE          = 14.0
    private BELL_RECOVERY       =  3.0
    private BELL_DAMAGE         =    8
    BELL_STAGGER        =  3.2
    BELL_CONFUSION      =  2.8
    BANISHMENT_DURATION =  3.4
    private BELL_SOUNDS         = {:bell_low, :bell_minor, :bell_fifth, :bell_high}
    getter impacts : ImpactList
    getter bell_rings = 0
    @creature_audio_rng : Random
    @wind_sources : Array(Cell)
    getter banishment_elapsed = 0.0
    getter finisher : Hunter?
    @bell_rng : Random
    @cry_rng : Random
    @bells : Garnet::Index(Bell, Cell)
    @last_rung_bell : Cell?
    getter boss : Actor?
    @rng = Random.new(701)
    # The World holding this expedition's entities.
    getter world : Garnet::World
    # The parent of every entity of this expedition (see `#adopt`).
    getter root : Garnet::Entity

    def burst(x, y, count, blood, height = z + EYE_HEIGHT)
      count.times do
        impacts << Particle.new(x, y, height, @rng.rand*2 - 1, @rng.rand*2 - 1, 0.5 + @rng.rand*2, clock, blood)
      end
    end

    getter hunters : Array(Hunter), hunter : Hunter
    getter kills = 0, clock = 0.0
    getter state = :playing
    # Set while menus, briefings or the epilogue hold the expedition.
    getter? suspended = false
    # Whether this frame's systems advance the simulation (see `Simulation`).
    getter? ticking = false
    getter level : Level, seed : Int64, mode : Mode
    getter objective : Objective?
    delegate x, y, z, health, ward, recoil, wound, hit, angle, pitch, gun, owned, ammo, source, story, notice, notice_time, to: hunter

    def angle=(value : Float64)
      hunter.angle = value
    end

    def falling?
      hunter.falling
    end

    def pitch=(value : Float64)
      hunter.pitch = value.clamp(-0.80, 0.80)
    end

    def as_hunter(player : Hunter, &)
      previous = @hunter
      @hunter = player
      begin
        yield
      ensure
        @hunter = previous
      end
    end

    private DISCOVERY_RANGE = 3
    @discovered : Array(Set(Cell)) = Array.new(Level::STORY_COUNT) { Set(Hollow::Cell).new }

    def gun=(id : Int32)
      return unless !carrying_lantern? && (0..3).includes?(id) && owned[id] && id != gun
      hunter.reload_left = 0.0
      hunter.gun = id
      reload if ammo[id].zero?
    end

    def reload : Bool
      return false unless health > 0 && state == :playing && !carrying_lantern? && hunter.reload_left <= 0 &&
                          ammo[gun] < GUNS[gun].capacity
      hunter.reload_left = GUNS[gun].reload_time
      true
    end

    private def advance_reload(dt)
      return unless hunter.reload_left > 0 && !carrying_lantern?
      hunter.reload_left -= dt
      while hunter.reload_left <= 0
        rounds = GUNS[gun].capacity - ammo[gun]
        rounds = {rounds, 1}.min if gun == 2
        ammo[gun] += rounds
        break unless gun == 2 && ammo[gun] < GUNS[gun].capacity
        hunter.reload_left += GUNS[gun].reload_time
      end
    end

    def interact
      return unless health > 0 && state == :playing
      if ally = hunters.find { |h| h.health.zero? && (h.z - z).abs < 0.5 && Math.hypot(h.x - x, h.y - y) <= 1.5 && visible?(x, y, h.x, h.y, z, h.z) }
        ally.health = 35
        ally.ward = 2.0
        emit_sound(:chime, ally.x, ally.y, ally.z + EYE_HEIGHT, range: 12.0)
      elsif !ring_bell
        objective.try(&.interact(self))
      end
    end

    # Lantern Relay: the bearer puts their weapons away.
    def carrying_lantern? : Bool
      mode.lantern_relay? && objective.try(&.carrier) == hunter
    end

    # The lantern's light, carried or burning where it was dropped.
    def relay_light : RelayLight?
      return unless mode.lantern_relay? && (relay = objective)
      if carrier = relay.carrier
        RelayLight.new(carrier.x, carrier.y, carrier.z)
      elsif item = relay.item
        RelayLight.new(item.center_x, item.center_y, item.floor)
      end
    end

    def cycle_weapon(direction : Int32) : Nil
      return if direction.zero? || carrying_lantern?
      (1..owned.size).each do |step|
        slot = (gun + direction * step) % owned.size
        if owned[slot]
          self.gun = slot
          return
        end
      end
    end

    getter actors : ActorList, items : ItemMap, bolts : BoltList
    getter stains : StainList
    private PICKUP_COOLDOWNS = {'h' => 40.0, 'u' => 55.0, '1' => 30.0, '2' => 30.0, '3' => 30.0}
    @spawn_rng : Random
    @spawn_cells : Array(Cell)

    def initialize(@seed = Random.rand(Int64::MAX), classes = [0], *, @mode : Mode = Mode::BossHunt,
                   @world : Garnet::World = Garnet::World.new)
      raise ArgumentError.new("expected one to four starting classes") unless (1..4).includes?(classes.size) && classes.all? { |id| (0..3).includes?(id) }
      @root = @world.spawn(Garnet::Name.new("expedition"))
      @hunters = classes.map_with_index do |id, i|
        player = Hunter.new(i + 1, id)
        adopt(player.entity)
        player
      end
      @hunter = hunters.first
      @level = Level.new(seed)
      @actors = ActorList.new(@world, @root)
      @bolts = BoltList.new(@world, @root)
      @items = ItemMap.new(@world, @root, level.loot)
      @impacts = ImpactList.new(@world, @root)
      @stains = StainList.new(@world, @root)
      @bells = @world.index(Bell, &.cell)
      level.bells.each { |cell| @world.spawn(Bell.new(cell), parent: @root) }
      @spawn_rng = Random.new(seed.to_u64! ^ 0x694a50bce2_u64)
      @bell_rng = Random.new(seed.to_u64! ^ 0x544F4C4C_u64)
      @cry_rng = Random.new(seed.to_u64! ^ 0x435259_u64)
      @creature_audio_rng = Random.new(seed.to_u64! ^ 0x43414C4C_u64)
      @wind_sources = level.districts.each_with_index.compact_map do |(district, i)|
        next if level.indoor?(district)
        half = Level::SPAN // 2
        {i % Level::GRID * Level::SPAN + half, i // Level::GRID * Level::SPAN + half}
      end.to_a
      @spawn_cells = open_cells.select { |x, y| tile(x, y) == '.' && level.base(x, y).zero? }
      entrances = [{x.to_i, y.to_i, z}]
      hunters.each_with_index do |player, i|
        entrance = entrances[i]? || entrances.first
        walk_neighbors(entrance) do |neighbor|
          entrances << neighbor unless entrances.includes?(neighbor)
        end
        player.x, player.y, player.z = entrance[0] + 0.5, entrance[1] + 0.5, entrance[2]
        as_hunter(player) { record_visit }
      end
      temperament = Random.new(seed.to_u64! ^ 0x5bcf90a937_u64)
      level.creatures.each { |cell, kind| actors << build_enemy(kind, cell, temperament) }
      populate_party_enemies if hunters.size > 1
      @objective = Objective.new(mode, self) unless mode.boss_hunt?
      @objective.try &.survey(self)
      if site = objective.try(&.relic_hideout)
        post_relic_guards(site)
      end
      if mode.breakout?
        x, y = @spawn_cells.find! do |x, y|
          7.0 < Math.hypot(x - 1, y - 5) < 13.0 && spawn_clear?(x, y, 0.0)
        end
        actors << Pursuer.new(x + 0.5, y + 0.5)
      end
      @world.require_plugin(Simulation)
      @world.add_resource(self)
      # Wind gusts from each outdoor district while the expedition runs.
      wind = @world.spawn(Garnet::Name.new("wind"), parent: @root)
      @world.every(4.seconds, immediately: true, owner: wind, name: "hollow.wind") { play_wind_gusts }
      sync_time
    end

    # Adds *entity* to this expedition, under its root.
    def adopt(entity : Garnet::Entity) : Nil
      @world.adopt(entity, parent: @root)
    end

    # Destroys this expedition's entities. The next game replaces it.
    def dispose : Nil
      items.close
      @bells.close
      @world.destroy(@root)
    end

    # Runs the World's frame for *dt* seconds. Gameplay advances only through
    # the `Simulation` systems, so tests and the app share one path.
    def tick(dt)
      @step = dt.to_f64
      @world.frame(dt.to_f32)
    ensure
      @step = nil
    end

    # The frame's simulation step. Systems receive the frame's seconds as
    # `Float32` (even from `World#frame(Float64)`), so `#tick` keeps the
    # caller's `Float64` step to keep the expedition clock exact.
    def step(seconds : Float32) : Float64
      @frame_step || @step || seconds.to_f64
    end

    @step : Float64? = nil
    # This frame's step when the expedition shortens it (see `#begin_tick`).
    @frame_step : Float64? = nil

    # Holds the expedition (menus, briefings, epilogue) without ending it.
    def suspended=(value : Bool) : Bool
      @suspended = value
      sync_time
      value
    end

    protected def state=(value : Symbol) : Symbol
      @state = value
      sync_time
      value
    end

    # Gameplay-kit clocks (hunter timers, restocks, gusts) run only while the
    # expedition plays.
    private def sync_time : Nil
      time = @world.game_time
      if state == :playing && !suspended?
        time.resume
      else
        time.pause
      end
    end

    def upstairs? : Bool
      story > 0
    end

    def discovered?(x : Int32, y : Int32, story : Int32) : Bool
      @discovered[story].includes?({x, y})
    end

    private def record_visit : Nil
      cx, cy = x.to_i, y.to_i
      origin = {cx, cy, z}
      return if hunter.survey_origin == origin
      hunter.survey_origin = origin
      hunter.story = (z / Level::UPPER).floor.to_i.clamp(0, Level::STORY_COUNT - 1)
      discovered = @discovered[story]
      discovered << {cx, cy}
      eye = z + EYE_HEIGHT
      sx, sy = cx + 0.5, cy + 0.5
      (-DISCOVERY_RANGE..DISCOVERY_RANGE).each do |dy|
        (-DISCOVERY_RANGE..DISCOVERY_RANGE).each do |dx|
          next if dx*dx + dy*dy > DISCOVERY_RANGE**2
          tx, ty = cx + dx, cy + dy
          next if discovered.includes?({tx, ty}) || !level.inside?(tx, ty)
          height = level.chart_height(tx, ty, story)
          target = (height || story * Level::UPPER) + EYE_HEIGHT
          unless height
            wall = false
            level.walls(tx, ty) { |low, high| wall ||= low <= target <= high }
            next unless wall
          end
          hit = level.obstruction(sx, sy, eye, dx.to_f64, dy.to_f64, target - eye, 1.0)
          # Chart the face of a wall or prop if it occupies the target cell.
          if !hit || {(sx + dx * (hit + 1e-7)).floor.to_i, (sy + dy * (hit + 1e-7)).floor.to_i} == {tx, ty}
            discovered << {tx, ty}
          end
        end
      end
    end

    def bell_at_hand : Cell?
      return unless state == :playing && !falling?
      level.bells.find do |cell|
        next if (level.surface_height(*cell) - z).abs > 0.15
        dx, dy = cell[0] + 0.5 - x, cell[1] + 0.5 - y
        dx*dx + dy*dy <= 0.85**2 && visible?(x, y, cell[0] + 0.5, cell[1] + 0.5)
      end
    end

    def bell_swing_age(bell : Cell) : Float64?
      return unless started = @bells.first?(bell).try(&.[Bell].rung_at)
      age = clock - started
      age if age < BELL_COOLDOWN
    end

    def ring_bell : Bool
      return false unless bell = bell_at_hand
      return false if bell_swing_age(bell)
      @bell_rings += 1
      @discovered[story] << bell
      @last_rung_bell = bell
      @bells.first?(bell).not_nil!.mut(Bell).rung_at = clock
      emit_sound(BELL_SOUNDS[level.bells.index!(bell)], bell[0] + 0.5, bell[1] + 0.5, level.surface_height(*bell) + Prop::BELL_HINGE, range: 30.0)
      actors.each do |actor|
        next unless actor.hp > 0 && !actor.boss? && within_bell_range?(actor, bell)
        delay = 0.24 + @cry_rng.rand * 0.40
        @world.emit(CreatureSound.new(actor.kind, actor.x, actor.y, actor.z + actor.height * 0.65, delay))
        damage_actor(actor, BELL_DAMAGE) unless actor.pursuer?
        next if actor.hp.zero? || (actor.confused_until > 0 && clock < actor.confused_until + BELL_RECOVERY)
        actor.stagger_until = clock + BELL_STAGGER
        actor.confused_until = actor.stagger_until + BELL_CONFUSION
        actor.wander_at = actor.stagger_until
        actor.attack = actor.lunge = 0.0
      end
      trim_corpses
      prepare_bell_routes(bell)
      hunter.notice = "THE DEAD HEARD THAT"
      hunter.notice_time = 2.0
      true
    end

    private def within_bell_range?(actor, bell : Cell) : Bool
      bx, by = bell
      (actor.x - bx - 0.5)**2 + (actor.y - by - 0.5)**2 +
        (actor.z - level.surface_height(bx, by))**2 <= BELL_RANGE**2
    end

    def tile(x, y)
      level.tile(x, y)
    end

    def solid?(x, y)
      level.solid?(x.floor.to_i, y.floor.to_i)
    end

    def open_cells
      cells = [] of Cell
      Level::HEIGHT.times { |y| Level::WIDTH.times { |x| cells << {x, y} unless solid?(x, y) } }
      cells
    end

    def route(goal : Cell)
      h = level.surface_height(*goal)
      path({x.to_i, y.to_i, level.floor_at(x.to_i, y.to_i, z)}, {goal[0], goal[1], h}, drop: true).map { |p| {p[0], p[1]} }
    end

    def path(start, goal, *, drop = false, avoid : Cell? = nil)
      queue = Deque{start}
      parents = {start => start}
      until queue.empty?
        p = queue.shift
        break if p == goal
        walk_neighbors(p, drop) do |q|
          next if {q[0], q[1]} == avoid
          next if parents.has_key?(q)
          parents[q] = p
          queue << q
        end
      end
      result = [] of Tuple(Int32, Int32, Float64)
      return result unless parents.has_key?(goal)
      p = goal
      until p == start
        result << p
        p = parents[p]
      end
      (result << start).reverse!
    end

    private def walk_neighbors(p, drop = false, &) : Nil
      Level::DIRECTIONS.each do |dx, dy|
        xx, yy = p[0] + dx, p[1] + dy
        next unless h = level.standing(xx, yy, p[2], drop: drop)
        next if level.railing_between?({p[0], p[1]}, {xx, yy}, {p[2], h}.max)
        yield({xx, yy, h})
      end
    end

    def move(dx, dy, dt)
      length = Math.hypot(dx, dy)
      return if state != :playing || health.zero? || length < 0.001
      distance = 4.2 * dt * ("va".includes?(source) && wound > 0 ? 0.54 : 1.0)
      distance *= 0.70 if carrying_lantern?
      steps = (distance / 0.12).ceil.to_i.clamp(1, 100)
      steps.times do
        nx = x + dx / length * distance / steps
        ny = y + dy / length * distance / steps
        step_to(nx, y)
        step_to(x, ny)
      end
    end

    private def step_to(nx, ny) : Nil
      return unless fits?(nx, ny, z, drop: true)
      hunter.x, hunter.y = nx, ny
      check_support
    end

    def fits?(x, y, height = z, *, drop = false, airborne = falling?)
      return airborne_clear?(x, y, height) if airborne
      floor = level.floor_at(x.floor.to_i, y.floor.to_i, height)
      return false if level.prop_overlap?(x, y, {height, floor}.max, HULL_CORNERS[1])
      HULL_CORNERS.all? do |i|
        HULL_CORNERS.all? do |j|
          ix, iy = (x + i).floor.to_i, (y + j).floor.to_i
          !level.standing(ix, iy, height, drop: drop, props: false).nil?
        end
      end
    end

    private def airborne_clear?(x, y, height) : Bool
      !level.prop_overlap?(x, y, height, HULL_CORNERS[1]) &&
        HULL_CORNERS.all? do |dx|
          HULL_CORNERS.all? { |dy| level.clear_column?((x + dx).floor.to_i, (y + dy).floor.to_i, height) }
        end
    end

    def jump : Nil
      return if health.zero? || state != :playing || falling?
      hunter.falling = true
      hunter.fall_speed = -4.9
    end

    private def check_support : Nil
      return if falling?
      floor = level.floor_at(x.to_i, y.to_i, z)
      if z - floor > 0.401
        # Clear the whole lip before landing beside walls hidden below it.
        return unless fits?(x, y, floor, drop: true, airborne: false)
        hunter.falling = HULL_CORNERS.none? do |dx|
          HULL_CORNERS.any? { |dy| level.floor_at((x + dx).floor.to_i, (y + dy).floor.to_i, z) > z - 0.401 }
        end
      elsif floor >= z || fits?(x, y, floor, drop: true)
        # A lower center tile can be clear while a corner still overlaps a higher riser.
        hunter.z = floor
        record_visit
      end
    end

    private def fall(dt : Float64) : Nil
      return unless falling?
      # Short sweeps keep a long frame from tunneling through a thin deck.
      slices = (dt * 120).ceil.to_i.clamp(1, 360)
      step = dt / slices
      slices.times do
        next_z = z - hunter.fall_speed * step - 4.9 * step * step
        hunter.fall_speed += 9.8 * step
        if next_z <= z
          if landing = level.landing_height(x, y, z, next_z, HULL_CORNERS[1])
            hunter.z = landing
            hunter.fall_speed = 0.0
            hunter.falling = false
            record_visit
            break
          end
          hunter.z = next_z
          next
        end
        if airborne_clear?(x, y, next_z)
          hunter.z = next_z
          next
        end
        clear, blocked = z, next_z
        12.times do
          middle = (clear + blocked) / 2
          if airborne_clear?(x, y, middle)
            clear = middle
          else
            blocked = middle
          end
        end
        hunter.z = clear
        hunter.fall_speed = 0.0
      end
    end

    def blocked?(x, y, h)
      !level.obstruction(x, y, h, 0.0, 0.0, 0.0, 0.0).nil?
    end

    def visible?(ax, ay, bx, by, az = z, bz = z)
      level.obstruction(ax, ay, az + EYE_HEIGHT, bx - ax, by - ay, bz - az, 1.0).nil?
    end

    def fire
      return false unless state == :playing && health > 0 && hunter.cooldown <= 0 && !carrying_lantern?
      if hunter.reload_left > 0
        return false unless gun == 2 && ammo[gun] > 0
        hunter.reload_left = 0.0
      end
      if ammo[gun].zero?
        reload
        return false
      end
      w = GUNS[gun]
      ammo[gun] -= 1
      hunter.cooldown = w.delay
      hunter.recoil = 1.0
      emit_sound({:pistol, :magnum, :pump, :twins}[gun], range: 24.0)
      eye = z + EYE_HEIGHT
      rise = Math.tan(pitch)
      w.pellets.times do |i|
        a = angle + (w.pellets == 1 ? 0.0 : (2.0*i/(w.pellets - 1) - 1)*w.spread)
        dx, dy = Math.cos(a), Math.sin(a)
        wall = level.obstruction(x, y, eye, dx, dy, rise, w.range) || w.range
        distance = wall
        victim = nil.as(Actor?)
        actors.each do |actor|
          if (hit = actor.shot_distance(x, y, eye, dx, dy, rise)) && hit < distance
            distance, victim = hit, actor
          end
        end
        unless m = victim
          travel = {0.0, wall - 0.025}.max
          burst(x + travel*dx, y + travel*dy, 3, false, eye + travel*rise)
          next
        end
        damage_actor(m, w.damage)
        m.alerted = true
        burst(x + distance*dx, y + distance*dy, m.hp <= 0 ? 26 : 6, true, eye + distance*rise)
        hunter.hit = 0.19
        stains << Spatter.new(m.x, m.y, stains.size, m.z)
        emit_sound(:gore, m.x, m.y, m.z + m.height * 0.55) if m.hp.zero?
        break if state == :banishing
      end
      (stains.size - MAX_STAINS).times { stains.shift }
      trim_corpses if state == :playing
      reload if ammo[gun].zero?
      true
    end

    private def trim_corpses : Nil
      (actors.count { |actor| actor.hp <= 0 } - MAX_CORPSES).times do
        actors.delete(actors.find! { |actor| actor.hp <= 0 })
      end
    end

    private def damage_actor(actor, amount) : Nil
      if actor.pursuer?
        actor.flash = 0.15
        hunter.notice = "THE HUNTER CANNOT BE KILLED"
        hunter.notice_time = 1.4
        return
      end
      actor.hp = {0, actor.hp - amount}.max
      actor.flash = 0.22
      return unless actor.hp.zero?
      @kills += 1
      begin_banishment(actor) if actor.boss?
    end

    # Every victory banishes the remaining creatures: a boss kill passes
    # the boss, an objective win passes nothing.
    private def begin_banishment(fallen : Actor? = nil) : Nil
      if fallen
        @boss = fallen
        @finisher = hunter
      end
      self.state = :banishing
      survivor = finisher || hunters.find! { |player| player.health > 0 }
      emit_sound(:banishment, survivor.x, survivor.y, survivor.z + EYE_HEIGHT, range: 180.0)
      bolts.clear
      impacts.clear
      actors.each do |actor|
        next if actor != fallen && actor.hp.zero?
        actor.hp = 0
        actor.banished = true
        actor.attack = actor.lunge = 0.0
        delay = 0.16 + @cry_rng.rand * 0.23
        @world.emit(CreatureSound.new(actor.kind, actor.x, actor.y, actor.z + actor.height * 0.65, delay))
      end
    end

    getter damage_taken = 0

    def tally : Tally
      Tally.new(kills, damage_taken, clock, state == :won, boss_kill_threshold + hunters.size, mode.boss_hunt?)
    end

    def hurt(amount, kind = 's')
      return false if health.zero? || amount <= 0 || ward > 0 || state != :playing
      lost = {health, amount}.min
      hunter.health -= lost
      @damage_taken += lost
      hunter.source = kind
      hunter.wound = "va".includes?(kind) ? 0.85 : 0.42
      emit_sound(:hurt)
      self.state = :lost if hunters.all? { |h| h.health.zero? }
      true
    end

    def collect(c)
      hunter.notice = case c
                      when '1', '2', '3'
                        id = c.ord - '0'.ord
                        ammo[id] = GUNS[id].capacity unless owned[id]
                        owned[id] = true
                        self.gun = id
                        "WEAPON RECOVERED"
                      when 'u'
                        hunter.ward = 9.0
                        "WIDOW'S WARD / INVULNERABLE"
                      when 'h'
                        hunter.health = {100, health + 35}.min
                        "SAINT'S HEART RECOVERED"
                      else
                        return
                      end
      hunter.notice_time = 2.0
      emit_sound(:chime, range: 12.0)
    end

    def pickup_readiness(cell : Cell) : Float64
      return 1.0 if items.has_key?(cell)
      return 0.0 unless entity = items.entity?(cell)
      timer = entity[Garnet::Timer]
      timer.paused? ? 0.0 : timer.progress
    end

    def boss_kill_threshold : Int32
      BOSS_KILLS + (hunters.size - 1) * 6
    end

    private def emit_sound(kind : Symbol, sx = x, sy = y, sz = z + EYE_HEIGHT, *, range = 18.0) : Nil
      @world.emit(EffectSound.new(kind, sx, sy, sz, range: range))
    end

    private def play_wind_gusts : Nil
      @wind_sources.each { |x, y| emit_sound(:wind, x + 0.5, y + 0.5, 1.8, range: 24.0) }
    end

    private def creature_call(actor : Actor) : Nil
      return if actor.boss?
      if actor.next_call_at.zero?
        actor.next_call_at = clock + 0.45 + @creature_audio_rng.rand * 0.75
        return
      end
      return if clock < actor.next_call_at
      actor.next_call_at = clock + (actor.moving ? 1.9 : 3.6) + @creature_audio_rng.rand * 2.1
      return if actor.attack > 0 || hunters.none? { |p| p.health > 0 && (p.x - actor.x)**2 + (p.y - actor.y)**2 + (p.z - actor.z)**2 < 15.0**2 }
      @world.emit(CreatureSound.new(actor.kind, actor.x, actor.y, actor.z + actor.height * 0.7, range: 15.0, call: true))
    end

    # Restocks supplies whose gameplay-kit timer finished this frame.
    protected def restock_pickups : Nil
      @world.query(Garnet::Mut(Pickup), Garnet::Timer) do |_, pickup, timer|
        pickup.stocked = true if timer.just_finished? && !pickup.stocked
      end
    end

    private def collect_pickup : Nil
      cell = {x.to_i, y.to_i}
      return unless (kind = items[cell]?) && (level.surface_height(*cell) - z).abs <= 0.1
      return if kind == 'h' && health == 100
      return if kind == 'u' && ward > 0
      return if '1' <= kind <= '3' && owned[kind.ord - '0'.ord]
      return unless cooldown = PICKUP_COOLDOWNS[kind]?

      collect(kind)
      items.take(cell, cooldown)
    end

    # Simulation systems. See `Simulation` for the schedule.

    # Starts a frame: decides whether gameplay advances, then plays the boss
    # cinematics, which hold the rest of the simulation.
    protected def begin_tick(seconds : Float32) : Nil
      @frame_step = nil
      dt = step(seconds)
      @ticking = false
      return if suspended?
      if state == :banishing
        @banishment_elapsed = {banishment_elapsed + dt, BANISHMENT_DURATION}.min
        if banishment_elapsed >= BANISHMENT_DURATION
          # The banished leave the expedition; the fallen boss stays
          # referenced by `#boss`.
          actors.each do |actor|
            next unless actor.banished
            actor == boss ? (actor.entity << Departed.new) : actors.delete(actor)
          end
          self.state = :won
        end
        return
      end
      # Survive Until Dawn stops its clock at dawn exactly.
      @frame_step = {dt, Objective::DAWN_AT - clock}.min if state == :playing && mode.dawn?
      return advance_awakening(dt) if state == :awakening
      @ticking = state == :playing
    end

    # System `hollow.hunters`: clocks, reloads, falls and pickups.
    protected def advance_hunters(dt : Float64) : Nil
      @clock += dt
      restock_pickups
      hunters.each do |player|
        next if player.health.zero?
        as_hunter(player) do
          advance_reload(dt)
          fall(dt)
          record_presence(dt)
          collect_pickup
        end
      end
      objective.try &.survey(self)
    end

    # System `hollow.director`: wakes the boss and schedules reinforcements.
    protected def direct(dt : Float64) : Nil
      if mode.boss_hunt? && !boss && kills >= boss_kill_threshold
        awaken_boss
        return if state == :awakening
      end
      spawn_on_schedule(!rally_age.nil?)
    end

    private def rally_age : Float64?
      @last_rung_bell.try { |bell| bell_swing_age(bell) }
    end

    # System `hollow.creatures`: animation clocks and the creature AI, in
    # spawn order (each creature consumes the shared random streams).
    protected def advance_creatures(dt : Float64) : Nil
      rally = rally_age
      relic = objective.try(&.relic_hideout)
      if relic
        intruder = hunters.select { |p| p.health > 0 && near_relic?(p, relic) }
          .min_by? { |p| relic.distance_squared(p.x, p.y) }
      end
      light = relay_light
      if light
        bearer = objective.try(&.carrier)
        sheltered = hunters.select { |p| p.health > 0 && light.covers?(level, p.x, p.y, p.z) }
      end
      actors.each do |actor|
        next if actor.hp <= 0
        actor.phase += dt
        actor.moving = false
        in_light = !!light.try(&.covers?(level, actor.x, actor.y, actor.z))
        if in_light
          burn_in_lantern_light(actor, dt)
          next if actor.hp.zero?
        else
          actor.relay_exposure = 0.0
          actor.relay_escape_step = nil
        end
        next if clock < actor.stagger_until
        if clock < actor.confused_until
          wander_in_confusion(actor, dt)
          creature_call(actor)
          next
        end
        if relic && actor.guards_relic?
          guard_relic(actor, relic, intruder, dt)
          creature_call(actor)
          next
        end
        target = hunters.min_by do |p|
          if p.health.zero? || (actor.boss? && level.district_at(p.x, p.y) != actor.district)
            Float64::INFINITY
          else
            distance_to_hunter_squared(actor, p)
          end
        end
        if sheltered
          if bearer && bearer.health > 0 && !sheltered.any? { |p| p != bearer && p.health > 0 } &&
             distance_to_hunter_squared(actor, bearer) < 13.0**2
            target = bearer
            actor.alerted = true
          elsif exposed = hunters.select { |p| p.health > 0 && !sheltered.includes?(p) && distance_to_hunter_squared(actor, p) < 13.0**2 }
                  .min_by? { |p| distance_to_hunter_squared(actor, p) }
            target = exposed
          end
        end
        next if target.health.zero?
        as_hunter(target) do
          if actor.boss?
            hunt_boss(actor, dt)
          elsif light && (in_light || actor.relay_retreat)
            hunt_by_lantern(actor, dt, light, in_light, sheltered.not_nil!.includes?(target))
          elsif (actor.kind == 'z' && actor.attack > 0) || !rally || !follow_bell(actor, dt)
            hunt(actor, dt)
          end
        end
        creature_call(actor)
      end
      trim_corpses if light
    end

    # System `hollow.bolts`: moves projectiles and hits hunters, through a
    # `Mut(Projectile)` query.
    protected def advance_bolts(dt : Float64) : Nil
      @world.query(Garnet::Mut(Projectile)) do |entity, b|
        remaining = b.lifetime
        b.lifetime -= dt
        travel = {dt, remaining}.min
        pieces = (travel*Math.hypot(b.dx, b.dy)/0.09).ceil.to_i.clamp(1, 1000)
        spent = pieces.times.any? do
          dx, dy, dz = b.dx*travel/pieces, b.dy*travel/pieces, b.dz*travel/pieces
          next true if level.obstruction(b.x, b.y, b.z, dx, dy, dz, 1.0)
          b.x += dx
          b.y += dy
          b.z += dz
          next true if (district = b.district) && level.district_at(b.x, b.y) != district
          hunters.any? do |p|
            next false if p.health.zero?
            close = (b.z - p.z - 0.55).abs < 0.45 && Math.hypot(b.x - p.x, b.y - p.y) < 0.23
            as_hunter(p) { hurt(b.damage, b.kind) } if close
            close
          end
        end
        @world.destroy(entity) if spent || b.lifetime <= 0
      end
    end

    # System `hollow.objective`.
    protected def advance_objective(dt : Float64) : Nil
      if state == :playing && objective.try(&.advance(self, dt))
        begin_banishment
      end
    end

    private def wander_in_confusion(actor, dt) : Nil
      if clock >= actor.wander_at
        actor.wander_heading = @bell_rng.rand * Math::TAU
        actor.wander_at = clock + 0.38 + @bell_rng.rand * 0.6
      end
      speed = actor.kind == 'z' ? Actor::ZOMBIE_SPEED : 1.25
      travel = {dt, 0.05}.min * speed
      move_actor(actor, Math.cos(actor.wander_heading) * travel, Math.sin(actor.wander_heading) * travel)
      actor.wander_at = clock unless actor.moving
    end

    private def distance_to_hunter_squared(actor, hunter) : Float64
      (actor.x - hunter.x)**2 + (actor.y - hunter.y)**2 + (actor.z - hunter.z)**2
    end

    # The lantern's light burns creatures inside it in 0.3-second pulses.
    private def burn_in_lantern_light(actor, dt) : Nil
      previous = (actor.relay_exposure / 0.30).to_i
      actor.relay_exposure += dt
      pulses = (actor.relay_exposure / 0.30).to_i - previous
      damage_actor(actor, pulses * 3) if pulses > 0
    end

    # Creatures in the light rush in to strike once, then fall back out of it.
    private def hunt_by_lantern(actor, dt, light, in_light, sheltered_target) : Nil
      committed = actor.lunge > 0 || (actor.kind == 'z' && actor.attack > Actor::ZOMBIE_STRIKE)
      approach_limit = actor.kind == 'z' ? 5.9 : 2.4
      if in_light && !committed && (actor.relay_exposure >= approach_limit || (actor.timer > 0 && actor.attack <= 0))
        actor.relay_retreat = true
      end
      if actor.relay_retreat && (in_light || (sheltered_target && actor.timer > 0))
        actor.tick_brain(dt)
        retreat_from_lantern(actor, light, dt) if in_light
        return
      end

      actor.relay_retreat = false
      previous_attack, previous_lunge, previous_shots = actor.attack, actor.lunge, actor.shots
      hunt(actor, dt)
      return unless in_light || sheltered_target
      actor.relay_retreat = case actor.kind
                            when 'w' then previous_lunge > 0 && actor.lunge <= 0
                            when 'z' then previous_attack > Actor::ZOMBIE_STRIKE && actor.attack <= Actor::ZOMBIE_STRIKE
                            when 's' then actor.shots > previous_shots
                            else          actor.attack > previous_attack
                            end
    end

    private def retreat_from_lantern(actor, light, dt) : Nil
      if (step = actor.relay_escape_step) && Math.hypot(step[0] + 0.5 - actor.x, step[1] + 0.5 - actor.y) < 0.08
        actor.relay_escape_step = nil
      end
      step = actor.relay_escape_step || (actor.relay_escape_step = lantern_escape_step(actor, light))
      return unless step
      tx, ty = centered_step(actor, step)
      dx, dy = tx - actor.x, ty - actor.y
      distance = Math.hypot(dx, dy)
      return if distance < 0.001
      amount = {distance, (actor.kind == 'z' ? 0.9 : 3.4) * dt}.min
      move_actor(actor, dx * amount / distance, dy * amount / distance)
      actor.relay_escape_step = nil unless actor.moving
    end

    # The first step of the shortest walk out of the light.
    private def lantern_escape_step(actor, light) : WalkCell?
      start = {actor.x.floor.to_i, actor.y.floor.to_i, actor.z}
      queue = Deque{ {start, start} }
      visited = Set{start}
      until queue.empty?
        cell, first = queue.shift
        walk_neighbors(cell) do |step|
          next unless visited.add?(step)
          first_step = cell == start ? step : first
          return first_step unless light.covers?(level, step[0] + 0.5, step[1] + 0.5, step[2])
          queue << {step, first_step}
        end
      end
      nil
    end

    private def hunt(actor : Actor, dt : Float64) : Nil
      previous_attack = actor.attack
      actor.tick_brain(dt)
      if actor.lunge > 0
        lunge(actor, dt)
        return
      end

      dx, dy = x - actor.x, y - actor.y
      distance = Math.hypot(dx, dy)
      awareness = 7.0 + 3.0 * actor.aggression
      return if !actor.pursuer? && distance > (actor.alerted ? 14.0 : awareness)
      sight = visible?(actor.x, actor.y, x, y, actor.z, z)
      height_gap = (actor.z - z).abs
      phasing = actor.kind == 'g' && height_gap < 0.1 && phase_route?(actor, dx, dy, distance)
      return unless actor.alerted || sight || phasing || distance < 3.0 * actor.aggression
      actor.alerted = true
      if actor.kind == 'z' && zombie_holds_position?(actor, previous_attack, sight && distance < 0.88 && height_gap < 0.48)
        return
      end
      if actor.kind == 'w' && actor.timer <= 0 && sight && height_gap < 0.41 && distance <= 4.0
        actor.lunge_x = dx / {distance, 0.001}.max
        actor.lunge_y = dy / {distance, 0.001}.max
        actor.lunge = Actor::WOLF_WINDUP + Actor::WOLF_RUSH
        actor.attack = actor.lunge
        actor.timer = actor.lunge + 0.88 / actor.aggression
        return
      end
      if actor.timer <= 0 && sight
        if actor.kind == 's' && 0.01 < distance < awareness
          bolts << Bolt.new(actor.x, actor.y, dx/distance*ARROW_SPEED, dy/distance*ARROW_SPEED,
            actor.z + 0.55, (z - actor.z)/distance*ARROW_SPEED)
          actor.shots += 1
          # Bolder archers fire paired shots, then take a longer recovery.
          actor.timer = actor.aggression > 1.04 && actor.shots.odd? ? 0.36 : 1.8 / actor.aggression
          actor.attack = 0.38
        elsif "vg".includes?(actor.kind) && distance < 0.85 && height_gap < 0.5 && !actor.flank_goal
          applied = hurt(9, actor.kind)
          if actor.kind == 'v'
            actor.hp = {65, actor.hp + 6}.min if applied
            actor.flank = -actor.flank
          end
          actor.timer = (actor.kind == 'g' ? 1.55 : 1.1) / actor.aggression
          actor.attack = actor.kind == 'g' ? 0.52 : 0.38
        end
      end

      direct = (phasing || sight) && height_gap < 0.41
      tx, ty = x, y
      flank = actor.kind == 'v' ? flank_waypoint(actor, distance, direct) : nil
      if flank
        tx, ty = flank
      elsif !direct
        return unless step = hunter_step(actor)
        tx, ty = centered_step(actor, step)
      end
      distance_to_step = Math.hypot(tx - actor.x, ty - actor.y)
      return if distance_to_step < 0.001

      speed = case actor.kind
              when 'w' then actor.pursuer? ? 2.72 : 1.55
              when 'g' then actor.phase % 2.1 < 1.45 ? 1.35 : 3.05
              when 'v' then flank ? 3.35 : 2.15
              when 'z' then Actor::ZOMBIE_SPEED
              else          1.45
              end
      amount = {speed * actor.aggression * dt, distance_to_step}.min
      nx, ny = (tx - actor.x) / distance_to_step, (ty - actor.y) / distance_to_step
      forward, side = amount, 0.0
      if direct && !flank
        case actor.kind
        when 's'
          forward = -amount if distance < 2.35
          if 2.35 <= distance < 5.0
            forward = 0.0
            side = amount * actor.flank * 0.65 if actor.aggression > 1.04
          end
        when 'g'
          forward = -amount * 0.65 if actor.attack > 0
        end
        forward = 0.0 if distance <= 0.48 && forward > 0
      end
      move_actor(actor, nx*forward - ny*side, ny*forward + nx*side, phasing)
    end

    private def zombie_reacting?(actor) : Bool
      reacts_at = actor.reacts_at ||= clock + Actor::ZOMBIE_REACTION
      clock < reacts_at
    end

    private def zombie_holds_position?(actor, previous_attack, in_reach) : Bool
      return true if zombie_reacting?(actor)
      if previous_attack > 0
        if previous_attack > Actor::ZOMBIE_STRIKE && actor.attack <= Actor::ZOMBIE_STRIKE && in_reach
          hurt(32, 'z')
        end
        return true
      end
      return false unless in_reach && actor.timer <= 0

      actor.attack = Actor::ZOMBIE_WINDUP + Actor::ZOMBIE_STRIKE
      actor.timer = actor.attack + 1.35
      @world.emit(CreatureSound.new('z', actor.x, actor.y, actor.z + actor.height * 0.65))
      true
    end

    private def flank_waypoint(actor, distance, direct) : Tuple(Float64, Float64)?
      unless distance < 7.0 && actor.attack <= 0 && (actor.z - z).abs < 0.41
        actor.flank_goal = nil
        actor.flank_hold_until = 0.0
        return nil
      end
      front_x, front_y = Math.cos(angle), Math.sin(angle)
      start = {actor.x.to_i, actor.y.to_i, actor.z}
      avoid = {x.to_i, y.to_i}
      if goal = actor.flank_goal
        gx, gy = goal[0] + 0.5 - x, goal[1] + 0.5 - y
        concealed = !visible?(x, y, goal[0] + 0.5, goal[1] + 0.5, z, goal[2])
        if Math.hypot(gx, gy) <= 4.5 && (concealed || gx*front_x + gy*front_y < 1.15)
          if start == goal
            gx, gy = goal[0] + 0.5, goal[1] + 0.5
            return {gx, gy} if Math.hypot(gx - actor.x, gy - actor.y) > 0.055
            actor.flank_hold_until = clock + 0.55 if actor.flank_hold_until.zero?
            return {actor.x, actor.y} if clock < actor.flank_hold_until && distance > 1.25
          elsif step = path(start, goal, avoid: avoid)[1]?
            return centered_step(actor, step)
          end
        end
        actor.flank_goal = nil
        actor.flank_hold_until = 0.0
        actor.flank_retry_at = clock + 1.25
      end
      return unless clock >= actor.flank_retry_at && distance > 1.25 &&
                    (actor.x - x)*front_x + (actor.y - y)*front_y > distance*0.24

      if plan = cover_route(start, avoid, front_x, front_y, distance)
        actor.flank_goal = plan[0]
        return centered_step(actor, plan[1])
      end
      return unless direct

      actor.flank_retry_at = clock + 0.35

      # Commit to a reachable point to the side, even when a pillar breaks sight mid-route.
      [actor.flank, -actor.flank].each do |side|
        [-1.0, 0.5].each do |ahead|
          tx = (x + front_x*ahead - front_y*side*2.35).floor.to_i
          ty = (y + front_y*ahead + front_x*side*2.35).floor.to_i
          next unless floor = level.standing(tx, ty, z)
          next if (floor - z).abs > 0.41
          goal = {tx, ty, floor}
          route = path(start, goal, avoid: avoid)
          next unless (2..8).includes?(route.size)
          actor.flank_goal = goal
          actor.flank = side
          return centered_step(actor, route[1])
        end
      end
      nil
    end

    # Search nearby walkable cells once, preferring real occlusion and progress
    # toward the hunter over an exposed orbit at a fixed distance.
    private def cover_route(start, avoid, front_x, front_y, distance)
      pending = Deque{ {start, start, 0} }
      visited = Set{start}
      best = nil.as(Tuple(Tuple(Int32, Int32, Float64), Tuple(Int32, Int32, Float64))?)
      score = Float64::INFINITY
      until pending.empty?
        cell, first, steps = pending.shift
        next if steps == 7
        Level::DIRECTIONS.each do |dx, dy|
          ix, iy = cell[0] + dx, cell[1] + dy
          next if {ix, iy} == avoid
          next unless floor = level.standing(ix, iy, cell[2])
          next if (floor - z).abs > 0.4
          next_cell = {ix, iy, floor}
          next unless visited.add?(next_cell)
          first_step = steps.zero? ? next_cell : first
          pending << {next_cell, first_step, steps + 1}
          rx, ry = ix + 0.5 - x, iy + 0.5 - y
          range = Math.hypot(rx, ry)
          next unless 1.05 < range < {4.25, distance - 0.35}.min
          next if visible?(x, y, ix + 0.5, iy + 0.5, z, floor)
          cost = range * 1.4 + steps * 0.42 + (rx * front_x + ry * front_y) * 0.3
          if cost < score
            best = {next_cell, first_step}
            score = cost
          end
        end
      end
      best
    end

    private def centered_step(actor, step) : Tuple(Float64, Float64)
      cx, cy = actor.x.to_i + 0.5, actor.y.to_i + 0.5
      return {cx, actor.y} if step[1] != actor.y.to_i && (actor.x - cx).abs > 0.23
      return {actor.x, cy} if step[0] != actor.x.to_i && (actor.y - cy).abs > 0.23
      {step[0] + 0.5, step[1] + 0.5}
    end

    private def phase_route?(actor : Actor, dx : Float64, dy : Float64, distance : Float64) : Bool
      district = level.district_at(actor.x, actor.y)
      return false unless district == level.district_at(x, y)
      steps = {(distance * 6).ceil.to_i, 1}.max
      (1..steps).all? do |step|
        xx = (actor.x + dx * step / steps).to_i
        yy = (actor.y + dy * step / steps).to_i
        t = tile(xx, yy)
        !("PBTD".includes?(t) ? actor.z >= Level::UPPER : level.blocked?(xx, yy, actor.z + 0.58)) &&
          (level.floor_at(xx, yy, actor.z) - actor.z).abs < 0.1
      end
    end

    private def lunge(actor : Actor, dt : Float64) : Nil
      remaining = {0.0, actor.lunge - dt}.max
      rushing = {actor.lunge, Actor::WOLF_RUSH}.min - {remaining, Actor::WOLF_RUSH}.min
      actor.lunge = remaining
      return if rushing <= 0
      amount = 7.2 * (0.9 + 0.1 * actor.aggression) * rushing
      move_actor(actor, actor.lunge_x * amount, actor.lunge_y * amount)
      if (actor.z - z).abs < 0.5 &&
         Math.hypot(x - actor.x, y - actor.y) < 0.83 && visible?(actor.x, actor.y, x, y, actor.z, z)
        hurt(actor.pursuer? ? 26 : 15, 'w')
        actor.lunge = 0.0
        actor.attack = 0.19
      end
    end

    private def move_actor(actor : Actor, dx : Float64, dy : Float64, phasing = false) : Nil
      actor.entity.with(Garnet::Mut(Body), Garnet::Mut(Gait)) do |body, gait|
        before_x, before_y = body.x, body.y
        steps = ({dx.abs, dy.abs}.max / 0.12).ceil.to_i.clamp(1, 100)
        steps.times do
          nx = body.x + dx/steps
          body.x = nx if phasing || fits?(nx, body.y, body.z, airborne: false)
          body.z = level.floor_at(body.x.to_i, body.y.to_i, body.z)
          ny = body.y + dy/steps
          body.y = ny if phasing || fits?(body.x, ny, body.z, airborne: false)
          body.z = level.floor_at(body.x.to_i, body.y.to_i, body.z)
        end
        travel = Math.hypot(body.x - before_x, body.y - before_y)
        gait.moving = travel > 0.001
        gait.stride += travel
      end
    end

    # Deterministic smoke driver. Uses normal aim, movement, collision and firing.
    # Steers the current hunter for one frame; the frame's systems then
    # advance the simulation.
    def pilot(dt) : Nil
      return unless state == :playing
      ring_bell
      return if falling?
      reload if ammo[gun].zero?
      available = (0...owned.size).select { |slot| owned[slot] }
      enemy = actors.select { |m| m.hp > 0 && m.opacity_at(x, y, z) > 0 && Math.hypot(m.x - x, m.y - y) < 9 && (z - m.z).abs < 0.65 && visible?(x, y, m.x, m.y, z, m.z) }.min_by? { |m| {m.boss? ? 0 : 1, Math.hypot(m.x - x, m.y - y)} }
      if (m = enemy) && !available.empty?
        hunter.angle = Math.atan2(m.y - y, m.x - x)
        self.gun = (available.reverse.find { |slot| slot != 3 } unless m.boss?) || available.last
        ammo[gun].zero? ? reload : fire
        if m.boss? && Math.hypot(m.x - x, m.y - y) > 2.0
          move(Math.cos(angle), Math.sin(angle), dt)
        elsif m.boss? || bolts.any? { |bolt| Math.hypot(bolt.x - x, bolt.y - y) < 3 }
          move(-Math.sin(angle), Math.cos(angle), dt)
        end
      else
        reload
        if bell_rings.zero?
          goal = level.bells.first
          next_cell = route(goal)[1]? || goal
        elsif gun_cell = items.find { |_, c| '1' <= c <= '3' && !owned[c.ord - '0'.ord] }.try(&.[0])
          next_cell = route(gun_cell)[1]? || gun_cell
        elsif target = boss || actors.select { |actor| actor.hp > 0 }.min_by? { |m| Math.hypot(x - m.x, y - m.y) + (z - m.z).abs * 4 }
          start = {x.to_i, y.to_i, level.floor_at(x.to_i, y.to_i, z)}
          goal = {target.x.to_i, target.y.to_i, target.z}
          next_cell = path(start, goal, drop: true)[1]?.try { |i, j, _| {i, j} } || {goal[0], goal[1]}
        end
        return unless p = next_cell
        dx, dy = p[0] + 0.5 - x, p[1] + 0.5 - y
        dx = x.to_i + 0.5 - x if p[1] != y.to_i && (x - x.to_i - 0.5).abs > 0.23
        if p[0] != x.to_i && (y - y.to_i - 0.5).abs > 0.23
          dx = 0.0
        elsif p[1] != y.to_i && (x - x.to_i - 0.5).abs > 0.23
          dy = 0.0
        end
        hunter.angle = Math.atan2(dy, dx)
        move(dx, dy, dt)
      end
    end
  end
end

require "./boss"
require "./encounter"

require "./modes"
require "./simulation"
