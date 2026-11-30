module Hollow
  class Game
    BOSS_REVEAL_DURATION =  2.9
    BOSS_ROAR_AT         = 1.15
    getter awakening_elapsed = 0.0
    @boss_awoke_at : Float64?
    private BOSS_SELECTION_SALT = 58_540_434_201_011_u64

    private def awaken_boss : Nil
      choice = Random.new(seed.to_u64! ^ BOSS_SELECTION_SALT)
      profile = Boss::PROFILES[choice.rand(Boss::PROFILES.size)]
      rng = Random.new(seed.to_u64! ^ 0x4752415645_u64)
      district = level.district_at(x, y)
      cells = @spawn_cells.shuffle(random: rng)
      cells = cells.sort_by { |i, j| level.district_at(i, j) == district ? 1 : 0 }
      cells.each do |i, j|
        arena = level.district_at(i, j)
        next if level.indoor?(arena) || level.bells.includes?({i, j})
        next if hunters.any? { |hunter| hunter.health > 0 && Math.hypot(i + 0.5 - hunter.x, j + 0.5 - hunter.y) < 5.0 }
        candidate = Boss.new(profile, i + 0.5, j + 0.5, arena)
        next unless boss_fits?(candidate, candidate.x, candidate.y)
        next if actors.any? { |actor| actor.hp > 0 && Math.hypot(actor.x - candidate.x, actor.y - candidate.y) < profile.radius + actor.radius }
        @boss = candidate
        @boss_awoke_at = clock
        actors << candidate
        @next_spawn_at = {@next_spawn_at, clock + 1.0}.min
        self.state = :awakening
        emit_sound(:boss, candidate.x, candidate.y, candidate.z + candidate.height * 0.5, range: 30.0)
        return
      end
    end

    private def advance_awakening(dt) : Nil
      previous = awakening_elapsed
      @awakening_elapsed = {previous + dt, BOSS_REVEAL_DURATION}.min
      if previous < BOSS_ROAR_AT <= awakening_elapsed
        awakened = boss.not_nil!
        emit_sound(awakened.profile.roar, awakened.x, awakened.y, awakened.z + awakened.height * 0.7, range: 30.0)
      end
      self.state = :playing if awakening_elapsed >= BOSS_REVEAL_DURATION
    end

    private def boss_fits?(boss, x, y) : Bool
      radius = boss.radius
      return false if level.prop_overlap?(x, y, 0.0, radius, boss.height)
      ((y - radius).floor.to_i..(y + radius).floor.to_i).all? do |j|
        ((x - radius).floor.to_i..(x + radius).floor.to_i).all? do |i|
          level.inside?(i, j) && level.district_at(i, j) == boss.district &&
            level.standing(i, j, 0.0, props: false) == 0.0 && level.clear_column?(i, j, 0.0, boss.height)
        end
      end
    end

    private def hunt_boss(boss, dt) : Nil
      boss.tick_brain(dt)
      unless level.district_at(x, y) == boss.district
        boss.windup = 0.0
        return
      end

      profile = boss.profile
      dx, dy = x - boss.x, y - boss.y
      distance = Math.hypot(dx, dy)
      origin = boss.kind == 'm' ? 0.42 : boss.height * 0.55
      sight = level.obstruction(boss.x, boss.y, origin, dx, dy, z + EYE_HEIGHT - origin, 1.0).nil?
      if boss.windup > 0
        boss.windup -= dt
        if boss.windup <= 0
          unleash(boss, origin)
          boss.attack = 0.52
          boss.timer = profile.recovery
        end
        return
      end
      if boss.timer <= 0 && distance <= profile.range && sight
        boss.windup = profile.windup
        boss.aim = {x, y, z}
        return
      end
      return if boss.attack > 0 || distance < (sight ? profile.range * 0.43 : 0.9)

      target = sight ? {x, y} : boss_waypoint(boss)
      return unless target
      unless move_boss(boss, *target, dt)
        if waypoint = boss_waypoint(boss)
          move_boss(boss, *waypoint, dt)
        end
      end
    end

    private def unleash(boss, origin) : Nil
      tx, ty, target_floor = boss.aim
      dx, dy = tx - boss.x, ty - boss.y
      distance = {Math.hypot(dx, dy), 0.01}.max
      angle = Math.atan2(dy, dx)
      spread, speed = case boss.kind
                      when 'm' then { {-0.18, 0.00, 0.18}, 8.0 }
                      when 'd' then { {-0.12, 0.00, 0.12}, 5.8 }
                      else          { {0.00, 0.00, 0.20 * boss.flank}, 7.0 }
                      end
      boss.flank = -boss.flank
      rise = boss.kind == 'm' ? 0.0 : (target_floor + EYE_HEIGHT - origin) / distance * speed
      spread.each_with_index do |offset, index|
        velocity = boss.kind == 'a' && index == 1 ? speed * 0.72 : speed
        aim = angle + offset
        bolts << Bolt.new(boss.x, boss.y, Math.cos(aim) * velocity, Math.sin(aim) * velocity,
          origin, rise * velocity / speed, kind: boss.kind, damage: boss.profile.damage,
          district: boss.district, lifetime: boss.profile.range / velocity)
      end
      emit_sound(:salvo, boss.x, boss.y, origin, range: 24.0)
    end

    private def move_boss(boss, tx, ty, dt) : Bool
      dx, dy = tx - boss.x, ty - boss.y
      distance = Math.hypot(dx, dy)
      return false if distance < 0.001
      amount = {boss.profile.speed * dt, distance}.min
      count = (amount / 0.15).ceil.to_i.clamp(1, 32)
      step = amount / distance / count
      x0, y0 = boss.x, boss.y
      count.times do
        nx, ny = boss.x + dx * step, boss.y + dy * step
        boss.x = nx if boss_fits?(boss, nx, boss.y)
        boss.y = ny if boss_fits?(boss, boss.x, ny)
      end
      travel = Math.hypot(boss.x - x0, boss.y - y0)
      boss.stride += travel
      boss.moving = travel > 0.001
    end

    private def boss_waypoint(boss) : Tuple(Float64, Float64)?
      start = {boss.x.to_i, boss.y.to_i}
      pending = Deque{start}
      parent = {start => start}
      target = start
      nearest = Math.hypot(start[0] + 0.5 - x, start[1] + 0.5 - y)
      until pending.empty?
        cell = pending.shift
        Level::DIRECTIONS.each do |dx, dy|
          i, j = next_cell = {cell[0] + dx, cell[1] + dy}
          next if parent.has_key?(next_cell) || !boss_fits?(boss, i + 0.5, j + 0.5)
          parent[next_cell] = cell
          pending << next_cell
          distance = Math.hypot(i + 0.5 - x, j + 0.5 - y)
          if distance < nearest
            target, nearest = next_cell, distance
          end
        end
      end
      return if target == start
      until parent[target] == start
        target = parent[target]
      end
      {target[0] + 0.5, target[1] + 0.5}
    end
  end
end
