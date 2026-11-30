require "./intro"

module Hollow
  # A brief shared view of each newly active destination. The chart learns
  # about the site through the objective's survey independently of this reel.
  class DestinationReel
    SHOT_SECONDS = 2.0
    private alias Point = Tuple(Float64, Float64, Float64)
    private record Shot, site : ObjectiveSite, label : String, start : Point, finish : Point do
      def at(t : Float64) : Point
        {start[0] + (finish[0] - start[0])*t, start[1] + (finish[1] - start[1])*t,
         start[2] + (finish[2] - start[2])*t}
      end
    end

    getter elapsed = 0.0

    def self.prepare(game : Game, shown : Set(ObjectiveSite)) : self?
      return unless objective = game.objective
      shots = objective.active_sites.compact_map do |site|
        stage(game, site, objective.site_label(site)) if shown.add?(site)
      end
      new(shots) unless shots.empty?
    end

    private def initialize(@shots : Array(Shot))
    end

    def advance(dt : Float64) : Nil
      @elapsed = {elapsed + dt, @shots.size * SHOT_SECONDS}.min
    end

    def finished? : Bool
      elapsed >= @shots.size * SHOT_SECONDS
    end

    def index : Int32
      {(elapsed / SHOT_SECONDS).to_i, @shots.size - 1}.min
    end

    def site : ObjectiveSite
      @shots[index].site
    end

    def label : String
      @shots[index].label
    end

    def camera : Camera
      shot = @shots[index]
      t = ((elapsed - index * SHOT_SECONDS) / SHOT_SECONDS).clamp(0.0, 1.0)
      x, y, eye = shot.at(t*t*(3.0 - 2.0*t))
      dx, dy = site.center_x - x, site.center_y - y
      Camera.new(x, y, eye, Math.atan2(dy, dx), Math.atan2(site.floor + 0.35 - eye, Math.hypot(dx, dy)))
    end

    private def self.stage(game, site, label) : Shot
      level = game.level
      x, y, z = site.center_x, site.center_y, site.floor
      district = level.district_at(x, y)
      bearing = Math.atan2(game.y - y, game.x - x)
      {3.2, 2.4, 1.55, 0.85, 0.30}.each do |radius|
        {1.45, 1.0, 0.67}.each do |height|
          16.times do |sector|
            angle = bearing + sector * Math::TAU / 16
            turn = level.indoor?(district) ? 0.18 : 0.30
            ending = radius * 0.83
            start = {x + radius*Math.cos(angle - turn), y + radius*Math.sin(angle - turn), z + height}
            finish = {x + ending*Math.cos(angle + turn), y + ending*Math.sin(angle + turn), z + height - 0.10}
            next if level.obstruction(*start, finish[0] - start[0], finish[1] - start[1], finish[2] - start[2], 1.0)
            shot = Shot.new(site, label, start, finish)
            next unless (0..4).all? do |step|
                          cx, cy, eye = shot.at(step / 4.0)
                          level.district_at(cx, cy) == district &&
                          level.obstruction(cx, cy, eye, x - cx, y - cy, z + 0.35 - eye, 1.0).nil?
                        end
            return shot
          end
        end
      end
      # Reachable sites have room at their center, even in a tight alcove.
      eye = {x - 0.10, y, z + Game::EYE_HEIGHT}
      Shot.new(site, label, eye, eye)
    end
  end
end
