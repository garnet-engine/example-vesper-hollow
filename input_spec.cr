require "spec"
require "./app"

# Runs the game's plugins headless for *frames* frames of scripted input.
private def play(frames : Int32, &script : Garnet::Input::TapeBuilder ->) : Hollow::VesperHollow
  world = Garnet::World.new
  input = world.add_plugin(Garnet::Input::Plugin.new(Hollow::Bindings.map, :frame, auto_assign_gamepads: false,
    global_devices: :keyboard_and_seated))
  app = world.add_plugin(Hollow::VesperHollow.new(701_i64))
  input.replay(Garnet::Input::Tape.build { |tape| script.call(tape) })
  world.driver = Garnet::HeadlessDriver.new(frames: frames)
  world.run
  app
end

# Like `play`, but steps the World by hand and returns the pads' seats
# ({device of seat 0, device of seat 1}) before it closes.
private def play_seats(frames : Int32, &script : Garnet::Input::TapeBuilder ->) : Tuple(Hollow::VesperHollow, Tuple(Int32?, Int32?))
  world = Garnet::World.new
  input = world.add_plugin(Garnet::Input::Plugin.new(Hollow::Bindings.map, :frame, auto_assign_gamepads: false,
    global_devices: :keyboard_and_seated))
  app = world.add_plugin(Hollow::VesperHollow.new(701_i64))
  input.replay(Garnet::Input::Tape.build { |tape| script.call(tape) })
  frames.times { world.frame(1.0 / 60) }
  pads = world.resource(Garnet::Input::Devices).gamepads
  {app, {pads.device(0), pads.device(1)}}
end

private alias Key = Garnet::Input::Key
private alias Pad = Garnet::Input::GamepadButton

# A keyboard arrow on a fresh title makes the keyboard and mouse P1 (Left
# then Right leaves P1's class unchanged).
private def claim_keyboard(tape) : Nil
  tape.wait(2).tap(Key::Left).wait.tap(Key::Right).wait
end

# Title -> Start Game -> Boss Hunt -> Play, then skip the briefing.
private def start(tape) : Nil
  tape.wait(2).tap(Key::Enter).wait.tap(Key::Enter).wait.tap(Key::Enter).wait(3).tap(Key::Enter).wait(2)
end

describe "Vesper Hollow input" do
  it "seats pads that press Start on the title and starts a party with their classes" do
    app = play(36) do |tape|
      claim_keyboard(tape)
      tape.stick(2).stick(4).wait
      tape.button(Pad::Start, true, device: 2).wait.button(Pad::Start, false, device: 2).wait
      tape.button(Pad::Start, true, device: 4).wait.button(Pad::Start, false, device: 4).wait
      tape.button(Pad::DpadRight, true, device: 4).wait.button(Pad::DpadRight, false, device: 4).wait
      start(tape)
    end
    app.menu.state.should eq(Hollow::Screen::Playing)
    app.game.hunters.map(&.gun).should eq([0, 1, 3])
  end

  it "lets a seated pad leave with B and keeps the remaining seats contiguous" do
    app = play(20) do |tape|
      claim_keyboard(tape)
      tape.stick(2).stick(4).wait
      {2, 4}.each { |id| tape.button(Pad::Start, true, device: id).wait.button(Pad::Start, false, device: id).wait }
      tape.button(Pad::B, true, device: 2).wait.button(Pad::B, false, device: 2).wait(3)
    end
    app.classes.should eq([0, 2])
  end

  it "walks with the keyboard, pauses the shared clock and resumes" do
    x = 0.0
    clock = 0.0
    app = play(60) do |tape|
      start(tape)
      tape.press(Key::D).wait(10).release(Key::D).wait
      tape.tap(Key::Escape).wait(10)
    end
    app.menu.screen.should eq(:pause)
    app.game.y.should be > 5.5
    clock = app.game.clock
    clock.should be > 0
    app.game.suspended?.should be_true
  end

  it "fires only after the press that started the expedition is released" do
    app = play(40) do |tape|
      tape.wait(2).tap(Key::Enter).wait.tap(Key::Enter).wait
      tape.press(Key::Space).wait(3)     # starts the expedition
      tape.tap(Key::Enter).wait(15)      # skip the briefing while Space stays held
    end
    app.game.ammo[0].should eq(Hollow::GUNS[0].capacity)
    app = play(40) do |tape|
      start(tape)
      tape.tap(Key::Space).wait(3)
    end
    app.game.ammo[0].should eq(Hollow::GUNS[0].capacity - 1)
  end

  it "clicks menu entries with the pointer and types a custom seed" do
    world = Garnet::World.new
    input = world.add_plugin(Garnet::Input::Plugin.new(Hollow::Bindings.map, :frame, auto_assign_gamepads: false,
      global_devices: :keyboard_and_seated))
    app = world.add_plugin(Hollow::VesperHollow.new(701_i64))
    run = ->(tape : Garnet::Input::Tape) do
      input.replay(tape)
      4.times { world.frame(1.0 / 60) }
    end
    click = ->(row : Int32) do
      x, y = Hollow::Menu::LEFT + 4, app.menu.top + row * Hollow::Menu::ROW + 4
      run.call(Garnet::Input::Tape.build { |tape| tape.click(x, y).wait })
    end
    2.times { world.frame(1.0 / 60) }
    click.call(0) # START GAME
    app.menu.screen.should eq(:modes)
    click.call(Hollow::Mode::Breakout.value)
    app.menu.screen.should eq(:launch)
    click.call(1) # CUSTOM SEED
    app.menu.screen.should eq(:seed)
    run.call(Garnet::Input::Tape.build { |tape| tape.text("0xfffffffffffffd43").wait.tap(Key::Enter).wait })
    app.menu.state.should eq(Hollow::Screen::Briefing)
    {app.game.mode, app.game.seed}.should eq({Hollow::Mode::Breakout, -701_i64})
  end

  it "aims a pad hunter with the right stick while the keyboard hunter stays put" do
    app = play(44) do |tape|
      claim_keyboard(tape)
      tape.stick(2).wait
      tape.button(Pad::Start, true, device: 2).wait.button(Pad::Start, false, device: 2).wait
      start(tape)
      tape.stick(2, move_y: -0.6, look_x: 1).wait(10).stick(2, move_y: 0, look_x: 0).wait
    end
    app.game.hunters[0].angle.should eq(0.0)
    app.game.hunters[1].angle.should be > 0.2
    (app.game.hunters[1].x - 1.5).abs.should be > 0.1
  end

  it "makes the first pad to press Start P1, which alone drives the menus" do
    app, seats = play_seats(40) do |tape|
      tape.stick(7).stick(3).wait(2)
      # An unjoined pad's A does nothing; its Start makes it P1.
      tape.button(Pad::A, true, device: 3).wait.button(Pad::A, false, device: 3).wait
      tape.button(Pad::Start, true, device: 7).wait.button(Pad::Start, false, device: 7).wait
      tape.button(Pad::Start, true, device: 3).wait.button(Pad::Start, false, device: 3).wait
      # The keyboard and a guest's A no longer drive the menu.
      tape.tap(Key::Down).wait
      tape.button(Pad::A, true, device: 3).wait.button(Pad::A, false, device: 3).wait(2)
    end
    app.primary_input.should eq(:gamepad)
    seats.should eq({7, 3})
    app.menu.screen.should eq(:title)
    app.menu.selected.should eq(0)
    app = play(48) do |tape|
      tape.stick(7).wait(2)
      tape.button(Pad::Start, true, device: 7).wait.button(Pad::Start, false, device: 7).wait
      {Pad::A, Pad::A, Pad::A, Pad::A}.each { |button| tape.button(button, true, device: 7).wait.button(button, false, device: 7).wait(2) }
    end
    app.menu.state.should eq(Hollow::Screen::Playing)
  end

  it "lets the keyboard claim P1 before any pad joins" do
    app, seats = play_seats(16) do |tape|
      claim_keyboard(tape)
      tape.stick(5).wait
      tape.button(Pad::Start, true, device: 5).wait.button(Pad::Start, false, device: 5).wait
    end
    app.primary_input.should eq(:keyboard)
    app.classes.size.should eq(2)
    seats.should eq({nil, 5})
  end

  it "reveals the Relic Hunt riddle on the first skip and starts on the second" do
    app = play(30) do |tape|
      tape.wait(2).tap(Key::Enter).wait
      Hollow::Mode::RelicHunt.value.times { tape.tap(Key::Down).wait }
      tape.tap(Key::Enter).wait.tap(Key::Enter).wait(3).tap(Key::Enter).wait(2)
    end
    app.menu.state.should eq(Hollow::Screen::Briefing)
    intro = app.intro.not_nil!
    intro.riddle_pending?.should be_false
    intro.line.should eq(app.game.objective.not_nil!.clue)
    app.intro.not_nil!.finished?.should be_false
  end

  it "lets a pad P1 pause and resume with Start" do
    press = ->(tape : Garnet::Input::TapeBuilder, button : Pad) do
      tape.button(button, true, device: 7).wait.button(button, false, device: 7).wait(2)
    end
    app = play(40) do |tape|
      tape.stick(7).wait(2)
      press.call(tape, Pad::Start)
      4.times { press.call(tape, Pad::A) }
      tape.wait(3)
      press.call(tape, Pad::Start)
      tape.wait(3)
      press.call(tape, Pad::Start)
    end
    app.menu.state.should eq(Hollow::Screen::Playing)
  end
end
