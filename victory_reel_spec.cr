require "spec"
require "./view"
require "./victory_reel"

describe Hollow::VictoryReel do
  it "shows the sunrise outdoors and frames a real creature if the survivors are indoors" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::Dawn)
    game.actors.clear
    wolf = Hollow::Actor.new('w', 4.5, 5.5)
    wolf.stagger_until = 110.0
    game.actors << wolf
    game.tick(105.0)
    reel = Hollow::VictoryReel.new(game)
    camera = reel.camera(0.0)
    game.level.ceiling(camera.x.to_i, camera.y.to_i).should eq(Hollow::Level::OPEN_AIR)
    reel.camera(1.5).should eq(camera)
    reel.camera(2.0).should_not eq(camera)

    view = Hollow::View.new
    view.draw_banishment(game, reel)
    view.pixels.each_slice(4).count { |pixel| pixel[0] == 255 && pixel[1] > 238 && pixel[2] == 180 }.should eq(0)
    game.tick(1.8)
    view.draw_banishment(game, reel)
    sun_pixels = view.pixels.each_slice(4).count { |pixel| pixel[0] == 255 && pixel[1] > 238 && pixel[2] == 180 }
    sun_pixels.should be > 0
    sun_pixels.should be < 195 # Only a sliver of the 12-pixel-radius disk crests the skyline.

    game.tick(0.2)
    view.draw_banishment(game, reel)
    trembling = view.pixels.dup
    game.tick(0.08)
    view.draw_banishment(game, reel)
    view.pixels.should_not eq(trembling)
    with_creature = view.pixels.dup
    # `Departed` takes the wolf out of the expedition's creatures.
    wolf.entity << Hollow::Departed.new
    view.draw_banishment(game, reel)
    view.pixels.should_not eq(with_creature)

    wolf.entity.delete(Hollow::Departed)
    game.tick(1.11)
    view.draw_banishment(game, reel)
    cleared = view.pixels.dup
    wolf.entity << Hollow::Departed.new
    view.draw_banishment(game, reel)
    view.pixels.should eq(cleared)
  end

  it "holds the sun at the skyline while dawn continues to brighten" do
    game = Hollow::Game.new(701_i64, mode: Hollow::Mode::Dawn)
    game.actors.clear
    game.tick(104.5)
    game.actors.clear
    game.tick(0.5)
    reel = Hollow::VictoryReel.new(game)
    view = Hollow::View.new
    game.tick(2.5)
    view.draw_banishment(game, reel)
    early_light = reel.light(game.banishment_elapsed)
    sun_at_crest = view.pixels.each_slice(4).count { |pixel| pixel[0] == 255 && pixel[1] > 238 && pixel[2] == 180 }
    sun_at_crest.should be > 0
    sun_at_crest.should be < 195

    game.tick(0.75)
    view.draw_banishment(game, reel)
    reel.light(game.banishment_elapsed).should be > early_light
    view.pixels.each_slice(4).count { |pixel| pixel[0] == 255 && pixel[1] > 238 && pixel[2] == 180 }.should eq(sun_at_crest)
  end
end
