module Invidious::Videos::Parser
  # Channels that YouTube marks with a check mark or (official artists) with a note
  private VERIFIED_ICONS = {"CHECK_CIRCLE_FILLED", "AUDIO_BADGE"}

  # Path to the first channel of a video that belongs to more than one channel
  private FIRST_CHANNEL_OF_DIALOG = {
    "avatarStackViewModel", "rendererContext", "commandContext", "onTap", "innertubeCommand",
    "showDialogCommand", "panelLoadingStrategy", "inlineContent", "dialogViewModel",
    "customContent", "listViewModel", "listItems", 0, "listItemViewModel",
  }

  # Parses the "lockupViewModel" items that replaced "compactVideoRenderer" in the
  # list of related videos. Returns nil if it's not a video (e.g a playlist or a mix).
  #
  # The result has the same format as `parse_related_video`.
  def parse_related_lockup(lockup : JSON::Any) : Hash(String, JSON::Any)?
    return if lockup["contentType"]?.try(&.as_s?) != "LOCKUP_CONTENT_TYPE_VIDEO"

    video_id = lockup["contentId"]?.try &.as_s?
    metadata = lockup.dig?("metadata", "lockupMetadataViewModel")
    title = metadata.try &.dig?("title", "content").try &.as_s?
    return if !video_id || !metadata || !title

    rows = metadata.dig?("metadata", "contentMetadataViewModel", "metadataRows").try &.as_a?
    parts = (rows || [] of JSON::Any).flat_map { |row| row["metadataParts"]?.try(&.as_a?) || [] of JSON::Any }

    author = parts.shift?
    author_verified = author.try(&.dig?("text", "attachmentRuns").try &.as_a?.try &.any? do |run|
      icon = run.dig?("element", "type", "imageType", "image", "sources", 0, "clientResource", "imageName")
      VERIFIED_ICONS.includes?(icon.try &.as_s?)
    end) || false

    # What's left are the views and the age. The short texts ("919K", "2y ago") have
    # a long version for screen readers ("919 thousand views", "2 years ago").
    short_view_count = published = nil
    parts.each do |part|
      next if !(text = part.dig?("text", "content").try &.as_s?)
      label = part["accessibilityLabel"]?.try(&.as_s?) || text

      if label.ends_with?("ago")
        published = decode_date(label).to_rfc3339
      elsif label.matches?(/(views?|watching)$/)
        short_view_count = text.split(' ').first
      end
    end

    image = metadata["image"]?
    channel = image.try &.dig?("decoratedAvatarViewModel")
    channel ||= image.try &.dig?(*FIRST_CHANNEL_OF_DIALOG)
    ucid = channel.try &.dig?("rendererContext", "commandContext", "onTap", "innertubeCommand", "browseEndpoint", "browseId")

    return {
      "id"               => JSON::Any.new(video_id),
      "title"            => JSON::Any.new(title),
      "author"           => JSON::Any.new(author.try(&.dig?("text", "content").try &.as_s?.try &.strip) || ""),
      "ucid"             => JSON::Any.new(ucid.try(&.as_s?) || ""),
      "length_seconds"   => JSON::Any.new(related_lockup_length(lockup).to_s),
      "short_view_count" => JSON::Any.new(short_view_count || "0"),
      "author_verified"  => JSON::Any.new(author_verified.to_s),
      "published"        => JSON::Any.new(published || ""),
    }
  end

  # The length is a badge on the thumbnail. Livestreams have the text "LIVE" there.
  private def related_lockup_length(lockup : JSON::Any) : Int32
    overlays = lockup.dig?("contentImage", "thumbnailViewModel", "overlays").try(&.as_a?) || [] of JSON::Any

    overlays.each do |overlay|
      overlay.dig?("thumbnailBottomOverlayViewModel", "badges").try &.as_a?.try &.each do |badge|
        text = badge.dig?("thumbnailBadgeViewModel", "text").try &.as_s?
        return decode_length_seconds(text) if text && text.matches?(/^\d+(:\d+)+$/)
      end
    end

    return 0
  end
end
