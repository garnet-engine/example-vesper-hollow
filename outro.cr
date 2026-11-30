require "./intro"

module Hollow
  # Camera-only epilogue. The completed run stays frozen during playback.
  class Outro
    SHOT_SECONDS = 3.4
    private LINES        = {"THE HUNT IS OVER.", "THE DEAD LOSE THEIR HOLD.", "DAWN RETURNS TO VESPER HOLLOW."}
    private record Shot, x : Float64, y : Float64, dx : Int32, dy : Int32
    @shots : Array(Shot)
    getter elapsed = 0.0

    def initialize(game : Game)
      level = game.level
      rng = Random.new(game.seed.to_u64! ^ 0x4441574e_u64)
      cells = game.open_cells.shuffle(random: rng)
      @shots = [:street, :yard, :court].map do |district|
        choices = cells.select { |x, y| level.district_at(x, y) == district }
        choices.flat_map do |x, y|
          Level::DIRECTIONS.compact_map do |dx, dy|
            wx, wy = x + 0.5, y + 0.5
            next if level.obstruction(wx, wy, 1.18, -dy * 0.7, dx * 0.7, 0.25, 1.0)
            range = level.obstruction(wx, wy, 1.25, dx.to_f64, dy.to_f64, 0.0, 10.0) || 10.0
            {range, Shot.new(wx, wy, dx, dy)}
          end
        end.max_by?(&.[0]).try(&.[1]) || Shot.new(game.x, game.y, 1, 0)
      end
    end

    def advance(dt : Float64) : Nil
      @elapsed = {elapsed + dt, duration}.min
    end

    def finish : Nil
      @elapsed = duration
    end

    def finished? : Bool
      elapsed >= duration
    end

    def index : Int32
      {(elapsed / SHOT_SECONDS).floor.to_i, LINES.size - 1}.min
    end

    def line : String
      LINES[index]
    end

    def caption : String
      line[0, {line.size, (shot_time * Intro::LETTERS_PER_SECOND).to_i}.min]
    end

    private def shot_time : Float64
      elapsed - index * SHOT_SECONDS
    end

    def dawn : Float64
      elapsed / duration
    end

    private def duration : Float64
      SHOT_SECONDS * LINES.size
    end

    def camera : Camera
      shot = @shots[index]
      t = (shot_time / SHOT_SECONDS).clamp(0.0, 1.0)
      t = t*t*(3 - 2*t)
      Camera.new(shot.x - shot.dy * 0.7 * t, shot.y + shot.dx * 0.7 * t,
        1.18 + 0.25 * t, Math.atan2(shot.dy, shot.dx) + (t - 0.5) * 0.30, -0.06 + t * 0.12)
    end
  end
end
