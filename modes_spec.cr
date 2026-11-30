require "./spec_helper"

private def approach(game, site, hunter = game.hunter)
  hunter.x, hunter.y, hunter.z = site.x + 0.5, site.y + 0.5, site.floor
end

describe "expedition modes" do
  it "shares each active consecration circle when a hunter reaches its floor" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::Consecration)
    objective = game.objective.not_nil!
    first, scout = game.hunters
    site = objective.sites.first
    objective.active_sites.should eq(objective.sites)
    objective.map_sites.should be_empty
    objective.guidance(game, first).should be_nil

    approach(game, site, scout)
    scout.z += Hollow::Level::UPPER
    objective.survey(game)
    objective.map_sites.should be_empty

    approach(game, site, scout)
    game.actors.clear
    game.tick(0.05)
    objective.map_sites.should eq([site])
    objective.guidance(game, first).should eq(site)
    objective.guidance(game, scout).should be_nil

    approach(game, objective.sites[1], first)
    objective.survey(game)
    objective.map_sites.should eq(objective.sites)
  end

  it "sets one distinct circle per hunter for every party size" do
    (1..4).each do |count|
      game = Hollow::Game.new(701_i64, (0...count).to_a, mode: Hollow::Mode::Consecration)
      game.objective.not_nil!.sites.uniq.size.should eq(count)
    end
  end

  it "charges only while every circle has its own standing hunter and no monsters" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::Consecration)
    sounds = heard(game, Hollow::EffectSound)
    game.actors.clear
    objective = game.objective.not_nil!
    first, second = objective.sites.values_at(0, 1)
    ally = game.hunters.last
    approach(game, first)
    approach(game, first, ally)
    game.tick(1.0)
    objective.progress.should eq(0.0)
    approach(game, second, ally)
    game.tick(1.0)
    foe = Hollow::Actor.new('s', game.x + 0.45, game.y)
    foe.z = game.z
    foe.stagger_until = 100
    game.actors << foe
    game.tick(1.0)
    objective.progress.should eq(1.0)
    game.as_hunter(ally) { game.hurt(100) }
    game.tick(1.0)
    objective.progress.should eq(1.0)
    ally.health = 35
    approach(game, first, ally)
    game.tick(1.0)
    objective.progress.should eq(1.0)
    game.actors.clear
    approach(game, second, ally)
    game.tick(6.1)
    game.state.should eq(:banishing)
    sounds.count(&.kind.==(:banishment)).should eq(1)
    game.boss.should be_nil
  end

  it "lets a teammate recover the relic after its carrier falls and extract it" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::RelicHunt)
    sounds = heard(game, Hollow::EffectSound)
    game.actors.clear
    objective = game.objective.not_nil!
    objective.clue.should_not be_empty
    objective.prompt(game).should be_nil
    approach(game, objective.item.not_nil!)
    game.tick(0.05)
    objective.carrier.should eq(game.hunters.first)
    objective.prompt(game).should eq("CARRY THE RELIC TO THE ENTRANCE")
    game.hurt(100)
    game.tick(0.05)
    objective.carrier.should be_nil
    objective.prompt(game).should eq("RECOVER THE DROPPED RELIC")
    teammate = game.hunters.last
    approach(game, objective.item.not_nil!, teammate)
    game.tick(0.05)
    objective.carrier.should eq(teammate)
    approach(game, objective.sites.first, teammate)
    game.tick(0.05)
    game.state.should eq(:banishing)
    sounds.count(&.kind.==(:banishment)).should eq(1)
    game.tick(Hollow::Game::BANISHMENT_DURATION)
    game.state.should eq(:won)
  end

  it "posts more relic guards for a larger party and blocks a rush through the defenders" do
    [1, 4].each do |count|
      game = Hollow::Game.new(701_i64, (0...count).to_a, mode: Hollow::Mode::RelicHunt)
      objective = game.objective.not_nil!
      site = objective.item.not_nil!
      nearby = game.actors.select(&.guards_relic?)
      nearby.size.should eq(count + 2)
      nearby.all? { |actor| site.contains?(actor.x, actor.y, actor.z, 5.5) }.should be_true
      nearby.map(&.alerted).should eq(Array.new(count + 2, false))
      game.actors.each { |actor| actor.stagger_until = 10.0 }
      approach(game, site)
      game.tick(0.05)
      objective.carrier.should be_nil
      objective.prompt(game).should eq("CLEAR THE RELIC GUARDS")

      nearby.each { |actor| actor.hp = 0 }
      game.tick(0.05)
      objective.carrier.should eq(game.hunter)
    end
  end

  it "uses a distinct riddle for each landmark that can hide the relic" do
    landmarks = {"organ" => "IVORY TEETH", "mausoleum" => "GUESTS", "fireplace" => "ASH",
                 "well" => "ROPE", "shrine" => "LONE FLAME", "altar" => "TWIN FLAMES"}
    seen = Set(String).new
    64.times do |seed|
      game = Hollow::Game.new(seed.to_i64, mode: Hollow::Mode::RelicHunt)
      objective = game.objective.not_nil!
      game.actors.count(&.guards_relic?).should eq(3)
      match = landmarks.find { |_, clue| objective.clue.includes?(clue) }
      match.should_not be_nil
      landmark = match.not_nil![0]
      prop = game.level.props.find! { |candidate| candidate.name == landmark }
      site = objective.item.not_nil!
      Math.hypot(site.center_x - prop.x, site.center_y - prop.y).should be <= 2.6
      objective.clue.should_not contain(landmark.upcase)
      seen << landmark
    end
    seen.should eq(landmarks.keys.to_set)
  end

  it "lets the party pass, drop and recover the lantern through checkpoints" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::LanternRelay)
    game.actors.clear
    objective = game.objective.not_nil!
    first, second = game.hunters
    game.interact
    objective.carrier.should eq(first)
    approach(game, Hollow::ObjectiveSite.new(1, 5, 0.0), second)
    game.interact
    objective.carrier.should eq(second)
    first.x = 6.5
    game.as_hunter(second) { game.interact }
    objective.carrier.should be_nil
    game.tick(0.01)
    objective.carrier.should be_nil
    game.as_hunter(second) { game.interact }
    objective.carrier.should eq(second)
    objective.sites.each do |site|
      approach(game, site, second)
      game.tick(0.01)
    end
    game.state.should eq(:banishing)
    game.tick(Hollow::Game::BANISHMENT_DURATION)
    game.state.should eq(:won)
  end

  it "slows and disarms the bearer until they hand the lantern to a teammate" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::LanternRelay)
    game.actors.clear
    bearer, escort = game.hunters
    bearer.owned[1] = true
    bearer.ammo[1] = Hollow::GUNS[1].capacity
    game.interact
    game.move(1.0, 0.0, 0.2)
    (bearer.x - 1.5).should be_close(0.588, 0.01)
    game.fire.should be_false
    game.ammo[0].should eq(Hollow::GUNS[0].capacity)
    game.gun = 1
    game.gun.should eq(0)
    game.cycle_weapon(1)
    game.gun.should eq(0)

    escort.x, escort.y = bearer.x + 0.9, bearer.y
    game.interact
    game.objective.not_nil!.carrier.should eq(escort)
    game.cycle_weapon(1)
    game.gun.should eq(1)
    game.fire.should be_true
    game.as_hunter(escort) { game.fire }.should be_false
  end

  it "burns creatures only inside the lantern light even after the carrier drops it" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::LanternRelay)
    game.interact
    near = Hollow::Actor.new('w', 3.5, 5.5)
    far = Hollow::Actor.new('w', 6.5, 5.5)
    upper = Hollow::Actor.new('w', 3.5, 5.5)
    upper.z = Hollow::Level::UPPER
    game.actors.clear
    game.actors.concat([near, far, upper])
    game.actors.each { |actor| actor.stagger_until = 10.0 }
    game.tick(0.31)
    near.hp.should be < 82
    far.hp.should eq(82)
    upper.hp.should eq(82)

    game.interact
    game.objective.not_nil!.carrier.should be_nil
    previous_hp = near.hp
    game.tick(0.31)
    near.hp.should be < previous_hp
  end

  it "hunts an exposed escort but turns on the bearer when they are left alone" do
    game = Hollow::Game.new(701_i64, [0, 1, 2], mode: Hollow::Mode::LanternRelay)
    game.interact
    _, escort, exposed = game.hunters
    escort.x, escort.y = 2.1, 5.5
    exposed.x, exposed.y = 5.5, 5.5
    wolf = Hollow::Actor.new('w', 3.5, 5.5)
    game.actors.clear
    game.actors << wolf
    game.tick(0.02)
    wolf.lunge_x.should be > 0

    escort.x = 5.8
    lone_wolf = Hollow::Actor.new('w', 3.5, 5.5)
    game.actors.clear
    game.actors << lone_wolf
    game.tick(0.02)
    lone_wolf.lunge_x.should be < 0
  end

  it "lets a wolf strike the carrier, then withdraws it from the burning light" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::LanternRelay)
    game.interact
    wolf = Hollow::Actor.new('w', 3.5, 5.5)
    game.actors.clear
    game.actors << wolf
    20.times do
      game.tick(0.025)
      break if game.health < 100
    end
    game.health.should be < 100
    strike_x = wolf.x
    12.times { game.tick(0.025) }
    wolf.x.should be > strike_x + 0.3
  end

  it "gives shambling zombies enough time to close on an unescorted bearer" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::LanternRelay)
    game.interact
    zombie = Hollow::Actor.new('z', 4.8, 5.5)
    game.actors.clear
    game.actors << zombie
    280.times do
      game.tick(0.025)
      break if game.source == 'z'
    end
    game.source.should eq('z')
    zombie.hp.should be > 0
  end

  it "guides the party to the uncarried lantern before using the discovered checkpoint" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::LanternRelay)
    objective = game.objective.not_nil!
    carrier, scout = game.hunters
    objective.guidance(game, scout).should eq(objective.item.not_nil!)
    game.interact
    objective.carrier.should eq(carrier)
    objective.guidance(game, carrier).should be_nil

    checkpoint = objective.sites.first
    approach(game, checkpoint, scout)
    game.actors.clear
    game.tick(0.05)
    objective.guidance(game, carrier).should eq(checkpoint)
    game.move(1.0, 0.0, 0.25)
    game.interact
    dropped = objective.item.not_nil!
    dropped.should_not eq(checkpoint)
    objective.guidance(game, scout).should eq(dropped)
    game.interact
    objective.guidance(game, carrier).should eq(checkpoint)
  end

  it "lets the party use separate exits while the roaming hunter survives gunfire" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::Breakout)
    objective = game.objective.not_nil!
    pursuer = game.actors.find! { |actor| actor.pursuer? }
    game.actors.each { |actor| game.actors.delete(actor) unless actor == pursuer }
    pursuer.x, pursuer.y = game.x + 1.2, game.y
    health = pursuer.hp
    game.fire.should be_true
    pursuer.hp.should eq(health)
    game.actors.clear
    approach(game, objective.sites.first)
    game.tick(0.1)
    objective.map_sites.should eq([objective.sites.first])
    objective.guidance(game, game.hunters.last).should eq(objective.sites.first)
    game.state.should eq(:playing)
    approach(game, objective.sites.last, game.hunters.last)
    game.tick(0.1)
    game.state.should eq(:banishing)
    objective.map_sites.should eq(objective.sites)
    game.tick(Hollow::Game::BANISHMENT_DURATION)
    game.state.should eq(:won)
  end

  it "keeps Breakout running until every hunter is revived and at an exit" do
    game = Hollow::Game.new(701_i64, [0, 1, 2], mode: Hollow::Mode::Breakout)
    game.actors.clear
    objective = game.objective.not_nil!
    first, second, downed = game.hunters
    game.as_hunter(downed) { game.hurt(100) }
    approach(game, objective.sites.first, first)
    approach(game, objective.sites.last, second)
    game.tick(0.05)
    game.state.should eq(:playing)

    approach(game, objective.sites.first, downed)
    game.tick(0.05)
    game.state.should eq(:playing)
    game.interact
    downed.health.should eq(35)
    game.tick(0.05)
    game.state.should eq(:banishing)
    game.tick(Hollow::Game::BANISHMENT_DURATION)
    game.state.should eq(:won)
  end

  it "wins at dawn wherever the remaining hunter is standing" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::Dawn)
    sounds = heard(game, Hollow::EffectSound)
    cries = heard(game, Hollow::CreatureSound)
    game.actors.clear
    game.as_hunter(game.hunters.last) { game.hurt(100) }
    start = {game.x, game.y, game.z}
    objective = game.objective.not_nil!
    game.tick(104.5)
    game.state.should eq(:playing)
    game.actors.clear
    creatures = [Hollow::Actor.new('w', game.x + 1.0, game.y), Hollow::Actor.new('g', game.x + 2.0, game.y)]
    creatures.each { |actor| actor.stagger_until = 110.0 }
    corpse = Hollow::Actor.new('s', game.x + 1.5, game.y, hp: 0)
    game.actors.concat(creatures)
    game.actors << corpse
    sounds.clear
    cries.clear
    game.tick(0.6)
    game.state.should eq(:banishing)
    game.clock.should eq(105.0)
    creatures.each do |actor|
      actor.hp.should eq(0)
      actor.banished.should be_true
    end
    corpse.banished.should be_false
    game.kills.should eq(0)
    sounds.count(&.kind.==(:banishment)).should eq(1)
    cries.map(&.kind).should contain('w')
    cries.map(&.kind).should contain('g')
    game.tick(1.0)
    game.banishment_elapsed.should eq(1.0)
    game.state.should eq(:banishing)
    game.tick(Hollow::Game::BANISHMENT_DURATION - 1.0)
    game.clock.should eq(105.0)
    sounds.count(&.kind.==(:banishment)).should eq(1)
    game.actors.none?(&.banished).should be_true
    game.actors.should contain(corpse)
    game.state.should eq(:won)
    {game.x, game.y, game.z}.should eq(start)
    objective.sites.should be_empty
    objective.map_sites.should be_empty
    objective.guidance(game, game.hunter).should be_nil
  end

  it "loses when every hunter goes down before dawn" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::Dawn)
    game.actors.clear
    game.tick(104.5)
    game.hurt(100)
    game.tick(0.5)
    game.state.should eq(:lost)
  end
end

describe "seeded objectives" do
  it "repeats objective locations and puts them on reachable surfaces" do
    seeds = (0_i64...24_i64).to_a + [Int64::MIN, Int64::MAX, -701_i64]
    seeds.each do |seed|
      Hollow::Mode.values.reject(&.boss_hunt?).each do |mode|
        game = Hollow::Game.new(seed, mode: mode)
        objective = game.objective.not_nil!
        replay = Hollow::Game.new(seed, mode: mode).objective.not_nil!
        objective.sites.should eq(replay.sites)
        objective.item.should eq(replay.item)
        start = {game.x.to_i, game.y.to_i, game.z}
        points = objective.sites.dup
        objective.item.try { |item| points << item }
        points.each do |site|
          route = game.path(start, {site.x, site.y, site.floor})
          {seed, mode, site, route.empty?}.should eq({seed, mode, site, false})
        end
      end
    end
  end
end
