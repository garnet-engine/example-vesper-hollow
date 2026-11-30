require "garnet-audio"
require "garnet-audio/plugin"
require "./score"
require "./intro"

module Hollow
  # Synthesized effects, creature voices and the score, played through the
  # engine's `Audio::Plugin` (`Output`). Listeners and placed one-shots go
  # through `Output#listeners=` and `Output#play_at`; placement runs on the
  # mixer thread.
  #
  # System: `hollow.audio` (`Audio` -10) sets the listeners and plays the
  # `EffectSound` and `CreatureSound` events the expedition emitted this frame.
  class Soundscape
    include Garnet::Plugin
    alias A = Garnet::Audio
    @effects = {} of Symbol => A::Sound
    @anguish = {} of Char => A::Sound
    @calls = {} of Char => A::Sound
    @score : A::Sound
    @listeners = [] of A::Listener
    @audible = [] of Tuple(A::Sound, A::Position, Float64, Float64, Float32)
    @effect_events = [] of EffectSound
    @cries = [] of CreatureSound
    @creature_calls = [] of CreatureSound
    private ROARS = {
      :roar_antlered => {87.0, 1.5, 2.4},
      :roar_fiend    => {126.0, 1.55, 3.5},
      :roar_widow    => {254.0, 1.35, 4.8},
    }

    def initialize
      rng = Random.new(117)
      {:pistol => {0.15, 210}, :magnum => {0.26, 155}, :pump => {0.42, 95}, :twins => {0.58, 68},
       :gore => {0.25, 83}, :hurt => {0.28, 103}, :chime => {0.85, 415}, :salvo => {0.44, 89}, :boss => {1.12, 44}, :banishment => {3.1, 196}, :dry => {0.065, 680},
       :bell_low => {2.3, 147}, :bell_minor => {2.3, 175}, :bell_fifth => {2.3, 220}, :bell_high => {2.3, 294}}.each do |key, (duration, hz)|
        frames = (A::SAMPLE_RATE*duration).to_i
        samples = Slice(Float32).new(frames*2, 0_f32)
        frames.times do |i|
          t = i/A::SAMPLE_RATE
          p = t/duration
          if {:bell_low, :bell_minor, :bell_fifth, :bell_high, :chime}.includes?(key)
            v = (Math.sin(t*hz*Math::TAU) + 0.5*Math.sin(t*hz*15.7) + 0.25*Math.sin(t*hz*25.4))*Math.exp(-4*p)*0.28
          elsif key == :dry
            v = (Math.sin(t*hz*Math::TAU) + (rng.rand - 0.5)*0.8) * Math.exp(-8*p) * 0.13
          elsif key == :banishment
            v = 0.0
            {1.0, 1.5, 2.0, 2.5}.each_with_index do |interval, note|
              age = t - note*0.18
              next if age < 0
              phase = age*hz*interval*Math::TAU
              envelope = (1 - Math.exp(-age*8)) * (1 - p)**1.3
              v += (Math.sin(phase) + 0.28*Math.sin(phase*2.01))*envelope*0.15
            end
          elsif key == :boss
            pressure = Math.sin(Math::PI*p)**1.6
            grit = Math.sin(t*hz*Math::TAU + 1.8*Math.sin(t*121.0)) + 0.33*Math.sin(t*hz*13.5)
            v = (grit*0.25 + (rng.rand - 0.5)*0.12)*pressure
          else
            noise = (rng.rand - 0.5)*Math.exp(-9*p)
            v = (Math.sin(hz*6.28*t/(1 + 3*p))*0.49 + noise)*Math.exp(-4*p)
            v += 0.15*(rng.rand - 0.5)*Math.exp(-1 * ((p - 0.65)*25)**2) if key == :pump
          end
          samples[i*2] = samples[i*2 + 1] = v.to_f32
        end
        @effects[key] = A::Sound.new(samples)
      end
      {'w' => {0.95, 165, 4.3, 0.32}, 'v' => {1.05, 242, 3.1, 0.17}, 'g' => {1.35, 315, 1.25, 0.12},
       's' => {0.71, 136, 2.1, 0.49}, 'z' => {1.1, 92, 5.2, 0.46}, 'm' => {1.75, 84, 3.8, 0.4}, 'd' => {1.9, 98, 5.4, 0.26}, 'a' => {1.6, 209, 3.3, 0.44}}.each do |kind, (seconds, hz, grit, rasp)|
        noise = 0.0
        phase = 0.0
        samples = Slice(Float32).new((A::SAMPLE_RATE * seconds).to_i * 2)
        (samples.size // 2).times do |i|
          t = i / A::SAMPLE_RATE
          p = t / seconds
          phase += Math::TAU * hz * (1.0 + 0.5*Math.sin(3.0*p) - 0.48*p) / A::SAMPLE_RATE
          noise = noise*0.54 + (rng.rand - 0.5)*0.46
          envelope = (1 - Math.exp(-p*45)) * (1 - p)**1.7
          voice = Math.sin(phase + grit*Math.sin(phase*0.48)) + 0.35*Math.sin(phase*2.03)
          amp = (voice*0.37 + noise*rasp) * envelope * (0.8 + 0.2*Math.sin(t*34))
          samples[i*2] = samples[i*2 + 1] = amp.to_f32
        end
        @anguish[kind] = A::Sound.new(samples)
      end
      ROARS.each do |key, (hz, seconds, grit)|
        phase = 0.0
        breath = 0.0
        samples = Slice(Float32).new((A::SAMPLE_RATE * seconds).to_i * 2)
        (samples.size // 2).times do |i|
          t = i / A::SAMPLE_RATE
          p = t / seconds
          pitch = hz * (0.76 + 0.46 * Math.sin(Math::PI * p) - 0.40 * p)
          phase += Math::TAU * pitch / A::SAMPLE_RATE
          breath = breath * 0.61 + (rng.rand - 0.5) * 0.39
          scream = Math.sin(phase + grit * Math.sin(phase * 0.51)) +
                   0.45 * Math.sin(phase * 1.41) + 0.32 * Math.sin(phase * 3.03)
          envelope = (1.0 - Math.exp(-p * 75.0)) * (1.0 - p)**1.35
          amplitude = (scream * 0.52 + breath * 0.38 + 0.15 * Math.sin(phase * 0.37)) * envelope
          samples[i*2] = samples[i*2 + 1] = Math.tanh(amplitude).to_f32
        end
        @effects[key] = A::Sound.new(samples)
      end
      {'s' => {154.0, 0.63, 0.82}, 'g' => {375.0, 1.1, 0.12}, 'w' => {105.0, 0.85, 0.50},
       'v' => {196.0, 0.78, 0.38}, 'z' => {77.0, 1.15, 0.29}}.each do |kind, (hz, seconds, rasp)|
        frames = (A::SAMPLE_RATE * seconds).to_i
        samples = Slice(Float32).new(frames*2, 0_f32)
        noise = 0.0
        phase = 0.0
        frames.times do |i|
          p = i / frames
          noise = 0.54 * noise + (rng.rand - 0.5) * 0.46
          phase += Math::TAU * hz * (1.08 + 0.18*Math.sin(p*8) - 0.32*p) / A::SAMPLE_RATE
          envelope = Math.sin(Math::PI*p)**1.5
          body = case kind
                 when 's' then Math.sin(phase) * Math.sin(p*16)**8 * 0.30
                 when 'g' then (Math.sin(phase) + Math.sin(1.53*phase)*0.4) * 0.28
                 when 'w' then Math.sin(phase + 1.7*Math.sin(phase*0.54)) * (0.24 + 0.14*Math.sin(p*23))
                 when 'v' then Math.sin(phase + 1.6*Math.sin(phase*0.49)) * 0.28
                 else          (Math.sin(phase + 2*Math.sin(phase*0.5)) + Math.sin(phase*2.22)*0.42) * 0.31
                 end
          samples[i*2] = samples[i*2 + 1] = ((body + noise*rasp)*envelope).to_f32
        end
        @calls[kind] = A::Sound.new(samples)
      end
      frames = A::SAMPLE_RATE*4
      air = 0.0
      gust = Slice(Float32).new(frames*2, 0_f32)
      frames.times do |i|
        t = i/A::SAMPLE_RATE
        air = air*0.986 + (rng.rand - 0.5)*0.014
        swell = Math.sin(Math::PI * i / frames)**2
        undertone = Math.sin(t*Math::TAU*55) + 0.38*Math.sin(t*Math::TAU*82.5)
        gust[i*2] = gust[i*2 + 1] = (swell*(undertone*0.045 + air*0.55)).to_f32
      end
      @effects[:wind] = A::Sound.new(gust)
      @score = A::Sound.new(Score.synthesize(A::SAMPLE_RATE))
    end

    def build(world : Garnet::World) : Nil
      world.require_plugin(A::Plugin) { A::Plugin.new }
      output = world.resource(A::Output)
      output.play(@score, A::Channel::Music, loop_frames: {0, @score.frames}, gain: 0.82_f32)
      world.schedule.add(:startup, name: "hollow.audio_volumes") { |w, _| sync_volumes(w) }
      world.schedule.add(:audio, -10, name: "hollow.audio") { |w, _| play(w) }
    end

    private def sync_volumes(world : Garnet::World) : Nil
      if settings = world.resource?(Settings)
        volumes(world, settings.master, settings.music, settings.effects)
      elsif store = world.resource?(Garnet::Settings)
        s = Settings.new(store)
        volumes(world, s.master, s.music, s.effects)
      end
    end

    # Listeners are the standing hunters (or the shared cinematic camera:
    # the victory banishment, the boss reveal or a destination preview).
    private def play(world : Garnet::World) : Nil
      adjusted = false
      world.events(SettingAdjusted) { |_| adjusted = true }
      sync_volumes(world) if adjusted
      output = world.resource?(A::Output) || return
      game = world.resource?(Game) || return
      camera = world.resource?(VesperHollow).try { |app| app.cinematic_camera }
      listeners = @listeners
      listeners.clear
      if camera
        listeners << A::Listener.from_yaw(A::Position.new(camera.x, camera.y, camera.eye), camera.angle)
      else
        world.query(Body, Aim, Vitality, has: {HunterTag}) do |_, body, aim, vitality|
          next unless vitality.health > 0
          listeners << A::Listener.from_yaw(A::Position.new(body.x, body.y, body.z + Game::EYE_HEIGHT), aim.angle)
        end
      end
      if listeners.empty?
        listeners << A::Listener.from_yaw(A::Position.new(game.x, game.y, game.z + Game::EYE_HEIGHT), game.angle)
      end
      output.listeners = listeners
      @effect_events.clear
      @cries.clear
      @creature_calls.clear
      world.events(EffectSound) { |event| @effect_events << event }
      world.events(CreatureSound) { |event| (event.call ? @creature_calls : @cries) << event }
      play(output, @effect_events, @effects, 0.78_f32, 104)
      play(output, @cries, @anguish, 0.9_f32, 104)
      play(output, @creature_calls, @calls, 0.68_f32, 76)
    end

    # Plays one bank's sounds, louder first, scaled down together so a burst
    # doesn't clip (the rule `SpatialMixer#play(cues)` applies).
    private def play(output : A::Output, events : Array(E), sounds : Hash(K, A::Sound), gain : Float32, voice_limit : Int32) : Nil forall E, K
      audible = @audible
      audible.clear
      total = 0_f32
      events.each do |event|
        position = A::Position.new(event.x, event.y, event.z)
        level, _ = A.mix_at(@listeners, position, event.range)
        next unless level > 0.007_f32
        total += level
        audible << {sounds[event.kind], position, event.range, event.delay, level}
      end
      scale = {1_f32, total / 1.6_f32}.max
      audible.sort_by! { |entry| -entry[4] }
      audible.each do |sound, position, range, delay, _|
        output.play_at(sound, position, A::Channel::Effects, range: range, gain: gain / scale, delay: delay, voice_limit: voice_limit)
      end
    end

    # Applies the menu volumes to the mix channels.
    def volumes(world : Garnet::World, master, music, effects) : Nil
      output = world.resource?(A::Output) || return
      output.volume(A::Channel::Master, master.to_f32 / 100_f32)
      output.volume(A::Channel::Music, music.to_f32 / 100_f32)
      output.volume(A::Channel::Effects, effects.to_f32 / 100_f32)
    end
  end
end
