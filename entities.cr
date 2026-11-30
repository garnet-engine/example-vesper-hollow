require "garnet-ecs"
require "garnet-ecs/gameplay"
require "garnet-input"

# Generates accessors that read a field from one of the entity's components
# and write it back through `Entity#mut` (a few nanoseconds each). Gameplay
# code keeps reading `actor.x` while the value lives in the World's
# component store.
#
# The AI touches about 25 fields of Body, Creature, Gait and Brain from many
# small helpers. `Entity#with` yields several components at once and serves
# loops that write the same fields repeatedly (`Game#move_actor`), but
# threading those views through every helper would make the AI harder to
# read for little gain: component access is about 2% of a simulation frame.
# The ECS has no declared multi-component view type that would generate
# these accessors, so the handles use this macro.
macro hollow_component_fields(component, *fields)
  {% for field in fields %}
    def {{field.id}}
      @entity[{{component}}].{{field.id}}
    end

    def {{field.id}}=(value)
      @entity.mut({{component}}).{{field.id}} = value
    end
  {% end %}
end

module Hollow
  alias WalkCell = Tuple(Int32, Int32, Float64)

  # ---------------------------------------------------------------------------
  # Components shared by hunters and creatures

  # Position on the level grid. X and Y are tiles; Z is the floor height.
  struct Body < Garnet::Component
    getter x : Float64, y : Float64, z : Float64

    def initialize(@x : Float64, @y : Float64, @z : Float64 = 0.0)
    end
  end

  # ---------------------------------------------------------------------------
  # Creatures

  struct Creature < Garnet::Component
    getter kind : Char, aggression : Float64, hp : Int32, banished : Bool

    def initialize(@kind : Char, @aggression : Float64, @hp : Int32, @banished = false)
    end
  end

  # Walk-cycle state the renderer and the sound system read.
  struct Gait < Garnet::Component
    getter phase : Float64, stride : Float64, moving : Bool

    def initialize(@phase = 0.0, @stride = 0.0, @moving = false)
    end
  end

  # Creature AI state. The `timer` and `attack` countdowns live in the
  # entity's `Garnet::Timers` on the manual clock: the AI advances them only
  # while it is hunting (`Actor#tick_brain`). `lunge` stays a plain value
  # because the wolf's rush reads how much of it each step consumed.
  struct Brain < Garnet::Component
    getter alerted = false, flank : Float64
    getter lunge = 0.0, lunge_x = 0.0, lunge_y = 0.0, shots = 0
    getter stagger_until = 0.0, confused_until = 0.0, wander_at = 0.0, wander_heading = 0.0
    getter reacts_at : Float64? = nil, next_call_at = 0.0
    getter flank_goal : WalkCell? = nil, flank_retry_at = 0.0, flank_hold_until = 0.0
    # Lantern Relay: seconds spent in the lantern's light, whether the
    # creature is falling back after a strike, and its next step out.
    getter relay_exposure = 0.0, relay_retreat = false, relay_escape_step : WalkCell? = nil

    def initialize(@flank : Float64)
    end
  end

  record BossProfile, kind : Char, name : String, sprite : String, health : Int32,
    radius : Float64, height : Float64, aspect : Float64, range : Float64,
    damage : Int32, speed : Float64, windup : Float64, recovery : Float64, roar : Symbol

  struct BossTraits < Garnet::Component
    getter profile : BossProfile, district : Symbol, windup = 0.0, aim = {0.0, 0.0, 0.0}

    def initialize(@profile : BossProfile, @district : Symbol)
    end
  end

  # The unkillable Breakout pursuer.
  struct Pursuit < Garnet::Component
    def initialize
    end
  end

  # A creature that left the expedition at the end of a banishment but is
  # still referenced (the fallen boss, for the epilogue and the score).
  # `ActorList` skips it.
  struct Departed < Garnet::Component
    def initialize
    end
  end

  # A Relic Hunt guard posted around the hidden relic. Guards hold their post
  # and intercept hunters who come close (`Game#guard_relic`).
  struct RelicGuard < Garnet::Component
    def initialize
    end
  end

  # A handle to a creature entity. All state lives in the entity's components.
  struct Actor
    getter entity : Garnet::Entity

    WOLF_WINDUP     = 0.22
    WOLF_RUSH       = 0.48
    ZOMBIE_SPEED    = 0.62
    ZOMBIE_REACTION =  1.3
    ZOMBIE_WINDUP   =  0.9
    ZOMBIE_STRIKE   = 0.28
    HEIGHT          = 1.25
    RADIUS          = 0.38
    SPRITES         = {'s' => "marrow", 'g' => "veil", 'w' => "wolf", 'v' => "cantor", 'z' => "zombie"}
    private FOOTFALLS = ["_step1", "_step2", "_step3", "_step4"]
    private HEALTH    = {'s' => 42, 'v' => 65, 'w' => 82, 'g' => 48, 'z' => 76}

    def initialize(@entity : Garnet::Entity)
    end

    # Builds a detached creature entity. Add it to a game with `game.actors << actor`.
    def self.new(kind : Char, x : Number, y : Number, *, aggression = 1.0, flank = 1.0, hp : Int32? = nil) : Actor
      entity = Garnet::Entity.new
      entity << Body.new(x.to_f64, y.to_f64)
      entity << Creature.new(kind, aggression.to_f64, hp || HEALTH[kind])
      entity << Gait.new
      entity << Brain.new(flank.to_f64)
      entity << Garnet::Timers.new
      entity << Garnet::Timer.new(Time::Span.zero, tag: "flash")
      new(entity)
    end

    hollow_component_fields Body, x, y, z
    hollow_component_fields Creature, hp, banished
    hollow_component_fields Gait, phase, stride, moving
    hollow_component_fields Brain, alerted, flank, lunge, lunge_x, lunge_y, shots,
      stagger_until, confused_until, wander_at, wander_heading, reacts_at, next_call_at,
      flank_goal, flank_retry_at, flank_hold_until, relay_exposure, relay_retreat, relay_escape_step

    # Seconds until the creature may act again, and of its current attack.
    # Both count down on the manual clock and stop at zero.
    {% for counter in %w(timer attack) %}
      def {{counter.id}} : Float64
        @entity.timers[:{{counter.id}}].remaining_seconds
      end

      def {{counter.id}}=(seconds : Float64)
        @entity.timers[:{{counter.id}}].start(seconds, clock: :manual)
      end
    {% end %}

    # Advances `timer` and `attack` by *dt*; the AI calls it while hunting.
    def tick_brain(dt : Float64) : Nil
      @entity.timers.tick(dt)
    end

    def kind : Char
      @entity[Creature].kind
    end

    def aggression : Float64
      @entity[Creature].aggression
    end

    # Hit flash, as a gameplay-kit timer (seconds left).
    def flash : Float64
      @entity[Garnet::Timer].remaining.total_seconds
    end

    def flash=(seconds : Float64)
      @entity << Garnet::Timer.new(seconds.seconds, tag: "flash")
    end

    def boss? : Bool
      @entity.has_component?(BossTraits)
    end

    def guards_relic? : Bool
      @entity.has_component?(RelicGuard)
    end

    def pursuer? : Bool
      @entity.has_component?(Pursuit)
    end

    private def traits : BossTraits
      @entity[BossTraits]
    end

    def profile : BossProfile
      traits.profile
    end

    def district : Symbol
      traits.district
    end

    def name : String
      profile.name
    end

    def windup : Float64
      traits.windup
    end

    def windup=(value : Float64)
      @entity.mut(BossTraits).windup = value
    end

    def aim : Tuple(Float64, Float64, Float64)
      traits.aim
    end

    def aim=(value : Tuple(Float64, Float64, Float64))
      @entity.mut(BossTraits).aim = value
    end

    def height : Float64
      if boss?
        profile.height
      elsif pursuer?
        1.68
      else
        HEIGHT
      end
    end

    def radius : Float64
      boss? ? profile.radius : RADIUS
    end

    def pose : String
      return boss_pose if boss?
      return "remains" if hp <= 0
      name = SPRITES[kind]
      if kind == 'w' && lunge > WOLF_RUSH
        name + "_ready"
      elsif kind == 'z' && attack > ZOMBIE_STRIKE
        name + "_ready"
      elsif attack > 0
        name + (attack > 0.16 ? "_strike" : "_recover")
      elsif moving || kind == 'g'
        cycle = kind == 'g' ? phase * 5 : stride * (kind == 'z' ? 5 : (kind == 'w' ? 6 : 8))
        name + FOOTFALLS[cycle.to_i % FOOTFALLS.size]
      else
        name
      end
    end

    private def boss_pose : String
      suffix = if hp <= 0
                 "_fallen"
               elsif windup > 0
                 "_ready"
               elsif attack > 0
                 "_strike"
               elsif moving
                 (stride * 4).to_i.even? ? "_step1" : "_step2"
               else
                 ""
               end
      profile.sprite + suffix
    end

    def banishment_pose : String
      boss? ? profile.sprite + "_strike" : SPRITES[kind] + "_strike"
    end

    def visual_base : Float64
      z + (hp > 0 && kind == 'g' ? 0.13 + Math.sin(phase * 4.0) * 0.08 : 0.0)
    end

    def opacity_at(x, y, z) : Float64
      return 1.0 unless kind == 'g' && hp > 0
      distance = Math.sqrt((self.x - x)**2 + (self.y - y)**2 + (self.z - z)**2)
      t = ((3.35 - distance) / 2.0).clamp(0.0, 1.0)
      t*t*(3.0 - 2.0*t)
    end

    def shot_distance(x, y, h, dx, dy, rise) : Float64?
      return if hp <= 0
      rx, ry = self.x - x, self.y - y
      forward = rx*dx + ry*dy
      across = rx*dy - ry*dx
      return unless forward > 0 && across.abs < radius
      half = Math.sqrt(radius**2 - across**2)
      return unless span = PropBox.span(h, rise, visual_base, visual_base + height)
      first = {0.0, forward - half, span[0]}.max
      first if first <= {forward + half, span[1]}.min
    end
  end

  module Boss
    PROFILES = {
      BossProfile.new('m', "THE ANTLERED DEAD", "antlered", 416, 0.82, 3.10, 1.26, 8.5, 30, 2.35, 0.83, 1.7, :roar_antlered),
      BossProfile.new('d', "THE CINDER FIEND", "cinder", 494, 0.75, 3.25, 1.18, 12.5, 23, 1.45, 0.64, 1.5, :roar_fiend),
      BossProfile.new('a', "THE PALL WIDOW", "widow", 364, 0.88, 2.38, 1.62, 10.0, 18, 2.55, 0.53, 1.24, :roar_widow),
    }

    def self.new(profile : BossProfile, x : Float64, y : Float64, district : Symbol) : Actor
      actor = Actor.new(profile.kind, x, y, hp: profile.health)
      actor.entity << BossTraits.new(profile, district)
      actor
    end
  end

  module Pursuer
    def self.new(x : Float64, y : Float64) : Actor
      actor = Actor.new('w', x, y)
      actor.entity << Pursuit.new
      actor.alerted = true
      actor
    end
  end

  # ---------------------------------------------------------------------------
  # Bolts

  struct Projectile < Garnet::Component
    getter x : Float64, y : Float64, z : Float64, dx : Float64, dy : Float64, dz : Float64
    getter kind : Char, damage : Int32, district : Symbol?, lifetime : Float64

    def initialize(@x, @y, @dx, @dy, @z, @dz, @kind, @damage, @district, @lifetime)
    end
  end

  struct Bolt
    getter entity : Garnet::Entity

    def initialize(@entity : Garnet::Entity)
    end

    def self.new(x : Float64, y : Float64, dx : Float64, dy : Float64, z = 0.55, dz = 0.0, *, kind = 's', damage = 8,
                 district : Symbol? = nil, lifetime = Float64::INFINITY) : Bolt
      entity = Garnet::Entity.new
      entity << Projectile.new(x, y, dx, dy, z, dz, kind, damage, district, lifetime)
      new(entity)
    end

    hollow_component_fields Projectile, x, y, z, lifetime

    def dx : Float64
      @entity[Projectile].dx
    end

    def dy : Float64
      @entity[Projectile].dy
    end

    def dz : Float64
      @entity[Projectile].dz
    end

    def kind : Char
      @entity[Projectile].kind
    end

    def damage : Int32
      @entity[Projectile].damage
    end

    def district : Symbol?
      @entity[Projectile].district
    end
  end

  # ---------------------------------------------------------------------------
  # Effects

  # A spark or blood fragment. Its `Garnet::Lifetime` removes it after
  # `LIFETIME`; the view animates it from `born` on the expedition clock.
  struct Particle < Garnet::Component
    LIFETIME = 0.72
    getter x : Float64, y : Float64, height : Float64, dx : Float64, dy : Float64
    getter lift : Float64, born : Float64, blood : Bool

    def initialize(@x, @y, @height, @dx, @dy, @lift, @born, @blood)
    end
  end

  # A remains decal left where a creature was hit. The oldest are trimmed first.
  struct Spatter < Garnet::Component
    getter x : Float64, y : Float64, seed : Int32, z : Float64

    def initialize(@x : Float64, @y : Float64, @seed : Int32, @z : Float64)
    end
  end

  # ---------------------------------------------------------------------------
  # Pickups: one entity per supply spot, restocked by a gameplay-kit timer.

  struct Pickup < Garnet::Component
    getter cell : Cell, kind : Char, stocked : Bool

    def initialize(@cell : Cell, @kind : Char, @stocked = true)
    end
  end

  # ---------------------------------------------------------------------------
  # Bells: one entity per bell, found by cell (`Game#bell_swing_age`).

  struct Bell < Garnet::Component
    # The expedition clock when the bell last rang.
    getter cell : Cell, rung_at : Float64?

    def initialize(@cell : Cell, @rung_at : Float64? = nil)
    end
  end

  # ---------------------------------------------------------------------------
  # Hunters

  struct HunterTag < Garnet::Component
    getter number : Int32

    def initialize(@number : Int32)
    end
  end

  struct Aim < Garnet::Component
    getter angle = 0.0, pitch = 0.0

    def initialize
    end
  end

  struct Vitality < Garnet::Component
    getter health = 100, source = ' '

    def initialize
    end
  end

  struct Stance < Garnet::Component
    getter story = 0, falling = false, fall_speed = 0.0
    getter survey_origin : Tuple(Int32, Int32, Float64)? = nil

    def initialize
    end
  end

  # The equipped gun, and which guns the hunter owns and their magazines
  # (by gun slot; read and written through `Hunter#owned` and `#ammo`).
  struct Arsenal < Garnet::Component
    getter gun : Int32, reload_left = 0.0
    getter owned = StaticArray(Bool, 4).new(false), ammo = StaticArray(Int32, 4).new(0)

    def initialize(@gun : Int32, capacity : Int32)
      @owned[gun] = true
      @ammo[gun] = capacity
    end
  end

  {% for field, type in {owned: Bool, ammo: Int32} %}
    # A hunter's `Arsenal#{{field.id}}` by gun slot. Writes such as
    # `hunter.{{field.id}}[slot] = value` go to the component.
    struct Arsenal{{field.id.capitalize}}
      include Indexable({{type}})

      def initialize(@entity : Garnet::Entity)
      end

      def size : Int32
        4
      end

      def unsafe_fetch(index : Int) : {{type}}
        @entity[Arsenal].{{field.id}}.unsafe_fetch(index)
      end

      def []=(index : Int, value : {{type}}) : {{type}}
        arsenal = @entity.mut(Arsenal)
        slots = arsenal.{{field.id}}
        slots[index] = value
        arsenal.{{field.id}} = slots
        value
      end
    end
  {% end %}

  struct Hud < Garnet::Component
    getter notice = "", chart = false, chart_story : Int32? = nil

    def initialize
    end
  end

  struct Routes < Garnet::Component
    getter route_goal : WalkCell? = nil
    getter routes = {} of WalkCell => WalkCell
    getter spawn_positions = [] of Tuple(WalkCell, Int32)

    def initialize
    end
  end

  struct Hunter
    getter entity : Garnet::Entity
    RECOIL_SECONDS = 0.25

    def initialize(@entity : Garnet::Entity)
    end

    def self.new(number : Int32, gun : Int32) : Hunter
      entity = Garnet::Entity.new
      entity << HunterTag.new(number)
      entity << Garnet::Input::Player.new(number - 1)
      entity << Body.new(1.5, 5.5)
      entity << Aim.new
      entity << Vitality.new
      entity << Stance.new
      entity << Arsenal.new(gun, GUNS[gun].capacity)
      entity << Hud.new
      entity << Routes.new
      entity << Garnet::Timers.new
      entity << Garnet::Cooldown.new(Time::Span.zero, tag: "fire")
      new(entity)
    end

    def number : Int32
      @entity[HunterTag].number
    end

    hollow_component_fields Body, x, y, z
    hollow_component_fields Aim, angle, pitch
    hollow_component_fields Vitality, health, source
    hollow_component_fields Stance, story, falling, fall_speed, survey_origin
    hollow_component_fields Arsenal, gun, reload_left
    hollow_component_fields Hud, notice, chart, chart_story
    hollow_component_fields Routes, route_goal

    def owned : ArsenalOwned
      ArsenalOwned.new(@entity)
    end

    def ammo : ArsenalAmmo
      ArsenalAmmo.new(@entity)
    end

    def routes : Hash(WalkCell, WalkCell)
      @entity[Routes].routes
    end

    def spawn_positions : Array(Tuple(WalkCell, Int32))
      @entity[Routes].spawn_positions
    end

    # Seconds until the gun can fire again (gameplay-kit `Cooldown`).
    def cooldown : Float64
      @entity[Garnet::Cooldown].remaining.total_seconds
    end

    def cooldown=(seconds : Float64)
      @entity << Garnet::Cooldown.new({seconds, 0.0}.max.seconds, ready: seconds <= 0, tag: "fire")
    end

    # Ward, wound, hit and notice countdowns in seconds (gameplay-kit `Timers`).
    {% for timer in %w(ward wound hit notice_time) %}
      def {{timer.id}} : Float64
        @entity.timers[:{{timer.gsub(/_time/, "").id}}].remaining.total_seconds
      end

      def {{timer.id}}=(seconds : Float64)
        @entity.timers[:{{timer.gsub(/_time/, "").id}}].start({seconds, 0.0}.max.seconds)
      end
    {% end %}

    # Recoil decays linearly from 1 to 0 over `RECOIL_SECONDS`.
    def recoil : Float64
      @entity.timers[:recoil].remaining.total_seconds / RECOIL_SECONDS
    end

    def recoil=(value : Float64)
      @entity.timers[:recoil].start({value * RECOIL_SECONDS, 0.0}.max.seconds)
    end
  end


  # ---------------------------------------------------------------------------
  # Views of the expedition's entities. Every expedition entity is a child of
  # the expedition's root entity (`Game#adopt`), so `Game#dispose` destroys
  # them together.
  #
  # Creatures and remains decals keep spawn order (`World#keep_order`): the
  # AI consumes shared random streams per creature, and the oldest decals are
  # trimmed first.

  # Creatures in spawn order.
  class ActorList
    include Enumerable(Actor)

    def initialize(@world : Garnet::World, @root : Garnet::Entity)
      @world.keep_order(Creature)
    end

    def <<(actor : Actor) : self
      @world.adopt(actor.entity, parent: @root)
      self
    end

    def concat(actors : Enumerable(Actor)) : self
      actors.each { |actor| self << actor }
      self
    end

    def each(& : Actor ->) : Nil
      @world.query(Creature, without: {Departed}) { |entity, _| yield Actor.new(entity) }
    end

    def delete(actor : Actor) : Nil
      @world.destroy(actor.entity)
    end

    def clear : Nil
      each { |actor| delete(actor) }
    end

    def size : Int32
      @world.count(Creature) - @world.count(Departed)
    end

    # The most recently spawned creature.
    def last : Actor
      to_a.last
    end

    # Destroys and returns the most recently spawned creature.
    def pop : Actor
      last.tap { |actor| delete(actor) }
    end
  end

  # Projectiles in flight.
  class BoltList
    include Enumerable(Bolt)

    def initialize(@world : Garnet::World, @root : Garnet::Entity)
    end

    def <<(bolt : Bolt) : self
      @world.adopt(bolt.entity, parent: @root)
      self
    end

    def each(& : Bolt ->) : Nil
      @world.query(Projectile) { |entity, _| yield Bolt.new(entity) }
    end

    def clear : Nil
      each { |bolt| @world.destroy(bolt.entity) }
    end

    def empty? : Bool
      @world.count(Projectile).zero?
    end
  end

  # Sparks and blood fragments; each expires through its `Garnet::Lifetime`.
  class ImpactList
    include Enumerable(Particle)

    def initialize(@world : Garnet::World, @root : Garnet::Entity)
    end

    def <<(particle : Particle) : self
      @world.spawn(particle, Garnet::Lifetime.new(Particle::LIFETIME.seconds), parent: @root)
      self
    end

    def each(& : Particle ->) : Nil
      @world.query(Particle) { |_, particle| yield particle }
    end

    def clear : Nil
      @world.query(Particle) { |entity, _| @world.destroy(entity) }
    end

    def empty? : Bool
      @world.count(Particle).zero?
    end
  end

  # Remains decals, oldest first.
  class StainList
    include Enumerable(Spatter)

    def initialize(@world : Garnet::World, @root : Garnet::Entity)
      @world.keep_order(Spatter)
    end

    def <<(spatter : Spatter) : self
      @world.spawn(spatter, parent: @root)
      self
    end

    def each(& : Spatter ->) : Nil
      @world.query(Spatter) { |_, spatter| yield spatter }
    end

    def size : Int32
      @world.count(Spatter)
    end

    # Removes the oldest decal.
    def shift : Spatter?
      entity, spatter = @world.first?(Spatter) || return
      @world.destroy(entity)
      spatter
    end
  end

  # Supply spots by cell, found through a `World#index` of their `Pickup`
  # components. Stock state lives in the components; a paused `Garnet::Timer`
  # restarts when an item is taken and restocks it when it finishes.
  class ItemMap
    @cells : Garnet::Index(Pickup, Cell)

    def initialize(@world : Garnet::World, @root : Garnet::Entity, loot : Hash(Cell, Char))
      @cells = @world.index(Pickup, &.cell)
      loot.each { |cell, kind| self[cell] = kind }
    end

    # The supply spot at *cell*, stocked or not.
    def entity?(cell : Cell) : Garnet::Entity?
      @cells.first?(cell)
    end

    def []?(cell : Cell) : Char?
      return unless entity = entity?(cell)
      pickup = entity[Pickup]
      pickup.kind if pickup.stocked
    end

    def [](cell : Cell) : Char
      self[cell]? || raise KeyError.new("No item at #{cell}")
    end

    def []=(cell : Cell, kind : Char) : Char
      if entity = entity?(cell)
        entity << Pickup.new(cell, kind)
      else
        restock = Garnet::Timer.new(Time::Span.zero, tag: "restock")
        restock.pause
        @world.spawn(Pickup.new(cell, kind), restock, parent: @root)
      end
      kind
    end

    # Takes the item and schedules its return after *cooldown* seconds.
    def take(cell : Cell, cooldown : Float64) : Nil
      entity = entity?(cell).not_nil!
      entity.mut(Pickup).stocked = false
      entity << Garnet::Timer.new(cooldown.seconds, tag: "restock")
    end

    def delete(cell : Cell) : Char?
      kind = self[cell]?
      entity?(cell).try { |entity| entity.mut(Pickup).stocked = false }
      kind
    end

    def has_key?(cell : Cell) : Bool
      !self[cell]?.nil?
    end

    # Stocked supplies by cell, in spawn order.
    def to_h : Hash(Cell, Char)
      hash = {} of Cell => Char
      @world.query(Pickup) { |_, pickup| hash[pickup.cell] = pickup.kind if pickup.stocked }
      hash
    end

    delegate each, each_key, values, key_for, find, includes?, size, empty?, to: to_h

    def ==(other : ItemMap) : Bool
      to_h == other.to_h
    end

    # Stops following the world.
    def close : Nil
      @cells.close
    end
  end
end
