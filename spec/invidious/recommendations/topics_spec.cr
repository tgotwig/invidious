require "../../recommendations_helper"

Spectator.describe Invidious::Recommendations::Topics do
  describe ".terms" do
    it "finds words and pairs of words" do
      expect(described_class.terms("Star Trek: Voyager")).to eq(Set{"star", "star trek", "trek", "trek voyager", "voyager"})
    end

    it "leaves out filler words and numbers" do
      expect(described_class.terms("How to use the 10 best Tools")).to eq(Set{"tools"})
    end

    it "knows words with special characters" do
      expect(described_class.terms("C++ vs. Node.js")).to eq(Set{"c++", "node.js"})
    end
  end

  describe ".find" do
    # 80 watched videos: 10 about bread, 10 about chess, and 60 about something else.
    # "Amazing" is everywhere, so it's not a topic.
    let(profile) do
      Invidious::Recommendations::Profile.new.tap do |profile|
        profile.recent = (0...80).map do |i|
          name = i < 10 ? "Sourdough Bread" : i < 20 ? "chess" : "Thing#{i}"
          videos = (0..5).map do |k|
            id = i < 20 ? "#{name}-#{(i * 2 + k) % 20}" : "#{name}-#{k}"
            related_video(id, "#{name}: amazing number #{k}", channel: "channel #{k}")
          end
          Invidious::Recommendations::Seed.new("w#{i}", "My #{name}", videos)
        end
      end
    end

    let(topics) { described_class.find(profile, rank(profile)) }

    it "finds the topics, and only them" do
      expect(topics.map(&.name)).to contain_exactly("Sourdough Bread", "chess").in_any_order
    end

    it "has the matching videos" do
      topic = topics.find!(&.name.== "Sourdough Bread")
      expect(topic.includes?(related_video("x", "sourdough BREAD for beginners"))).to be_true
      expect(topic.includes?(related_video("x", "Chess for beginners"))).to be_false
    end

    it "adds the word in front to the name, but not the word after it" do
      profile.recent.map! do |seed|
        related = seed.related.map { |video| related_video(video.id, video.title.sub("chess", "Speed Chess Club"), video.author) }
        Invidious::Recommendations::Seed.new(seed.id, seed.title, related)
      end
      expect(topics.find!(&.term.== "chess").name).to eq("Speed Chess")
    end

    it "stops at the limit" do
      expect(described_class.find(profile, rank(profile), limit: 1).size).to eq(1)
    end

    it "finds nothing for a new user" do
      expect(described_class.find(Invidious::Recommendations::Profile.new, rank(Invidious::Recommendations::Profile.new))).to be_empty
    end
  end
end
