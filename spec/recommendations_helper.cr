require "./parsers_helper"
require "../src/invidious/recommendations/related_video"
require "../src/invidious/recommendations/engine"
require "../src/invidious/recommendations/topics"

NOW = Time.utc(2026, 1, 31)

# Makes a video of the channel "A" for the id "A1"
def related_video(id, title = id, channel = id[0].to_s, length = 600, views = 1000, days_old = 200)
  Invidious::Recommendations::RelatedVideo.new(
    id: id, title: title, author: channel, ucid: channel, length_seconds: length,
    views: views.to_i64, published: (NOW - days_old.days).to_unix,
  )
end

# Makes a watched video, and the videos next to it
def seed(id, *related, title = id)
  videos = related.map { |video| video.is_a?(String) ? related_video(video) : video }
  Invidious::Recommendations::Seed.new(id, title, videos.to_a)
end

def rank(profile, limit = 400)
  Invidious::Recommendations::Engine.rank(profile, limit: limit, now: NOW, random: Random.new(1))
end

def ids(recommendations)
  recommendations.map(&.video.id)
end
