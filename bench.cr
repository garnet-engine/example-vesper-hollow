# Simulation cost per frame: `crystal run --release bench.cr`.
require "./game"
frames = 3600
game = Hollow::Game.new(701_i64, [0, 1, 2, 3])
elapsed = Time.measure do
  frames.times { break if {:won, :lost}.includes?(game.state); game.pilot(1.0/60); game.tick(1.0/60) }
end
puts "NEW frames=#{frames} ms_per_frame=#{(elapsed.total_milliseconds / frames).round(4)} clock=#{game.clock.round(3)} kills=#{game.kills} actors=#{game.actors.size} state=#{game.state}"

# Read cost: every creature's position, 100,000 passes.
passes = 100_000
sum = 0.0
handles = Time.measure { passes.times { game.actors.each { |actor| sum += actor.x } } }
query = Time.measure do
  passes.times { game.world.query(Hollow::Body, has: {Hollow::Creature}) { |_, body| sum += body.x } }
end
snapshot = game.actors.to_a
cached = Time.measure { passes.times { snapshot.each { |actor| sum += actor.x } } }
writes = Time.measure { (passes // 10).times { snapshot.each { |actor| actor.x += 0.0 } } }
mut = Time.measure do
  (passes // 10).times { game.world.query(Garnet::Mut(Hollow::Body), has: {Hollow::Creature}) { |_, body| body.x += 0.0 } }
end
empty = Hollow::Game.new(701_i64)
empty.suspended = true
frame = Time.measure { 10_000.times { empty.tick(1.0/60) } }
n = snapshot.size
puts "actors=#{n} ns per creature read: list+handle=#{(handles.total_nanoseconds / passes / n).round(1)} " \
     "query=#{(query.total_nanoseconds / passes / n).round(1)} cached-handle=#{(cached.total_nanoseconds / passes / n).round(1)}; " \
     "ns per write: handle=#{(writes.total_nanoseconds / (passes // 10) / n).round(1)} mut-query=#{(mut.total_nanoseconds / (passes // 10) / n).round(1)}; " \
     "idle world frame=#{(frame.total_microseconds / 10_000).round(2)}us (#{sum.zero?})"
