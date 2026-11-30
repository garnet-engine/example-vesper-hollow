require "garnet-engine"
require "garnet-storage"
require "./view"
require "./destination_reel"
require "./victory_reel"
require "./play_layout"

module Hollow

  # A local party seat: an `Garnet::Input::Player` plus its starting class. Seats
  # outlive expeditions; seat *n* drives hunter *n* + 1.
  struct PartySeat < Garnet::Component
    getter class_id : Int32

    def initialize(@class_id : Int32)
    end
  end

  # Emitted when a setting is adjusted through the menu; `Shell` and `Soundscape`
  # consume it in their own systems without cross-plugin callbacks.
  record SettingAdjusted, key : Symbol, direction : Int32

  # Emitted when gameplay engages or releases pointer capture.
  record CursorLockChanged, captured : Bool

  # World resource holding active cinematics, party-lobby state, and trigger gates.
  class Session
    property intro : Intro? = nil
    property outro : Outro? = nil
    property epilogue_camera : Camera? = nil
    # The shared preview of newly active destinations (`Screen::Destination`).
    property destination : DestinationReel? = nil
    # Frames the banishment that opens every victory.
    property victory_reel : VictoryReel? = nil
    # `:keyboard` or `:gamepad` once P1 has chosen; `nil` on a fresh title.
    property primary_input : Symbol? = nil
    getter shown_destinations = Set(ObjectiveSite).new
    getter fire_gates = Array(Garnet::Input::ReleaseGate).new(4) { Garnet::Input::ReleaseGate.new }
    property cursor_captured : Bool? = nil
    property? started = false
  end

  # World resource bridging the software raycaster (`hollow.panes`) and the
  # desktop presentation plugin (`Shell`: `hollow.layout` / `hollow.present`).
  class RenderSurface
    getter view = View.new
    # Status bar under the play panes, shared by the party.
    getter footer = View.new(PlayLayout::FOOTER_WIDTH, PlayLayout::FOOTER_HEIGHT, embedded_hud: false)
    # Gameplay pane size in pixels (set by `Shell` from `PlayLayout`).
    property play_size : Tuple(Int32, Int32) = {View::W, View::H}
    # Window size reported on the resolution setting.
    property output_size : Tuple(Int32, Int32)? = nil
    # Whether this frame drew gameplay panes with the shared footer.
    property? playing_panes = false
    # The pixels of each pane drawn this frame, for `Shell`.
    getter panes = [] of Bytes
    property pane_count = 1
    # Draws the chart over the hunter's view (scripted captures).
    property force_chart = false
    # When false, `#draw_panes` keeps the last frame's pixels.
    property? drawing = true

    @play_view : View?
    @menu_left = 0_f32
    @menu_top = 0_f32
    @menu_fit = 1_f32

    def set_menu_rect(left : Float32, top : Float32, fit : Float32) : Nil
      @menu_left = left
      @menu_top = top
      @menu_fit = fit > 0 ? fit : 1_f32
    end

    # Maps a pointer position in logical units to the 480 x 270 menu canvas.
    def menu_point(x : Float32, y : Float32) : Tuple(Int32, Int32)
      {((x - @menu_left) / @menu_fit).floor.to_i, ((y - @menu_top) / @menu_fit).floor.to_i}
    end

    def play_view : View
      width, height = @play_size
      view = @play_view
      return view if view && view.width == width && view.height == height
      @play_view = View.new(width, height, embedded_hud: false)
    end

    def store_pane(index : Int32, pixels : Bytes) : Nil
      pane = @panes[index]?
      unless pane && pane.size == pixels.size
        pane = Bytes.new(pixels.size)
        index < @panes.size ? (@panes[index] = pane) : (@panes << pane)
      end
      pane.copy_from(pixels)
    end
  end

  # The game's actions. Keyboard and mouse feed seat 0; each seat's pad
  # feeds its own `ActionState`; the global `Garnet::Input::Actions` drives menus.
  module Bindings
    private alias Key = Garnet::Input::Key
    private alias Pad = Garnet::Input::GamepadButton
    private alias Source = Garnet::Input::ActionMap::Source

    def self.map : Garnet::Input::ActionMap
      map = Garnet::Input::ActionMap.new
      mouse = Garnet::Input::Control.new(:mouse_button, Garnet::Input::MouseButton::Left.value, Garnet::Input::ANY_DEVICE)
      # Gameplay. Vertical axes point up (forward and aim up are positive).
      map.axis(:strafe, negative: [Key::A.control], positive: [Key::D.control], analog: [Source.new(Garnet::Input.axis(:move_x))])
      map.axis(:forward, negative: [Key::S.control], positive: [Key::W.control], analog: [Source.new(Garnet::Input.axis(:move_y))])
      map.axis(:yaw, negative: [Key::Left.control], positive: [Key::Right.control], analog: [Source.new(Garnet::Input.axis(:look_x))])
      map.axis(:pitch, negative: [Key::Down.control], positive: [Key::Up.control], analog: [Source.new(Garnet::Input.axis(:look_y))])
      map.axis(:trigger, analog: [Source.new(Garnet::Input.axis(:right_trigger))])
      map.button(:fire, [Key::Space.control, mouse])
      map.button(:jump, [Key::J.control, Garnet::Input.button(Pad::A)])
      map.button(:interact, [Key::E.control, Garnet::Input.button(Pad::X)])
      map.button(:reload, [Key::R.control, Garnet::Input.button(Pad::B)])
      map.button(:chart, [Key::Tab.control, Garnet::Input.button(Pad::Y), Garnet::Input.button(Pad::Back)])
      map.button(:weapon_next, [Garnet::Input.button(Pad::RightBumper)])
      map.button(:weapon_prev, [Garnet::Input.button(Pad::LeftBumper)])
      map.button(:floor_up, [Key::PageUp.control, Key::RightBracket.control, Garnet::Input.button(Pad::DpadUp)])
      map.button(:floor_down, [Key::PageDown.control, Key::LeftBracket.control, Garnet::Input.button(Pad::DpadDown)])
      {Key::Num1, Key::Num2, Key::Num3, Key::Num4}.each_with_index { |key, i| map.button(:"gun#{i + 1}", [key.control]) }
      map.button(:pause, [Key::Escape.control, Garnet::Input.button(Pad::Start)])
      # Menus and cinematics.
      map.button(:menu_up, [Key::Up.control, Key::W.control, Garnet::Input.button(Pad::DpadUp)])
      map.button(:menu_down, [Key::Down.control, Key::S.control, Garnet::Input.button(Pad::DpadDown)])
      map.button(:menu_left, [Key::Left.control, Key::A.control, Garnet::Input.button(Pad::DpadLeft)])
      map.button(:menu_right, [Key::Right.control, Key::D.control, Garnet::Input.button(Pad::DpadRight)])
      map.button(:confirm, [Key::Enter.control, Key::Space.control, Key::KpEnter.control, Garnet::Input.button(Pad::A), Garnet::Input.button(Pad::Start)])
      map.button(:cancel, [Key::Escape.control, Garnet::Input.button(Pad::B)])
      map.button(:tab_next, [Key::Tab.control, Key::E.control, Garnet::Input.button(Pad::RightBumper)])
      map.button(:tab_prev, [Key::Q.control, Garnet::Input.button(Pad::LeftBumper)])
      map.button(:seed_delete, [Key::Backspace.control, Key::Delete.control])
      map.button(:skip, [Key::Enter.control, Key::Space.control, Key::Escape.control, Garnet::Input.button(Pad::A), Garnet::Input.button(Pad::B)])
      map.snapshot_defaults
    end
  end

  # The Final Toll: menus, the local party, cinematics and per-pane drawing
  # around the `Simulation`. Add after the host plugin.
  #
  # Systems (all in `Update` unless noted): `hollow.party` (-400),
  # `hollow.menus` (-300), `hollow.reels` (-250), `hollow.controls` (-100),
  # `hollow.outcome` (`PostUpdate` 100) and `hollow.panes` (`PrepareRender`).
  #
  # P1 operates the menus and cinematics through its seat's `ActionState`.
  # Until someone joins, seat 0 reads the keyboard: a keyboard key (or a
  # click) on the title makes the keyboard and mouse P1, while the first
  # pad to press Start becomes P1 instead and the keyboard drops out (except
  # for typing a seed). Later Start presses fill the other seats in order.
  class VesperHollow
    include Garnet::Plugin

    getter settings : Settings
    getter session = Session.new
    getter surface = RenderSurface.new

    delegate view, footer, play_size, playing_panes?, panes, pane_count,
      force_chart, drawing?, output_size, to: surface
    delegate intro, outro, epilogue_camera, destination, victory_reel, primary_input, to: session

    def play_size=(value : Tuple(Int32, Int32))
      @surface.play_size = value
    end

    def force_chart=(value : Bool)
      @surface.force_chart = value
    end

    def drawing=(value : Bool)
      @surface.drawing = value
    end

    def output_size=(value : Tuple(Int32, Int32)?)
      @surface.output_size = value
    end

    @world : Garnet::World?
    @seated = [] of Tuple(Garnet::Input::Player, Garnet::Input::ActionState)
    @game : Game?
    @menu : Menu?

    def initialize(@first_seed : Int64 = ENV["VESPER_SEED"]?.try { |value| Menu.parse_seed(value) } || Random.rand(Int64::MAX))
      @settings = Settings.new
    end

    def game : Game
      @game.not_nil!
    end

    def menu : Menu
      @menu.not_nil!
    end

    def world : Garnet::World
      @world.not_nil!
    end

    def build(world : Garnet::World) : Nil
      @world = world
      world.add_resource(self)
      store = world.resource?(Garnet::Settings)
      @settings = Settings.new(store) if store
      world.add_resource(@settings)
      world.add_resource(@session)
      world.add_resource(@surface)
      @menu = Menu.new(world)
      world.add_resource(menu)
      @game = Game.new(@first_seed, world: world)
      game.suspended = true
      @surface.view.screen_shake = @settings.shake
      world.spawn(Garnet::Name.new("P1"), PartySeat.new(0), Garnet::Input::Player.new(0))
      states = world.state(Screen)
      states.on_enter(Screen::Playing) { resume_play }
      states.on_resume(Screen::Playing) { resume_play }
      states.on_exit(Screen::Playing) { hold_play }
      states.on_pause(Screen::Playing) { hold_play }
      schedule = world.schedule
      schedule.add(:update, -400, name: "hollow.party") { |w, _| party(w) }
      schedule.add(:update, -300, name: "hollow.menus") { |w, _| menus(w) }
      schedule.add(:update, -250, name: "hollow.reels") { |w, seconds| reels(w, seconds.to_f64) }
      schedule.add(:update, -100, name: "hollow.controls", in_state: Screen::Playing) { |w, seconds| controls(w, seconds.to_f64) }
      schedule.add(:post_update, 100, name: "hollow.outcome") { |_, _| outcome; show_destination }
      schedule.add(:prepare_render, -100, name: "hollow.panes") { |_, _| draw_panes }
    end

    # Starting classes of the seated party, by seat.
    def classes : Array(Int32)
      seats = [] of Tuple(Int32, Int32)
      world.query(PartySeat, Garnet::Input::Player) { |_, seat, player| seats << {player.seat, seat.class_id} }
      seats.sort!.map(&.[1])
    end

    # Starts an expedition. Without *seed* the first run uses the launch
    # seed and later runs a fresh one.
    def reset(briefing = true, *, seed : Int64? = nil, mode : Mode = game.mode) : Nil
      unless seed
        seed = @session.started? ? Random.rand(Int64::MAX) : @first_seed
        seed ^= 1_i64 if @session.started? && seed == game.seed
      end
      game.dispose
      # The old expedition (level, routes, entities) is garbage now: collect
      # it at the frame boundary instead of during a later frame.
      world.request_collect
      @game = Game.new(seed, classes, mode: mode, world: world)
      game.suspended = true
      @session.started = true
      @session.outro = nil
      @session.epilogue_camera = nil
      @session.destination = nil
      @session.victory_reel = nil
      @session.shown_destinations.clear
      if briefing
        @session.intro = Intro.new(game)
        menu.show(:briefing)
      else
        @session.intro = nil
        menu.show(:play)
        show_destination
      end
    end

    private def resume_play : Nil
      game.suspended = false
      cursor(true)
    end

    private def hold_play : Nil
      game.suspended = true
      cursor(false)
    end

    # Locks the pointer during play. A held trigger fires again only after
    # it is released.
    private def cursor(captured : Bool) : Nil
      @session.fire_gates.each(&.block)
      return if @session.cursor_captured == captured
      @session.cursor_captured = captured
      world.resource?(Garnet::Input::Devices).try(&.pointer_lock = captured)
      world.emit(CursorLockChanged.new(captured))
    end

    def menu_action(action : Symbol) : Nil
      case action
      when :start_random, :start_custom
        reset(seed: action == :start_custom ? menu.custom_seed.not_nil! : nil, mode: menu.mode)
      when :retry_seed, :retry_random
        reset(seed: action == :retry_seed ? game.seed : nil)
      when :resume
        menu.show(:play)
      when :title
        menu.show(:title)
        @session.intro = @session.outro = nil
        @session.destination = nil
        @session.victory_reel = nil
      when :exit
        world.exit
      when :adjust
        adjust_settings(1)
      end
    end

    def adjust_settings(direction : Int32) : Nil
      return unless menu.screen == :settings && direction != 0
      key = menu.setting_key
      return if key == :back
      @settings.adjust(key, direction) unless key == :resolution
      @surface.view.screen_shake = @settings.shake
      world.emit(SettingAdjusted.new(key, direction))
    end

    def skip_reel : Nil
      if outro = @session.outro
        outro.finish
        @session.epilogue_camera = outro.camera
        @session.outro = nil
        menu.show(:score)
      elsif @session.destination
        @session.destination = nil
        menu.show(:play)
        show_destination
      else
        @session.intro = nil
        menu.show(:play)
        show_destination
      end
    end

    # A confirmation first reveals a Relic Hunt riddle in full; the next
    # one starts the hunt.
    def confirm_reel : Nil
      skip_reel unless @session.intro.try(&.reveal_riddle)
    end

    # Previews destinations that became active, pausing the expedition.
    def show_destination : Nil
      return unless menu.state.playing? && game.state == :playing && !@session.intro && !@session.outro && !@session.destination
      if reel = DestinationReel.prepare(game, @session.shown_destinations)
        @session.destination = reel
        menu.show(:destination)
      end
    end

    # The camera of the shared cinematic on screen, if any: the victory
    # banishment, the boss reveal or a destination preview.
    def cinematic_camera : Camera?
      boss_camera = @surface.view.boss_scene_camera(game)
      if game.state == :banishing && menu.screen == :play
        reel = @session.victory_reel ||= VictoryReel.new(game, boss_camera)
        return boss_camera || reel.camera(game.banishment_elapsed)
      end
      boss_camera || (menu.state.destination? ? @session.destination.try(&.camera) : nil)
    end

    def pause : Nil
      menu.show(:pause) if menu.state.playing?
    end

    # The P1 seat's action state, which drives menus and cinematics.
    private def p1_state(world) : Garnet::Input::ActionState?
      found = nil
      world.query(Garnet::Input::Player, Garnet::Input::ActionState, has: {PartySeat}) do |_, player, state|
        found = state if player.seat.zero?
      end
      found
    end

    # Seats a pad can take with Start: every guest seat, and P1's too once a
    # pad leads.
    private def controller_seats : Range(Int32, Int32)
      (@session.primary_input == :gamepad ? 0 : 1)...seats(world).size
    end

    # Keys on the title that make the keyboard and mouse P1.
    private KEYBOARD_CLAIM = {Garnet::Input::Key::Left, Garnet::Input::Key::Right, Garnet::Input::Key::Up, Garnet::Input::Key::Down,
                              Garnet::Input::Key::W, Garnet::Input::Key::S, Garnet::Input::Key::Enter, Garnet::Input::Key::Space}

    private def claim_keyboard(world) : Nil
      return unless @session.primary_input.nil? && menu.screen == :title
      keyboard = world.resource(Garnet::Input::Devices).keyboard
      @session.primary_input = :keyboard if KEYBOARD_CLAIM.any? { |key| keyboard.pressed?(key) }
    end

    # Makes the pad *device* P1 and drops the keyboard from seat 0.
    private def seat_primary_pad(world, pads, device) : Nil
      pads.assign(device, 0)
      @session.primary_input = :gamepad
      seats(world).first?.try { |(_, entity)| entity << Garnet::Input::Player.new(0, keyboard: false) }
    end

    # Ends the expedition's turn when it is won or lost.
    def outcome : Nil
      return unless menu.state.playing? && {:won, :lost}.includes?(game.state)
      if game.state == :won
        @session.outro = Outro.new(game)
        menu.show(:epilogue)
      else
        menu.show(:death)
      end
    end

    # -------------------------------------------------------------------------
    # Seats: drop-in joining on the title, rejoining after a disconnect.

    private def party(world : Garnet::World) : Nil
      devices = world.resource?(Garnet::Input::Devices) || return
      pads = devices.gamepads
      world.events(Garnet::Input::GamepadEvent) do |event|
        next if event.connected
        pause if menu.state.playing? && controller_seats.any? { |seat| pads.device(seat).nil? }
      end
      claim_keyboard(world)
      # Only Start seats a pad, in press order (see `SDLGamepads`).
      world.events(Garnet::Input::GamepadButtonEvent) do |event|
        next unless event.pressed && event.button.start? && pads.player(event.device).nil?
        taken = seats(world).size
        if free = controller_seats.find { |seat| pads.device(seat).nil? }
          pads.assign(event.device, free)
        elsif menu.screen == :title
          if @session.primary_input.nil?
            seat_primary_pad(world, pads, event.device)
          elsif taken < 4
            seat = taken
            pads.assign(event.device, seat)
            world.spawn(Garnet::Name.new("P#{seat + 1}"), PartySeat.new(seat % 4), Garnet::Input::Player.new(seat))
          end
        end
      end
      return unless menu.screen == :title
      world.query(Garnet::Mut(PartySeat), Garnet::Input::Player, Garnet::Input::ActionState) do |entity, seat, player, state|
        step = (state.pressed?(:menu_right) ? 1 : 0) - (state.pressed?(:menu_left) ? 1 : 0)
        seat.class_id = (seat.class_id + step) % 4 unless step.zero?
        leave(world, entity, player.seat) if player.seat > 0 && state.pressed?(:cancel) && pads.device(player.seat)
      end
    end

    private def seats(world) : Array(Tuple(Int32, Garnet::Entity))
      list = [] of Tuple(Int32, Garnet::Entity)
      world.query(PartySeat, Garnet::Input::Player) { |entity, _, player| list << {player.seat, entity} }
      list.sort_by!(&.[0])
    end

    # Removes a seat and moves later seats (and their pads) down one.
    private def leave(world, entity, seat) : Nil
      pads = world.resource(Garnet::Input::Devices).gamepads
      world.destroy(entity)
      pads.remove_player(seat)
      seats(world).each do |number, other|
        next unless number > seat
        device = pads.device(number)
        pads.remove_player(number)
        other << Garnet::Input::Player.new(number - 1)
        other << Garnet::Name.new("P#{number}")
        pads.assign(device, number - 1) if device
      end
    end

    # -------------------------------------------------------------------------
    # Menus

    # Menus read P1's `ActionState`, so guests can't drive them. The seed
    # keypad also takes the keyboard when a pad leads, for typing. Presses
    # that change the screen are consumed, so the same press can't also
    # pause, jump or skip on the screen it opens.
    private def menus(world : Garnet::World) : Nil
      state = menu.state
      return if state.playing? || state.briefing? || state.epilogue? || state.destination?
      actions = p1_state(world) || return
      devices = world.resource(Garnet::Input::Devices)
      keyboard = devices.keyboard
      typing = state.seed? && @session.primary_input == :gamepad
      pressed = ->(action : Symbol, keys : Array(Garnet::Input::Key)) do
        actions.pressed?(action) || (typing && keys.any? { |key| keyboard.pressed?(key) })
      end
      if state.seed?
        world.events(Garnet::Input::TextEvent) { |event| event.text.each_char { |char| menu.type_seed(char) } }
        menu.clear_seed_digit if keyboard.pressed?(Garnet::Input::Key::Backspace) || keyboard.pressed?(Garnet::Input::Key::Delete)
        menu.move_seed_horizontal(1) if pressed.call(:menu_right, [Garnet::Input::Key::Right])
        menu.move_seed_horizontal(-1) if pressed.call(:menu_left, [Garnet::Input::Key::Left])
      elsif !state.title?
        adjust_settings(1) if actions.pressed?(:menu_right)
        adjust_settings(-1) if actions.pressed?(:menu_left)
      end
      menu.move(-1) if pressed.call(:menu_up, [Garnet::Input::Key::Up])
      menu.move(1) if pressed.call(:menu_down, [Garnet::Input::Key::Down])
      unless state.seed?
        menu.step_tab(1) if actions.pressed?(:tab_next)
        menu.step_tab(-1) if actions.pressed?(:tab_prev)
      end
      pointer = @session.primary_input != :gamepad || state.seed?
      if pointer && state.modes?
        world.events(Garnet::Input::MouseMoveEvent) do |event|
          menu.point(*@surface.menu_point(event.x, event.y))
        end
      end
      world.events(Garnet::Input::MouseButtonEvent) do |event|
        next unless pointer && event.button.left? && event.transition.press?
        if menu.point(*@surface.menu_point(event.x, event.y))
          @session.primary_input ||= :keyboard if state.title?
          menu_action(menu.confirm)
        end
      end
      if actions.consume?(:cancel) || (state.paused? && actions.consume?(:pause)) || (typing && keyboard.pressed?(Garnet::Input::Key::Escape))
        menu_action(menu.back)
      elsif state.seed? && (keyboard.pressed?(Garnet::Input::Key::Enter) || keyboard.pressed?(Garnet::Input::Key::KpEnter))
        actions.consume?(:confirm)
        menu_action(menu.start_seed)
      elsif actions.consume?(:confirm) || (typing && keyboard.pressed?(Garnet::Input::Key::Space))
        menu_action(menu.confirm)
      end
    end

    # -------------------------------------------------------------------------
    # Cinematics

    # Plays the briefing or epilogue reel. The menu consumed the press that
    # started a reel, so it doesn't skip it.
    private def reels(world : Garnet::World, dt : Float64) : Nil
      state = menu.state
      reel = state.briefing? ? @session.intro : (state.epilogue? ? @session.outro : (state.destination? ? @session.destination : nil))
      return unless reel
      if p1_state(world).try(&.consume?(:skip))
        confirm_reel
      else
        reel.advance(dt)
        skip_reel if reel.finished?
      end
    end

    # -------------------------------------------------------------------------
    # Hunters

    private def controls(world : Garnet::World, dt : Float64) : Nil
      if game.state == :awakening
        @session.fire_gates.each(&.block)
        return
      end
      return unless game.state == :playing
      devices = world.resource(Garnet::Input::Devices)
      unless devices.focused?
        pause
        return
      end
      look_scale, pitch_scale = @settings.look_scale, @settings.pitch_scale
      paused = false
      # Gather the seats first: the controls spawn and destroy entities (shots,
      # decals, corpses), which a running query would defer.
      seated = @seated
      seated.clear
      world.query(Garnet::Input::Player, Garnet::Input::ActionState, has: {PartySeat}) { |_, player, state| seated << {player, state} }
      seated.each do |player, state|
        hunter = game.hunters[player.seat]? || next
        # `consume?`: the press that resumed from pause must not pause again.
        if state.consume?(:pause)
          paused = true
          next
        end
        game.as_hunter(hunter) do
          # Pointer lock reports no jump when it engages or releases.
          if player.keyboard?
            viewport = world.resource?(Garnet::App::Viewport)
            points = viewport && viewport.logical_width > 0 ? viewport.window_width / viewport.logical_width : 1_f32
            delta = devices.mouse.delta * points
            game.angle += delta.x.clamp(-160, 160)*0.0023*look_scale
            game.pitch += (-delta.y).clamp(-160, 160)*0.0023*pitch_scale
          end
          game.angle += state.axis(:yaw)*2.7*dt*look_scale
          game.pitch += state.axis(:pitch)*1.7*dt*pitch_scale
          side, forward = state.axis(:strafe).to_f64, state.axis(:forward).to_f64
          dx, dy = Math.cos(game.angle), Math.sin(game.angle)
          game.move(dx*forward - dy*side, dy*forward + dx*side, dt * {1.0, Math.hypot(side, forward)}.min)
          trigger = state.held?(:fire) || state.axis(:trigger) > 0.5
          game.fire if @session.fire_gates[player.seat].sample(trigger)
          game.jump if state.pressed?(:jump)
          game.interact if state.pressed?(:interact)
          game.reload if state.pressed?(:reload)
          game.cycle_weapon((state.pressed?(:weapon_next) ? 1 : 0) - (state.pressed?(:weapon_prev) ? 1 : 0))
          4.times { |slot| game.gun = slot if state.pressed?(:"gun#{slot + 1}") }
          toggle_chart if state.pressed?(:chart)
          step_chart((state.pressed?(:floor_up) ? 1 : 0) - (state.pressed?(:floor_down) ? 1 : 0))
        end
      end
      pause if paused
    end

    private def toggle_chart : Nil
      game.hunter.chart = !game.hunter.chart
      game.hunter.chart_story = nil
    end

    private def step_chart(direction : Int32) : Nil
      return unless game.hunter.chart && direction != 0
      game.hunter.chart_story = ((game.hunter.chart_story || game.story) + direction).clamp(0, Level::STORY_COUNT - 1)
    end

    # -------------------------------------------------------------------------
    # Drawing

    # Whether a pad drives the first seat, for on-screen hints.
    private def controller? : Bool
      !!world.resource?(Garnet::Input::Devices).try(&.gamepads.device(0))
    end

    # Draws each hunter's pane (or one shared 480 x 270 pane) into
    # `RenderSurface#panes`. Gameplay panes are `#play_size` and share the
    # `#footer` status bar; `Shell` lays them out with `PlayLayout`.
    def draw_panes(*, chart = @surface.force_chart) : Nil
      return unless @surface.drawing?
      camera = cinematic_camera
      @surface.playing_panes = menu.screen == :play && !@session.intro && !@session.outro && !camera
      @surface.pane_count = @surface.playing_panes? ? game.hunters.size : 1
      if @surface.playing_panes?
        view = @surface.play_view
        view.screen_shake = @settings.shake
        game.hunters.each_with_index do |hunter, i|
          game.as_hunter(hunter) do
            view.draw(game, false, hunter.chart || chart, controller: i > 0 || controller?, chart_story: hunter.chart_story)
          end
          view.brightness(@settings.brightness)
          @surface.store_pane(i, view.pixels)
        end
        @surface.footer.draw_status(game)
        @surface.footer.brightness(@settings.brightness)
        return
      end
      if intro = @session.intro
        @surface.view.draw_intro(game, intro, controller: controller?)
      elsif outro = @session.outro
        @surface.view.draw_outro(game, outro, controller: controller?)
      elsif camera && (victory = @session.victory_reel) && game.state == :banishing
        @surface.view.draw_banishment(game, victory, camera)
      elsif camera && (preview = @session.destination) && menu.state.destination?
        @surface.view.draw_destination(game, preview, camera, controller: controller?)
      elsif camera
        @surface.view.draw_boss_reveal(game, camera)
      else
        backdrop = menu.screen == :score ? @session.epilogue_camera : nil
        @surface.view.draw_menu(game, menu, @settings, controller: controller?, backdrop: backdrop, output_size: @surface.output_size)
        @surface.view.party(classes, primary: @session.primary_input) if menu.screen == :title
      end
      @surface.view.brightness(@settings.brightness)
      @surface.store_pane(0, @surface.view.pixels)
    end
  end
end
