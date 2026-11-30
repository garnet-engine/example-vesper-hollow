require "./game"

module Hollow
  record Camera, x : Float64, y : Float64, eye : Float64, angle : Float64, pitch : Float64

  # Plays a local reel of the generated level without advancing the live expedition.
  class Intro
    SHOT_SECONDS       = 3.6
    LETTERS_PER_SECOND =  22
    @lines : Tuple(String, String, String)
    @riddle : String?
    private alias Point = Tuple(Float64, Float64, Float64)

    private record Shot, district : Symbol, start : Point, finish : Point, actor : Actor, home : Point, target : Point

    getter elapsed = 0.0
    @shots : Array(Shot)

    def initialize(game : Game)
      rng = Random.new(game.seed.to_u64! ^ 0x7c14b823_9a55_u64)
      @lines = game.mode.briefing
      @riddle = game.objective.try(&.clue) if game.mode.relic_hunt?
      creatures = game.actors.to_a.shuffle(random: rng)
      @shots = [] of Shot
      @lines.size.times do |style|
        # Alternate indoor and outdoor scenes when both can be staged safely.
        previous = @shots.last?.try { |shot| game.level.indoor?(shot.district) }
        choices = creatures.reject { |actor| @shots.any? { |shot| shot.district == game.level.district_at(actor.x, actor.y) } }
        choices = choices.sort_by { |actor| game.level.indoor?(game.level.district_at(actor.x, actor.y)) == previous ? 1 : 0 }
        choices.each do |actor|
          if shot = stage(game, actor, style, rng)
            @shots << shot
            break
          end
        end
      end
      pose_patrol unless @shots.empty?
    end

    def advance(dt : Float64) : Nil
      @elapsed = {elapsed + dt, duration}.min
      pose_patrol unless @shots.empty?
    end

    def finished? : Bool
      @riddle.nil? && elapsed >= duration
    end

    def riddle_pending? : Bool
      !!((riddle = @riddle) && caption != riddle)
    end

    # A skip reveals the clue in full. A second confirmation starts the hunt.
    def reveal_riddle : Bool
      return false unless riddle_pending?
      advance(duration - elapsed)
      true
    end

    def index : Int32
      {(elapsed / SHOT_SECONDS + 1e-9).to_i, @shots.size - 1}.min
    end

    def district : Symbol
      @shots[index].district
    end

    def line : String
      if (riddle = @riddle) && index == @shots.size - 1
        riddle
      else
        @lines[index]
      end
    end

    def caption : String
      line[0, {line.size, (shot_time * LETTERS_PER_SECOND).to_i}.min]
    end

    def actors : Tuple(Actor)
      {@shots[index].actor}
    end

    def camera : Camera
      shot = @shots[index]
      x, y, eye = between(shot.start, shot.finish, progress)
      actor = shot.actor
      dx, dy = actor.x - x, actor.y - y
      pitch = Math.atan2(actor.visual_base + 0.68 - eye, Math.hypot(dx, dy))
      Camera.new(x, y, eye, Math.atan2(dy, dx), pitch)
    end

    private def duration : Float64
      @shots.size * SHOT_SECONDS
    end

    private def shot_time : Float64
      {elapsed - index * SHOT_SECONDS, 0.0}.max
    end

    private def progress : Float64
      t = (shot_time / SHOT_SECONDS).clamp(0.0, 1.0)
      t*t*(3.0 - 2.0*t)
    end

    private def between(a : Point, b : Point, t : Float64) : Point
      {a[0] + (b[0] - a[0])*t, a[1] + (b[1] - a[1])*t, a[2] + (b[2] - a[2])*t}
    end

    private def pose_patrol : Nil
      shot = @shots[index]
      actor = shot.actor
      actor.x, actor.y, actor.z = between(shot.home, shot.target, progress)
      actor.stride = Math.hypot(actor.x - shot.home[0], actor.y - shot.home[1])
      actor.phase = elapsed
      actor.moving = true
    end

    private def stage(game, actor, style, rng) : Shot?
      level = game.level
      district = level.district_at(actor.x, actor.y)
      home = {actor.x, actor.y, actor.z}
      patrols = [{actor.x, actor.y, actor.z}]
      directions = Level::DIRECTIONS.shuffle(random: rng)
      [0.45, 0.95].each do |length|
        directions.each do |dx, dy|
          next unless (1..5).all? do |i|
                        x, y = actor.x + dx*i*length/5, actor.y + dy*i*length/5
                        level.district_at(x, y) == district && level.floor_at(x.to_i, y.to_i, actor.z) == actor.z &&
                        game.fits?(x, y, actor.z)
                      end
          patrols.unshift({actor.x + dx*length, actor.y + dy*length, actor.z})
        end
      end
      angles = (0...16).to_a.shuffle(random: rng)
      [3.8, 2.8, 1.85].each do |distance|
        patrols.each do |target|
          angles.each do |sector|
            angle = sector * Math::TAU / 16
            dx, dy = Math.cos(angle), Math.sin(angle)
            # Low push, raised diagonal glide, and lateral track.
            first_height, last_height = [{0.67, 0.94}, {1.9, 1.25}, {0.9, 1.15}][style]
            spread = style == 0 ? 0.57 : 0.88
            start = {actor.x + dx*distance - dy*spread, actor.y + dy*distance + dx*spread, actor.z + first_height}
            finish_distance = style == 0 ? distance - 0.70 : distance
            finish = {actor.x + dx*finish_distance + dy*spread, actor.y + dy*finish_distance - dx*spread, actor.z + last_height}
            next if level.obstruction(*start, finish[0] - start[0], finish[1] - start[1], finish[2] - start[2], 1.0)
            next unless (0..24).all? do |i|
                          u = i / 24.0
                          t = u*u*(3.0 - 2.0*u)
                          x, y, eye = between(start, finish, t)
                          tx, ty, tz = between(home, target, t)
                          level.district_at(x, y) == district && {0.62, 0.73, 0.86}.all? do |height|
                            level.obstruction(x, y, eye, tx - x, ty - y, tz + height - eye, 1.0).nil?
                          end
                        end
            return Shot.new(district, start, finish, Actor.new(actor.kind, actor.x, actor.y), home, target)
          end
        end
      end
      nil
    end
  end
end
