require "./shell"

module Hollow
  # The scripted capture run (`VESPER_CAPTURE=dir`, optionally
  # `VESPER_COOP_PLAYERS=2..4`). It runs on `App::Capture` (one fixed step per
  # frame, hidden window) and drives menus and pads with `Garnet::Input::Tape`s
  # replayed through the live input path. The single-player route pilots the
  # first hunter with `Game#pilot`, the same simulation the controls use.
  #
  # Screenshots are named after what they show: `smoke.shots` checks the
  # frame and asks `App::Capture#shoot` to write it as `<name>.png`.
  #
  # Systems: `smoke.script` (`PostUpdate` 150), `smoke.pilot` (`Update` -50)
  # and `smoke.shots` (`Render` 900, before `capture.frame`).
  class Smoke
    include Garnet::Plugin
    private alias Key = Garnet::Input::Key
    private alias Pad = Garnet::Input::GamepadButton
    private ENCOUNTERS = ['w', 'v', 'g', 's', 'z']
    private REQUIRED   = Set{"title", "settings-graphics", "settings-audio", "settings-gameplay", "pause", "intro-1", "intro-2", "intro-3",
                             "boss-emerges", "boss-roar", "banishment-1", "banishment-2", "banishment-3", "outro-1", "outro-2", "outro-3",
                             "score", "branching-chart", "explored-chart", "boss-chart", "swinging-bell", "reload"}
    private FRAME_LIMIT = 40_000
    # The mode tour plays Survive Until Dawn to dawn (105 s).
    private MODE_FRAME_LIMIT = 60_000

    getter directory : String
    getter seed = 701_i64
    getter coop : Int32?
    getter saved = Set(String).new
    @app : VesperHollow?
    @input : Garnet::Input::Plugin?
    @capture : Garnet::App::Capture?
    @frames = 0
    @step = 0
    @wait = 0
    @phase = :settings
    @chart = false
    @peak = 0.0
    @encounter = -1
    @used_pickup = false
    @nearby_pursuers = 0
    @upper_thresholds = Set(Cell).new
    @lamp_sample = Bytes.empty
    @won_seed = 0_i64
    @terrain = [] of Array(Char)
    @play_frames = 0
    @seats_checked = false

    def self.from_env : Smoke?
      directory = ENV["VESPER_CAPTURE"]? || return
      coop = ENV["VESPER_COOP_PLAYERS"]?.try(&.to_i)
      raise "co-op capture requires 2..4 players" if coop && !(2..4).includes?(coop)
      new(directory, coop)
    end

    def initialize(@directory : String, @coop : Int32? = nil)
      ENV["VESPER_SEED"]?.try { |value| @seed = Menu.parse_seed(value) }
    end

    private def app : VesperHollow
      @app.not_nil!
    end

    private def game : Game
      app.game
    end

    private def input : Garnet::Input::Plugin
      @input.not_nil!
    end

    def build(world : Garnet::World) : Nil
      Dir.mkdir_p(@directory)
      @capture = world.plugin?(Garnet::App::Capture) ||
                 world.add_plugin(Garnet::App::Capture.new(directory: @directory, fixed: true, hidden: ENV["GARNET_CAPTURE_VISIBLE"]? != "1"))
      @app = world.resource(VesperHollow)
      @input = world.plugin(Garnet::Input::Plugin)
      if players = @coop
        input.replay(coop_tape(players))
        @phase = :coop
      end
      world.schedule.add(:update, -50, name: "smoke.pilot", in_state: Screen::Playing) { |_, seconds| pilot(seconds.to_f64) }
      world.schedule.add(:post_update, 150, name: "smoke.script") { |w, _| script(w) }
      world.schedule.add(:render, 900, name: "smoke.shots") { |w, _| shoot(w) }
    end

    # Taps *keys* in order, one press and release per two frames.
    private def keys(*keys : Key) : Nil
      input.replay(Garnet::Input::Tape.build do |tape|
        keys.each { |key| tape.tap(key).wait }
      end)
    end

    private def busy? : Bool
      input.replaying?
    end

    # -------------------------------------------------------------------------

    private def script(world : Garnet::World) : Nil
      @frames += 1
      if (trace = ENV["VESPER_SMOKE_TRACE"]?) && @frames % trace.to_i == 0
        STDERR.puts "frame=#{@frames} phase=#{@phase} screen=#{app.menu.screen} state=#{game.state} clock=#{game.clock.round(2)} at=#{game.x.round(2)},#{game.y.round(2)},#{game.z} kills=#{game.kills} hp=#{game.health} replaying=#{busy?} seats=#{app.classes} hunters=#{game.hunters.size}"
      end
      raise "Smoke stalled seed=#{game.seed} at #{game.x},#{game.y},#{game.z}, rings=#{game.bell_rings} kills=#{game.kills} hp=#{game.health}" if @frames > (@phase == :modes ? MODE_FRAME_LIMIT : FRAME_LIMIT)
      # The co-op run is one long tape (its pads stay connected), so its
      # script watches the game instead of waiting for the tape.
      unless busy? && !@coop
        if @wait > 0
          @wait -= 1
        else
          @coop ? coop_script(world) : solo_script(world)
        end
      end
      app.force_chart = !@coop && app.menu.screen == :play && !app.intro && !app.outro && !chart_tag.nil?
      # Drawing the raycaster dominates a scripted frame; draw only frames
      # that may be captured, plus every tenth for the window.
      upcoming = tag(check: false)
      app.drawing = @frames % 10 == 0 || (!upcoming.nil? && !saved.includes?(upcoming))
    end

    # Settings tour, the full Boss Hunt route, a fresh expedition with five
    # staged encounters, idle death and a same-seed retry.
    private def solo_script(world) : Nil
      settings = app.settings
      case @phase
      when :settings
        case @step
        when 0 then @wait = 1 unless saved.includes?("title")
        when 1 then keys(Key::Down, Key::Enter, Key::Right)
        when 2
          raise "Graphics setting did not apply" unless settings.smooth
          if ENV["VESPER_DISPLAY_SMOKE"]?
            @window_size = window_size
            keys(Key::Left, Key::Down, Key::Down, Key::Down, Key::Right)
            @phase = :display
            @step = 0
            return
          end
          keys(Key::Left, Key::Tab, Key::Left)
        when 3
          raise "Audio setting did not apply" unless settings.master == 90
          keys(Key::Right, Key::Tab, Key::Right)
        when 4
          raise "Sensitivity did not apply" unless settings.look_scale == 1.1
          keys(Key::Left, Key::Down, Key::Right)
        when 5
          raise "Vertical look did not invert" unless settings.pitch_scale == -1.0
          keys(Key::Right, Key::Down, Key::Right)
        when 6
          raise "Shake setting did not apply" if app.view.screen_shake
          keys(Key::Right, Key::Tab, Key::Escape)
        when 7
          raise "Settings did not return to the title" unless app.menu.screen == :title
          keys(Key::Up, Key::Enter, Key::Enter, Key::Enter)
          @phase = :intro
        end
        @step += 1
      when :display
        display_tour
      when :intro
        return if app.menu.state.briefing?
        raise "Expedition did not start" unless app.menu.state.playing?
        # The first playing frame may already have ticked once.
        raise "Intro advanced the expedition" unless game.clock <= 1.0 / 59 && game.bell_rings.zero? && game.health == 100
        @phase = :pause
      when :pause
        return unless saved.includes?("branching-chart")
        if app.menu.screen == :play
          keys(Key::Escape)
          @pause_clock = -1.0
        elsif saved.includes?("pause")
          @pause_clock = game.clock if @pause_clock < 0
          raise "Pause advanced the simulation" unless game.clock == @pause_clock
          keys(Key::Down, Key::Enter, Key::Tab, Key::Left)
          @phase = :pause_settings
        end
      when :pause_settings
        raise "Audio setting did not apply" unless settings.master == 90
        keys(Key::Right, Key::Escape)
        @phase = :resume
      when :resume
        raise "Settings failed to return to pause" unless app.menu.screen == :pause && game.clock == @pause_clock
        keys(Key::Escape)
        @phase = :hunt
      when :hunt
        track_route(world)
        if app.menu.screen == :score && saved.includes?("score")
          finish_route
          keys(Key::Down, Key::Enter)
          @phase = :restart
        end
      when :restart
        if app.menu.state.briefing?
          app.skip_reel
          return
        end
        raise "Score retry failed to start a new expedition" unless app.menu.screen == :play
        raise "Restart retained state" unless game.level.rows != @terrain && game.seed != @won_seed && game.owned.to_a == [true, false, false, false] && game.health == 100
        puts "NEW_GAME seed=#{game.seed}"
        @encounter = 0
        setup_encounter(ENCOUNTERS[0])
        @phase = :encounter
      when :encounter
        kind = ENCOUNTERS[@encounter]
        if saved.includes?("effect-#{kind}")
          @encounter += 1
          if @encounter == ENCOUNTERS.size
            @phase = :idle
          else
            app.reset(briefing: false)
            setup_encounter(ENCOUNTERS[@encounter])
          end
        elsif game.wound > 0 && kind != 's' && @frames % 3 == 0
          # Step back after contact to show the attacking silhouette (the
          # earlier driver did this once per three simulation ticks).
          game.move(-1.0, 0.0, 0.34)
        end
      when :idle
        if app.menu.screen == :death
          @phase = :death
        end
      when :death
        return unless saved.includes?("death")
        @death_seed = game.seed
        keys(Key::Enter)
        @phase = :retry
      when :retry
        raise "Death retry failed" unless game.health == 100 && game.gun == 0 && game.seed == @death_seed
        app.skip_reel if app.menu.state.briefing?
        puts "Verified #{ENCOUNTERS.size} damage sources, game over and same-seed retry"
        if ENV["VESPER_MODE_SMOKE"]?
          @phase = :modes
          @mode = 0
          @step = 0
        else
          report_gc(world)
          world.exit
        end
      when :modes
        mode_tour(world)
      end
    end

    # -------------------------------------------------------------------------
    # Optional tours

    @window_size = {0, 0}
    @mode = 0

    private def window_size : Tuple(Int32, Int32)
      {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
        if win = app.world.resource?(Garnet::Platform::GLFWHost).try(&.window)
          return win.size
        end
      {% end %}
      if viewport = app.world.resource?(Garnet::App::Viewport)
        return {viewport.window_width.round.to_i, viewport.window_height.round.to_i}
      end
      app.settings.resolution
    end

    # `VESPER_DISPLAY_SMOKE`: steps the windowed resolution and toggles
    # fullscreen through the Graphics tab, then resumes the settings tour.
    private def display_tour : Nil
      settings = app.settings
      case @step
      when 0
        raise "Windowed resolution did not change" if window_size == @window_size || window_size != settings.resolution
        keys(Key::Left)
      when 1
        raise "Windowed resolution did not restore" unless window_size == @window_size
        {% if flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
          puts "Verified windowed resolution (Metal host)"
          keys(Key::Down, Key::Tab, Key::Left)
          @phase = :settings
          @step = 3
          return
        {% else %}
          if GLFW.monitors.empty?
            puts "Verified windowed resolution; fullscreen skipped (GLFW reports no monitor)"
            keys(Key::Down, Key::Tab, Key::Left)
            @phase = :settings
            @step = 3
            return
          end
          keys(Key::Down, Key::Right)
        {% end %}
      when 2
        {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
          win = app.world.resource(Garnet::Platform::GLFWHost).window
          raise "Fullscreen did not engage" unless win.monitor && settings.fullscreen
        {% end %}
        keys(Key::Right)
      when 3
        {% unless flag?(:garnet_metal) || flag?(:garnet_backend_metal) %}
          win = app.world.resource(Garnet::Platform::GLFWHost).window
          raise "Fullscreen did not restore the window" if win.monitor || settings.fullscreen || win.size != @window_size
        {% end %}
        puts "Verified windowed resolution and fullscreen"
        keys(Key::Tab, Key::Left)
        @phase = :settings
        @step = 3
        return
      end
      @step += 1
    end

    # `VESPER_MODE_SMOKE`: every mode starts from a custom hexadecimal seed
    # typed as text and played with Enter, and both retries keep the mode.
    # On the way each mode shows its new features: the Relic Hunt riddle and
    # guards, the destination previews, the lantern's waypoint arrow, and
    # the victory banishments of Relic Hunt, Consecration and Survive Until
    # Dawn (with its sunrise).
    private def mode_tour(world) : Nil
      mode = Mode.values[@mode]
      case @step
      when 0
        app.menu.show(:title)
        input.replay(Garnet::Input::Tape.build do |tape|
          tape.tap(Key::Enter).wait
          @mode.times { tape.tap(Key::Down).wait }
          tape.tap(Key::Enter).wait.tap(Key::Down).wait.tap(Key::Enter).wait
        end)
      when 1
        raise "Custom seed menu unavailable" unless app.menu.screen == :seed
        input.replay(Garnet::Input::Tape.build do |tape|
          tape.text("0xfffffffffffffd43").wait.tap(Key::Enter).wait(2)
        end)
      when 2
        raise "Custom mode or seed lost (#{game.mode} #{game.seed} #{app.menu.seed_text})" unless app.menu.state.briefing? && game.mode == mode && game.seed == -701
        if mode.relic_hunt?
          # The first skip reveals the riddle; the second starts the hunt.
          keys(Key::Enter)
          @step = 10
          return
        end
        app.skip_reel
        @step = 20
        return
      when 3
        return unless app.menu.screen == :death
        keys(Key::Enter)
      when 4
        raise "Same-seed retry lost mode or seed" unless game.mode == mode && game.seed == -701 && game.health == 100
        app.skip_reel
        app.skip_reel if app.menu.state.destination?
        game.hurt(100)
      when 5
        return unless app.menu.screen == :death
        keys(Key::Down, Key::Enter)
      when 6
        raise "New-seed retry lost mode or retained seed" unless game.mode == mode && game.seed != -701 && game.health == 100
        app.skip_reel
        app.skip_reel if app.menu.state.destination?
        @mode += 1
        @step = 0
        if @mode == Mode.values.size
          puts "Verified custom seeds and both retries in all six modes; #{@feature_log.join("; ")}"
          report_gc(world)
          world.exit
        end
        return
      when 10..19
        relic_tour
        return
      when 20..29
        destination_tour(mode)
        return
      when 30..39
        victory_tour(mode)
        return
      end
      @step += 1
    end

    @feature_log = [] of String
    @staged_at = 0

    # Relic Hunt: the riddle, the guards blocking the relic until they are
    # cleared, the return-route preview and the victory.
    private def relic_tour : Nil
      objective = game.objective.not_nil!
      case @step
      when 10
        intro = app.intro || raise "The first skip ended the Relic Hunt briefing"
        raise "The riddle did not take the last caption" unless intro.caption == objective.clue && !intro.riddle_pending?
        return unless saved.includes?("riddle")
        keys(Key::Enter)
      when 11
        raise "The second skip did not start the hunt" unless app.menu.state.playing? && app.intro.nil?
        guards = game.actors.select(&.guards_relic?)
        raise "Expected #{game.hunters.size + 2} relic guards, found #{guards.size}" unless guards.size == game.hunters.size + 2
        site = objective.item.not_nil!
        # Stand on the relic, facing the nearest guard, with the guards held
        # at their posts for the shot.
        guards.each { |guard| guard.stagger_until = game.clock + 60.0 }
        nearest = guards.min_by { |guard| site.distance_squared(guard.x, guard.y) }
        game.hunter.x, game.hunter.y, game.hunter.z = site.center_x, site.center_y, site.floor
        game.hunter.angle = Math.atan2(nearest.y - site.center_y, nearest.x - site.center_x)
        game.hunter.pitch = 0.0
        @staged_at = @frames
      when 12
        return if @frames < @staged_at + 4
        raise "A guarded relic was taken" if objective.carrier
        raise "Missing guard prompt (#{objective.prompt(game).inspect})" unless objective.prompt(game) == "CLEAR THE RELIC GUARDS"
        return unless saved.includes?("relic-guards")
        game.actors.each { |actor| actor.hp = 0 if actor.guards_relic? }
      when 13
        return unless app.menu.state.destination?
        raise "The relic was not taken once its guards fell" unless objective.carrier == game.hunter
        return unless saved.includes?("destination-relic-hunt")
        @feature_log << "relic guards held #{game.hunters.size + 2} posts until cleared"
        app.skip_reel
        @step = 30
        return
      end
      @step += 1
    end

    # Consecration, Lantern Relay and Breakout preview their destinations
    # when play starts. The preview holds the expedition clock.
    private def destination_tour(mode : Mode) : Nil
      case @step
      when 20
        unless mode.consecration? || mode.lantern_relay? || mode.breakout?
          raise "#{mode} previewed a destination" if app.menu.state.destination?
          if mode.dawn?
            @step = 30
          else
            game.hurt(100)
            @step = 3
          end
          return
        end
        raise "#{mode} did not preview its destination" unless app.menu.state.destination? && app.destination
        @reel_clock = game.clock
        return unless saved.includes?("destination-#{mode_key(mode)}")
        raise "The destination preview advanced the expedition" unless game.clock == @reel_clock
      when 21
        # Let the reel finish by itself.
        return if app.menu.state.destination?
        raise "The destination preview did not return to play" unless app.menu.state.playing?
        @feature_log << "#{mode_key(mode)} previewed #{game.objective.not_nil!.active_sites.size} destination(s)"
        if mode.lantern_relay?
          # The arrow points to the uncarried lantern.
          game.actors.clear
          raise "No lantern guidance" unless game.objective.not_nil!.guidance(game, game.hunter)
          @step = 22
          return
        end
        if mode.consecration?
          @step = 30
          return
        end
        game.hurt(100)
        @step = 3
        return
      when 22
        return unless saved.includes?("waypoint-lantern-relay")
        game.hurt(100)
        @step = 3
        return
      end
      @step += 1
    end

    @reel_clock = 0.0

    private def mode_key(mode : Mode) : String
      mode.to_s.underscore.tr("_", "-")
    end

    # Plays an objective victory: the banishment (captured three times),
    # then the epilogue and the score screen, whose Retry continues the tour.
    private def victory_tour(mode : Mode) : Nil
      objective = game.objective.not_nil!
      case @step
      when 30
        if mode.dawn?
          # Hold out until dawn: keep the hunter standing and the streets clear.
          if game.state == :playing
            game.actors.clear
            game.hunter.health = 100
            return
          end
        elsif mode.consecration?
          site = objective.sites.first
          game.actors.clear
          game.hunter.x, game.hunter.y, game.hunter.z = site.center_x, site.center_y, site.floor
          return if game.state == :playing
        elsif mode.relic_hunt?
          home = objective.sites.first
          game.actors.each { |actor| actor.stagger_until = game.clock + 60.0 }
          game.hunter.x, game.hunter.y, game.hunter.z = home.center_x, home.center_y, home.floor
          return if game.state == :playing
        end
        raise "#{mode} did not banish the horde (#{game.state})" unless game.state == :banishing && game.boss.nil?
        raise "#{mode} victory did not take over the screen" unless app.pane_count == 1
      when 31
        return unless app.menu.screen == :score
        raise "Missing #{mode} victory shots" unless (1..3).all? { |shot| saved.includes?("victory-#{mode_key(mode)}-#{shot}") }
        @feature_log << "#{mode_key(mode)} won at #{game.clock.round(2)}s"
        keys(Key::Enter) # RETRY
        @step = 4
        return
      end
      @step += 1
    end

    @death_seed = 0_i64

    # Prints the frame-boundary collections (`GCPolicy`) of the run.
    private def report_gc(world) : Nil
      return unless policy = world.resource?(Garnet::GCPolicy)
      pauses = policy.pauses
      puts "GC collections=#{pauses.collections} max_pause_ms=#{pauses.stop_the_world_max.total_milliseconds.round(2)} " \
           "mean_pause_ms=#{pauses.stop_the_world_mean.total_milliseconds.round(2)} frames=#{@frames}"
    end

    # Steers the first hunter during the route (the controls stay idle).
    private def pilot(dt : Float64) : Nil
      return unless @phase == :hunt && game.state == :playing
      game.pilot(dt)
    end

    private def track_route(world) : Nil
      world.events(EffectSound) { |s| @used_pickup ||= {:magnum, :pump, :twins}.includes?(s.kind) }
      if (boss = game.boss) && boss.hp > 0 && (boss.windup > 0 || boss.attack > 0)
        count = game.actors.count { |a| a != boss && a.hp > 0 && a.alerted && Math.hypot(a.x - game.x, a.y - game.y) < 8 }
        @nearby_pursuers = {@nearby_pursuers, count}.max
      end
      cell = {game.x.to_i, game.y.to_i}
      @upper_thresholds << cell if game.z == Level::UPPER && game.level.tile(*cell) == '^'
    end

    private def finish_route : Nil
      raise "Missing captures #{REQUIRED - saved}" unless REQUIRED.subset_of?(saved) && @used_pickup
      raise "The boss fought without nearby pursuers" unless @nearby_pursuers > 0
      @terrain = game.level.rows
      @won_seed = game.seed
      crossed = game.level.upper_links.any? { |a, b| @upper_thresholds.includes?(a) && @upper_thresholds.includes?(b) }
      puts "VESPER_PASS seed=#{game.seed} boss=#{game.boss.not_nil!.name} rings=#{game.bell_rings} kills=#{game.kills} damage=#{game.damage_taken} score=#{game.tally.total} nearby_pursuers=#{@nearby_pursuers} frames=#{@frames} upper_passage=#{crossed}"
    end

    # Stages one creature in the entrance aisle; its AI must hurt the hunter.
    private def setup_encounter(kind) : Nil
      game.actors.clear
      game.move(1.0, 0.0, 2.0/4.2)
      creature = Actor.new(kind, game.x + 3.2, game.y)
      creature.timer = 0.35
      game.actors << creature
    end

    # -------------------------------------------------------------------------
    # Co-op: pads join on the title, pick classes, pause the party, and see
    # the boss cinematics take over every pane.

    # The co-op lobby: P1 is the keyboard (a keyboard arrow claims it) or,
    # with `VESPER_COOP_PAD_PRIMARY=1`, the first pad to press Start. Pads
    # 11, 9, 5 and 2 join in that order, so seats follow Start presses rather
    # than device ids, and pad 0 never joins: it must not drive P1.
    private COOP_PADS = [11, 9, 5, 2]
    private IDLE_PAD  = 0

    private def pad_primary? : Bool
      ENV["VESPER_COOP_PAD_PRIMARY"]? == "1"
    end

    private def coop_ids(players) : Array(Int32)
      COOP_PADS.first(pad_primary? ? players : players - 1)
    end

    private def coop_tape(players) : Garnet::Input::Tape
      ids = coop_ids(players)
      Garnet::Input::Tape.build do |tape|
        (ids + [IDLE_PAD]).each { |id| tape.stick(id) }
        tape.wait(2)
        # An unjoined pad's A does nothing.
        tape.button(Pad::A, true, device: IDLE_PAD).wait.button(Pad::A, false, device: IDLE_PAD).wait
        tape.tap(Key::Left).wait.tap(Key::Right).wait unless pad_primary?
        ids.each { |id| tape.button(Pad::Start, true, device: id).wait.button(Pad::Start, false, device: id).wait }
        tape.wait(2)
        tape.button(Pad::DpadRight, true, device: ids.last).wait.button(Pad::DpadRight, false, device: ids.last).wait(2)
        # A guest's A must not operate the menu.
        tape.button(Pad::A, true, device: ids.last).wait.button(Pad::A, false, device: ids.last).wait(2)
        3.times { confirm(tape, ids.first) }
        tape.wait(2)
        # Skip the briefing, then walk and aim the pad hunters; the unjoined
        # pad pushes its sticks too.
        confirm(tape, ids.first)
        tape.stick(ids.last, move_y: -0.4, look_x: 0.6, look_y: -0.8)
        tape.stick(ids.first, look_x: 0.6, look_y: 0.8) if pad_primary?
        tape.stick(IDLE_PAD, move_y: -0.9, look_x: 0.9, look_y: -0.9)
        tape.wait(6)
        tape.button(Pad::Start, true, device: ids.last).wait.button(Pad::Start, false, device: ids.last).wait(2)
        (ids + [IDLE_PAD]).each { |id| tape.stick(id, move_y: 0, look_x: 0, look_y: 0) }
        tape.wait(4)
        if pad_primary?
          tape.button(Pad::Start, true, device: ids.first).wait.button(Pad::Start, false, device: ids.first)
        else
          tape.tap(Key::Escape)
        end
        tape.wait(1200)
      end
    end

    # P1 confirms: Enter on the keyboard, or A on its pad.
    private def confirm(tape, pad) : Nil
      if pad_primary?
        tape.button(Pad::A, true, device: pad).wait.button(Pad::A, false, device: pad).wait
      else
        tape.tap(Key::Enter).wait
      end
    end

    private def coop_script(world) : Nil
      players = @coop.not_nil!
      ids = coop_ids(players)
      pads = world.resource(Garnet::Input::Devices).gamepads
      case @phase
      when :coop
        if app.classes.size == players && !@seats_checked
          first = pad_primary? ? 0 : 1
          seated = (first...players).map { |seat| pads.device(seat) }
          raise "Lobby seats did not follow Start presses: #{seated}" unless seated == ids
          raise "Unexpected P1 input #{app.primary_input}" unless app.primary_input == (pad_primary? ? :gamepad : :keyboard)
          @seats_checked = true
        end
        if app.menu.state.playing? && game.hunters.size == players
          raise "join/class routing failed" unless game.hunters.last.gun == players % 4
          @phase = :coop_walk
        end
      when :coop_walk
        @play_frames += 1 if app.menu.state.playing?
        if app.menu.screen == :pause
          @pause_clock = game.clock
          guest = game.hunters.last
          raise "P#{players} aim did not reach both axes" unless guest.angle > 0 && guest.pitch > 0
          if pad_primary?
            raise "P1 did not receive its own aim" unless game.hunters.first.angle > 0 && game.hunters.first.pitch < 0
          else
            raise "Unjoined controller took over P1" unless pads.device(0).nil? && game.x == 1.5 && game.pitch.zero?
          end
          @phase = :coop_paused
        end
      when :coop_paused
        if app.menu.state.playing?
          @phase = :coop_shot
        else
          raise "pause advanced the party" unless game.clock == @pause_clock
        end
      when :coop_shot
        if saved.includes?("party-#{players}")
          stage_coop_reveal
          @phase = :coop_reveal
        end
      when :coop_reveal
        if saved.includes?("party-restored") && game.state == :playing
          raise "Missing co-op reveal captures" unless saved.includes?("boss-emerges") && saved.includes?("boss-roar")
          stage_coop_banishment
          @phase = :coop_banish
        end
      when :coop_banish
        if saved.includes?("banishment-3")
          devices = world.resource(Garnet::Input::Devices).gamepads
          puts "COOP_PASS players=#{players} clock=#{game.clock} devices=#{(0...players).map { |seat| devices.device(seat) }} reveal=single death=single"
          report_gc(world)
          world.exit
        end
      end
    end

    @pause_clock = 0.0

    private def stage_coop_reveal : Nil
      game.actors.clear
      game.boss_kill_threshold.times do
        game.hunter.reload_left = 0.0
        game.ammo[game.gun] = GUNS[game.gun].capacity
        game.hunter.cooldown = 0.0
        game.actors << Actor.new('s', game.x + 1.0, game.y, hp: 1)
        raise "Could not stage boss reveal" unless game.fire
      end
    end

    private def stage_coop_banishment : Nil
      boss = game.boss.not_nil!
      actor = game.hunters.last
      eye = Game::EYE_HEIGHT
      x, y = game.open_cells.find! do |x, y|
        dx, dy = boss.x - x - 0.5, boss.y - y - 0.5
        2.0 < Math.hypot(dx, dy) < 5.0 &&
          game.level.district_at(x, y) == boss.district &&
          !game.level.obstruction(x + 0.5, y + 0.5, eye, dx, dy, 0.0, 1.0)
      end
      actor.x, actor.y, actor.z = x + 0.5, y + 0.5, 0.0
      actor.angle = Math.atan2(boss.y - actor.y, boss.x - actor.x)
      actor.pitch = 0.0
      boss.hp = 1
      game.as_hunter(actor) { game.fire }
      raise "Co-op banishment did not start" unless game.state == :banishing && game.finisher == actor
    end

    # -------------------------------------------------------------------------
    # Screenshots

    private def tag(*, check = true) : String?
      menu = app.menu
      if (players = @coop) && @phase == :coop_shot
        return "party-#{players}"
      end
      if game.state == :awakening
        raise "Boss reveal did not take over the screen" if check && app.pane_count != 1
        elapsed = game.awakening_elapsed
        return "boss-emerges" if 0.4 <= elapsed < 0.7
        return "boss-roar" if Game::BOSS_ROAR_AT <= elapsed < Game::BOSS_ROAR_AT + 0.3
        return
      end
      if @coop && @phase == :coop_reveal && game.state == :playing && saved.includes?("boss-roar")
        raise "Co-op panes did not return" if check && app.pane_count != @coop
        return "party-restored"
      end
      if game.state == :banishing
        raise "Banishment did not take over the screen" if check && app.pane_count != 1
        elapsed = game.banishment_elapsed
        # Objective victories (mode tour) banish the horde too; Survive Until
        # Dawn's middle shot catches the sun cresting the skyline.
        prefix = game.mode.boss_hunt? ? "banishment" : "victory-#{mode_key(game.mode)}"
        middle = game.mode.dawn? ? 1.8 : 0.9
        return "#{prefix}-1" if elapsed < 0.4
        return "#{prefix}-2" if middle <= elapsed < middle + 0.15
        # The caption ("THE CURSE BREAKS") appears once the creatures have faded.
        return "#{prefix}-3" if elapsed >= 2.8
        return
      end
      if @phase == :modes
        if app.menu.state.destination? && (reel = app.destination)
          return "destination-#{mode_key(game.mode)}" if reel.elapsed >= 0.5
          return
        end
        if (intro = app.intro) && game.mode.relic_hunt? && intro.caption == game.objective.try(&.clue)
          return "riddle"
        end
        if @step == 12 && @frames >= @staged_at + 4
          return "relic-guards"
        end
        if @step == 22
          return "waypoint-lantern-relay"
        end
      end
      return "settings-#{Menu::TABS[menu.tab].downcase}" if menu.screen == :settings
      return menu.screen.to_s if menu.screen != :play
      if intro = app.intro
        return "intro-#{intro.index + 1}" if intro.caption == intro.line
        return
      end
      if outro = app.outro
        return "outro-#{outro.index + 1}" if outro.caption == outro.line
        return
      end
      return if @coop
      if chart = chart_tag
        return chart
      end
      if @encounter >= 0
        return unless kind = ENCOUNTERS[@encounter]?
        return "effect-#{kind}" if game.wound > 0 && game.source == kind
        return "attack-#{kind}" if game.actors.first?.try(&.attack.> 0)
        return "pursuit-#{kind}"
      end
      if (boss = game.boss) && !saved.includes?("boss") && Math.hypot(boss.x - game.x, boss.y - game.y) < 8 && game.recoil > 0.75
        "boss"
      elsif 0 < game.hunter.reload_left < GUNS[game.gun].reload_time * 0.6 && !saved.includes?("reload")
        "reload"
      elsif game.bell_rings > 0 && game.bell_at_hand && !saved.includes?("swinging-bell")
        "swinging-bell"
      elsif game.falling?
        "ledge-drop"
      elsif game.z == Level::UPPER && game.level.tile(game.x.to_i, game.y.to_i) == '^'
        "upper-passage"
      elsif game.z == 2 && game.level.district_at(game.x, game.y) == :house
        !saved.includes?("house-gallery") ? "house-gallery" : (!saved.includes?("house-flicker") ? "house-flicker" : nil)
      elsif game.z > 0 && game.z < @peak
        "descent"
      elsif game.z > 0 && game.z < 2 && game.z > @peak
        "ascent"
      elsif game.gun > 0 && game.recoil > 0.65 && !saved.includes?("recovered-weapon")
        "recovered-weapon"
      elsif (3..9).includes?(game.x.to_i % Level::SPAN) && (3..9).includes?(game.y.to_i % Level::SPAN)
        game.level.district_at(game.x, game.y).to_s
      end
    end

    private def chart_tag : String?
      if !saved.includes?("branching-chart")
        "branching-chart"
      elsif game.state == :playing && game.bell_rings > 0 && game.clock > 8 && !saved.includes?("explored-chart")
        "explored-chart"
      elsif game.state == :playing && game.boss && !saved.includes?("boss-chart")
        "boss-chart"
      end
    end

    # Checks this frame and has the capture write it as `<tag>.png` the
    # first time each tag appears.
    private def shoot(world : Garnet::World) : Nil
      unless app.drawing?
        @peak = game.z
        return
      end
      name = tag
      @peak = game.z
      return unless name && saved.add?(name)
      # The capture reads the frame back once, writes the shot and hands the
      # same image to the checks.
      @capture.not_nil!.shoot(name) do |image|
        pixels = image.bytes
        # A victory can open on an unlit interior: there, any visible detail
        # will do.
        red, green = name.starts_with?("victory-") ? {70, 40} : {145, 75}
        raise "Blank framebuffer (#{name})" if pixels.each_slice(4).none? { |c| c[0] > red && c[1] > green }
        if name == "house-gallery"
          @lamp_sample = pixels
        elsif name == "house-flicker"
          raise "Static gallery lighting" if pixels == @lamp_sample
        end
      end
    end
  end
end
