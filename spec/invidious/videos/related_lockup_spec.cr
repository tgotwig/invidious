require "../../parsers_helper.cr"

private def channel_link(ucid)
  {commandContext: {onTap: {innertubeCommand: {browseEndpoint: {browseId: ucid}}}}}
end

private def verified_icon(name)
  [{element: {type: {imageType: {image: {sources: [{clientResource: {imageName: name}}]}}}}}]
end

private def one_channel(ucid)
  {decoratedAvatarViewModel: {rendererContext: channel_link(ucid)}}
end

private def many_channels(*ucids)
  items = ucids.to_a.map { |ucid| {listItemViewModel: {rendererContext: channel_link(ucid)}} }
  dialog = {inlineContent: {dialogViewModel: {customContent: {listViewModel: {listItems: items}}}}}

  {avatarStackViewModel: {rendererContext: {commandContext: {onTap: {innertubeCommand: {
    showDialogCommand: {panelLoadingStrategy: dialog},
  }}}}}}
end

private def lockup(image, author, details, badge, type = "VIDEO")
  JSON.parse({
    contentId:    "aaaaaaaaaaa",
    contentType:  "LOCKUP_CONTENT_TYPE_#{type}",
    contentImage: {thumbnailViewModel: {overlays: [
      {thumbnailBottomOverlayViewModel: {badges: [{thumbnailBadgeViewModel: {text: badge}}]}},
    ]}},
    metadata: {lockupMetadataViewModel: {
      title:    {content: "How to bake bread"},
      image:    image,
      metadata: {contentMetadataViewModel: {metadataRows: [
        {metadataParts: [{text: author}]},
        {metadataParts: details},
        {} of String => String,
      ]}},
    }},
  }.to_json)
end

private VIEWS_AND_AGE = [
  {text: {content: "919K"}, accessibilityLabel: "919 thousand views"},
  {text: {content: "2y ago"}, accessibilityLabel: "2 years ago"},
]

Spectator.describe Invidious::Videos::Parser do
  describe ".parse_related_lockup" do
    it "parses a video of a verified channel" do
      author = {content: "The Bakery", attachmentRuns: verified_icon("CHECK_CIRCLE_FILLED")}
      video = described_class.parse_related_lockup(lockup(one_channel("UCbakery"), author, VIEWS_AND_AGE, "1:02:03")).not_nil!

      expect(video["id"]).to eq("aaaaaaaaaaa")
      expect(video["title"]).to eq("How to bake bread")
      expect(video["author"]).to eq("The Bakery")
      expect(video["author_verified"]).to eq("true")
      expect(video["ucid"]).to eq("UCbakery")
      expect(video["length_seconds"]).to eq("3723")
      expect(video["short_view_count"]).to eq("919K")

      published = Time.parse_rfc3339(video["published"].as_s)
      expect((Time.utc - published).total_days).to be_between(729, 732)
    end

    it "takes the first channel if a video has more than one" do
      author = {content: "The Bakery and The Mill "}
      video = described_class.parse_related_lockup(lockup(many_channels("UCbakery", "UCmill"), author, VIEWS_AND_AGE, "12:34")).not_nil!

      expect(video["author"]).to eq("The Bakery and The Mill")
      expect(video["author_verified"]).to eq("false")
      expect(video["ucid"]).to eq("UCbakery")
      expect(video["length_seconds"]).to eq("754")
    end

    it "parses a livestream" do
      author = {content: "Radio Bread", attachmentRuns: verified_icon("AUDIO_BADGE")}
      details = [{text: {content: "6.2K watching"}, accessibilityLabel: "6.2 thousand watching"}]
      video = described_class.parse_related_lockup(lockup(one_channel("UCradio"), author, details, "LIVE")).not_nil!

      expect(video["author_verified"]).to eq("true")
      expect(video["length_seconds"]).to eq("0")
      expect(video["short_view_count"]).to eq("6.2K")
      expect(video["published"]).to eq("")
    end

    it "ignores playlists" do
      expect(described_class.parse_related_lockup(lockup(one_channel("UCbakery"), {content: "Mix"}, VIEWS_AND_AGE, "50 videos", "PLAYLIST"))).to be_nil
    end

    it "doesn't fail if everything but the title is missing" do
      video = described_class.parse_related_lockup(JSON.parse({
        contentId: "aaaaaaaaaaa", contentType: "LOCKUP_CONTENT_TYPE_VIDEO",
        metadata: {lockupMetadataViewModel: {title: {content: "How to bake bread"}}},
      }.to_json)).not_nil!

      expect(video.values_at("author", "ucid", "length_seconds", "short_view_count", "published").map(&.as_s)).to eq({"", "", "0", "0", ""})
    end
  end

  describe ".parse_video_info" do
    it "finds related videos in the new format" do
      raw_data = load_mock("video/regular_mrbeast.player").merge!(load_mock("video/regular_mrbeast.next"))
      raw_data["contents"]["twoColumnWatchNextResults"]["secondaryResults"]["secondaryResults"].as_h["results"] = JSON.parse([
        {lockupViewModel: lockup(one_channel("UCbakery"), {content: "The Bakery"}, VIEWS_AND_AGE, "12:34")},
        {continuationItemRenderer: {trigger: "CONTINUATION_TRIGGER_ON_ITEM_SHOWN"}},
      ].to_json)

      related = described_class.parse_video_info("2isYuQZMbdU", raw_data)["relatedVideos"].as_a

      expect(related.size).to eq(1)
      expect(related[0]["title"]).to eq("How to bake bread")
    end
  end
end
