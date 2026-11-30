require "spec"
require "./view"

describe Hollow::View do
  it "adds the shared chart marker and rotates the pointer for the hunter who is still away" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::Consecration)
    game.actors.clear
    site = game.objective.not_nil!.sites.first
    game.hunter.angle = Math.atan2(site.center_y - game.y, site.center_x - game.x)
    scout = game.hunters[1]
    view = Hollow::View.new
    open_circle = Bytes[0x9b, 0xe8, 0xcf]
    held_circle = Bytes[0xff, 0xdb, 0x8a]
    centre = Hollow::View::W // 2
    x = Hollow::View::CHART_LEFT + site.x * Hollow::View::CHART_SCALE + 1
    y = Hollow::View::CHART_TOP + site.y * Hollow::View::CHART_SCALE + 1
    marker = (Hollow::View::W * y + x) * 4
    view.draw(game, false, true, chart_story: site.story)
    view.pixels[marker, 3].should_not eq(open_circle)
    view.pixels[marker, 3].should_not eq(held_circle)

    scout.x, scout.y, scout.z = site.center_x, site.center_y, site.floor
    game.tick(0.05)
    2.times do
      view.draw(game)
      camera = Hollow::Camera.new(game.x, game.y, game.z + Hollow::Game::EYE_HEIGHT, game.angle, game.pitch)
      pixels = {} of Tuple(Int32, Int32) => Int32
      Hollow::WaypointMarker.draw(camera, site, centre, 14) { |px, py, ink| pixels[{px, py}] = ink }
      pixels.should_not be_empty
      pixels.each do |(px, py), ink|
        offset = (Hollow::View::W * py + px) * 4
        view.pixels[offset, 3].should eq(Bytes[(ink >> 16).to_u8, ((ink >> 8) & 255).to_u8, (ink & 255).to_u8])
      end
      game.hunter.angle -= Math::PI / 2
    end
    view.draw(game, false, true, chart_story: site.story)
    view.pixels[marker, 3].should eq(held_circle)
    game.as_hunter(scout) { view.draw(game) }
    view.pixels[(Hollow::View::W * 14 + centre) * 4, 3].should_not eq(Bytes[0xc2, 0xf6, 0xdd])
  end

  it "publishes one fixed player segment per seat separately from the world" do
    game = Hollow::Game.new(701_i64, [0, 1, 2])
    world = Hollow::View.new(240, 222, embedded_hud: false)
    world.draw(game)
    world.pixels.size.should eq(240 * 222 * 4)
    footer = Hollow::View.new(Hollow::PlayLayout::FOOTER_WIDTH, Hollow::PlayLayout::FOOTER_HEIGHT, embedded_hud: false)
    footer.draw_status(game)
    before = footer.pixels.dup
    game.hunters[1].health = 20
    footer.draw_status(game)
    segment = Hollow::PlayLayout::FOOTER_WIDTH // 4
    changes = (0...4).map do |seat|
      (0...Hollow::PlayLayout::FOOTER_HEIGHT).any? do |y|
        offset = (y * Hollow::PlayLayout::FOOTER_WIDTH + seat * segment) * 4
        before[offset, segment * 4] != footer.pixels[offset, segment * 4]
      end
    end
    changes.should eq([false, true, false, false])
  end

  it "renders vertical aim in the second hunter's view independently of the first" do
    game = Hollow::Game.new(701_i64, [0, 1])
    view = Hollow::View.new
    view.draw(game)
    first = view.pixels.dup
    game.as_hunter(game.hunters[1]) do
      view.draw(game)
      second = view.pixels.dup
      game.pitch = 0.35
      view.draw(game)
      view.pixels.should_not eq(second)
    end
    view.draw(game)
    view.pixels.should eq(first)
  end

  it "renders the title, combat HUD and chart into distinct opaque frames" do
    g = Hollow::Game.new
    view = Hollow::View.new
    view.draw(g, true)
    title = view.pixels.dup
    view.draw(g)
    hud = view.pixels.dup
    view.draw(g, false, true)
    title.should_not eq(hud)
    hud.should_not eq(view.pixels)
    (Hollow::View::W*Hollow::View::H).times { |i| view.pixels[4*i + 3].should eq(255) }
  end
end

describe "oil lantern" do
  it "renders at the bright crest of the flame" do
    g = Hollow::Game.new(701_i64)
    g.move(1, 0, 4.0/4.2)
    g.angle = -Math::PI/2
    g.tick(0.087)
    Hollow::View.new.draw(g)
  end
end

describe "relay lantern" do
  it "lights the nearby floor from its carrier and moves the light with them" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::LanternRelay)
    game.interact
    view = Hollow::View.new
    view.draw(game)
    lit = view.illumination(game, 3.5, 5.5, 0.0, :abbey)
    outside = view.illumination(game, 6.5, 5.5, 0.0, :abbey)

    game.hunter.x = 6.5
    view.draw(game)
    view.illumination(game, 6.5, 5.5, 0.0, :abbey).should be > outside + 0.25
    view.illumination(game, 3.5, 5.5, 0.0, :abbey).should be < lit
  end
end

describe "creature animation" do
  it "holds idle feet still and changes the gait only as a creature covers ground" do
    g = Hollow::Game.new(701_i64)
    g.actors.clear
    wolf = Hollow::Actor.new('w', g.x + 5, g.y)
    g.actors << wolf
    wolf.pose.should eq("wolf")
    g.tick(0.02)
    wolf.pose.should start_with("wolf_step")
    45.times { g.tick(0.02) }
    wolf.pose.should_not eq("wolf")
    wolf.hp = 0
    wolf.pose.should eq("remains")
  end
end

describe "exploration chart" do
  it "reveals up to three tiles away and keeps the discovery with the chart closed" do
    game = Hollow::Game.new(701_i64)
    view = Hollow::View.new
    ink = Bytes[0x19, 0x15, 0x20]
    hunter = Bytes[0x91, 0xee, 0xe4]
    view.draw(game, false, true)
    chart_pixel(view, 1, 5).should eq(hunter)
    chart_pixel(view, 4, 5).should_not eq(ink)
    chart_pixel(view, 5, 5).should eq(ink)

    game.move(1, 0, 4.0 / 4.2)
    view.draw(game, false, true)
    (1..8).each { |x| chart_pixel(view, x, 5).should_not eq(ink) }
    chart_pixel(view, 5, 5).should eq(hunter)
    chart_pixel(view, 9, 5).should eq(ink)
    fresh = Hollow::Game.new(701_i64)
    view.draw(fresh, false, true)
    chart_pixel(view, 5, 5).should eq(ink)
  end

  it "charts a visible pillar while leaving the tiles behind it in fog" do
    game = Hollow::Game.new(701_i64)
    game.move(1, 0, 1.0 / 4.2)
    game.discovered?(3, 4, 0).should be_true
    game.discovered?(4, 3, 0).should be_false
  end

  it "keeps overlapping floors and unreached bells hidden separately" do
    game = Hollow::Game.new(701_i64)
    view = Hollow::View.new
    ink = Bytes[0x19, 0x15, 0x20]
    bell = game.level.bells.find! { |x, y| x < 13 && y < 13 }
    game.move(1, 0, (bell[0] - 1) / 4.2)
    game.move(0, -1, 3.0 / 4.2)
    game.z.should eq(0.0)
    view.draw(game, false, true)
    chart_pixel(view, *bell).should eq(Bytes[0x91, 0xee, 0xe4])

    game.move(0, 1, 3.0 / 4.2)
    game.move(-1, 0, (bell[0] - 1) / 4.2)
    game.move(0, -1, 4.0 / 4.2)
    game.move(1, 0, 7.0 / 4.2)
    game.z.should eq(2.0)
    view.draw(game, false, true)
    chart_pixel(view, *bell).should eq(Bytes[0xe4, 0xb5, 0x78])
    chart_pixel(view, 1, 5).should eq(ink)

    view.draw(game, false, true, chart_story: 0)
    chart_pixel(view, *bell).should_not eq(Bytes[0xe4, 0xb5, 0x78])
    chart_pixel(view, 8, 1).should_not eq(Bytes[0x91, 0xee, 0xe4])
    view.draw(game, false, true, chart_story: 2)
    chart_pixel(view, *bell).should eq(ink)
  end

  it "marks the ascending flight below and its descent on the landing above" do
    game = Hollow::Game.new(701_i64)
    game.move(0, -1, 4.0 / 4.2)
    game.move(1, 0, 7.0 / 4.2)
    game.level.stair_directions(2, 1, 0).should eq({true, false})
    game.level.stair_directions(7, 1, 1).should eq({false, true})
    view = Hollow::View.new
    view.draw(game, false, true, chart_story: 0)
    chart_pixel(view, 2, 1).should eq(Bytes[0xf3, 0xac, 0x66])
    view.draw(game, false, true, chart_story: 1)
    chart_pixel(view, 7, 1).should eq(Bytes[0xf3, 0xac, 0x66])
  end
end

private def chart_pixel(view : Hollow::View, x, y)
  scale, left, top = Hollow::View::CHART_SCALE, Hollow::View::CHART_LEFT, Hollow::View::CHART_TOP
  view.pixels[((top + y * scale + 1) * Hollow::View::W + left + x * scale + 1) * 4, 3]
end

describe "quest HUD" do
  it "shows the ring prompt beside a ready bell and the cooldown after it rings" do
    game = Hollow::Game.new(701_i64)
    view = Hollow::View.new
    game.actors.clear
    bell = game.level.bells.first
    route = game.path({1, 5, 0.0}, {bell[0], bell[1], 2.0})
    route.each_cons_pair do |from, to|
      game.move(to[0] - from[0], to[1] - from[1], 1.0 / 4.2)
    end
    game.bell_at_hand.should eq(bell)
    view.draw(game)
    before = view.pixels.dup
    game.ring_bell.should be_true
    view.draw(game)
    view.pixels.should_not eq(before)
    game.bell_swing_age(bell).should eq(0.0)
  end
end

describe "expedition intro" do
  it "types each objective and ends without advancing the campaign" do
    game = Hollow::Game.new(701_i64)
    intro = Hollow::Intro.new(game)
    start = intro.camera
    intro.caption.should eq("")
    original = game.actors.map { |m| {m.x, m.y, m.hp} }
    intro.advance(1.0)
    intro.caption.should eq(intro.line[0, Hollow::Intro::LETTERS_PER_SECOND])
    intro.camera.should_not eq(start)
    intro.advance(Hollow::Intro::SHOT_SECONDS - 1.0)
    intro.index.should eq(1)
    intro.caption.should eq("")
    intro.advance(20.0)
    intro.finished?.should be_true
    game.clock.should eq(0)
    game.bell_rings.should eq(0)
    game.actors.map { |m| {m.x, m.y, m.hp} }.should eq(original)
  end

  it "keeps the relic riddle visible at the end of the intro until the player begins" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::RelicHunt)
    intro = Hollow::Intro.new(game)
    riddle = game.objective.not_nil!.clue
    intro.line.should_not eq(riddle)
    intro.advance(Hollow::Intro::SHOT_SECONDS * 2)
    intro.line.should eq(riddle)
    intro.advance(30.0)
    intro.caption.should eq(riddle)
    intro.finished?.should be_false
    intro.reveal_riddle.should be_false

    skipped = Hollow::Intro.new(game)
    skipped.reveal_riddle.should be_true
    skipped.caption.should eq(riddle)
    skipped.reveal_riddle.should be_false
    game.clock.should eq(0)
  end

  it "uses three districts with clear camera paths and actual patrol motion" do
    variants = Set(Array(Symbol)).new
    24.times do |seed|
      game = Hollow::Game.new(seed.to_i64)
      intro = Hollow::Intro.new(game)
      districts = [] of Symbol
      3.times do
        districts << intro.district
        patrol = intro.actors.first
        start = {patrol.x, patrol.y}
        6.times do
          pose = intro.camera
          game.blocked?(pose.x, pose.y, pose.eye).should be_false
          target = intro.actors.first
          game.level.obstruction(pose.x, pose.y, pose.eye, target.x - pose.x, target.y - pose.y,
            target.visual_base + 0.64 - pose.eye, 1.0).should be_nil
          intro.advance(Hollow::Intro::SHOT_SECONDS / 6)
        end
        {patrol.x, patrol.y}.should_not eq(start)
      end
      districts.uniq.size.should eq(3)
      variants << districts
    end
    variants.size.should be > 10
  end
end

describe "enemy visibility" do
  it "leaves the frame unchanged for a distant ghost and draws it nearby" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    view = Hollow::View.new
    view.draw(game)
    empty = view.pixels.dup
    ghost = Hollow::Actor.new('g', game.x + 3.7, game.y)
    game.actors << ghost
    view.draw(game)
    view.pixels.should eq(empty)
    ghost.x = game.x + 3.0
    view.draw(game)
    view.pixels.should_not eq(empty)
  end

  it "draws the shaft, point and fletching of an arrow travelling across the view" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.bolts << Hollow::Bolt.new(game.x + 2.8, game.y, 0.0, 3.6, 0.85)
    view = Hollow::View.new
    view.draw(game)
    colors = view.pixels.each_slice(4).map { |rgb| (rgb[0].to_i << 16) | (rgb[1].to_i << 8) | rgb[2] }.to_set
    [0xc39863, 0xd6d7d4, 0xc6b3d7].each { |color| colors.should contain(color) }
  end
end

describe "stained glass" do
  it "maps an entire arch upright within each story without wrapping across its middle" do
    {0.0, 2.0, 4.0}.each do |floor|
      rows = (1..19).map { |part| Hollow::View.wall_texture_row(floor + part * 0.1) }
      rows.should eq(rows.sort.reverse)
      rows.first.should be > 88
      rows.last.should be < 7
    end
  end
end

describe "reload animation" do
  it "moves the gun view during a reload and restores it on completion" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.hunter.ammo[0] = 1
    view = Hollow::View.new
    world_size = Hollow::View::HUD_TOP * Hollow::View::W * 4
    view.draw(game)
    resting = view.pixels[0, world_size].dup
    game.fire.should be_true
    game.hunter.recoil = 0.0
    game.impacts.clear
    game.hunter.reload_left = Hollow::GUNS[0].reload_time / 2
    view.draw(game)
    view.pixels[0, world_size].should_not eq(resting)
    game.hunter.reload_left = 0.0
    view.draw(game)
    view.pixels[0, world_size].should eq(resting)
  end
end

describe "boss health" do
  it "shows the active boss health from outside its district" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    Hollow::Game::BOSS_KILLS.times do
      game.actors << Hollow::Actor.new('s', game.x + 1.0, game.y, hp: 1)
      game.fire.should be_true
      game.tick(0.181)
    end
    game.tick(Hollow::Game::BOSS_REVEAL_DURATION)
    boss = game.boss.not_nil!
    game.level.district_at(game.x, game.y).should_not eq(boss.district)
    view = Hollow::View.new
    sample = ((Hollow::View::HUD_TOP - 9) * Hollow::View::W + 370) * 4
    view.draw(game)
    view.pixels[sample, 3].should eq(Bytes[0xd0, 0x66, 0x4f])
    boss.hp = boss.hp // 2
    view.draw(game)
    view.pixels[sample, 3].should eq(Bytes[0x59, 0x34, 0x3e])
  end
end
