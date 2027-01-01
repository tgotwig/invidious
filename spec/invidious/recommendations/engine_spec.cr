require "../../recommendations_helper"

Spectator.describe Invidious::Recommendations::Engine do
  let(profile) { Invidious::Recommendations::Profile.new }

  describe ".rank" do
    it "recommends the videos next to the watched ones" do
      profile.recent = [seed("w1", "A1", "B1"), seed("w2", "C1")]
      expect(ids(rank(profile))).to contain_exactly("A1", "B1", "C1").in_any_order
    end

    it "tells which watched video is the reason" do
      profile.recent = [seed("w1", "A1"), seed("w2", "B1")]
      reasons = rank(profile).to_h { |item| {item.video.id, item.seed_id} }
      expect(reasons).to eq({"A1" => "w1", "B1" => "w2"})
    end

    it "prefers videos that are next to many watched ones" do
      profile.recent = (1..5).map { |i| seed("w#{i}", "#{i}1", "#{i}2", "Z1") }
      expect(ids(rank(profile)).first).to eq("Z1")
    end

    it "prefers channels that were watched often" do
      profile.recent = [seed("w1", "A1", "B1")]
      profile.channel_views["B"] = 9.0
      expect(ids(rank(profile)).first).to eq("B1")
    end

    it "moves videos down that were already shown" do
      profile.recent = [seed("w1", "A1", "B1")]
      profile.impressions["A1"] = 2.0
      expect(ids(rank(profile))).to eq(["B1", "A1"])
    end

    it "moves down what is like a video that the user didn't want" do
      profile.recent = [seed("w1", "A1", "B1"), seed("w2", "C1", "D1")]
      profile.disliked_seeds["w1"] = 1
      profile.disliked_channels["C"] = 2
      expect(ids(rank(profile)).first).to eq("D1")
    end

    it "leaves out watched, hidden and very short videos" do
      profile.recent = [seed("w1", "A1", "A2", "B1", related_video("C1", length: 59), related_video("D1", length: 60))]
      profile.watched << "A1"
      profile.hidden_videos << "A2"
      profile.hidden_channels << "B"
      expect(ids(rank(profile))).to eq(["D1"])
    end

    it "leaves out thumbnails with a beard, and the ones that nobody has checked" do
      profile.recent = [seed("w1", "A1", "B1")]
      profile.uploads = [related_video("C1", days_old: 1), related_video("D1", days_old: 1)]
      profile.watch_rates.merge!({"C" => 0.5, "D" => 0.5})
      profile.beardless = Set{"B1", "D1"}
      expect(ids(rank(profile))).to contain_exactly("B1", "D1").in_any_order
    end

    it "mixes new uploads in, but only from channels that the user watches" do
      profile.recent = [seed("w1", "A1", "B1")]
      profile.uploads = [related_video("C1", days_old: 1), related_video("D1", days_old: 1)]
      profile.watch_rates.merge!({"C" => 0.5, "D" => 0.01})
      sources = rank(profile).to_h { |item| {item.video.id, item.source.to_s} }
      expect(sources).to eq({"A1" => "Discovery", "B1" => "Discovery", "C1" => "Upload"})
    end

    it "prefers uploads from channels that are watched more often, and newer ones" do
      profile.uploads = [related_video("A1", days_old: 1), related_video("B1", days_old: 1), related_video("B2", days_old: 13)]
      profile.watch_rates.merge!({"A" => 0.2, "B" => 0.8})
      expect(ids(rank(profile))).to eq(["B1", "A1", "B2"])
    end

    it "never recommends a video twice" do
      profile.recent = [seed("w1", "A1", "B1")]
      profile.older = [seed("w2", "A1", "C1")]
      profile.uploads = [related_video("A1", days_old: 1)]
      profile.watch_rates["A"] = 0.5
      expect(ids(rank(profile))).to contain_exactly("A1", "B1", "C1").in_any_order
    end

    it "knows which channels are new to the user" do
      profile.recent = [seed("w1", "A1", "B1", "C1")]
      profile.older = [seed("w2", "D1")]
      profile.channel_views["A"] = 1.0
      profile.subscriptions << "B"
      sources = rank(profile).to_h { |item| {item.video.id, item.source.to_s} }
      expect(sources).to eq({"A1" => "Related", "B1" => "Related", "C1" => "Discovery", "D1" => "Rediscovery"})
    end

    it "doesn't show the same channel again and again" do
      many = (1..9).map { |i| related_video("A#{i}") }
      profile.recent = [Invidious::Recommendations::Seed.new("w1", "", many + %w[B1 C1 D1 E1].map { |id| related_video(id) })]
      expect(rank(profile).first(5).uniq(&.video.ucid).size).to eq(5)
    end

    it "stops at the limit" do
      profile.recent = [seed("w1", "A1", "B1", "C1")]
      expect(rank(profile, limit: 2).size).to eq(2)
    end

    it "has nothing for a new user" do
      expect(rank(profile)).to be_empty
    end
  end

  describe ".watch_rate" do
    it "grows with the number of watched videos" do
      expect(described_class.watch_rate(5, 10, 0.0)).to be > described_class.watch_rate(2, 10, 0.0)
    end

    it "isn't sure about channels with few uploads" do
      expect(described_class.watch_rate(1, 1, 0.0)).to be < described_class.watch_rate(10, 10, 0.0)
    end

    it "is a bit higher if the user has watched other videos of the channel" do
      expect(described_class.watch_rate(0, 0, 5.0)).to be > described_class.watch_rate(0, 0, 0.0)
    end
  end
end
