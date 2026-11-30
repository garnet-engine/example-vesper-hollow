module Hollow
  # An original loop for low pipes, bowed harmonics and distant bells.
  module Score
    SECONDS = 32
    private CHORDS  = [
      {36.708, 55.000, 87.307}, # D, A, F
      {36.708, 51.913, 82.407}, # D, A-flat, E
      {36.708, 58.270, 92.499}, # D, B-flat, F-sharp
      {36.708, 55.000, 82.407}, # D, A, E
    ]
    private BELLS = [
      {2.0, 293.66, -0.62}, {5.5, 349.23, 0.40},
      {10.0, 277.18, -0.38}, {14.0, 220.00, 0.66},
      {17.0, 233.08, -0.51}, {20.0, 369.99, 0.56},
      {25.5, 329.63, -0.47}, {29.5, 293.66, 0.31},
    ]

    def self.synthesize(sample_rate : Int32) : Slice(Float32)
      frames = sample_rate * SECONDS
      samples = Slice(Float32).new(frames * 2, 0_f32)
      frames.times do |i|
        t = i / sample_rate
        chord = (t / 8).to_i
        phase = t % 8
        # Crossfade chord voices while the low pedal sustains beneath them.
        blend = ((phase - 6.0) / 2.0).clamp(0.0, 1.0)
        blend = blend * blend * (3 - 2 * blend)
        current, next_chord = CHORDS[chord], CHORDS[(chord + 1) % CHORDS.size]
        pedal = pipe(t, current[0]) * 0.065
        left = (pipe(t, current[1]) * (1 - blend) + pipe(t, next_chord[1]) * blend) * 0.049
        right = (pipe(t, current[2]) * (1 - blend) + pipe(t, next_chord[2]) * blend) * 0.040
        samples[i * 2] = (pedal + left * 0.79 + right * 0.37).to_f32
        samples[i * 2 + 1] = (pedal + right * 0.79 + left * 0.37).to_f32
      end
      BELLS.each do |start, pitch, pan|
        bell(samples, sample_rate, start, pitch, 0.061, pan)
        bell(samples, sample_rate, start + 0.41, pitch, 0.023, -pan)
        bell(samples, sample_rate, start + 0.87, pitch, 0.012, pan * 0.6)
      end
      fade_frames = sample_rate // 2
      fade_frames.times do |i|
        fade = Math.sin(i.to_f64 / fade_frames * Math::PI / 2) ** 2
        2.times do |channel|
          samples[2 * i + channel] *= fade.to_f32
          samples[2 * (frames - 1 - i) + channel] *= fade.to_f32
        end
      end
      samples
    end

    private def self.pipe(t, pitch)
      a = Math::TAU * pitch * t
      drift = Math.sin(t * 1.31) * 0.37
      (Math.sin(a + drift) + Math.sin(2.002 * a - drift) * 0.20 +
        Math.sin(3.006 * a + drift) * 0.13) * (0.76 + 0.24 * Math.sin(t * 0.94))
    end

    private def self.bell(samples, rate, start, pitch, gain, pan) : Nil
      first = (start * rate).to_i
      duration = {rate * 4, samples.size // 2 - first}.min
      duration.times do |offset|
        t = offset / rate
        a = Math::TAU * pitch * t
        attack = {t * 120, 1.0}.min
        tail = {1.0, (4 - t) * 2}.min
        v = (Math.sin(a) * Math.exp(-1.25 * t) +
             Math.sin(2.018 * a) * Math.exp(-2.6 * t) * 0.40 +
             Math.sin(2.74 * a) * Math.exp(-4.3 * t) * 0.30) * attack * tail * gain
        frame = (first + offset) * 2
        samples[frame] += (v * (1 - pan) * 0.62).to_f32
        samples[frame + 1] += (v * (1 + pan) * 0.62).to_f32
      end
    end
  end
end
