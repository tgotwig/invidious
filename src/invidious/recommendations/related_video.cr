module Invidious::Recommendations
  # A video that can be recommended, with everything that is needed to show it
  struct RelatedVideo
    include JSON::Serializable

    getter id : String
    getter title : String
    getter author : String
    getter ucid : String
    getter length_seconds : Int32
    getter views : Int64
    # Unix time, 0 if YouTube didn't tell it
    getter published : Int64
    getter? verified : Bool

    def initialize(*, @id, @title, @author, @ucid, @length_seconds, @views, @published, @verified = false)
    end

    # Converts an item of `Video#related_videos`
    def self.from_hash(rv : Hash(String, String)) : self?
      return if !(id = rv["id"]?.presence)

      new(
        id: id,
        title: rv["title"],
        author: rv["author"],
        ucid: rv["ucid"],
        length_seconds: rv["length_seconds"]?.try(&.to_i?) || 0,
        views: short_text_to_number(rv["short_view_count"]? || "0"),
        published: rv["published"]?.presence.try { |time| Time.parse_rfc3339(time).to_unix } || 0_i64,
        verified: rv["author_verified"]? == "true",
      )
    end

    # Some videos (e.g with two channels) come without a channel id
    def channel : String
      ucid.presence || author
    end

    def age(now : Time) : Time::Span?
      now - Time.unix(published) if published > 0
    end

    # This type is known by all views, feeds and by the API
    def to_search_video : SearchVideo
      SearchVideo.new({
        title:              title,
        id:                 id,
        author:             author,
        ucid:               ucid,
        published:          published > 0 ? Time.unix(published) : Time.utc,
        views:              views,
        description_html:   "",
        length_seconds:     length_seconds,
        premiere_timestamp: nil,
        author_verified:    verified?,
        author_thumbnail:   nil,
        badges:             VideoBadges::None,
      })
    end
  end
end
