# Remembers which videos YouTube shows next to a watched video
module Invidious::Recommendations::Learner
  extend self

  # Called for every video page that is opened. The related videos are already there,
  # so this costs no request.
  def learn(video : Video)
    items = video.related_videos

    spawn do
      related = items.compact_map { |item| RelatedVideo.from_hash(item) }
      save(video.id, video.title, video.ucid, related, min_age: 1.hour) if !related.empty?
    rescue ex
      LOGGER.error("Recommendations: #{video.id} was not saved: #{ex.message}")
    end
  end

  # Asks YouTube. This is a small request, which doesn't need Invidious companion.
  def fetch(id : String)
    response = YoutubeAPI.next({"videoId" => id, "params" => ""})
    page = response.dig?("contents", "twoColumnWatchNextResults")

    title = ucid = ""
    page.try &.dig?("results", "results", "contents").try &.as_a.each do |item|
      if info = item["videoPrimaryInfoRenderer"]?
        title = extract_text(info["title"]?) || ""
      elsif owner = item.dig?("videoSecondaryInfoRenderer", "owner", "videoOwnerRenderer")
        ucid = owner.dig?("navigationEndpoint", "browseEndpoint", "browseId").try &.as_s || ""
      end
    end

    # Deleted videos have no related videos. They are saved too, else the job would ask again and again.
    save(id, title, ucid, parse_related(page))
  end

  # Don't ask for this video again (until its entry is outdated)
  def skip(id : String)
    save(id, "", "", [] of RelatedVideo)
  end

  private def parse_related(page) : Array(RelatedVideo)
    items = page.try &.dig?("secondaryResults", "secondaryResults", "results").try &.as_a
    return [] of RelatedVideo if !items

    return items.compact_map do |item|
      if lockup = item["lockupViewModel"]?
        video = Videos::Parser.parse_related_lockup(lockup)
      elsif renderer = item["compactVideoRenderer"]?
        video = Videos::Parser.parse_related_video(renderer)
      end
      video.try { |hash| RelatedVideo.from_hash(hash.transform_values(&.as_s)) }
    end
  end

  private def save(id, title, ucid, related, min_age = Time::Span.zero)
    Database::Recommendations.upsert_related(id, title, ucid, related.to_json, min_age)
  end
end
