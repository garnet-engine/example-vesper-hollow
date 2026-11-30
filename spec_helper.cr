require "spec"
require "./game"

# Collects the sound events of *type* the game emits from now on, as the
# `Soundscape` hears them.
def heard(game : Hollow::Game, type : T.class) : Array(T) forall T
  events = [] of T
  game.world.on_event(type) { |event| events << event }
  events
end
