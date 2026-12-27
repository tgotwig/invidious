require "../../recommendations_helper"

Spectator.describe Invidious::Recommendations::RelatedVideo do
  let(hash) do
    {
      "id" => "abc", "title" => "Title", "author" => "Channel", "ucid" => "UC1", "length_seconds" => "61",
      "view_count" => "0", "short_view_count" => "1.2K", "author_verified" => "true", "published" => "2026-01-01T00:00:00Z",
    }
  end

  describe ".from_hash" do
    it "reads all values" do
      video = described_class.from_hash(hash).not_nil!
      expect(video.id).to eq("abc")
      expect(video.length_seconds).to eq(61)
      expect(video.views).to eq(1200)
      expect(video.published).to eq(Time.utc(2026, 1, 1).to_unix)
      expect(video.verified?).to be_true
    end

    it "accepts livestreams, which have no length and no date" do
      video = described_class.from_hash(hash.merge({"length_seconds" => "0", "published" => ""})).not_nil!
      expect(video.length_seconds).to eq(0)
      expect(video.age(NOW)).to be_nil
    end

    it "returns nil without an id" do
      expect(described_class.from_hash({"title" => "Title"})).to be_nil
    end
  end

  describe "#channel" do
    it "uses the name if there's no channel id" do
      expect(described_class.from_hash(hash.merge({"ucid" => ""})).not_nil!.channel).to eq("Channel")
    end
  end

  describe "#age" do
    it "is the time since the upload" do
      expect(related_video("A1", days_old: 3).age(NOW)).to eq(3.days)
    end
  end

  describe "#to_search_video" do
    it "keeps the values" do
      video = described_class.from_hash(hash).not_nil!.to_search_video
      expect({video.id, video.title, video.ucid, video.views, video.length_seconds}).to eq({"abc", "Title", "UC1", 1200, 61})
    end
  end
end
