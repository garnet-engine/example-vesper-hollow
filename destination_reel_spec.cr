require "spec"
require "./destination_reel"

describe Hollow::DestinationReel do
  it "previews every consecration site at the start without marking them or advancing the game" do
    game = Hollow::Game.new(701_i64, [0, 1, 2, 3], mode: Hollow::Mode::Consecration)
    objective = game.objective.not_nil!
    shown = Set(Hollow::ObjectiveSite).new
    reel = Hollow::DestinationReel.prepare(game, shown).not_nil!
    objective.sites.each do |site|
      reel.site.should eq(site)
      reel.advance(Hollow::DestinationReel::SHOT_SECONDS)
    end
    reel.finished?.should be_true
    game.clock.should eq(0.0)
    objective.map_sites.should be_empty
    Hollow::DestinationReel.prepare(game, shown).should be_nil
  end

  it "frames both Breakout exits with a separate moving shot" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::Breakout)
    shown = Set(Hollow::ObjectiveSite).new
    reel = Hollow::DestinationReel.prepare(game, shown).not_nil!
    sites = game.objective.not_nil!.sites
    sites.each do |site|
      reel.site.should eq(site)
      before = reel.camera
      reel.advance(Hollow::DestinationReel::SHOT_SECONDS / 2)
      camera = reel.camera
      camera.should_not eq(before)
      game.level.obstruction(camera.x, camera.y, camera.eye,
        site.center_x - camera.x, site.center_y - camera.y, site.floor + 0.35 - camera.eye, 1.0).should be_nil
      reel.advance(Hollow::DestinationReel::SHOT_SECONDS / 2)
    end
    reel.finished?.should be_true
  end

  it "previews the next checkpoint when the lantern carrier advances" do
    game = Hollow::Game.new(701_i64, [0, 1], mode: Hollow::Mode::LanternRelay)
    objective = game.objective.not_nil!
    shown = Set(Hollow::ObjectiveSite).new
    scout = game.hunters.last
    site = Hollow::DestinationReel.prepare(game, shown).not_nil!.site
    game.interact
    scout.x, scout.y, scout.z = site.center_x, site.center_y, site.floor
    game.actors.clear
    game.tick(0.05)
    objective.map_sites.should eq([site])
    objective.guidance(game, game.hunter).should eq(site)
    game.hunter.x, game.hunter.y, game.hunter.z = site.center_x, site.center_y, site.floor
    game.tick(0.05)
    Hollow::DestinationReel.prepare(game, shown).not_nil!.site.should eq(objective.sites[1])
    objective.map_sites.should be_empty
  end

  it "reveals the return entrance after the relic is found" do
    shown = Set(Hollow::ObjectiveSite).new
    hunt = Hollow::Game.new(701_i64, mode: Hollow::Mode::RelicHunt)
    Hollow::DestinationReel.prepare(hunt, shown).should be_nil
    objective = hunt.objective.not_nil!
    relic = objective.item.not_nil!
    hunt.hunter.x, hunt.hunter.y, hunt.hunter.z = relic.center_x, relic.center_y, relic.floor
    hunt.actors.clear
    hunt.tick(0.05)
    Hollow::DestinationReel.prepare(hunt, shown).not_nil!.site.should eq(objective.sites.first)
    objective.map_sites.should eq(objective.sites)
  end

  it "keeps a Dawn expedition free of destination reveals" do
    shown = Set(Hollow::ObjectiveSite).new
    dawn = Hollow::Game.new(701_i64, mode: Hollow::Mode::Dawn)
    Hollow::DestinationReel.prepare(dawn, shown).should be_nil
    dawn.actors.clear
    dawn.tick(75.0)
    Hollow::DestinationReel.prepare(dawn, shown).should be_nil
    dawn.objective.not_nil!.map_sites.should be_empty
  end
end
