require "json"
require "garnet-storage"
require "./game"

module Hollow
  enum Screen
    Title
    Settings
    Modes
    Launch
    Seed
    Briefing
    Playing
    # A destination preview over the paused expedition (`DestinationReel`).
    Destination
    Paused
    Epilogue
    Death
    Score
  end

  # The game's preferences, stored in a `Garnet::Settings` (the World
  # resource installed by `Garnet::Storage`). Display and volumes use the
  # engine's fields; the rest are custom values.
  class Settings
    getter store : Garnet::Settings
    private DEFAULT_SIZE = {960, 540}

    def initialize(@store : Garnet::Settings = Garnet::Settings.new)
      if @store.custom?("vesper").nil?
        self.resolution = DEFAULT_SIZE
        @store.set_custom("vesper", 1)
      end
    end

    # Reads *path*, migrating the flat pre-storage format.
    def self.load(path : String) : self
      text = File.read(path)
      any = JSON.parse(text) rescue nil
      if (hash = any.try(&.as_h?)) && !hash.has_key?("version")
        return migrate(hash)
      end
      new(Garnet::Settings.from_json(text))
    rescue File::Error
      new
    end

    # Imports a settings file written before the game used garnet-storage.
    def self.migrate(hash : Hash(String, JSON::Any)) : self
      settings = new
      int = ->(key : String) { hash[key]?.try(&.as_i?) }
      bool = ->(key : String) { hash[key]?.try(&.as_bool?) }
      pair = ->(key : String) { hash[key]?.try(&.as_a?).try { |a| {a[0].as_i, a[1].as_i} if a.size == 2 && a.all?(&.as_i?) } }
      bool.call("smooth").try { |v| settings.smooth = v }
      int.call("brightness").try { |v| settings.brightness = v.clamp(70, 140) }
      bool.call("vsync").try { |v| settings.vsync = v }
      int.call("master").try { |v| settings.master = v.clamp(0, 100) }
      int.call("music").try { |v| settings.music = v.clamp(0, 100) }
      int.call("effects").try { |v| settings.effects = v.clamp(0, 100) }
      pair.call("resolution").try { |v| settings.resolution = v }
      pair.call("fullscreen_resolution").try { |v| settings.fullscreen_resolution = v }
      bool.call("fullscreen").try { |v| settings.fullscreen = v }
      int.call("sensitivity").try { |v| settings.sensitivity = v.clamp(50, 200) }
      bool.call("invert_y").try { |v| settings.invert_y = v }
      bool.call("shake").try { |v| settings.shake = v }
      settings
    end

    # Rewrites a pre-storage settings file at *path* in the storage format.
    def self.migrate_file(path : Path | String) : Nil
      return unless File.exists?(path)
      hash = JSON.parse(File.read(path)).as_h? rescue nil
      return unless hash && !hash.has_key?("version")
      migrate(hash).save(path.to_s)
    end

    def save(path : String) : Nil
      Garnet::Storage.write_atomic(path, @store.to_json)
    end

    def smooth : Bool
      @store.custom(Bool, "smooth", default: false)
    end

    def smooth=(value : Bool)
      @store.set_custom("smooth", value)
    end

    def brightness : Int32
      @store.custom(Int32, "brightness", default: 100, clamp: 70..140)
    end

    def brightness=(value : Int32)
      @store.set_custom("brightness", value)
    end

    def sensitivity : Int32
      @store.custom(Int32, "sensitivity", default: 100, clamp: 50..200)
    end

    def sensitivity=(value : Int32)
      @store.set_custom("sensitivity", value)
    end

    def invert_y : Bool
      @store.custom(Bool, "invert_y", default: false)
    end

    def invert_y=(value : Bool)
      @store.set_custom("invert_y", value)
    end

    def shake : Bool
      @store.custom(Bool, "shake", default: true)
    end

    def shake=(value : Bool)
      @store.set_custom("shake", value)
    end

    def vsync : Bool
      @store.display.vsync
    end

    def vsync=(value : Bool)
      display = @store.display
      display.vsync = value
      @store.display = display
    end

    private def percent(volume : Float32) : Int32
      (volume * 100).round.to_i
    end

    def master : Int32
      percent(@store.master_volume)
    end

    def master=(value : Int32)
      @store.master_volume = value / 100
    end

    def music : Int32
      percent(@store.volume("music"))
    end

    def music=(value : Int32)
      @store.set_volume("music", value / 100)
    end

    def effects : Int32
      percent(@store.volume("sfx"))
    end

    def effects=(value : Int32)
      @store.set_volume("sfx", value / 100)
    end

    def resolution : Tuple(Int32, Int32)
      display = @store.display
      {display.width, display.height}
    end

    def resolution=(value : Tuple(Int32, Int32))
      display = @store.display
      display.width, display.height = value
      @store.display = display
    end

    def fullscreen : Bool
      !@store.display.window_mode.windowed?
    end

    def fullscreen=(value : Bool)
      display = @store.display
      display.window_mode = value ? Garnet::Settings::WindowMode::Fullscreen : Garnet::Settings::WindowMode::Windowed
      @store.display = display
    end

    def fullscreen_resolution : Tuple(Int32, Int32)
      @store.custom(Tuple(Int32, Int32), "fullscreen_resolution", default: {0, 0})
    end

    def fullscreen_resolution=(value : Tuple(Int32, Int32))
      @store.set_custom("fullscreen_resolution", value)
    end

    def look_scale : Float64
      sensitivity / 100.0
    end

    def pitch_scale : Float64
      invert_y ? -look_scale : look_scale
    end

    def adjust(key : Symbol, direction : Int32) : Nil
      return if direction.zero?
      case key
      when :filter      then self.smooth = !smooth
      when :brightness  then self.brightness = (brightness + direction * 10).clamp(70, 140)
      when :vsync       then self.vsync = !vsync
      when :fullscreen  then self.fullscreen = !fullscreen
      when :master      then self.master = (master + direction * 10).clamp(0, 100)
      when :music       then self.music = (music + direction * 10).clamp(0, 100)
      when :effects     then self.effects = (effects + direction * 10).clamp(0, 100)
      when :sensitivity then self.sensitivity = (sensitivity + direction * 10).clamp(50, 200)
      when :invert_y    then self.invert_y = !invert_y
      when :shake       then self.shake = !shake
      end
    end

    def value(key : Symbol, output_size : Tuple(Int32, Int32)?) : String?
      case key
      when :filter     then smooth ? "SMOOTH" : "PIXEL"
      when :brightness then "#{brightness}%"
      when :vsync      then vsync ? "ON" : "OFF"
      when :resolution
        w, h = output_size || resolution
        "#{w} X #{h}"
      when :fullscreen  then fullscreen ? "ON" : "OFF"
      when :master      then "#{master}%"
      when :music       then "#{music}%"
      when :effects     then "#{effects}%"
      when :sensitivity then "#{sensitivity}%"
      when :invert_y    then invert_y ? "ON" : "OFF"
      when :shake       then shake ? "ON" : "OFF"
      end
    end
  end

  class Menu
    LEFT            =  80
    WIDTH           = 320
    MODE_LIST_WIDTH = 164
    ROW             =  20
    TAB_TOP         =  67
    TAB_WIDTH       = WIDTH // 3
    TABS            = {"GRAPHICS", "AUDIO", "GAMEPLAY"}

    private TITLE        = {"START GAME", "SETTINGS", "EXIT GAME"}
    private PAUSE        = {"RESUME", "SETTINGS", "RETURN TO MENU"}
    private ENDING       = {"RETRY", "NEW GAME", "RETURN TO MENU"}
    private LAUNCH       = {"PLAY", "CUSTOM SEED", "BACK"}
    private MODES        = Mode.values.map(&.label) + ["BACK"]
    SEED_KEYS    = {"0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "A", "B", "C", "D", "E", "F", "BACK", "CLEAR", "DEL", "PLAY"}
    SEED_COLUMNS = 4

    def self.format_seed(seed : Int64) : String
      "0X" + seed.to_u64!.to_s(16).upcase.rjust(16, '0')
    end

    # Parses a launch seed (`VESPER_SEED`): hexadecimal with a `0x` prefix,
    # as the end screens show it, or signed decimal.
    def self.parse_seed(value : String) : Int64
      value.downcase.starts_with?("0x") ? value[2..].to_u64(16).to_i64! : value.to_i64
    end

    getter mode = Mode::BossHunt
    getter seed_text = ""
    getter seed_error = false
    getter custom_seed : Int64? = nil
    private GRAPHICS = { {:filter, "IMAGE FILTER"}, {:brightness, "BRIGHTNESS"}, {:vsync, "V-SYNC"}, {:resolution, "RESOLUTION"}, {:fullscreen, "FULLSCREEN"}, {:back, "BACK"} }
    private AUDIO    = { {:master, "MASTER VOLUME"}, {:music, "MUSIC VOLUME"}, {:effects, "EFFECTS VOLUME"}, {:back, "BACK"} }
    private GAMEPLAY = { {:sensitivity, "LOOK SENSITIVITY"}, {:invert_y, "INVERT VERTICAL LOOK"}, {:shake, "SCREEN SHAKE"}, {:back, "BACK"} }

    getter tab = 0

    private def settings_entries : Tuple
      case tab
      when 1 then AUDIO
      when 2 then GAMEPLAY
      else        GRAPHICS
      end
    end

    def setting_key(index = selected) : Symbol
      settings_entries[index][0]
    end

    def step_tab(direction : Int32) : Nil
      return unless screen == :settings && direction != 0
      select_tab((tab + direction) % TABS.size)
    end

    private def select_tab(index : Int32) : Nil
      @tab = index
      @selected = 0
    end

    getter selected = 0
    # The world whose `Screen` state this menu drives. The menu navigates by
    # pushing and popping screens, so Settings and Paused return to whatever
    # opened them.
    getter world : Garnet::World
    @states : Garnet::States(Screen)

    def initialize(@world : Garnet::World = Garnet::World.new)
      @states = @world.resource?(Garnet::States(Screen)) || @world.add_state(Screen::Title)
    end

    def state : Screen
      @states.current
    end

    def screen : Symbol
      case state
      in .title?                            then :title
      in .settings?                         then :settings
      in .modes?                            then :modes
      in .launch?                           then :launch
      in .seed?                             then :seed
      in .briefing?, .playing?, .epilogue?, .destination? then :play
      in .paused?                           then :pause
      in .death?                            then :death
      in .score?                            then :score
      end
    end

    # Shows a top-level screen. `:pause` pushes over the expedition and
    # `:play` resumes it.
    def show(screen : Symbol) : Nil
      case screen
      when :pause       then push(Screen::Paused)
      when :destination then push(Screen::Destination)
      when :play
        state.paused? || state.destination? ? pop : reset(Screen::Playing)
      when :briefing then reset(Screen::Briefing)
      when :epilogue then reset(Screen::Epilogue)
      when :title    then reset(Screen::Title)
      when :death    then reset(Screen::Death)
      when :score    then reset(Screen::Score)
      when :settings then reset(Screen::Settings)
      when :modes    then reset(Screen::Modes)
      when :launch   then reset(Screen::Launch)
      when :seed     then reset(Screen::Seed)
      else                raise ArgumentError.new("Unknown screen #{screen}")
      end
      @selected = 0
    end

    # Screen changes apply at once (`push!`, `pop!`, `set!`): a menu draws
    # and reads keys on its new screen in the same frame.
    private def push(state : Screen) : Nil
      @states.push!(state)
    end

    private def pop : Nil
      @states.pop!
    end

    private def reset(state : Screen) : Nil
      (@states.stack.size - 1).times { @states.pop }
      @states.set!(state)
    end

    def entries
      case screen
      when :title         then TITLE
      when :pause         then PAUSE
      when :settings      then settings_entries.map(&.[1])
      when :modes         then MODES
      when :launch        then LAUNCH
      when :seed          then SEED_KEYS
      when :death, :score then ENDING
      else                     {""}
      end
    end

    def top : Int32
      case screen
      when :settings then 95
      when :modes    then 64
      when :seed     then 103
      when :score    then 186
      when :death    then 178
      else                133
      end
    end

    def move(direction : Int32) : Nil
      if screen == :seed
        column = selected % SEED_COLUMNS
        rows = (SEED_KEYS.size - 1 - column) // SEED_COLUMNS + 1
        row = (selected // SEED_COLUMNS + direction) % rows
        @selected = row * SEED_COLUMNS + column
      else
        @selected = (selected + direction) % entries.size
      end
    end

    def move_seed_horizontal(direction : Int32) : Nil
      return unless screen == :seed
      start = selected // SEED_COLUMNS * SEED_COLUMNS
      width = {SEED_COLUMNS, SEED_KEYS.size - start}.min
      @selected = start + (selected - start + direction) % width
    end

    def type_seed(char : Char) : Nil
      return unless screen == :seed
      char = char.upcase
      if char == 'X' && seed_text == "0"
        @seed_text = ""
      elsif (('0'..'9').includes?(char) || ('A'..'F').includes?(char)) && seed_text.size < 16
        @seed_text += char
      else
        return
      end
      @seed_error = false
    end

    def clear_seed_digit : Nil
      return unless screen == :seed && !seed_text.empty?
      @seed_text = seed_text[0, seed_text.size - 1]
      @seed_error = false
    end

    def start_seed : Symbol
      @custom_seed = seed_text.to_u64?(16).try(&.to_i64!)
      @seed_error = custom_seed.nil?
      seed_error ? :none : :start_custom
    end

    def mode_description : String?
      Mode.values[selected]?.try(&.description) if screen == :modes
    end

    def point(x : Int32, y : Int32) : Bool
      if screen == :settings && LEFT <= x < LEFT + TAB_WIDTH * TABS.size && TAB_TOP <= y < TAB_TOP + ROW
        select_tab((x - LEFT) // TAB_WIDTH)
        return false
      end
      width = screen == :modes ? MODE_LIST_WIDTH : WIDTH
      return false unless LEFT <= x < LEFT + width && y >= top
      row = (y - top) // ROW
      index = row
      if screen == :seed
        column = (x - LEFT) // (WIDTH // SEED_COLUMNS)
        return false if column >= SEED_COLUMNS
        index = row * SEED_COLUMNS + column
      end
      return false if index >= entries.size
      @selected = index
      true
    end

    def confirm : Symbol
      case screen
      when :title, :pause
        if selected == 1
          push(Screen::Settings)
          select_tab(tab)
          :settings
        elsif selected == 0
          if screen == :title
            push(Screen::Modes)
            @selected = 0
            :none
          else
            :resume
          end
        else
          screen == :title ? :exit : :title
        end
      when :settings
        setting_key == :back ? back : :adjust
      when :modes
        return back unless mode = Mode.values[selected]?
        @mode = mode
        push(Screen::Launch)
        @selected = 0
        :none
      when :launch
        case selected
        when 0 then :start_random
        when 1
          @seed_text = ""
          @seed_error = false
          @custom_seed = nil
          push(Screen::Seed)
          @selected = 0
          :none
        else
          back
        end
      when :seed
        key = SEED_KEYS[selected]
        case key
        when "PLAY" then return start_seed
        when "BACK" then return back
        when "DEL"  then clear_seed_digit
        when "CLEAR"
          @seed_text = ""
          @seed_error = false
        else type_seed(key[0])
        end
        :none
      when :death, :score
        {:retry_seed, :retry_random, :title}[selected]
      else
        :none
      end
    end

    def back : Symbol
      case screen
      when :settings
        pop
        @selected = 1
        :none
      when :modes
        pop
        @selected = 0
        :none
      when :launch
        pop
        @selected = mode.value
        :none
      when :seed
        pop
        @selected = 1
        :none
      when :pause         then :resume
      when :score, :death then :title
      else                     :none
      end
    end
  end
end
