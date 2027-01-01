module Invidious::Recommendations
  # Where a recommendation comes from
  enum Source
    # Like something that was watched lately
    Related
    # New video of a subscribed channel
    Upload
    # Like something that was watched lately, but from a channel that is new to the user
    Discovery
    # Like something that was watched a long time ago
    Rediscovery
  end

  # A watched video, together with the videos that YouTube shows next to it
  record Seed, id : String, title : String, related : Array(RelatedVideo)

  # Everything that the engine has to know about a user
  class Profile
    # Watched lately, the newest first
    property recent = [] of Seed
    # Some videos that were watched a long time ago
    property older = [] of Seed
    # New videos of the subscribed channels
    property uploads = [] of RelatedVideo

    property watched = Set(String).new
    property subscriptions = Set(String).new

    # How often a channel was watched (videos that were watched long ago count less)
    property channel_views = Hash(String, Float64).new(0.0)
    # Chance that the user watches a new video of a channel, see `Engine.watch_rate`
    property watch_rates = Hash(String, Float64).new(0.0)
    # How often a video was already shown in the feed, without getting a click
    property impressions = Hash(String, Float64).new(0.0)

    # Videos that were checked and have no beard on the thumbnail, or nil if the user doesn't mind beards
    property beardless : Set(String)? = nil

    # What the user said: "not interested" and "don't recommend this channel"
    property hidden_videos = Set(String).new
    property hidden_channels = Set(String).new
    # Number of "not interested" by channel, and by the watched video that led to it
    property disliked_channels = Hash(String, Int32).new(0)
    property disliked_seeds = Hash(String, Int32).new(0)
  end

  # The `seed` is the watched video that is the main reason for the recommendation
  record Recommendation, video : RelatedVideo, source : Source, seed_id : String?, seed_title : String?

  # Decides which videos are shown, and in which order.
  #
  # The idea: every watched video votes for the videos that YouTube shows next to it.
  # New videos of the subscribed channels are mixed in, sorted by how likely the user
  # watches a video of that channel.
  #
  # This module only does the math, `Feed` gets the data. The numbers were chosen with a
  # real watch history: the newest videos were hidden, then the best numbers were the
  # ones that found most of the hidden videos (or at least their channels) again.
  module Engine
    extend self

    # The Shorts of YouTube are not wanted here
    MIN_LENGTH = 60

    # After this number of videos a vote is only worth half as much
    private RECENT_HALF_LIFE = 75.0
    # The video at this position in the list of related videos gets half a vote
    private POSITION_HALF_LIFE = 8.0
    # Every further vote counts less. Without this, videos that YouTube shows
    # everywhere win against videos that fit to the user.
    private NEXT_VOTE = 0.6
    # The score is halved if a video is in 16 lists: it's not about the interests of the user
    private COMMON = 15.0

    # Bonus for channels that the user likes
    private CHANNEL_BONUS = 1.2
    # A channel that the user follows but never watches is not worth a place
    private MIN_WATCH_RATE = 0.04
    # Days after which a new upload is only worth half as much
    private UPLOAD_HALF_LIFE = 5.0

    # Factors for each time that a video was shown without a click / the user was not interested
    private SHOWN_BEFORE     = 0.65
    private DISLIKED_CHANNEL =  0.6
    private DISLIKED_SEED    =  0.5

    # Factors for the same channel, or the same reason, again on one page
    private PAGE_SIZE    =  40
    private SAME_CHANNEL = 0.4
    private SAME_SEED    = 0.8
    # Number of videos until the same channel may come again
    private CHANNEL_DISTANCE = 4

    # The mix of a page: 4 related videos, 3 new uploads, 2 from new channels, 1 from old interests
    private PATTERN = [
      Source::Related, Source::Upload, Source::Related, Source::Discovery, Source::Upload,
      Source::Related, Source::Discovery, Source::Related, Source::Upload, Source::Rediscovery,
    ]

    # How many of the best candidates are compared for one place
    private CHOICE = 60

    private record Candidate, video : RelatedVideo, source : Source, seed : Seed?, score : Float64

    # Estimates the chance that the user watches a new video of a channel. Channels with
    # few uploads start with a small value, because there's not enough data to be sure.
    def watch_rate(watched : Int, uploaded : Int, channel_views : Float64) : Float64
      (watched + 0.3) / (uploaded + 6) + 0.05 * liking(channel_views)
    end

    def rank(profile : Profile, *, limit : Int = 400, now : Time = Time.utc, random : Random = Random.new) : Array(Recommendation)
      related = from_seeds(profile, profile.recent, Source::Related, now, random)
      known = related.map(&.video.id).to_set

      lanes = {
        Source::Related     => related,
        Source::Upload      => from_uploads(profile, now, random),
        Source::Discovery   => related.select(&.source.discovery?),
        Source::Rediscovery => from_seeds(profile, profile.older, Source::Rediscovery, now, random)
          .reject { |candidate| known.includes?(candidate.video.id) },
      }

      return mix(lanes, limit)
    end

    private def from_seeds(profile, seeds, source, now, random) : Array(Candidate)
      votes = Hash(String, Array({Float64, Seed})).new { |hash, id| hash[id] = [] of {Float64, Seed} }
      videos = {} of String => RelatedVideo

      seeds.each_with_index do |seed, index|
        weight = DISLIKED_SEED ** profile.disliked_seeds[seed.id]
        weight *= 0.5 ** (index / RECENT_HALF_LIFE) if source.related?

        seed.related.each_with_index do |video, position|
          next if !allowed?(profile, video)
          videos[video.id] ||= video
          votes[video.id] << {weight / (1 + position / POSITION_HALF_LIFE), seed}
        end
      end

      candidates = votes.map do |id, list|
        video = videos[id]
        list.sort_by! { |weight, _| -weight }

        score = 0.0
        list.each_with_index { |(weight, _), index| score += weight * NEXT_VOTE ** index }
        score /= 1 + (list.size - 1) / COMMON
        score *= 1 + CHANNEL_BONUS * liking(profile.channel_views[video.channel])
        score *= freshness(video, now) * popularity(video)

        new_channel = !profile.channel_views.has_key?(video.channel) && !profile.subscriptions.includes?(video.ucid)
        video_source = source.related? && new_channel ? Source::Discovery : source

        Candidate.new(video, video_source, list.first[1], adjust(profile, video, score, random))
      end

      return candidates.sort_by! { |candidate| -candidate.score }
    end

    private def from_uploads(profile, now, random) : Array(Candidate)
      candidates = profile.uploads.compact_map do |video|
        rate = profile.watch_rates[video.ucid]
        next if rate < MIN_WATCH_RATE || !allowed?(profile, video)

        days = (video.age(now) || Time::Span.zero).total_days
        score = rate * 0.5 ** (Math.max(days, 0.0) / UPLOAD_HALF_LIFE)

        Candidate.new(video, Source::Upload, nil, adjust(profile, video, score, random))
      end

      return candidates.sort_by! { |candidate| -candidate.score }
    end

    private def allowed?(profile, video) : Bool
      video.length_seconds >= MIN_LENGTH &&
        !profile.watched.includes?(video.id) &&
        !profile.hidden_videos.includes?(video.id) &&
        !profile.hidden_channels.includes?(video.channel) &&
        profile.beardless.try(&.includes?(video.id)) != false
    end

    # What was already shown goes down, and a bit of luck makes every visit different
    private def adjust(profile, video, score, random) : Float64
      score *= SHOWN_BEFORE ** profile.impressions[video.id]
      score *= DISLIKED_CHANNEL ** profile.disliked_channels[video.channel]
      return score * random.rand(0.85..1.15)
    end

    # Between 0 (never watched) and 1 (watched very often)
    private def liking(channel_views : Float64) : Float64
      1 - Math.exp(-channel_views / 3)
    end

    private def freshness(video, now) : Float64
      return 1.0 if !(age = video.age(now))

      case age
      when .<= 3.days    then 1.35
      when .<= 14.days   then 1.2
      when .<= 90.days   then 1.08
      when .<= 1000.days then 1.0
      else                    0.85
      end
    end

    private def popularity(video) : Float64
      (0.75 + 0.07 * Math.log10(1.0 + video.views)).clamp(0.8, 1.15)
    end

    # Takes the videos from the lanes, and cares for variety
    private def mix(lanes, limit) : Array(Recommendation)
      picked = [] of Candidate
      # The same video can be in more than one lane
      used = Set(String).new

      while picked.size < limit
        source = PATTERN[picked.size % PATTERN.size]
        candidate = pick(lanes[source], picked, used)
        # The lane is empty, so take the first one that isn't
        candidate ||= lanes.each_value.compact_map { |lane| pick(lane, picked, used) }.first?
        break if !candidate

        used << candidate.video.id
        picked << candidate
      end

      return picked.map { |item| Recommendation.new(item.video, item.source, item.seed.try(&.id), item.seed.try(&.title)) }
    end

    private def pick(lane, picked, used) : Candidate?
      page = picked.last(PAGE_SIZE)
      channels = page.map(&.video.channel).tally
      seeds = page.compact_map(&.seed.try &.id).tally
      neighbors = page.last(CHANNEL_DISTANCE).map(&.video.channel)

      choice = [] of Candidate
      lane.each do |candidate|
        break if choice.size == CHOICE
        choice << candidate if !used.includes?(candidate.video.id)
      end

      return choice.max_by? do |candidate|
        channel = candidate.video.channel
        score = candidate.score * SAME_CHANNEL ** (channels[channel]? || 0)
        score *= SAME_SEED ** (candidate.seed.try { |seed| seeds[seed.id]? } || 0)
        score *= 0.01 if neighbors.includes?(channel)
        score
      end
    end
  end
end
