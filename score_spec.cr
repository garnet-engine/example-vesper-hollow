require "spec"
require "./score"

describe Hollow::Score do
  it "synthesizes a quiet, stereo loop with clean endpoints and changing phrases" do
    samples = Hollow::Score.synthesize(8_000)
    samples.size.should eq(Hollow::Score::SECONDS * 8_000 * 2)
    samples[0, 2].should eq(samples[-2, 2])
    samples.max_of(&.abs).should be_close(0.18, 0.08)
    samples[0, 4000].should_not eq(samples[16_000, 4000])
    samples.each_slice(2).any? { |pair| pair[0] != pair[1] }.should be_true
  end
end
