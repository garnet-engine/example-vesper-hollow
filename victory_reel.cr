require "./outro"
require "./destination_reel"

module Hollow
  # Frames the objective and a real creature for the shared banishment.
  class VictoryReel
    private CUT_AT      = 1.45
    private DAWN_CUT_AT = 1.95
    DAWN_LIGHT  = 0.78
    SUN_OFFSET  = 0.20
    @opening : Camera
    @closeup : Camera?
    @circle : ObjectiveSite?
    @mode : Mode

    def initialize(game : Game, boss_camera : Camera? = nil)
      @mode = game.mode
      survivor = game.finisher || game.hunters.find! { |hunter| hunter.health > 0 }
      fallback = Camera.new(survivor.x, survivor.y, survivor.z + Game::EYE_HEIGHT, survivor.angle, survivor.pitch)
      if boss_camera
        @opening = boss_camera
      else
        enemies = game.actors.select(&.banished).sort_by { |actor| (actor.x - survivor.x)**2 + (actor.y - survivor.y)**2 }
        if @mode.dawn? && (outdoor = enemies.find_value { |actor| frame_enemy(game.level, actor, outdoors: true) })
          @opening = outdoor
        else
          closeup = enemies.find_value { |actor| frame_enemy(game.level, actor) }
          @opening = if @mode.dawn?
                       @closeup = closeup
                       frame_sky(game) || fallback
                     elsif @mode.consecration? && (preview = DestinationReel.prepare(game, Set(ObjectiveSite).new))
                       @circle, @closeup = preview.site, closeup
                       preview.camera
                     else
                       closeup || fallback
                     end
        end
      end
    end

    def camera(elapsed : Float64) : Camera
      elapsed >= (@mode.dawn? ? DAWN_CUT_AT : CUT_AT) ? @closeup || @opening : @opening
    end

    def sun_rise(elapsed : Float64) : Float64?
      return unless @mode.dawn? && (@closeup.nil? || elapsed < DAWN_CUT_AT)
      smoothstep(elapsed / 2.35)
    end

    def circle(elapsed : Float64) : ObjectiveSite?
      @circle if @closeup.nil? || elapsed < CUT_AT
    end

    def light(elapsed : Float64) : Float64
      return 0.0 unless @mode.dawn?
      DAWN_LIGHT * smoothstep(elapsed / Game::BANISHMENT_DURATION)
    end

    private def smoothstep(value : Float64) : Float64
      t = value.clamp(0.0, 1.0)
      t*t*(3.0 - 2.0*t)
    end

    private def frame_enemy(level, actor : Actor, *, outdoors = false) : Camera?
      return if outdoors && level.ceiling(actor.x.floor.to_i, actor.y.floor.to_i) < Level::OPEN_AIR
      {3.6, 2.45, 1.65}.each do |distance|
        12.times do |sector|
          angle = sector*Math::TAU/12
          dx, dy = Math.cos(angle), Math.sin(angle)
          x, y, eye = actor.x - dx*distance, actor.y - dy*distance, actor.z + 0.94
          next if level.obstruction(x, y, eye, dx*distance, dy*distance, actor.height * 0.60 - 0.94, 1.0)
          next if outdoors && !sky_open?(level, x, y, eye, angle)
          return Camera.new(x, y, eye, angle, outdoors ? 0.04 : -0.07)
        end
      end
    end

    private def frame_sky(game : Game) : Camera?
      level = game.level
      game.open_cells.each do |cx, cy|
        next if level.ceiling(cx, cy) < Level::OPEN_AIR
        x, y, eye = cx + 0.5, cy + 0.5, level.base(cx, cy) + 1.25
        8.times do |sector|
          angle = sector*Math::TAU/8
          return Camera.new(x, y, eye, angle, 0.06) if sky_open?(level, x, y, eye, angle)
        end
      end
    end

    private def sky_open?(level, x, y, eye, angle) : Bool
      return false if level.ceiling(x.floor.to_i, y.floor.to_i) < Level::OPEN_AIR
      heading = angle + SUN_OFFSET
      dx, dy = Math.cos(heading), Math.sin(heading)
      !level.obstruction(x, y, eye, dx, dy, 0.17, 6.0)
    end
  end
end
