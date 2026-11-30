module Hollow
  enum Mode
    BossHunt
    Consecration
    RelicHunt
    LanternRelay
    Breakout
    Dawn

    def label : String
      case self
      when .boss_hunt?     then "BOSS HUNT"
      when .consecration?  then "CONSECRATION"
      when .relic_hunt?    then "RELIC HUNT"
      when .lantern_relay? then "LANTERN RELAY"
      when .breakout?      then "BREAKOUT"
      else                      "SURVIVE UNTIL DAWN"
      end
    end

    def briefing : Tuple(String, String, String)
      case self
      when .consecration?
        {"FIND THE CIRCLES SHOWN IN THE REVEAL.", "ONE HUNTER PER CIRCLE. KEEP THEM CLEAR.", "HOLD ALL CIRCLES TOGETHER FOR SEVEN SECONDS."}
      when .relic_hunt?
        {"SOLVE THE RIDDLE. CLEAR THE RELIC GUARDS.", "CARRY THE RELIC BACK TO THE ENTRANCE.", ""}
      when .lantern_relay?
        {"INTERACT TO TAKE, PASS OR DROP THE LANTERN.", "THE BEARER CANNOT FIRE. STAY IN THE LIGHT.", "ESCORT THE LANTERN THROUGH THREE CHECKPOINTS."}
      when .breakout?
        {"THE HUNTER FOLLOWING YOU CANNOT BE KILLED.", "USE BELLS TO BUY TIME AND BREAK CONTACT.", "EVERY HUNTER MUST REACH AN EXIT."}
      when .dawn?
        {"KEEP MOVING AND SURVIVE UNTIL DAWN.", "REINFORCEMENTS COME FASTER AS THE NIGHT PASSES.", "WIN IF ANY HUNTER IS ALIVE AT DAWN."}
      else
        {"CUT DOWN THE HORDE TO DRAW OUT THE BOSS.", "RING BELLS TO SCATTER THE HORDE.", "KILL THE BOSS TO END THE HUNT."}
      end
    end

    def description : String
      case self
      when .boss_hunt?
        "Hunt the horde until its boss appears. Defeat it to lift the curse."
      when .consecration?
        "Hold one circle per hunter. Clear and hold every circle together for seven seconds."
      when .relic_hunt?
        "Solve the opening riddle. Clear the guards and return the hidden relic to the entrance."
      when .lantern_relay?
        "Carry the lantern through three checkpoints. Escort the bearer while its light burns nearby monsters."
      when .breakout?
        "Get every hunter to an exit before the unkillable pursuer catches the party."
      else
        "Stay alive against growing waves. Win when dawn arrives if any hunter is still standing."
      end
    end
  end

  record RelayLight, x : Float64, y : Float64, floor : Float64 do
    RADIUS = 3.25

    def covers?(level : Level, wx : Float64, wy : Float64, height : Float64) : Bool
      (height - floor).abs < 0.85 && (wx - x)**2 + (wy - y)**2 < RADIUS**2 &&
        reaches?(level, wx, wy, height + Game::EYE_HEIGHT)
    end

    def reaches?(level : Level, wx : Float64, wy : Float64, height : Float64) : Bool
      flame = floor + Game::EYE_HEIGHT
      level.obstruction(x, y, flame, wx - x, wy - y, height - flame, 1.0).nil?
    end
  end

  record ObjectiveSite, x : Int32, y : Int32, floor : Float64 do
    def center_x : Float64
      x + 0.5
    end

    def center_y : Float64
      y + 0.5
    end

    def story : Int32
      (floor / Level::UPPER).floor.to_i
    end

    def distance_squared(px, py) : Float64
      (center_x - px)**2 + (center_y - py)**2
    end

    def contains?(px, py, z, radius) : Bool
      (floor - z).abs < 0.42 && distance_squared(px, py) < radius**2
    end
  end

  class Objective
    CAPTURE_SECONDS =  7.0
    CAPTURE_RADIUS  =  2.4
    private REACH           = 1.25
    private HOME            = ObjectiveSite.new(1, 5, 0.0)
    DAWN_AT         = 105.0
    private RELIC_RIDDLES   = {
      "organ"     => "I HAVE BRASS THROATS AND IVORY TEETH.\nI SING WHEN OTHERS LEND ME BREATH.",
      "mausoleum" => "I HAVE A ROOF AND ROOM FOR GUESTS.\nNONE WHO STAY WITH ME DRAW BREATH.",
      "fireplace" => "I EAT WOOD AND LEAVE ONLY ASH.\nMY STONE MOUTH GLOWS WHEN FED.",
      "well"      => "I DRINK THE RAIN AND KEEP THE SKY.\nSEND DOWN A ROPE TO LEARN HOW DEEP.",
      "shrine"    => "I KEEP A LONE FLAME UNDER STONE.\nTHE TREES ARE ALL MY CONGREGATION.",
      "altar"     => "TWIN FLAMES KEEP WATCH AS YOU KNEEL.\nA STONE TABLE SET FOR NO MEAL.",
    }

    getter sites : Array(ObjectiveSite)
    getter item : ObjectiveSite? = nil
    getter carrier : Hunter? = nil
    getter stage = 0
    getter progress = 0.0
    getter clue = ""
    @held_circles = 0
    @contested_circles = 0
    @found_relic = false
    @reached = Set(ObjectiveSite).new

    def initialize(@mode : Mode, game : Game)
      level = game.level
      rng = Random.new(game.seed.to_u64! ^ 0x5349544553_u64)
      @sites = case @mode
               when .consecration?, .lantern_relay?
                 @item = HOME if @mode.lantern_relay?
                 count = @mode.consecration? ? game.hunters.size : 3
                 level.bells.shuffle(random: rng).first(count).map { |x, y| ObjectiveSite.new(x, y, level.surface_height(x, y)) }
               when .relic_hunt?
                 prop = level.props.select { |prop| RELIC_RIDDLES.has_key?(prop.name) }.sample(random: rng)
                 px, py = game.open_cells.select do |x, y|
                   level.base(x, y).zero? && !level.loot.has_key?({x, y}) && !level.bells.includes?({x, y}) &&
                     Math.hypot(x + 0.5 - prop.x, y + 0.5 - prop.y) <= 2.6
                 end.sample(random: rng)
                 @item = ObjectiveSite.new(px, py, 0.0)
                 @clue = RELIC_RIDDLES[prop.name]
                 [HOME]
               when .breakout?
                 outdoors = level.districts.reject { |district| level.indoor?(district) }.shuffle(random: rng)
                 outdoors.first(2).map do |district|
                   x, y = game.open_cells.select do |x, y|
                     level.district_at(x, y) == district && level.base(x, y).zero? &&
                       !level.loot.has_key?({x, y}) && !level.bells.includes?({x, y})
                   end.sample(random: rng)
                   ObjectiveSite.new(x, y, 0.0)
                 end
               else
                 [] of ObjectiveSite
               end
    end

    def current_site : ObjectiveSite?
      sites[stage]?
    end

    def relic_hideout : ObjectiveSite?
      item if @mode.relic_hunt? && !@found_relic
    end

    def active_sites : Array(ObjectiveSite)
      case @mode
      when .lantern_relay?
        current_site.try { |site| [site] } || [] of ObjectiveSite
      when .relic_hunt?
        carrier ? sites : [] of ObjectiveSite
      else
        sites
      end
    end

    def map_sites : Array(ObjectiveSite)
      active_sites.select { |site| @reached.includes?(site) }
    end

    def radius : Float64
      @mode.consecration? ? CAPTURE_RADIUS : REACH
    end

    # Physical visits share a marker independently of the terrain fog.
    def survey(game) : Nil
      sites.each do |site|
        next if @reached.includes?(site)
        if game.hunters.any? { |hunter| hunter.health > 0 && near?(game, site, hunter, radius) }
          @reached.add(site)
        end
      end
    end

    def guidance(game, hunter : Hunter) : ObjectiveSite?
      return if hunter.health.zero?
      return item if @mode.lantern_relay? && item
      marked = map_sites
      return if marked.any? { |site| near?(game, site, hunter, radius) }
      if @mode.consecration?
        unheld = marked.reject { |site| circle_status(site) == :held }
        marked = unheld unless unheld.empty?
      end
      marked.min_by? { |site| site.distance_squared(hunter.x, hunter.y) + (site.floor - hunter.z)**2 }
    end

    def circle_status(site : ObjectiveSite) : Symbol
      bit = 1 << sites.index!(site)
      return :contested unless (@contested_circles & bit).zero?
      (@held_circles & bit).zero? ? :open : :held
    end

    def site_label(site : ObjectiveSite) : String
      case @mode
      when .consecration?  then "CONSECRATION #{sites.index!(site) + 1} / #{sites.size}"
      when .lantern_relay? then "CHECKPOINT #{sites.index!(site) + 1} / #{sites.size}"
      when .breakout?      then "EXIT #{sites.index!(site) + 1} / #{sites.size}"
      when .relic_hunt?    then "RETURN TO THE ENTRANCE"
      else                      raise ArgumentError.new("Mode has no destination")
      end
    end

    def prompt(game) : String?
      case @mode
      when .consecration?
        status = if game.hunters.any? { |hunter| hunter.health.zero? }
                   "REVIVE DOWNED HUNTERS"
                 elsif !@contested_circles.zero?
                   "CIRCLE CONTESTED"
                 elsif @reached.empty?
                   "FIND THE CIRCLES"
                 else
                   "HOLD ALL CIRCLES"
                 end
        "#{status}  #{@held_circles.popcount}/#{sites.size}  #{progress.floor.to_i}/#{CAPTURE_SECONDS.to_i}S"
      when .relic_hunt?
        if carrier
          "CARRY THE RELIC TO THE ENTRANCE"
        elsif @found_relic
          "RECOVER THE DROPPED RELIC"
        elsif (site = relic_hideout) && near?(game, site, game.hunter) && game.relic_guarded?(site)
          "CLEAR THE RELIC GUARDS"
        end
      when .lantern_relay?
        owner = carrier
        if owner
          action = owner == game.hunter ? "CARRY THE LANTERN" : "ESCORT P#{owner.number}"
          "#{action}  /  CHECKPOINT #{stage + 1}/#{sites.size}"
        else
          "INTERACT TO TAKE THE LANTERN"
        end
      when .breakout?
        if game.hunters.any? { |hunter| hunter.health.zero? }
          "REVIVE DOWNED HUNTERS"
        else
          map_sites.empty? ? "FIND AN EXIT" : "EVERY HUNTER MUST REACH AN EXIT"
        end
      else
        left = {(DAWN_AT - game.clock).ceil.to_i, 0}.max
        "SURVIVE UNTIL DAWN  /  #{left}S"
      end
    end

    def interact(game) : Bool
      return false unless @mode.lantern_relay?
      hunter = game.hunter
      if carrier == hunter
        ally = game.hunters.find do |player|
          player != hunter && player.health > 0 && !player.falling &&
            Math.hypot(player.x - hunter.x, player.y - hunter.y) < REACH &&
            (player.z - hunter.z).abs < 0.42 &&
            game.visible?(hunter.x, hunter.y, player.x, player.y, hunter.z, player.z)
        end
        if ally
          @carrier = ally
        else
          drop(game, hunter)
        end
        true
      elsif (site = item) && near?(game, site, hunter)
        take(hunter)
        true
      else
        false
      end
    end

    def advance(game, dt) : Bool
      if (owner = carrier) && owner.health.zero?
        drop(game, owner)
      end
      standing = game.hunters.select { |hunter| hunter.health > 0 }
      return false if standing.empty?
      case @mode
      when .consecration?
        advance_consecration(game, standing, dt)
      when .relic_hunt?
        if (site = item) && (collector = standing.find { |hunter| near?(game, site, hunter) }) &&
           (@found_relic || !game.relic_guarded?(site))
          take(collector)
          @found_relic = true
        end
        !!((owner = carrier) && near?(game, sites.first, owner))
      when .lantern_relay?
        if (owner = carrier) && near?(game, current_site.not_nil!, owner)
          @stage += 1
        end
        stage == sites.size
      when .breakout?
        standing.size == game.hunters.size &&
          standing.all? { |hunter| sites.any? { |site| near?(game, site, hunter) } }
      when .dawn?
        game.clock >= DAWN_AT
      else
        false
      end
    end

    private def advance_consecration(game, standing, dt) : Bool
      @contested_circles = 0
      sites.each_with_index do |site, index|
        if game.actors.any? { |actor| actor.hp > 0 && site.contains?(actor.x, actor.y, actor.z, CAPTURE_RADIUS) &&
           game.visible?(site.center_x, site.center_y, actor.x, actor.y, site.floor, actor.z) }
          @contested_circles |= 1 << index
        end
      end
      candidates = standing.map do |hunter|
        mask = 0
        sites.each_with_index do |site, index|
          bit = 1 << index
          mask |= bit if (@contested_circles & bit).zero? && near?(game, site, hunter, CAPTURE_RADIUS)
        end
        mask
      end
      @held_circles = match_circles(candidates, 0, 0)
      return false unless @held_circles.popcount == sites.size
      @progress = {progress + dt, CAPTURE_SECONDS}.min
      progress >= CAPTURE_SECONDS - 1e-8
    end

    # One hunter can claim only one circle, even if standing in overlapping rings.
    private def match_circles(candidates, hunter, occupied) : Int32
      return occupied if hunter == candidates.size
      best = match_circles(candidates, hunter + 1, occupied)
      remaining = candidates[hunter] & ~occupied
      until remaining.zero?
        bit = remaining & -remaining
        choice = match_circles(candidates, hunter + 1, occupied | bit)
        best = choice if choice.popcount > best.popcount
        break if best.popcount == sites.size
        remaining ^= bit
      end
      best
    end

    private def near?(game, site, hunter, radius = REACH) : Bool
      !hunter.falling && site.contains?(hunter.x, hunter.y, hunter.z, radius) &&
        game.visible?(site.center_x, site.center_y, hunter.x, hunter.y, site.floor, hunter.z)
    end

    private def take(hunter) : Nil
      @carrier = hunter
      @item = nil
    end

    private def drop(game, hunter) : Nil
      cx, cy = hunter.x.floor.to_i, hunter.y.floor.to_i
      @item = HOME
      [{0, 0}].concat(Level::DIRECTIONS).each do |dx, dy|
        x, y = cx + dx, cy + dy
        next unless game.level.inside?(x, y)
        if floor = game.level.standing(x, y, hunter.z, drop: true)
          @item = ObjectiveSite.new(x, y, floor)
          break
        end
      end
      @carrier = nil
    end
  end
end
