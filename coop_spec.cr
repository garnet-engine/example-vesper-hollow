require "./spec_helper"

describe "local hunting party" do
  it "shares one clock while keeping loadouts, reloads and casualties independent" do
    g = Hollow::Game.new(701_i64, [0, 1, 2, 3])
    g.actors.clear
    g.hunters.map(&.gun).should eq([0, 1, 2, 3])
    g.as_hunter(g.hunters[2]) do
      2.times do
        g.fire.should be_true
        g.tick(0.66)
      end
      g.reload.should be_true
      g.tick(0.56)
      g.ammo[2].should eq(3)
      g.fire.should be_true
      g.hurt(100)
    end
    g.health.should eq(100)
    g.state.should eq(:playing)
    g.clock.should be_close(1.88, 0.0001)
    g.hunters[2].x, g.hunters[2].y = g.x + 0.25, g.y
    g.interact
    g.hunters[2].health.should eq(35)
  end
end

describe "party combat" do
  it "applies each class volley and reloads indefinitely without pickups" do
    [13, 33, 66, 100].each_with_index do |damage, slot|
      game = Hollow::Game.new(701_i64, [slot])
      game.actors.clear
      enemy = Hollow::Actor.new('w', game.x + 0.75, game.y, hp: 150)
      game.actors << enemy
      game.fire.should be_true
      enemy.hp.should eq(150 - damage)
      4.times do
        game.actors.clear
        game.hunter.ammo[slot] = 0
        game.reload.should be_true
        game.fire.should be_false
        game.tick(Hollow::GUNS[slot].reload_time * Hollow::GUNS[slot].capacity + 0.01)
        game.ammo[slot].should eq(Hollow::GUNS[slot].capacity)
      end
    end
  end

  it "awards the same pickup once and freezes the shared clock after a wipe" do
    game = Hollow::Game.new(701_i64, [0, 0])
    game.hunters.each { |hunter| hunter.health = 60 }
    game.items[{1, 5}] = 'h'
    game.tick(0.02)
    game.hunters.map(&.health).should eq([95, 60])
    game.hunters.each { |p| game.as_hunter(p) { game.hurt(100) } }
    game.state.should eq(:lost)
    game.tick(1.0)
    game.clock.should eq(0.02)
    game.tally.damage.should eq(155)
  end
end

describe "shared enemies" do
  it "ticks an enemy once and lets a surviving teammate finish the boss" do
    game = Hollow::Game.new(701_i64, [0, 1])
    game.actors.clear
    player = game.hunters.last
    boss = Hollow::Boss.new(Hollow::Boss::PROFILES.first, player.x + 0.8, player.y, game.level.district_at(player.x, player.y))
    survivor = Hollow::Actor.new('w', 3.5, 8.5)
    game.actors.concat([boss, survivor])
    boss.hp = 30
    game.tick(0.05)
    boss.phase.should eq(0.05)
    game.hurt(100)
    game.state.should eq(:playing)
    game.as_hunter(player) do
      game.fire.should be_true
    end
    game.state.should eq(:banishing)
    game.kills.should eq(1)
    game.actors.all? { |actor| actor.hp.zero? && actor.banished }.should be_true
    game.bolts.should be_empty
    game.tick(1.0)
    game.state.should eq(:banishing)
    game.banishment_elapsed.should eq(1.0)
    game.tick(Hollow::Game::BANISHMENT_DURATION)
    game.state.should eq(:won)
    game.clock.should eq(0.05)
  end
end

describe "party encounter size" do
  it "adds four starting monsters per extra hunter and sends one reinforcement per standing hunter" do
    (1..4).each do |count|
      game = Hollow::Game.new(701_i64, (0...count).to_a)
      game.actors.size.should eq(9 + 4 * (count - 1))
      game.actors.map { |actor| {actor.x, actor.y, actor.z} }.to_set.size.should eq(game.actors.size)
      game.actors.clear
      game.tick(Hollow::Game::SPAWN_INTERVAL)
      game.actors.size.should eq(count)
      game.hunters.each do |hunter|
        game.actors.all? { |actor| Math.hypot(Math.hypot(actor.x - hunter.x, actor.y - hunter.y), actor.z - hunter.z) >= 2.35 }.should be_true
      end
    end

    game = Hollow::Game.new(701_i64, [0, 1, 2, 3])
    game.actors.clear
    game.hunters.last.health = 0
    game.tick(Hollow::Game::SPAWN_INTERVAL)
    game.actors.size.should eq(3)
  end
end

describe "pickup recovery" do
  it "lets an injured teammate claim the heart and restores it at the same spot after forty seconds" do
    game = Hollow::Game.new(701_i64, [0, 1])
    game.actors.clear
    cell = game.items.key_for('h').not_nil!
    x, y = cell
    healthy, injured = game.hunters
    game.hunters.each do |hunter|
      hunter.x, hunter.y, hunter.z = x + 0.5, y + 0.5, game.level.surface_height(x, y)
    end
    injured.health = 60
    game.tick(0.02)
    game.hunters.map(&.health).should eq([100, 95])
    game.items.has_key?(cell).should be_false
    injured.x, injured.y = 1.5, 5.5
    game.tick(39.99)
    game.items.has_key?(cell).should be_false
    game.tick(0.02)
    game.items[cell].should eq('h')
    healthy.health = 45
    game.tick(0.02)
    healthy.health.should eq(80)
    game.items.has_key?(cell).should be_false
  end

  it "restocks a weapon for another hunter and replenishes wards on their own timer" do
    game = Hollow::Game.new(701_i64, [1, 0])
    game.actors.clear
    first, second = game.hunters
    gun_cell = game.items.key_for('1').not_nil!
    ward_cell = game.items.key_for('u').not_nil!
    first.x, first.y = gun_cell[0] + 0.5, gun_cell[1] + 0.5
    second.x, second.y = first.x, first.y
    first.ammo[1] = 1
    game.tick(0.02)
    game.items.has_key?(gun_cell).should be_false
    first.ammo[1].should eq(1)
    second.owned[1].should be_true

    second.x, second.y = ward_cell[0] + 0.5, ward_cell[1] + 0.5
    game.tick(0.02)
    second.ward.should eq(9.0)
    game.items.has_key?(ward_cell).should be_false
    second.x, second.y = first.x, first.y
    game.tick(30.0)
    game.items[gun_cell].should eq('1')
    game.items.has_key?(ward_cell).should be_false
    game.tick(25.0)
    game.items[ward_cell].should eq('u')
  end
end

describe "shared field information" do
  it "shares discoveries made by another player and tracks supplies while they replenish" do
    game = Hollow::Game.new(701_i64, [0, 1])
    game.actors.clear
    cell = game.level.loot.key_for('h').not_nil!
    x, y = cell
    game.discovered?(x, y, 0).should be_false
    other = game.hunters.last
    other.x, other.y = x + 0.5, y + 0.5
    other.health = 50
    game.as_hunter(other) { game.move(1.0, 0.0, 0.005) }
    game.discovered?(x, y, 0).should be_true
    game.pickup_readiness(cell).should eq(1.0)
    game.tick(0.02)
    game.pickup_readiness(cell).should eq(0.0)
    game.tick(20.0)
    game.pickup_readiness(cell).should be_close(0.5, 0.001)
    game.discovered?(x, y, 0).should be_true
  end

  it "places ally gunfire at the shooter and emits creatures' idle sounds at their positions" do
    game = Hollow::Game.new(701_i64, [0, 1])
    game.actors.clear
    sounds = heard(game, Hollow::EffectSound)
    voices = heard(game, Hollow::CreatureSound)
    other = game.hunters.last
    game.as_hunter(other) { game.fire.should be_true }
    shot = sounds.find! { |event| event.kind == :magnum }
    {shot.x, shot.y, shot.z}.should eq({other.x, other.y, other.z + Hollow::Game::EYE_HEIGHT})

    zombie = Hollow::Actor.new('z', 4.5, 5.5)
    game.actors << zombie
    90.times { game.tick(1.0 / 60) }
    call = voices.find! { |event| event.call && event.kind == 'z' }
    {call.x, call.y}.should eq({4.5, 5.5})
  end
end
