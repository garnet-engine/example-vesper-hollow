module Hollow
  # The expedition's gameplay systems. `Game` adds this plugin to its World;
  # every system reads the `Game` resource.
  #
  # | System              | Phase        | Order |
  # | ------------------- | ------------ | ----- |
  # | `hollow.cinematics` | `Update`     | 0     |
  # | `hollow.hunters`    | `Update`     | 10    |
  # | `hollow.director`   | `Update`     | 20    |
  # | `hollow.creatures`  | `Update`     | 30    |
  # | `hollow.bolts`      | `PostUpdate` | 0     |
  # | `hollow.objective`  | `PostUpdate` | 10    |
  #
  # Hunter controls run in `Update` before order 0 (see `Controls`). The
  # gameplay-kit timers run at order -1000.
  class Simulation
    include Garnet::Plugin

    def build(world : Garnet::World) : Nil
      schedule = world.schedule
      playing = ->(w : Garnet::World) { w.resource?(Game).try { |game| game.ticking? && game.state == :playing } || false }
      ticking = ->(w : Garnet::World) { w.resource?(Game).try(&.ticking?) || false }
      schedule.add(:update, 0, name: "hollow.cinematics") do |w, seconds|
        w.resource?(Game).try { |game| game.begin_tick(seconds) }
      end
      schedule.add(:update, 10, name: "hollow.hunters", run_if: playing) do |w, seconds|
        (game = w.resource(Game)).advance_hunters(game.step(seconds))
      end
      schedule.add(:update, 20, name: "hollow.director", run_if: playing) do |w, seconds|
        (game = w.resource(Game)).direct(game.step(seconds))
      end
      schedule.add(:update, 30, name: "hollow.creatures", run_if: playing) do |w, seconds|
        (game = w.resource(Game)).advance_creatures(game.step(seconds))
      end
      schedule.add(:post_update, 0, name: "hollow.bolts", run_if: ticking) do |w, seconds|
        (game = w.resource(Game)).advance_bolts(game.step(seconds))
      end
      schedule.add(:post_update, 10, name: "hollow.objective", run_if: ticking) do |w, seconds|
        (game = w.resource(Game)).advance_objective(game.step(seconds))
      end
    end
  end
end
