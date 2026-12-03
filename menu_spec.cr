require "spec"
require "./view"
require "./menu"

describe Hollow::Menu do
  it "limits mode selection to the left list and previews whichever row is highlighted" do
    menu = Hollow::Menu.new
    menu.show(:modes)
    descriptions = [] of String
    Hollow::Mode.values.each do |mode|
      menu.entries[menu.selected].should eq(mode.label)
      descriptions << menu.mode_description.not_nil!
      menu.move(1)
    end
    descriptions.uniq.size.should eq(Hollow::Mode.values.size)
    menu.mode_description.should be_nil
    menu.point(Hollow::Menu::LEFT + 12, menu.top + 2*Hollow::Menu::ROW + 5).should be_true
    menu.selected.should eq(2)
    menu.mode_description.should eq(descriptions[2])
    menu.point(Hollow::Menu::LEFT + 230, menu.top + 5).should be_false
    menu.selected.should eq(2)
  end

  it "returns from settings to the screen that opened them" do
    menu = Hollow::Menu.new
    menu.move(1)
    menu.confirm.should eq(:settings)
    menu.screen.should eq(:settings)
    menu.back.should eq(:none)
    menu.screen.should eq(:title)
    menu.show(:pause)
    menu.move(1)
    menu.confirm.should eq(:settings)
    menu.back.should eq(:none)
    menu.screen.should eq(:pause)
    menu.back.should eq(:resume)
  end

  it "switches tabs by key or click and resets row selection within a tab" do
    menu = Hollow::Menu.new
    menu.move(1)
    menu.confirm
    menu.setting_key.should eq(:filter)
    menu.move(4)
    menu.setting_key.should eq(:fullscreen)
    menu.step_tab(1)
    menu.setting_key.should eq(:master)
    menu.step_tab(1)
    menu.setting_key.should eq(:sensitivity)
    menu.point(Hollow::Menu::LEFT + 15, Hollow::Menu::TAB_TOP + 5).should be_false
    menu.setting_key.should eq(:filter)
  end

  it "offers all modes with random or custom hexadecimal seeds" do
    menu = Hollow::Menu.new
    Hollow::Mode.values.each_with_index do |mode, i|
      menu.show(:title)
      menu.confirm.should eq(:none)
      menu.screen.should eq(:modes)
      menu.move(i)
      menu.confirm.should eq(:none)
      menu.mode.should eq(mode)
      menu.confirm.should eq(:start_random)
      menu.move(1)
      menu.confirm.should eq(:none)
      menu.screen.should eq(:seed)
      menu.start_seed.should eq(:none)
      "0xffffFFFFFFFFFFFA".each_char { |char| menu.type_seed(char) }
      menu.seed_text.should eq("FFFFFFFFFFFFFFFA")
      menu.clear_seed_digit
      menu.type_seed('d')
      menu.type_seed('g')
      menu.start_seed.should eq(:start_custom)
      menu.custom_seed.should eq(-3_i64)
    end
  end

  it "supports every hex key and the editing actions by pointing or navigating" do
    menu = Hollow::Menu.new
    menu.show(:seed)
    left, top, row = Hollow::Menu::LEFT, menu.top, Hollow::Menu::ROW
    width = Hollow::Menu::WIDTH // 4
    menu.point(left + 3*width + 10, top + 3*row + 5).should be_true
    menu.confirm.should eq(:none)
    menu.seed_text.should eq("F")
    menu.move_seed_horizontal(-1)
    menu.confirm.should eq(:none)
    menu.seed_text.should eq("FE")
    menu.move(1)
    menu.confirm.should eq(:none)
    menu.seed_text.should eq("F")
    menu.move_seed_horizontal(-1)
    menu.confirm.should eq(:none)
    menu.seed_text.should be_empty
    menu.type_seed('A')
    menu.point(left + 3*width + 10, top + 4*row + 5).should be_true
    menu.confirm.should eq(:start_custom)
    menu.custom_seed.should eq(10_i64)
  end

  it "offers the same seed, a fresh seed, or the title after either outcome" do
    menu = Hollow::Menu.new
    {:score, :death}.each do |screen|
      menu.show(screen)
      menu.confirm.should eq(:retry_seed)
      menu.move(1)
      menu.confirm.should eq(:retry_random)
      menu.move(1)
      menu.confirm.should eq(:title)
    end
  end
end

describe Hollow::Settings do
  it "preserves graphics and sound selections across a reload" do
    # A path, not an open File.tempfile: Windows refuses to rename the
    # atomic save over a file that is still open.
    path = File.tempname("vesper-settings")
    settings = Hollow::Settings.new
    settings.adjust(:filter, 1)
    settings.adjust(:music, -1)
    settings.adjust(:sensitivity, 1)
    settings.adjust(:invert_y, 1)
    settings.adjust(:shake, -1)
    settings.adjust(:fullscreen, 1)
    settings.resolution = {1280, 720}
    settings.save(path)
    loaded = Hollow::Settings.load(path)
    loaded.smooth.should be_true
    loaded.music.should eq(90)
    loaded.resolution.should eq({1280, 720})
    loaded.fullscreen.should be_true
    loaded.sensitivity.should eq(110)
    loaded.invert_y.should be_true
    loaded.shake.should be_false
    File.write(path, %({"brightness": 120, "music": 60}))
    legacy = Hollow::Settings.load(path)
    legacy.brightness.should eq(120)
    legacy.music.should eq(60)
    legacy.resolution.should eq({960, 540})
    legacy.fullscreen.should be_false
    File.write(path, "bad json")
    Hollow::Settings.load(path).music.should eq(100)
  ensure
    File.delete?(path) if path
  end
end

describe "expedition score and epilogue" do
  it "counts actual cumulative damage through healing and excludes blocked damage" do
    game = Hollow::Game.new(701_i64)
    game.actors.clear
    game.hurt(25)
    game.collect('h')
    game.health.should eq(100)
    game.collect('u')
    game.hurt(8).should be_false
    game.actors << Hollow::Actor.new('s', game.x + 1, game.y, hp: 1)
    game.fire.should be_true
    game.tick(2.5)
    tally = game.tally
    tally.kills.should eq(1)
    tally.damage.should eq(25)
    tally.seconds.should eq(2.5)
    tally.total.should eq(0)
    tally.kill_points.should eq(60)
  end

  it "rewards a quick kill and keeps farming after the boss appears from raising the score" do
    limit = 13
    direct = Hollow::Tally.new(13, 25, 80.0, true, limit)
    quick_kill = Hollow::Tally.new(14, 25, 81.5, true, limit)
    farmed = Hollow::Tally.new(26, 25, 95.0, true, limit)
    more_damage = Hollow::Tally.new(14, 30, 81.5, true, limit)
    (quick_kill.kill_points - direct.kill_points).should eq(60)
    quick_kill.total.should be > direct.total
    farmed.kill_points.should eq(quick_kill.kill_points)
    farmed.total.should be < direct.total
    more_damage.total.should be < quick_kill.total
  end

  it "plays three closing shots without advancing the simulation" do
    game = Hollow::Game.new(701_i64)
    reel = Hollow::Outro.new(game)
    reel.caption.should eq("")
    camera = reel.camera
    reel.advance(1.25)
    reel.camera.should_not eq(camera)
    reel.caption.should_not be_empty
    reel.advance(20.0)
    reel.index.should eq(2)
    reel.finished?.should be_true
    game.clock.should eq(0.0)
  end
end
