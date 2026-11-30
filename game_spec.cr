require "spec"
require "./game"

describe Hollow::Game do
  it "connects every open cell and all four bells" do
    game = Hollow::Game.new(701_i64)
    game.open_cells.each { |cell| game.route(cell).empty?.should be_false }
    game.level.bells.size.should eq(4)
  end

  it "blocks solid stone and normalizes diagonal movement" do
    g = Hollow::Game.new(701_i64)
    g.move(-1.0, 0.0, 1.0)
    g.x.should be > 1.14
    before = {g.x, g.y}
    g.move(1.0, 1.0, 0.02)
    Math.hypot(g.x - before[0], g.y - before[1]).should be_close(0.084, 0.001)
  end

  it "gives sidearms distinct cadences and scatterguns distinct volleys" do
    Hollow::GUNS.map(&.delay).uniq.size.should eq(4)
    Hollow::GUNS.map(&.pellets).should eq([1, 1, 6, 10])
    g = Hollow::Game.new(701_i64)
    g.fire.should be_true
    g.fire.should be_false
  end

  it "uses one round per trigger pull and automatically reloads on the last shot" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    initial = game.ammo[0]
    initial.should be > 0
    game.fire.should be_true
    game.ammo[0].should eq(initial - 1)
    game.fire.should be_false
    game.ammo[0].should eq(initial - 1)

    game.collect('2')
    shells = game.ammo[2]
    game.tick(0.19)
    game.fire.should be_true
    game.ammo[2].should eq(shells - 1)
    game.ammo[0].should eq(initial - 1)

    game.gun = 0
    game.tick(0.66)
    (initial - 1).times do
      game.actors.clear
      game.fire.should be_true
      game.tick(0.181)
    end
    game.fire.should be_false
    game.ammo[0].should eq(0)
    game.hunter.reload_left.should be > 0
    game.reload.should be_false
    game.tick(1.0)
    game.ammo[0].should eq(initial)
    game.fire.should be_true
  end

  it "resumes an automatic pump reload when an empty weapon is reselected" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.collect('2')
    game.hunter.ammo[2] = 1
    game.fire.should be_true
    game.hunter.reload_left.should eq(Hollow::GUNS[2].reload_time)
    game.gun = 0
    game.tick(1.0)
    game.ammo[2].should eq(0)
    game.gun = 2
    game.tick(0.56)
    game.ammo[2].should eq(1)
    game.fire.should be_true
    game.ammo[2].should eq(0)
    game.hunter.reload_left.should eq(Hollow::GUNS[2].reload_time)
  end

  it "uses the ward against damage and consumes the heart to heal" do
    g = Hollow::Game.new(701_i64)
    g.hurt(40)
    g.collect('h')
    g.health.should eq(95)
    g.collect('u')
    g.hurt(20)
    g.health.should eq(95)
    601.times { g.tick(0.02) }
    g.hurt(1000)
    g.state.should eq(:lost)
  end

  it "lets the hunter complete the rite through ordinary movement and combat" do
    g = Hollow::Game.new(701_i64)
    18000.times { break if {:won, :lost}.includes?(g.state); g.pilot(1.0/60); g.tick(1.0/60) }
    g.state.should eq(:won)
    g.kills.should be > Hollow::Game::BOSS_KILLS
    g.boss.not_nil!.hp.should eq(0)
    g.bell_rings.should be > 0
  end
end

describe Hollow::Actor do
  it "lets the hunter sidestep a committed wolf lunge" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    m = Hollow::Actor.new('w', 4.5, 5.5)
    g.actors << m
    g.tick(0.02)
    m.attack.should be > 0
    g.move(0, 1, 1.2/4.2)
    45.times { g.tick(1.0/60) }
    g.health.should eq(100)
    m.x.should be < 3.0
  end

  it "fires a dodgeable marrow bolt which damages the hunter on arrival" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.actors << Hollow::Actor.new('s', 4.5, 5.5)
    g.tick(0.01)
    g.bolts.size.should eq(1)
    g.health.should eq(100)
    50.times { g.tick(0.01) }
    g.health.should eq(92)
  end

  it "restores a wounded cantor on contact" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    m = Hollow::Actor.new('v', 2.1, 5.5)
    m.hp = 30
    g.actors << m
    g.tick(0.01)
    m.hp.should eq(36)
    g.health.should eq(91)
  end

  it "closes in for a bite when a column interrupts the cantor's flank" do
    g = Hollow::Game.new(7408145313325075756_i64)
    g.actors.clear
    g.move(1.0, 0.0, 2.0 / 4.2)
    cantor = Hollow::Actor.new('v', g.x + 3.2, g.y)
    cantor.timer = 0.35
    g.actors << cantor
    240.times do
      g.tick(1.0 / 60)
      break if g.health < 100
    end
    g.source.should eq('v')
  end

  it "telegraphs a wolf lunge before closing the gap" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    m = Hollow::Actor.new('w', 4.5, 5.5)
    g.actors << m
    g.tick(0.02)
    m.attack.should be > 0
    g.tick(0.12)
    m.x.should eq(4.5)
    22.times { g.tick(0.02) }
    m.x.should be < 3.0
    g.health.should eq(85)
  end

  it "gives bold archers follow-up shots and cautious archers a longer reset" do
    [0.8, 1.3].each_with_index do |aggression, index|
      g = Hollow::Game.new(701_i64)
      g.actors.clear
      archer = Hollow::Actor.new('s', 5.5, 5.5, aggression: aggression)
      g.actors << archer
      40.times { g.tick(0.02) }
      archer.shots.should eq(index + 1)
    end
  end

  it "allows a veil to pursue through an obstructing pillar" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    m = Hollow::Actor.new('g', 4.5, 3.5)
    g.actors << m
    g.visible?(g.x, g.y, m.x, m.y).should be_false
    before = Math.hypot(m.x - g.x, m.y - g.y)
    60.times { g.tick(0.016) }
    Math.hypot(m.x - g.x, m.y - g.y).should be < before - 0.6
  end

  it "stops hitscan at masonry and damages multiple targets in a volley" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    blocked = Hollow::Actor.new('s', 4.5, 3.5)
    g.actors << blocked
    g.angle = Math.atan2(-2.0, 3.0)
    g.fire
    blocked.hp.should eq(42)
    20.times { g.tick(0.01) }
    left = Hollow::Actor.new('w', 4.1, 5.12)
    right = Hollow::Actor.new('w', 4.1, 5.88)
    g.actors.concat([left, right])
    g.angle = 0.0
    g.collect('3')
    g.gun = 3
    g.fire
    left.hp.should be < 82
    right.hp.should be < 82
  end
end

describe "impact effects" do
  it "places a missed round at the near wall and expires the spark" do
    g = Hollow::Game.new(701_i64)
    g.angle = Math::PI
    g.fire
    spark = g.impacts.first
    spark.x.should be_close(1.0, 0.04)
    spark.blood.should be_false
    60.times { g.tick(0.02) }
    g.impacts.should be_empty
  end

  it "bursts a slain monster into airborne fragments" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    target = Hollow::Actor.new('v', 2.5, 5.5)
    target.hp = 10
    g.actors << target
    g.fire
    g.kills.should eq(1)
    g.impacts.count(&.blood).should be >= 16
  end
end

describe "new expeditions" do
  it "denies unavailable guns" do
    g = Hollow::Game.new(701_i64)
    g.gun = 3
    g.gun.should eq(0)
  end

  it "varies terrain and distributes weapons among walkable districts" do
    layouts = Set(Array(Hollow::Cell)).new
    8.times do
      g = Hollow::Game.new
      layouts << g.open_cells
      g.items.values.sort.select { |c| "123".includes?(c) }.should eq(['1', '2', '3'])
      g.items.each_key { |p| g.route(p).should_not be_empty }
    end
    layouts.size.should be > 1
  end
end

describe "prop cover" do
  it "blocks a shot through the solid organ and allows one along its empty tile edge" do
    {0.0, -0.43}.each do |offset|
      g = Hollow::Game.new(701_i64)
      g.actors.clear
      organ = g.level.props.find! { |prop| prop.name == "organ" }
      y = organ.y + offset
      g.move(1, 0, (organ.x - 1.0 - g.x) / 4.2)
      g.move(0, y - g.y, (y - g.y).abs / 4.2)
      target = Hollow::Actor.new('s', organ.x + 1.0, y)
      g.actors << target
      g.y.should be_close(y, 0.001)
      g.x.should be_close(organ.x - 1.0, 0.001)
      g.visible?(g.x, g.y, target.x, target.y).should eq(offset != 0)
      g.fire
      target.hp.should eq(offset.zero? ? 42 : 29)
      g.fits?(organ.x, organ.y, 0.0).should be_false
      g.fits?(organ.x, organ.y - 0.48, 0.0).should be_true
    end
  end

  it "hits the exposed side of an enemy whose center is behind a prop" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    organ = g.level.props.find! { |prop| prop.name == "organ" }
    g.move(1, 0, (organ.x - 2.0 - g.x) / 4.2)
    y = organ.y - 0.43
    g.move(0, y - g.y, (y - g.y).abs / 4.2)
    target = Hollow::Actor.new('s', organ.x + 1.4, organ.y - 0.08)
    g.actors << target

    g.visible?(g.x, g.y, target.x, target.y).should be_false
    g.fire.should be_true
    target.hp.should eq(29)
  end
end

describe "timed enemies" do
  it "spawns on schedule, independent of kills, while keeping enemies already alive" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.actors << Hollow::Actor.new('s', g.x + 1.0, g.y, hp: 1)
    g.fire.should be_true
    g.kills.should eq(1)
    g.tick(Hollow::Game::SPAWN_INTERVAL - 0.01)
    g.actors.count { |a| a.hp > 0 }.should eq(0)
    g.tick(0.02)
    first = g.actors.last
    first.hp.should be > 0
    g.tick(Hollow::Game::SPAWN_INTERVAL)
    g.actors.count { |a| a.hp > 0 }.should eq(2)
    g.kills.should eq(1)
  end

  it "spawns closer as the hunter lingers and backs off after they leave the area" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    distances = Array.new(4) do
      game.tick(Hollow::Game::SPAWN_INTERVAL)
      newcomer = game.actors.last
      distance = Math.hypot(newcomer.x - game.x, newcomer.y - game.y)
      game.actors.pop # destroys the entity, so read it first
      distance
    end
    distances.first.should be >= 6
    distances.last.should be < distances.first - 1.5
    distances.last.should be >= 2.35
    game.move(1.0, 0.0, 7.0 / 4.2)
    game.tick(Hollow::Game::SPAWN_INTERVAL)
    newcomer = game.actors.last
    Math.hypot(newcomer.x - game.x, newcomer.y - game.y).should be >= 6
    game.actors.clear
    game.move(-1.0, 0.0, 7.0 / 4.2)
    game.tick(Hollow::Game::SPAWN_INTERVAL)
    newcomer = game.actors.last
    Math.hypot(newcomer.x - game.x, newcomer.y - game.y).should be < 5.5
  end
end

describe "vertical fire" do
  it "hits an enemy uphill on the abbey stairs when looking up" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0 / 4.2)
    target = Hollow::Actor.new('s', 4.5, 1.5)
    target.z = g.level.base(4, 1)
    g.actors << target
    g.fire
    target.hp.should eq(42)

    g.tick(0.18)
    g.pitch = Math.atan2(target.z + 0.6 - g.z - Hollow::Game::EYE_HEIGHT, target.x - g.x)
    g.fire
    target.hp.should eq(29)
  end

  it "hits a lower target when looking down from a stair tread" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    g.move(0, -1, 4.0 / 4.2)
    g.move(1, 0, 3.0 / 4.2)
    g.z.should be_close(1.08, 0.0001)
    target = Hollow::Actor.new('s', 1.5, 1.5)
    g.actors << target
    g.angle = Math::PI
    g.pitch = Math.atan2(-g.z, g.x - target.x)
    g.fire
    target.hp.should eq(29)
  end
end

describe "ghost reveal" do
  it "fades into view before reaching melee range" do
    ghost = Hollow::Actor.new('g', 5.0, 5.0)
    ghost.opacity_at(8.5, 5.0, 0.0).should eq(0)
    ghost.opacity_at(8.0, 5.0, 0.0).should be > 0
    middle = ghost.opacity_at(7.0, 5.0, 0.0)
    middle.should be > 0
    middle.should be < 1
    ghost.opacity_at(5.8, 5.0, 0.0).should eq(1)
    ghost.hp = 0
    ghost.opacity_at(8.0, 5.0, 0.0).should eq(1)
  end
end

describe "vampire flanking" do
  it "takes a faster route that puts a pillar between itself and the hunter" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    cantor = Hollow::Actor.new('v', 5.5, 5.5)
    game.actors << cantor
    game.tick(1.0 / 60)
    cover = cantor.flank_goal.not_nil!
    game.visible?(game.x, game.y, cover[0] + 0.5, cover[1] + 0.5).should be_false
    34.times { game.tick(1.0 / 60) }
    cantor.stride.should be > 1.6
    passed_cover = false
    300.times do
      game.tick(1.0 / 60)
      passed_cover ||= !game.visible?(game.x, game.y, cantor.x, cantor.y)
      break if game.health < 100
    end
    passed_cover.should be_true
    game.source.should eq('v')
  end

  it "circles a facing hunter before committing to a bite" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    m = Hollow::Actor.new('v', g.x + 3.0, g.y)
    g.actors << m
    110.times { g.tick(1.0 / 60) }
    (m.y - g.y).abs.should be > 1.6
    g.health.should eq(100)
  end
end

describe "zombies" do
  it "starts in the graveyard and can turn up in a reinforcement wave" do
    game = Hollow::Game.new(701_i64)
    game.actors.any? { |actor| actor.kind == 'z' && game.level.district_at(actor.x, actor.y) == :yard }.should be_true
    kinds = Set(Char).new
    30.times do
      game.actors.clear
      game.tick(Hollow::Game::SPAWN_INTERVAL)
      kinds.concat(game.actors.map(&.kind))
    end
    kinds.should contain('z')
  end

  it "reacts slowly, shambles forward and can be run past through the aisle" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    start = game.x + 3.2
    zombie = Hollow::Actor.new('z', start, game.y)
    game.actors << zombie
    60.times { game.tick(1.0 / 60) }
    zombie.x.should eq(start)
    60.times { game.tick(1.0 / 60) }
    (start - zombie.x).should be > 0.1
    (start - zombie.x).should be < 0.65
    zombie.pose.should start_with("zombie_step")
    60.times do
      game.move(1.0, 0.0, 1.0 / 60)
      game.tick(1.0 / 60)
    end
    game.x.should be > zombie.x + 1.0
    game.health.should eq(100)
  end

  it "telegraphs a single heavy hit when the hunter stays within reach" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    zombie = Hollow::Actor.new('z', game.x + 0.78, game.y)
    game.actors << zombie
    85.times { game.tick(1.0 / 60) }
    zombie.pose.should eq("zombie_ready")
    game.health.should eq(100)
    40.times { game.tick(1.0 / 60) }
    game.health.should eq(100)
    14.times { game.tick(1.0 / 60) }
    zombie.pose.should eq("zombie_strike")
    game.health.should eq(68)
    game.source.should eq('z')
    20.times { game.tick(1.0 / 60) }
    game.health.should eq(68)
  end
end
