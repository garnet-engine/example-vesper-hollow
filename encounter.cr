module Hollow
  class Game
    SPAWN_INTERVAL           = 5.0
    private BOSS_SPAWN_INTERVAL      = 3.0
    private EXTRA_ENEMIES_PER_HUNTER =   4
    private ENEMY_KINDS              = {'s', 'w', 'v', 'g', 'z'}
    private RELIC_GUARD_RADIUS       = 5.5
    private record Presence, seconds : Float64, updated_at : Float64 do
      def at(time)
        {0.0, seconds - (time - updated_at) * 0.25}.max
      end
    end
    @presence = {} of Tuple(Int32, Int32, Int32) => Presence
    @next_spawn_at = SPAWN_INTERVAL
    @bell_routes = {} of WalkCell => WalkCell
    @bell_spawn_positions = [] of WalkCell
    @relic_routes = {} of WalkCell => WalkCell

    private def record_presence(dt : Float64) : Nil
      cell = {x.to_i, y.to_i, story}
      previous = @presence[cell]?
      return if previous.try(&.updated_at) == clock
      time = previous.try(&.at(clock - dt)) || 0.0
      @presence[cell] = Presence.new({24.0, time + dt}.min, clock)
    end

    private def nearby_presence : Float64
      cx, cy = x.to_i, y.to_i
      total = 0.0
      (-2..2).each do |dy|
        (-2..2).each do |dx|
          next if dx*dx + dy*dy > 4
          if presence = @presence[{cx + dx, cy + dy, story}]?
            total += presence.at(clock)
          end
        end
      end
      total
    end

    # One route field serves every monster drawn by the latest bell.
    private def prepare_bell_routes(bell : Cell) : Nil
      bx, by = bell
      target = {bx, by, level.surface_height(bx, by)}
      @bell_spawn_positions.clear
      fill_routes(target, @bell_routes) do |neighbor, distance|
        @bell_spawn_positions << neighbor if (3..9).includes?(distance)
      end
    end

    private def fill_routes(target : WalkCell, routes : Hash(WalkCell, WalkCell), &) : Nil
      routes.clear
      routes[target] = target
      pending = Deque{ {target, 0} }
      until pending.empty?
        cell, distance = pending.shift
        walk_neighbors(cell) do |neighbor|
          next if routes.has_key?(neighbor)
          next unless level.standing(cell[0], cell[1], neighbor[2]) == cell[2]
          routes[neighbor] = cell
          pending << {neighbor, distance + 1}
          yield neighbor, distance + 1
        end
      end
    end

    private def prepare_hunter_routes : Nil
      ix, iy = x.to_i, y.to_i
      goal = {ix, iy, level.floor_at(ix, iy, z)}
      return if goal == hunter.route_goal
      hunter.route_goal = goal
      hunter.spawn_positions.clear
      fill_routes(goal, hunter.routes) do |cell, distance|
        hunter.spawn_positions << {cell, distance} if (3..9).includes?(distance)
      end
    end

    private def hunter_step(actor) : WalkCell?
      prepare_hunter_routes
      start = {actor.x.to_i, actor.y.to_i, actor.z}
      hunter.routes[start]? || path(start, hunter.route_goal.not_nil!)[1]?
    end

    private def follow_bell(actor, dt : Float64) : Bool
      return false unless (bell = @last_rung_bell) && within_bell_range?(actor, bell)
      # A hunter who stays within reach is still a target.
      if (actor.z - z).abs < 0.45 && Math.hypot(actor.x - x, actor.y - y) < 2.5 &&
         visible?(actor.x, actor.y, x, y, actor.z, z)
        return false
      end
      current = {actor.x.to_i, actor.y.to_i, actor.z}
      return false unless step = @bell_routes[current]?
      actor.alerted = true
      return true if actor.kind == 'z' && zombie_reacting?(actor)
      tx, ty = centered_step(actor, step)
      dx, dy = tx - actor.x, ty - actor.y
      distance = Math.hypot(dx, dy)
      if distance > 0.001
        speed = actor.kind == 'z' ? Actor::ZOMBIE_SPEED : 1.85
        move = {speed * actor.aggression * dt / distance, 1.0}.min
        move_actor(actor, dx * move, dy * move)
      end
      true
    end

    private def build_enemy(kind, cell, rng) : Actor
      Actor.new(kind, cell[0] + 0.5, cell[1] + 0.5,
        aggression: 0.72 + rng.rand * 0.64, flank: rng.rand(2).zero? ? -1.0 : 1.0)
    end

    private def populate_party_enemies : Nil
      rng = Random.new(seed.to_u64! ^ 0x5041525459_u64)
      candidates = @spawn_cells.group_by { |cell| level.district_at(*cell) }
      districts = level.districts.shuffle(random: rng)
      candidates.each_value { |cells| cells.shuffle!(random: rng) }
      ((hunters.size - 1) * EXTRA_ENEMIES_PER_HUNTER).times do |index|
        cells = candidates[districts[index % districts.size]]
        cell = cells.find do |x, y|
          spawn_clear?(x, y, 0.0) && hunters.all? { |p| Math.hypot(p.x - x - 0.5, p.y - y - 0.5) >= 6.0 }
        end
        if cell
          actors << build_enemy(ENEMY_KINDS.sample(random: rng), cell, rng)
        end
      end
    end

    private def post_relic_guards(site : ObjectiveSite) : Nil
      district = level.district_at(site.x, site.y)
      candidates = [] of WalkCell
      fill_routes({site.x, site.y, site.floor}, @relic_routes) do |cell, steps|
        ix, iy, floor = cell
        if (2..8).includes?(steps) && floor == site.floor && level.district_at(ix, iy) == district &&
           site.contains?(ix + 0.5, iy + 0.5, floor, RELIC_GUARD_RADIUS) && fits?(ix + 0.5, iy + 0.5, floor)
          candidates << cell
        end
      end
      rng = Random.new(seed.to_u64! ^ 0x52454C4943_u64)
      # Start with a mixed group whose posts leave room to maneuver around the relic.
      kinds = ENEMY_KINDS.to_a.shuffle(random: rng)
      candidates.shuffle!(random: rng)
      (hunters.size + 2).times do |index|
        cell = candidates.find { |ix, iy, floor| spawn_clear?(ix, iy, floor) }
        break unless cell
        actor = build_enemy(kinds[index % kinds.size], {cell[0], cell[1]}, rng)
        actor.z = cell[2]
        actor.entity << RelicGuard.new
        actors << actor
      end
    end

    # Whether a living guard still holds its post around the relic.
    def relic_guarded?(site : ObjectiveSite) : Bool
      guarded = false
      @world.query(Creature, Body, has: {RelicGuard}) do |_, creature, body|
        guarded ||= creature.hp > 0 && site.contains?(body.x, body.y, body.z, RELIC_GUARD_RADIUS) &&
                    @relic_routes.has_key?({body.x.to_i, body.y.to_i, body.z})
      end
      guarded
    end

    private def near_relic?(hunter : Hunter, site : ObjectiveSite) : Bool
      (hunter.z - site.floor).abs < 1.2 && site.distance_squared(hunter.x, hunter.y) < 7.0**2
    end

    private def guard_relic(actor : Actor, site : ObjectiveSite, intruder : Hunter?, dt : Float64) : Nil
      distance = site.distance_squared(actor.x, actor.y)
      if intruder && intruder.health > 0 && distance < 9.0**2
        actor.alerted = true
        as_hunter(intruder) { hunt(actor, dt) }
        return
      end

      actor.attack = actor.lunge = 0.0
      actor.tick_brain(dt)
      return if site.contains?(actor.x, actor.y, actor.z, RELIC_GUARD_RADIUS)
      return unless step = @relic_routes[{actor.x.to_i, actor.y.to_i, actor.z}]?
      tx, ty = centered_step(actor, step)
      dx, dy = tx - actor.x, ty - actor.y
      travel = Math.hypot(dx, dy)
      return if travel < 0.001
      speed = actor.kind == 'z' ? Actor::ZOMBIE_SPEED : 1.85
      amount = {speed * dt / travel, 1.0}.min
      move_actor(actor, dx*amount, dy*amount)
    end

    def reinforcement_interval : Float64
      return {SPAWN_INTERVAL - clock*0.024, 2.4}.max if mode.dawn?
      return SPAWN_INTERVAL unless (start = @boss_awoke_at) && (boss.try(&.hp) || 0) > 0
      {BOSS_SPAWN_INTERVAL - (clock - start)*0.02, 1.8}.max
    end

    private def spawn_on_schedule(rally : Bool) : Nil
      return if clock < @next_spawn_at
      boss_active = (boss.try(&.hp) || 0) > 0
      interval = reinforcement_interval
      @next_spawn_at += interval
      # A stalled frame should not dump multiple waves on the hunter.
      @next_spawn_at = clock + interval if @next_spawn_at <= clock
      standing = hunters.select { |hunter| hunter.health > 0 }
      if rally && (bell = @last_rung_bell)
        bx, by = bell
        floor = level.surface_height(bx, by)
        ringer = standing.min_by? { |p| (p.x - bx - 0.5)**2 + (p.y - by - 0.5)**2 + (p.z - floor)**2 }
      end
      standing.each do |hunter|
        as_hunter(hunter) { spawn_reinforcement(boss_active, hunter == ringer) }
      end
    end

    private def spawn_reinforcement(boss_active, rally) : Nil
      position = rally ? bell_spawn : nil
      unless position
        linger = nearby_presence
        if linger >= 18.0
          position = reinforcement_spawn(3..5, 2.35, flanking: true)
        elsif linger >= 8.0
          position = reinforcement_spawn(4..7, 3.5, flanking: true)
        end
        position ||= reinforcement_spawn(5..9, 4.0) if boss_active
      end
      unless position
        cells = @spawn_cells.shuffle(random: @spawn_rng)
        cell = cells.find do |ix, iy|
          distance = Math.hypot(x - ix - 0.5, y - iy - 0.5)
          6 <= distance <= 12 && spawn_clear?(ix, iy, 0.0) && hidden_spawn?(ix, iy, 0.0)
        end
        cell ||= cells.find do |ix, iy|
          spawn_clear?(ix, iy, 0.0) && hidden_spawn?(ix, iy, 0.0)
        end
        return unless cell
        position = {cell[0], cell[1], 0.0}
      end

      ix, iy, floor = position
      actor = build_enemy(ENEMY_KINDS.sample(random: @spawn_rng), {ix, iy}, @spawn_rng)
      actor.z = floor
      actor.alerted = true
      actor.stagger_until = clock + 0.25
      actors << actor
    end

    private def reinforcement_spawn(path_range, clearance, *, flanking = false) : WalkCell?
      prepare_hunter_routes
      positions = hunter.spawn_positions.compact_map do |cell, steps|
        ix, iy, floor = cell
        if path_range.includes?(steps) && Math.hypot(ix + 0.5 - x, iy + 0.5 - y) >= clearance && spawn_clear?(ix, iy, floor)
          cell
        end
      end
      positions.shuffle!(random: @spawn_rng)
      hidden = positions.find { |ix, iy, floor| hidden_spawn?(ix, iy, floor) }
      return hidden if hidden || !flanking
      forward_x, forward_y = Math.cos(angle), Math.sin(angle)
      positions.find { |ix, iy, _| (ix + 0.5 - x)*forward_x + (iy + 0.5 - y)*forward_y < 0 }
    end

    private def bell_spawn : WalkCell?
      return unless bell = @last_rung_bell
      floor = level.surface_height(*bell)
      positions = @bell_spawn_positions.shuffle(random: @spawn_rng)
      positions.select! { |ix, iy, h| spawn_clear?(ix, iy, h) }
      same_floor = positions.select { |_, _, h| h == floor }
      same_floor.find { |ix, iy, h| hidden_spawn?(ix, iy, h) } || same_floor.first? || positions.first?
    end

    private def hidden_spawn?(ix, iy, floor) : Bool
      hunters.none? do |player|
        player.health > 0 && visible?(player.x, player.y, ix + 0.5, iy + 0.5, player.z, floor)
      end
    end

    private def spawn_clear?(ix, iy, floor) : Bool
      cell = {ix, iy}
      return false if level.loot.has_key?(cell) || items.has_key?(cell) || level.bells.includes?(cell)
      nx, ny = ix + 0.5, iy + 0.5
      return false if hunters.any? { |p| p.health > 0 && (p.x - nx)**2 + (p.y - ny)**2 + (p.z - floor)**2 < 2.35**2 }
      @world.query(Body, Creature) do |_, body, creature|
        return false if creature.hp > 0 && (body.z - floor).abs < 0.8 && Math.hypot(body.x - nx, body.y - ny) < 0.9
      end
      true
    end
  end
end
