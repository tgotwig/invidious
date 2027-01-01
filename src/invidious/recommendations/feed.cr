# Collects the data of a user and keeps the result for some time
module Invidious::Recommendations::Feed
  extend self

  # Number of the last watched videos that vote for other videos
  RECENT = 300
  # Number of videos from the time before. It's another choice every day.
  private OLDER = 40
  # How much of the watch history is used to find out which channels the user likes
  private CHANNEL_HISTORY = 1500

  # Filters that always exist. A topic never has a "-".
  NEW_UPLOADS  = "new-uploads"
  NEW_CHANNELS = "new-channels"

  # A finished list. It stays the same while the user scrolls through the pages.
  record Snapshot,
    id : String,
    created : Time,
    items : Array(Recommendation),
    topics : Array(Topic),
    # Number of recently watched videos with (and without) known related videos
    learned : Int64,
    total : Int32 do
    # The list is good enough to be shown without a note
    def complete? : Bool
      learned >= total * 0.8
    end

    # The filter is one of the two constants, or the term of a topic
    def filter(filter : String?) : Array(Recommendation)
      case filter
      when nil          then items
      when NEW_UPLOADS  then items.select(&.source.upload?)
      when NEW_CHANNELS then items.select(&.source.discovery?)
      else                   items.select { |item| Topics.terms(item.video.title).includes?(filter) }
      end
    end
  end

  # The last lists of every user, the newest is the last one
  private SNAPSHOTS          = {} of String => Array(Snapshot)
  private SNAPSHOTS_PER_USER = 4
  private SNAPSHOT_LIFETIME  = 3.hours

  def find(user : User, id : String?) : Snapshot?
    SNAPSHOTS[user.email]?.try &.find { |snapshot| snapshot.id == id && !expired?(snapshot) }
  end

  def create(user : User) : Snapshot
    profile = load_profile(user)
    items = Engine.rank(profile)
    recent = user.watched.last(RECENT)

    snapshot = Snapshot.new(
      id: Random::Secure.hex(4),
      created: Time.utc,
      items: items,
      topics: Topics.find(profile, items),
      learned: Database::Recommendations.count_related(recent),
      total: recent.size,
    )

    SNAPSHOTS.reject! { |_, snapshots| snapshots.all? { |old| expired?(old) } }
    SNAPSHOTS[user.email] = (SNAPSHOTS[user.email]? || [] of Snapshot).last(SNAPSHOTS_PER_USER - 1) << snapshot

    return snapshot
  end

  # Returns one page of a list, and if there's another one. Videos that were watched or hidden
  # in the meantime are removed at the end, so the other videos stay on their page.
  def page(list : Snapshot, user : User, filter : String?, number : Int, size : Int) : {Array(Recommendation), Bool}
    items = list.filter(filter)
    hidden = Database::Recommendations.select_feedback(user).map(&.id).to_set.concat(user.watched)

    visible = items.skip((number - 1) * size).first(size)
      .reject { |item| hidden.includes?(item.video.id) || hidden.includes?(item.video.channel) }

    return visible, items.size > number * size
  end

  private def expired?(snapshot) : Bool
    Time.utc - snapshot.created > SNAPSHOT_LIFETIME
  end

  private def load_profile(user) : Profile
    database = Database::Recommendations
    newest_first = user.watched.reverse
    recent = newest_first.first(RECENT)

    profile = Profile.new
    profile.watched = user.watched.to_set
    profile.subscriptions = user.subscriptions.to_set
    profile.channel_views.merge!(database.select_channel_views(newest_first.first(CHANNEL_HISTORY)))
    profile.impressions.merge!(database.select_impressions(user))

    seeds = database.select_related(recent).to_h { |row| {row.id, to_seed(row)} }
    profile.recent = recent.compact_map { |id| seeds[id]? }
    today = Time.utc.to_s("%F")
    profile.older = database.select_random_related(newest_first.skip(RECENT), today, OLDER).map { |row| to_seed(row) }

    if user.preferences.hide_beards && CONFIG.beard_detector_url
      profile.beardless = database.select_beardless(BeardDetector::MIN_PROBABILITY).to_set
    end

    load_uploads(profile, user)
    load_feedback(profile, user)

    return profile
  end

  private def to_seed(row) : Seed
    Seed.new(row.id, row.title, Array(RelatedVideo).from_json(row.related))
  end

  private def load_uploads(profile, user)
    database = Database::Recommendations

    counts = database.select_upload_counts(user.subscriptions, user.watched, Engine::MIN_LENGTH)
      .to_h { |ucid, uploaded, watched| {ucid, {uploaded, watched}} }

    user.subscriptions.each do |ucid|
      uploaded, watched = counts[ucid]? || {0_i64, 0_i64}
      profile.watch_rates[ucid] = Engine.watch_rate(watched, uploaded, profile.channel_views[ucid])
    end

    profile.uploads = database.select_new_uploads(user.subscriptions, Engine::MIN_LENGTH).map do |video|
      RelatedVideo.new(
        id: video.id, title: video.title, author: video.author, ucid: video.ucid,
        length_seconds: video.length_seconds, views: video.views || 0_i64, published: video.published.to_unix,
      )
    end
  end

  private def load_feedback(profile, user)
    Database::Recommendations.select_feedback(user).each do |feedback|
      case feedback.kind
      when "channel" then profile.hidden_channels << feedback.id
      when "video"
        profile.hidden_videos << feedback.id
        profile.disliked_channels[feedback.ucid] += 1
        feedback.seed.try { |seed| profile.disliked_seeds[seed] += 1 }
      end
    end
  end

  # Cleans the list next to a video, and with it the video that is played next: nothing that
  # the user has hidden, and what was already watched goes to the end.
  def personalize(video : Video, user : User)
    return if !(related = video.info["relatedVideos"]?.try &.as_a?)

    hidden = Database::Recommendations.select_feedback(user).map(&.id).to_set
    watched = user.watched.to_set

    related = related.reject { |item| hidden.includes?(item["id"].as_s) || hidden.includes?(item["ucid"].as_s) }
    known, unknown = related.partition { |item| watched.includes?(item["id"].as_s) }
    video.info["relatedVideos"] = JSON::Any.new(unknown + known)
  rescue ex
    # The video itself is more important than the list next to it
    LOGGER.error("Recommendations: the videos next to #{video.id} are not personal: #{ex.message}")
  end
end
