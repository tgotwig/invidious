# Learns which videos YouTube shows next to the watched videos. It works slowly, so YouTube
# has no reason to block us: the first time takes about 15 minutes for each user, later it's
# only a few requests per hour.
class Invidious::Jobs::RefreshRecommendationsJob < Invidious::Jobs::BaseJob
  private PAUSE_BETWEEN_REQUESTS = 3.seconds
  private PAUSE_WITHOUT_WORK     = 2.minutes
  private PAUSE_AFTER_ERRORS     = 30.minutes
  private MAX_ERRORS_IN_A_ROW    = 3

  # Number of older videos that are learned, for the recommendations from old interests
  private OLDER_VIDEOS = 500

  def begin
    last_cleanup = Time::UNIX_EPOCH

    loop do
      if Time.utc - last_cleanup > 1.day
        Database::Recommendations.delete_expired
        last_cleanup = Time.utc
      end

      videos = Database::Recommendations.select_outdated(Recommendations::Feed::RECENT, limit: 20)
      LOGGER.debug("RefreshRecommendationsJob: #{videos.size} videos to learn")
      idle = videos.empty?

      # There's time for an older video. It also shows if a single other video is broken, or YouTube.
      if videos.size < 2 && (older = Database::Recommendations.select_old_unknown(Recommendations::Feed::RECENT, OLDER_VIDEOS))
        videos << older
      end

      if !learn(videos)
        LOGGER.warn("RefreshRecommendationsJob: too many errors, next try in #{PAUSE_AFTER_ERRORS.total_minutes.to_i} minutes")
        sleep PAUSE_AFTER_ERRORS
      elsif idle
        sleep PAUSE_WITHOUT_WORK
      end
    rescue ex
      LOGGER.error("RefreshRecommendationsJob: #{ex.message}")
      sleep PAUSE_AFTER_ERRORS
    end
  end

  # Returns false if YouTube (or the connection) has a problem
  private def learn(videos) : Bool
    failed = [] of String
    errors_in_a_row = 0

    # The order is random, so a few broken videos can't stop the others again and again
    videos.shuffle.each do |id|
      begin
        Recommendations::Learner.fetch(id)
        errors_in_a_row = 0
      rescue ex
        LOGGER.info("RefreshRecommendationsJob: #{id}: #{ex.message}")
        failed << id
        errors_in_a_row += 1
        return false if errors_in_a_row == MAX_ERRORS_IN_A_ROW
      end

      sleep PAUSE_BETWEEN_REQUESTS
    end

    return true if failed.empty?
    return false if failed.size == videos.size

    # The other videos worked, so it's a problem of these videos
    failed.each { |id| Recommendations::Learner.skip(id) }
    return true
  end
end
