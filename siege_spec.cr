require "./spec_helper"
require "./view"

describe "outdoor balcony links" do
  it "walks across a raised outdoor route between buildings that share no wall" do
    game = Hollow::Game.new(701_i64)
    level = game.level
    bridge = level.balconies.first
    start, finish = bridge.first, bridge.last
    level.indoor?(level.district_at(*start)).should be_true
    level.indoor?(level.district_at(*finish)).should be_true
    span = Hollow::Level::SPAN
    ((start[0] // span - finish[0] // span).abs + (start[1] // span - finish[1] // span).abs).should be >= 2
    bridge.any? { |x, y| level.ceiling(x, y) == Hollow::Level::OPEN_AIR && level.platform?(x, y) }.should be_true
    bridge.each_cons_pair do |from, to|
      level.standing(*from, 2.0).should eq(2.0)
      level.standing(*to, 2.0).should eq(2.0)
      level.railing_between?(from, to, 2.0).should be_false
    end
    approach = game.path({1, 5, 0.0}, {start[0], start[1], 2.0})
    approach.should_not be_empty
    route = approach + bridge.skip(1).map { |x, y| {x, y, 2.0} }
    (route + route.reverse.skip(1)).each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
      {game.x.to_i, game.y.to_i, game.z}.should eq(to)
    end
  end
end

describe "crowd control bells" do
  it "stays in play even after ringing every bell, and lets a bell ring again only after it settles" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.ring_bell.should be_false
    game.level.bells.size.should eq(4)
    game.level.bells.reverse.each_with_index do |bell, index|
      route = game.path({game.x.to_i, game.y.to_i, game.z}, {bell[0], bell[1], game.level.surface_height(*bell)})
      route.should_not be_empty
      route.each_cons_pair do |from, to|
        game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
        {game.x.to_i, game.y.to_i, game.z}.should eq(to)
      end
      game.ring_bell.should be_true
      game.ring_bell.should be_false
      game.bell_rings.should eq(index + 1)
      game.state.should eq(:playing)
    end
    bell = game.level.bells.first
    game.tick(Hollow::Game::BELL_COOLDOWN - 0.02)
    game.ring_bell.should be_false
    game.bell_swing_age(bell).should_not be_nil
    game.tick(0.03)
    game.bell_swing_age(bell).should be_nil
    game.ring_bell.should be_true
    game.boss.should be_nil
  end

  it "weakens the crowd, interrupts attacks, and hits for less than a pistol shot" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    bell = game.level.bells.first
    game.path({1, 5, 0.0}, {bell[0], bell[1], 2.0}).each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
    end
    wolf = Hollow::Actor.new('w', game.x + 0.70, game.y)
    wolf.z = game.z
    wolf.lunge = 0.3
    distant = Hollow::Actor.new('s', 35.5, 33.5, hp: 7)
    game.actors.concat([wolf, distant])
    cries = heard(game, Hollow::CreatureSound)
    game.ring_bell.should be_true
    wolf.hp.should eq(74)
    distant.hp.should eq(7)
    distant.stagger_until.should eq(0.0)
    distant.confused_until.should eq(0.0)
    cries.map(&.kind).should eq(['w'])
    game.kills.should eq(0)
    game.actors.size.should eq(2)
    60.times { game.tick(1.0 / 60) }
    game.health.should eq(100)
    wolf.x.should eq(game.x + 0.70)
    hp_after_bell = wolf.hp
    game.fire.should be_true
    (hp_after_bell - wolf.hp).should be > (82 - hp_after_bell)
  end

  it "stuns the horde, sends survivors wandering, and emits a cry at each struck enemy" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    bell = game.level.bells.first
    game.path({1, 5, 0.0}, {bell[0], bell[1], 2.0}).each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
    end
    wolf = Hollow::Actor.new('w', 2.5, 5.5)
    ghost = Hollow::Actor.new('g', 5.5, 5.5)
    game.actors.concat([wolf, ghost])
    cries = heard(game, Hollow::CreatureSound)
    game.ring_bell.should be_true
    cries.map { |cry| {cry.kind, cry.x, cry.y} }.should eq([{'w', 2.5, 5.5}, {'g', 5.5, 5.5}])
    delays = cries.map(&.delay)
    delays.all? { |delay| 0.24 <= delay <= 0.64 }.should be_true
    delays.uniq.size.should eq(cries.size)
    150.times { game.tick(1.0 / 60) }
    {wolf.x, wolf.y}.should eq({2.5, 5.5})
    125.times { game.tick(1.0 / 60) }
    game.clock.should be < wolf.confused_until
    wolf.stride.should be > 0.5
    wolf.lunge.should eq(0.0)
    ghost.attack.should eq(0.0)
  end

  it "does not reset crowd control when another hunter rings an overlapping bell" do
    game = Hollow::Game.new(701_i64, [0, 1, 2, 3])
    game.actors.clear
    first, second = game.level.bells.sort_by { |x, y| x + y }.first(2)
    x = (first[0] + second[0]) / 2.0 + 0.5
    y = (first[1] + second[1]) / 2.0 + 0.5
    foe = Hollow::Actor.new('w', x, y)
    game.actors << foe
    ring = ->(hunter : Hollow::Hunter, bell : Hollow::Cell) do
      hunter.x, hunter.y = bell[0] + 0.5, bell[1] + 0.5
      hunter.z = game.level.surface_height(*bell)
      game.as_hunter(hunter) { game.ring_bell.should be_true }
    end
    ring.call(game.hunters[0], first)
    stagger, confusion = foe.stagger_until, foe.confused_until
    stagger.should eq(Hollow::Game::BELL_STAGGER)
    game.tick(1.0)
    ring.call(game.hunters[1], second)
    foe.hp.should eq(66)
    foe.stagger_until.should eq(stagger)
    foe.confused_until.should eq(confusion)
  end

  it "draws existing monsters toward the bell and biases the next timed spawn to its floor" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    bell = game.level.bells.first
    route = game.path({1, 5, 0.0}, {bell[0], bell[1], game.level.surface_height(*bell)})
    route.each_cons_pair { |from, to| game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2) }
    foe = Hollow::Actor.new('s', 1.5, 5.5)
    game.actors << foe
    game.ring_bell.should be_true
    4.times { game.move(0.0, -1.0, 1.0 / 4.2) }
    game.tick(Hollow::Game::SPAWN_INTERVAL + 0.01)
    new_foe = game.actors.last
    new_foe.should_not eq(foe)
    new_foe.z.should eq(game.level.surface_height(*bell))
    Math.hypot(new_foe.x - bell[0] - 0.5, new_foe.y - bell[1] - 0.5).should be < 7
    game.tick(foe.confused_until - game.clock)
    75.times { game.tick(1.0 / 60) }
    foe.alerted.should be_true
    foe.y.should be < 4.8
  end
end

private def add_kills(game, count, *, finish_reveal = true)
  count.times do
    game.tick(Hollow::GUNS[game.gun].reload_time + 0.01) if game.ammo[game.gun].zero?
    game.actors << Hollow::Actor.new('s', game.x + 1.0, game.y, hp: 1)
    game.fire.should be_true
    game.tick(0.181)
  end
  game.tick(Hollow::Game::BOSS_REVEAL_DURATION) if finish_reveal && game.state == :awakening
end

describe "the outdoor boss" do
  it "pauses the expedition for a single roar and restores the party after the reveal" do
    game = Hollow::Game.new(701_i64, [0, 1, 2, 3])
    game.actors.clear
    add_kills(game, game.boss_kill_threshold, finish_reveal: false)
    game.state.should eq(:awakening)
    boss = game.boss.not_nil!
    clock = game.clock
    game.hunters[1].chart = true
    views = game.hunters.map { |hunter| {hunter.x, hunter.y, hunter.angle, hunter.pitch, hunter.chart} }
    bolt = Hollow::Bolt.new(game.x, game.y, 1.0, 0.0)
    game.bolts << bolt
    sounds = heard(game, Hollow::EffectSound)
    game.tick(Hollow::Game::BOSS_ROAR_AT - 0.1)
    boss.phase.should eq(0.0)
    bolt.x.should eq(game.x)
    game.clock.should eq(clock)
    game.fire.should be_false
    sounds.should be_empty
    game.tick(0.2)
    sounds.map(&.kind).should eq([boss.profile.roar])
    game.tick(Hollow::Game::BOSS_REVEAL_DURATION)
    sounds.map(&.kind).should eq([boss.profile.roar])
    game.state.should eq(:playing)
    game.clock.should eq(clock)
    game.hunters.map { |hunter| {hunter.x, hunter.y, hunter.angle, hunter.pitch, hunter.chart} }.should eq(views)
  end
  it "requires more kills for larger parties and tightens the interval during the hunt" do
    (1..4).each do |count|
      game = Hollow::Game.new(701_i64, Array.new(count, 0))
      game.actors.clear
      threshold = 12 + (count - 1)*6
      game.boss_kill_threshold.should eq(threshold)
      add_kills(game, threshold - 1)
      game.boss.should be_nil
      add_kills(game, 1)
      game.boss.should_not be_nil
      game.reinforcement_interval.should eq(3.0)
      game.tick(30.0)
      game.reinforcement_interval.should be_close(2.4, 0.001)
      game.tick(35.0)
      game.reinforcement_interval.should eq(1.8)
    end
  end

  it "draws all three bosses from seeds with the same remainder and fires their signature volleys" do
    kinds = Set(Char).new
    16.times do |i|
      game = Hollow::Game.new(3_i64 * i)
      game.actors.clear
      add_kills(game, Hollow::Game::BOSS_KILLS)
      boss = game.boss.not_nil!
      next unless kinds.add?(boss.kind)
      target = game.open_cells.find! do |x, y|
        game.level.district_at(x, y) == boss.district &&
          Math.hypot(x + 0.5 - boss.x, y + 0.5 - boss.y) > 2
      end
      game.hunter.x, game.hunter.y = target[0] + 0.5, target[1] + 0.5
      boss.aim = {game.x, game.y, game.z}
      boss.windup = 0.001
      game.tick(0.002)
      shots = game.bolts.select { |projectile| projectile.kind == boss.kind }
      shots.size.should eq(3)
      speeds = shots.map { |projectile| Math.hypot(projectile.dx, projectile.dy).round(2) }
      case boss.kind
      when 'm'
        speeds.should eq([8.0, 8.0, 8.0])
        shots.all? { |projectile| projectile.dz.zero? }.should be_true
      when 'd'
        speeds.should eq([5.8, 5.8, 5.8])
        shots.all? { |projectile| projectile.dz < 0 }.should be_true
      when 'a'
        speeds.should eq([7.0, 5.04, 7.0])
      end
    end
    kinds.should eq(Set{'m', 'd', 'a'})
  end

  it "brings in nearby reinforcements promptly and keeps adding enemies during the fight" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    add_kills(game, Hollow::Game::BOSS_KILLS)
    boss = game.boss.not_nil!
    game.clock.should be < Hollow::Game::SPAWN_INTERVAL
    game.actors.select { |actor| actor.hp > 0 }.should eq([boss])

    game.tick(1.25)
    first = game.actors.last
    first.should_not eq(boss)
    first.alerted.should be_true
    Math.hypot(first.x - game.x, first.y - game.y).should be < 10
    game.path({first.x.to_i, first.y.to_i, first.z}, {game.x.to_i, game.y.to_i, game.z}).should_not be_empty
    game.tick(3.0)
    game.actors.count { |actor| actor.hp > 0 }.should eq(3)
    game.kills.should eq(Hollow::Game::BOSS_KILLS)
    boss.hp.should eq(boss.profile.health)
    game.state.should eq(:playing)
  end

  it "spawns at most one larger foe after enough kills, regardless of elapsed time" do
    names = Set(String).new
    9.times do |seed|
      game = Hollow::Game.new(seed.to_i64)
      game.actors.clear
      add_kills(game, Hollow::Game::BOSS_KILLS - 1)
      game.tick(91.0)
      game.boss.should be_nil
      add_kills(game, 1)
      boss = game.boss.not_nil!
      names << boss.name
      boss.hp.should be > 250
      boss.height.should be > 2.0
      boss.radius.should be > Hollow::Actor::RADIUS
      game.level.indoor?(boss.district).should be_false
      game.level.district_at(boss.x, boss.y).should eq(boss.district)
      boss.hp = 0
      game.tick(91.0)
      game.actors.count { |actor| actor.boss? }.should eq(1)
    end
    names.size.should eq(3)
  end

  it "survives ringing nearby bells so the hunter must win the boss fight" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    add_kills(game, Hollow::Game::BOSS_KILLS)
    boss = game.boss.not_nil!
    bell = game.level.bells.first
    route = game.path({1, 5, 0.0}, {bell[0], bell[1], game.level.surface_height(*bell)})
    route.each_cons_pair { |from, to| game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2) }
    game.ring_bell.should be_true
    boss.hp.should eq(boss.profile.health)
    game.state.should eq(:playing)
  end

  it "lands a long-range attack during a swarm and ends pursuit at the arena boundary" do
    game = Hollow::Game.new(7_i64)
    game.actors.clear
    add_kills(game, Hollow::Game::BOSS_KILLS)
    boss = game.boss.not_nil!
    boss.kind.should eq('d')
    # Pick a clear lane at range in the generated arena.
    target = game.open_cells.find! do |x, y|
      dx, dy = x + 0.5 - boss.x, y + 0.5 - boss.y
      origin = boss.height * 0.55
      game.level.district_at(x, y) == boss.district &&
        10 < Math.hypot(dx, dy) < boss.profile.range &&
        game.level.obstruction(boss.x, boss.y, origin, dx, dy, Hollow::Game::EYE_HEIGHT - origin, 1.0).nil?
    end
    approach = game.path({1, 5, 0.0}, {target[0], target[1], 0.0})
    approach.should_not be_empty
    approach.each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
    end
    Math.hypot(game.x - boss.x, game.y - boss.y).should be > 10
    game.tick(0.02)
    boss.windup.should be > 0
    game.health.should eq(100)
    hit_by_boss = false
    pursued = false
    240.times do
      before = game.health
      game.tick(1.0 / 60)
      hit_by_boss ||= game.health < before && game.source == 'd'
      pursued ||= game.actors.any? do |actor|
        actor != boss && actor.hp > 0 && actor.alerted && actor.stride > 0.5 &&
          Math.hypot(actor.x - game.x, actor.y - game.y) < 6
      end
      break if hit_by_boss && pursued
    end
    hit_by_boss.should be_true
    pursued.should be_true

    approach.reverse.each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
      break if game.level.district_at(game.x, game.y) != boss.district
    end
    game.level.district_at(game.x, game.y).should_not eq(boss.district)
    initial = {boss.x, boss.y}
    120.times do
      before = game.health
      game.tick(1.0 / 60)
      game.source.should_not eq('d') if game.health < before
    end
    {boss.x, boss.y}.should eq(initial)
  end
end
